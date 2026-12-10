#!/usr/bin/env bash
set -euo pipefail

work=$1
exe=${2:-}
bin="$JAVA_HOME/bin"
version=${OPENJDK_TAG#jdk-}

java_output() {
    "$@" | tr -d '\r'
}

[[ $(java_output "$bin/javac$exe" -version) == "javac ${version%+*}" ]]

"$bin/keytool$exe" -list -cacerts -storepass changeit > "$work/cacerts.txt"
grep -q 'trustedCertEntry' "$work/cacerts.txt"

fixture=tests/Hello.java
"$bin/javac$exe" --release 17 -d "$work" "$fixture"
"$bin/jar$exe" --create --file "$work/hello.jar" --main-class Hello -C "$work" Hello.class
[[ $(java_output "$bin/java$exe" -jar "$work/hello.jar") == 'Hello from OpenJDK' ]]

"$bin/jlink$exe" --module-path "$JAVA_HOME/jmods" --add-modules java.base --output "$work/runtime"
[[ $(java_output "$work/runtime/bin/java$exe" -jar "$work/hello.jar") == 'Hello from OpenJDK' ]]

"$bin/javadoc$exe" -quiet -Xdoclint:all,-missing --no-platform-links -d "$work/javadoc" "$fixture"
test -s "$work/javadoc/Hello.html"
printf '%s\n' 'Packaged JDK verified.'
