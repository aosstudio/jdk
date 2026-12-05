#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C COPYFILE_DISABLE=1

if [[ $(uname -s) != Darwin ]]; then
    printf '%s\n' 'This verification requires macOS.' >&2
    exit 1
fi

work=$(mktemp -d out/verify-macos.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/jdk" "$work/jmods"
export JAVA_HOME="$PWD/$work/jdk"
tar -xzf "out/dist/$JDK_ASSET.tar.gz" -C "$JAVA_HOME"

version=${OPENJDK_TAG#jdk-}
grep -Fx "JAVA_VERSION=\"${version%+*}\"" "$JAVA_HOME/release"
test -x "$JAVA_HOME/bin/java"
test -x "$JAVA_HOME/bin/javac"
test -s "$JAVA_HOME/lib/server/libjvm.dylib"
test -s "$JAVA_HOME/lib/src.zip"
test -s "$JAVA_HOME/jmods/java.base.jmod"
test -s "$JAVA_HOME/legal/java.base/LICENSE"

if [[ $JDK_ARCH == aarch64 ]]; then
    mach_arch=arm64
else
    mach_arch=x86_64
fi

check_macho() {
    local path=$1 arch build
    arch=$(xcrun lipo -archs "$path")
    build=$(xcrun vtool -show-build "$path")
    if [[ $arch != "$mach_arch" ]] ||
            ! awk '
                $1 == "cmd" {
                    legacy_macos = ($2 == "LC_VERSION_MIN_MACOSX")
                    macos = 0
                }
                $1 == "platform" { macos = ($2 == "MACOS") }
                ((macos && $1 == "minos") || (legacy_macos && $1 == "version")) &&
                        $2 ~ /^[0-9]+\.[0-9]+(\.[0-9]+)?$/ {
                    split($2, version, ".")
                    compatible = version[1] < 12 ||
                        (version[1] == 12 && version[2] == 0 && version[3] + 0 == 0)
                }
                END { exit !compatible }
            ' <<< "$build"; then
        printf 'Expected %s Mach-O with a macOS deployment target of 12.0 or earlier in %s\n%s\n' \
            "$mach_arch" "$path" "$build" >&2
        return 1
    fi
}

# Each JMOD has a four-byte header before its ZIP payload. macOS tar reads it directly.
for module in "$JAVA_HOME"/jmods/*.jmod; do
    module_dir="$work/jmods/${module##*/}"
    mkdir "$module_dir"
    tar -xf "$module" -C "$module_dir"
done
test -s "$work/jmods/java.base.jmod/lib/server/libjvm.dylib"
find "$JAVA_HOME/bin" "$JAVA_HOME/lib" "$work/jmods" -type f \
    \( -path '*/bin/*' -o -name '*.dylib' -o -name jspawnhelper \) -print0 > "$work/native-files"
while IFS= read -r -d '' path; do
    check_macho "$path"
done < "$work/native-files"

if [[ $(uname -m) == "$mach_arch" ]] ||
        { [[ $mach_arch == x86_64 ]] && /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; }; then
    bash scripts/verify-jdk-tools.sh "$work"
else
    printf '%s\n' 'Verified Mach-O files in the x86_64 image and JMODs. Running the JDK requires an Intel Mac or Rosetta.'
fi
