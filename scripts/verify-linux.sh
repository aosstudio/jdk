#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C.UTF-8

baseline_check=$1
out=$(realpath out)
exec 9>"$out/build.lock"
flock --shared 9

work=$(mktemp -d "$out/verify.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/jdk"

tar --extract --gzip --file "$out/dist/$JDK_ASSET.tar.gz" --directory "$work/jdk"

export JAVA_HOME="$work/jdk"
bin="$JAVA_HOME/bin"
elf=$(readelf --file-header "$bin/java")
grep -Eq 'Class:[[:space:]]+ELF64' <<< "$elf"
if [[ $JDK_ARCH == x86_64 ]]; then
    grep -Eq 'Machine:.*X86-64' <<< "$elf"
    interpreter=/lib64/ld-linux-x86-64.so.2
else
    grep -Eq 'Machine:[[:space:]]+AArch64$' <<< "$elf"
    interpreter=/lib/ld-linux-aarch64.so.1
fi
if [[ $JDK_LIBC == musl ]]; then
    interpreter=/lib/ld-musl-$JDK_ARCH.so.1
fi
program_headers=$(readelf --program-headers "$bin/java")
grep -Fq "[Requesting program interpreter: $interpreter]" <<< "$program_headers"

version=${OPENJDK_TAG#jdk-}
[[ $("$bin/javac" -version) == "javac ${version%+*}" ]]
test -s "$JAVA_HOME/lib/src.zip"
test -s "$JAVA_HOME/jmods/java.base.jmod"
test -s "$JAVA_HOME/legal/java.base/LICENSE"
test ! -e "$JAVA_HOME/lib/libawt_xawt.so"

if [[ $JDK_ARCH == x86_64 ]]; then
    bash "$baseline_check" "$JAVA_HOME"
    for module in "$JAVA_HOME"/jmods/*.jmod; do
        "$bin/jmod" extract --dir "$work/jmods/${module##*/}" "$module"
    done
    bash "$baseline_check" "$work/jmods"
fi

"$bin/keytool" -list -cacerts -storepass changeit > "$work/cacerts.txt"
grep -q 'trustedCertEntry' "$work/cacerts.txt"

fixture=tests/Hello.java
"$bin/javac" --release 17 -d "$work" "$fixture"
"$bin/jar" --create --file "$work/hello.jar" --main-class Hello -C "$work" Hello.class
[[ $("$bin/java" -jar "$work/hello.jar") == 'Hello from OpenJDK' ]]

"$bin/jlink" --module-path "$JAVA_HOME/jmods" --add-modules java.base --output "$work/runtime"
[[ $("$work/runtime/bin/java" -jar "$work/hello.jar") == 'Hello from OpenJDK' ]]

"$bin/javadoc" -quiet -Xdoclint:all,-missing --no-platform-links -d "$work/javadoc" "$fixture"
test -s "$work/javadoc/Hello.html"
printf '%s\n' 'Packaged JDK verified.'
