#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

work=$(mktemp -d out/verify-windows.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/jdk"
export JAVA_HOME="$PWD/$work/jdk"
tar -xzf "out/dist/$JDK_ASSET.tar.gz" -C "$JAVA_HOME"

version=${OPENJDK_TAG#jdk-}
tr -d '\r' < "$JAVA_HOME/release" | grep -Fx "JAVA_VERSION=\"${version%+*}\""
test -s "$JAVA_HOME/bin/java.exe"
test -s "$JAVA_HOME/bin/javac.exe"
test -s "$JAVA_HOME/bin/server/jvm.dll"
test -s "$JAVA_HOME/lib/src.zip"
test -s "$JAVA_HOME/jmods/java.base.jmod"
test -s "$JAVA_HOME/legal/java.base/LICENSE"

case $JDK_ARCH in
    x86_64) pe_arch='x86-64' ;;
    aarch64) pe_arch='aarch64|arm64' ;;
esac

for module in "$JAVA_HOME"/jmods/*.jmod; do
    "$JAVA_HOME/bin/jmod.exe" extract --dir "$work/jmods/${module##*/}" "$module"
done
find "$JAVA_HOME/bin" "$work/jmods" -type f \( -iname '*.exe' -o -iname '*.dll' \) \
    -exec file -N -- {} + > "$work/pe-files.txt"
if grep -Eiv ": PE32\+ .*, (${pe_arch})(,|$)" "$work/pe-files.txt"; then
    printf 'Expected Windows PE files for %s.\n' "$JDK_ARCH" >&2
    exit 1
fi

bash scripts/verify-jdk-tools.sh "$work" .exe
