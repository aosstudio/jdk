#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C.UTF-8
export TZ=UTC
umask 022

if [[ $(uname -s) != Linux || $(uname -m) != "$JDK_ARCH" ]]; then
    printf 'This build requires a native Linux %s host.\n' "$JDK_ARCH" >&2
    exit 1
fi

case $JDK_ARCH in
    x86_64) native_flags=-march=x86-64 ;;
    aarch64) native_flags=-march=armv8-a ;;
esac
if [[ $JDK_LIBC == musl ]]; then
    musl_loader=/lib/ld-musl-$JDK_ARCH.so.1
    if [[ $(gcc -dumpmachine) != "$JDK_ARCH"-*linux-musl || ! -x "$musl_loader" ]]; then
        printf '%s\n' 'The musl build requires a native musl host and compiler.' >&2
        exit 1
    fi
    # Align the large-file API declarations with Alpine's OpenJDK build.
    native_flags+=' -D_LARGEFILE64_SOURCE'
    musl_version=$({ "$musl_loader" 2>&1 || true; } | awk '/^Version / {print $2}')
    test -n "$musl_version"
    host_libc="musl $musl_version"
elif ! host_libc=$(getconf GNU_LIBC_VERSION); then
    printf '%s\n' 'The GNU build requires a glibc host.' >&2
    exit 1
fi

boot_jdk=$1
jobs=$2
if [[ ! $jobs =~ ^[1-9][0-9]*$ ]]; then
    printf '%s\n' 'Set BUILD_JOBS to a positive integer.' >&2
    exit 1
fi

mkdir -p out
out=$(realpath out)
exec 9>"$out/build.lock"
flock 9

cached_source="$out/$SOURCE_ARCHIVE"
source_tree="$out/source-$OPENJDK_SHA256"
build_dir="$out/build-$JDK_ASSET-$OPENJDK_SHA256"
work=$(mktemp -d "$out/work.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

download() {
    curl --disable --fail --silent --show-error --location --retry 3 \
        --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 600 "$@"
}

if [[ -z "$boot_jdk" ]]; then
    if [[ ! $BOOT_JDK_VERSION =~ ^21(\.[0-9]+)*-[0-9]+$ ]]; then
        printf '%s\n' 'Set BOOT_JDK_VERSION to an AOSStudio JDK 21 archive version.' >&2
        exit 1
    fi
    nightly=https://github.com/aosstudio/jdk/releases/download/latest
    boot_archive="$work/boot-jdk.tar.gz"
    boot_asset="aosstudio-jdk-$BOOT_JDK_VERSION-$HOST_TRIPLET.tar.gz"
    download --output "$boot_archive" "$nightly/$boot_asset"
    boot_sha256=$(sha256sum < "$boot_archive")
    boot_sha256=${boot_sha256%% *}
    boot_jdk="$out/boot-jdk-$boot_sha256"
    printf 'Boot JDK Nightly asset: %s (SHA-256 %s)\n' "$boot_asset" "$boot_sha256"
    if [[ ! -d "$boot_jdk" ]]; then
        mkdir "$work/boot-jdk"
        tar --extract --gzip --file "$boot_archive" --directory "$work/boot-jdk"
        [[ -x "$work/boot-jdk/bin/java" && -x "$work/boot-jdk/bin/javac" ]]
        mv -T "$work/boot-jdk" "$boot_jdk"
    fi
    rm "$boot_archive"
else
    boot_jdk=$(realpath -m "$boot_jdk")
fi
if [[ ! -x "$boot_jdk/bin/java" || ! -x "$boot_jdk/bin/javac" ]]; then
    printf '%s\n' 'Set BOOT_JDK to an OpenJDK 21 installation.' >&2
    exit 1
fi

if [[ ! -f "$cached_source" ]]; then
    download --output "$work/source.tar.gz" "$OPENJDK_SOURCE_URL"
    printf '%s  %s\n' "$OPENJDK_SHA256" "$work/source.tar.gz" | sha256sum --check
    mv "$work/source.tar.gz" "$cached_source"
fi
printf '%s  %s\n' "$OPENJDK_SHA256" "$cached_source" | sha256sum --check

if [[ ! -d "$source_tree" ]]; then
    mkdir "$work/source"
    tar --extract --gzip --file "$cached_source" --directory "$work/source" --strip-components=1
    mv -T "$work/source" "$source_tree"
fi

mkdir -p "$build_dir"
version_build=${OPENJDK_TAG##*+}
(
    cd "$build_dir"
    bash "$source_tree/configure" \
        --with-boot-jdk="$boot_jdk" \
        --with-target-bits=64 \
        --enable-headless-only \
        --disable-javac-server \
        --disable-warnings-as-errors \
        --with-native-debug-symbols=none \
        --with-extra-cflags="$native_flags" \
        --with-extra-cxxflags="$native_flags" \
        --with-source-date="$OPENJDK_SOURCE_EPOCH" \
        --with-version-build="$version_build" \
        --without-version-pre \
        --without-version-opt \
        --with-build-user=AOSStudio \
        --with-vendor-name=AOSStudio
    env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL make JOBS="$jobs" jdk-image
)

jdk_image="$build_dir/images/jdk"
{
    printf 'OpenJDK tag: %s\nOpenJDK commit: %s\n' "$OPENJDK_TAG" "$OPENJDK_COMMIT"
    printf 'OpenJDK source: %s\nOpenJDK source SHA-256: %s\n' "$OPENJDK_SOURCE_URL" "$OPENJDK_SHA256"
    printf 'Host libc: %s\n' "$host_libc"
    "$boot_jdk/bin/java" -version 2>&1
} > "$jdk_image/aosstudio-build-info.txt"

tar --create --format=gnu --sort=name --mtime="@$OPENJDK_SOURCE_EPOCH" \
    --numeric-owner --owner=0 --group=0 --directory "$jdk_image" . |
    gzip -n > "$work/$JDK_ASSET.tar.gz"
mkdir -p "$out/dist"
mv -f "$work/$JDK_ASSET.tar.gz" "$out/dist/"
