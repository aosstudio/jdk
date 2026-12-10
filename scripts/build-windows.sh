#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC
# OpenJDK reads the architecture and version from the compiler's English banner.
export VSLANG=1033
umask 022

if [[ $(uname -s) != MSYS* ]] || ! command -v pacman > /dev/null; then
    printf '%s\n' 'Run the Windows build in the MSYS2 MSYS shell.' >&2
    exit 1
fi
for tool in autoconf make cygpath ldd diff file zip unzip; do
    if ! command -v "$tool" > /dev/null; then
        printf 'Install %s in MSYS2.\n' "$tool" >&2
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
work=$(mktemp -d "$out/$HOST_TRIPLET.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

fetch_archive() {
    local archive=$1 sha256=$2 url=$3
    if [[ ! -f "$archive" ]]; then
        curl --disable --fail --silent --show-error --location --retry 3 \
            --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 600 \
            --output "$work/download" "$url"
        printf '%s  %s\n' "$sha256" "$work/download" | sha256sum --check
        mv -f "$work/download" "$archive"
    else
        printf '%s  %s\n' "$sha256" "$archive" | sha256sum --check
    fi
}

boot_arch=x64
sdk_arch=x64
if [[ $JDK_ARCH == aarch64 ]]; then
    boot_arch=aarch64
    sdk_arch=arm64
fi
if [[ -z $boot_jdk ]]; then
    boot_asset="microsoft-jdk-$WINDOWS_BOOT_VERSION-windows-$boot_arch.zip"
    boot_archive="$out/$boot_asset"
    fetch_archive "$boot_archive" "$WINDOWS_BOOT_SHA256" "https://aka.ms/download-jdk/$boot_asset"
    unzip -q "$boot_archive" -d "$work/boot"
    boot_dirs=("$work/boot"/*/)
    if [[ ${#boot_dirs[@]} != 1 ]]; then
        printf 'Expected one JDK directory in %s.\n' "$boot_asset" >&2
        exit 1
    fi
    boot_jdk=${boot_dirs[0]}
else
    boot_jdk=$(cygpath -u "$boot_jdk")
fi
if [[ ! -x "$boot_jdk/bin/java.exe" || ! -x "$boot_jdk/bin/javac.exe" ]]; then
    printf '%s\n' 'Set BOOT_JDK to the home directory of a Windows OpenJDK 21 installation.' >&2
    exit 1
fi
boot_jdk=$(cd "$boot_jdk" && pwd -P)

sdk_package="microsoft.windows.sdk.cpp.$sdk_arch"
sdk_asset="$sdk_package.$WINDOWS_SDK_LIB_VERSION.nupkg"
sdk_archive="$out/$sdk_asset"
fetch_archive "$sdk_archive" "$WINDOWS_SDK_LIB_SHA256" \
    "https://api.nuget.org/v3-flatcontainer/$sdk_package/$WINDOWS_SDK_LIB_VERSION/$sdk_asset"
unzip -q "$sdk_archive" "c/ucrt/$sdk_arch/*" "c/um/$sdk_arch/*" -d "$work/sdk"
# Let OpenJDK's fixpath translate MSYS paths for the native linker.
sdk_lib_dir=$(cygpath -u "$(cygpath -d "$work/sdk/c")")

cached_source="$out/$SOURCE_ARCHIVE"
fetch_archive "$cached_source" "$OPENJDK_SHA256" "$OPENJDK_SOURCE_URL"
source_tree="$work/source"
# OpenJDK maps source paths under the source root, including generated files.
build_dir="$source_tree/build/jdk"
mkdir -p "$build_dir"
tar -xzf "$cached_source" -C "$source_tree" --strip-components=1

# Select the native compiler for Windows ARM64 builds.
# https://bugs.openjdk.org/browse/JDK-8353066
toolchain="$source_tree/make/autoconf/toolchain_microsoft.m4"
sed -i '/# for host x86-64, target aarch64/,+2c\        VCVARSFILES="vcvarsarm64.bat"' "$toolchain"
grep -Fq 'VCVARSFILES="vcvarsarm64.bat"' "$toolchain"

# The resource macros use Windows-1252 escapes, including the copyright sign.
# https://bugs.openjdk.org/browse/JDK-8301971
sed -i '/_RCFLAGS).*_SYSROOT_CFLAGS).*CC_OUT_OPTION/s/_RC) /_RC) -c1252 /' \
    "$source_tree/make/common/NativeCompilation.gmk"

# Give the build-only interim Java launcher a fixed ANSI code page.
# https://bugs.openjdk.org/browse/JDK-8209381
cat > "$source_tree/make/data/interim-java-codepage.manifest" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    </windowsSettings>
  </application>
</assembly>
XML
sed -i -f - "$source_tree/make/InterimImage.gmk" <<'SED'
/$(TOUCH) \$@/i\
\t$(MT) -nologo -inputresource:"$@;#1" \\\
\t    -manifest $(TOPDIR)/make/data/interim-java-codepage.manifest \\\
\t    -outputresource:"$@;#1"
SED

# Generate the classlist without JIT-dependent loading or host console settings.
# https://bugs.openjdk.org/browse/JDK-8378371
sed -i '/-Duser.language=en -Duser.country=US/s//& -Xint -Duser.timezone=UTC -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8/' \
    "$source_tree/make/GenerateLinkOptData.gmk"

configure_args=(
    # The ct.sym generator uses the boot JVM's time zone for ZIP entry timestamps.
    # https://bugs.openjdk.org/browse/JDK-8327466
    --with-boot-jdk-jvmargs=-Duser.timezone=UTC
    # Search the pinned SDK libraries before the libraries installed on the host.
    "--with-extra-ldflags=-libpath:$sdk_lib_dir/ucrt/$sdk_arch -libpath:$sdk_lib_dir/um/$sdk_arch"
)
if [[ $JDK_ARCH == x86_64 ]]; then
    sdk_dir=$(cygpath -u "$(printenv 'ProgramFiles(x86)')")
    configure_args+=("--with-ucrt-dll-dir=$sdk_dir/Windows Kits/10/Redist/$WINDOWS_SDK_VERSION/ucrt/DLLs/x64")
fi

# The MSYS2 runtime can run under x64 emulation on ARM64 Windows.
windows_triplet="$JDK_ARCH-pc-mingw32"
(
    cd "$build_dir"
    bash "$source_tree/configure" \
        --build="$windows_triplet" \
        --openjdk-target="$windows_triplet" \
        --with-toolchain-version=2026 \
        --with-boot-jdk="$boot_jdk" \
        --disable-cds-archive \
        --disable-javac-server \
        --disable-warnings-as-errors \
        --with-native-debug-symbols=none \
        --with-source-date="$OPENJDK_SOURCE_EPOCH" \
        --with-version-build="${OPENJDK_TAG##*+}" \
        --without-version-pre \
        --without-version-opt \
        --with-build-user=AOSStudio \
        --with-vendor-name=AOSStudio \
        "${configure_args[@]}"
    env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL make JOBS="$jobs" jdk-image
)

jdk_image="$build_dir/images/jdk"
{
    printf 'OpenJDK tag: %s\nOpenJDK commit: %s\n' "$OPENJDK_TAG" "$OPENJDK_COMMIT"
    printf 'OpenJDK source: %s\nOpenJDK source SHA-256: %s\n' "$OPENJDK_SOURCE_URL" "$OPENJDK_SHA256"
    printf 'Windows SDK libraries: %s %s\nWindows SDK libraries SHA-256: %s\n' \
        "$sdk_package" "$WINDOWS_SDK_LIB_VERSION" "$WINDOWS_SDK_LIB_SHA256"
    grep -E '^(CC_VERSION_(STRING|NUMBER)|TOOLCHAIN_VERSION)[[:space:]]*:=' "$build_dir/spec.gmk"
    "$boot_jdk/bin/java.exe" -version 2>&1
} > "$jdk_image/aosstudio-build-info.txt"

tar --create --format=gnu --sort=name --mtime="@$OPENJDK_SOURCE_EPOCH" \
    --numeric-owner --owner=0 --group=0 --directory "$jdk_image" . |
    gzip -n > "$work/$JDK_ASSET.tar.gz"
mkdir -p "$out/dist"
mv -f "$work/$JDK_ASSET.tar.gz" "$out/dist/"
