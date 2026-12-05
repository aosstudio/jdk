#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
umask 022

if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]]; then
    printf '%s\n' 'This build requires an Apple Silicon macOS host.' >&2
    exit 1
fi

if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode_$MACOS_XCODE_VERSION.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode_$MACOS_XCODE_VERSION.app/Contents/Developer
fi
if ! xcode_version=$(xcodebuild -version) ||
        [[ "$xcode_version" != "Xcode $MACOS_XCODE_VERSION"$'\n'"Build version $MACOS_XCODE_BUILD" ]]; then
    printf 'Select Xcode %s (%s) with DEVELOPER_DIR.\n' "$MACOS_XCODE_VERSION" "$MACOS_XCODE_BUILD" >&2
    exit 1
fi
unset SDKROOT MACOSX_DEPLOYMENT_TARGET TOOLCHAINS
sdk_name="macosx$MACOS_XCODE_VERSION"
sdk=$(xcrun --sdk "$sdk_name" --show-sdk-path)
clang=$(xcrun --sdk "$sdk_name" --find clang)
if ! metal=$(xcrun --sdk "$sdk_name" --find metal) ||
        ! metallib=$(xcrun --sdk "$sdk_name" --find metallib) ||
        ! "$metal" --version > /dev/null || ! "$metallib" --version > /dev/null; then
    printf '%s\n' 'Install the Metal Toolchain with xcodebuild -downloadComponent MetalToolchain.' >&2
    exit 1
fi
for tool in autoconf gmake gtar; do
    if ! command -v "$tool" > /dev/null; then
        printf 'Install %s and add it to PATH.\n' "$tool" >&2
        exit 1
    fi
done
if [[ $1 == --check-host ]]; then
    exit 0
fi

boot_jdk=$1
jobs=$2
if [[ ! $jobs =~ ^[1-9][0-9]*$ ]]; then
    printf '%s\n' 'Set BUILD_JOBS to a positive integer.' >&2
    exit 1
fi

mkdir -p out
out=$(cd out && pwd -P)
work=$(mktemp -d "$out/macos-$JDK_ARCH.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

download() {
    curl --disable --fail --silent --show-error --location --retry 3 \
        --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 600 "$@"
}

fetch_locked_archive() {
    local archive=$1 sha256=$2 url=$3
    if [[ ! -f "$archive" ]]; then
        download --output "$work/download.tar.gz" "$url"
        printf '%s  %s\n' "$sha256" "$work/download.tar.gz" | shasum -a 256 --check
        mv -f "$work/download.tar.gz" "$archive"
    else
        printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 --check
    fi
}

if [[ $boot_jdk == seed ]]; then
    seed_archive="$out/$MACOS_SEED_ARCHIVE"
    fetch_locked_archive "$seed_archive" "$MACOS_SEED_SHA256" "$MACOS_SEED_URL"
    boot_jdk="$work/boot-jdk"
    mkdir "$boot_jdk"
    gtar -xzf "$seed_archive" -C "$boot_jdk" --strip-components=3
elif [[ -z $boot_jdk ]]; then
    if [[ ! $BOOT_JDK_VERSION =~ ^21(\.[0-9]+)*-[0-9]+$ ]]; then
        printf '%s\n' 'Set BOOT_JDK_VERSION to an AOSStudio JDK 21 archive version.' >&2
        exit 1
    fi
    boot_asset="aosstudio-jdk-$BOOT_JDK_VERSION-aarch64-macos.tar.gz"
    boot_archive="$work/boot-jdk.tar.gz"
    download --output "$boot_archive" "https://github.com/aosstudio/jdk/releases/download/latest/$boot_asset"
    printf 'Boot JDK Nightly asset: %s\n' "$boot_asset"
    shasum -a 256 "$boot_archive"
    boot_jdk="$work/boot-jdk"
    mkdir "$boot_jdk"
    gtar -xzf "$boot_archive" -C "$boot_jdk"
    rm "$boot_archive"
fi
if [[ ! -x "$boot_jdk/bin/java" || ! -x "$boot_jdk/bin/javac" ]] ||
        ! xcrun lipo -verify_arch arm64 "$boot_jdk/bin/java"; then
    printf '%s\n' 'Set BOOT_JDK to the home directory of an ARM64 OpenJDK 21 installation.' >&2
    exit 1
fi
boot_jdk=$(cd "$boot_jdk" && pwd -P)

cached_source="$out/$SOURCE_ARCHIVE"
fetch_locked_archive "$cached_source" "$OPENJDK_SHA256" "$OPENJDK_SOURCE_URL"
source_tree="$work/source"
build_dir="$work/build"
mkdir "$source_tree" "$build_dir"
gtar -xzf "$cached_source" -C "$source_tree" --strip-components=1

configure_args=(
    --with-boot-jdk="$boot_jdk"
    --with-sysroot="$sdk"
    --with-toolchain-path="${clang%/*}"
    --disable-cds-archive
    --disable-javac-server
    --disable-warnings-as-errors
    --with-native-debug-symbols=none
    --without-macosx-codesign
    --with-source-date="$OPENJDK_SOURCE_EPOCH"
    --with-version-build="${OPENJDK_TAG##*+}"
    --without-version-pre
    --without-version-opt
    --with-build-user=AOSStudio
    --with-vendor-name=AOSStudio
)
if [[ $JDK_ARCH == x86_64 ]]; then
    configure_args+=(--openjdk-target=x86_64-apple-darwin)
fi
(
    cd "$build_dir"
    bash "$source_tree/configure" "${configure_args[@]}" MAKE="$(command -v gmake)" \
        METAL="$metal -fmodules-cache-path=$work/metal-cache" METALLIB="$metallib"
    env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL gmake JOBS="$jobs" jdk-image
)

jdk_image="$build_dir/images/jdk"
{
    printf 'OpenJDK tag: %s\nOpenJDK commit: %s\n' "$OPENJDK_TAG" "$OPENJDK_COMMIT"
    printf 'OpenJDK source: %s\nOpenJDK source SHA-256: %s\n' "$OPENJDK_SOURCE_URL" "$OPENJDK_SHA256"
    printf '%s\n' "$xcode_version"
    "$boot_jdk/bin/java" -version 2>&1
} > "$jdk_image/aosstudio-build-info.txt"

gtar --create --format=gnu --sort=name --mtime="@$OPENJDK_SOURCE_EPOCH" \
    --numeric-owner --owner=0 --group=0 --directory "$jdk_image" . |
    gzip -n > "$work/$JDK_ASSET.tar.gz"
mkdir -p "$out/dist"
mv -f "$work/$JDK_ASSET.tar.gz" "$out/dist/"
