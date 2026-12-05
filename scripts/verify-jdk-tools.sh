#!/usr/bin/env bash
set -euo pipefail

work=$1
bin="$JAVA_HOME/bin"
version=${OPENJDK_TAG#jdk-}
[[ $("$bin/javac" -version) == "javac ${version%+*}" ]]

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
