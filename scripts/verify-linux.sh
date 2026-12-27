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
PYTHONPATH=build-common/python python3 -B -m build_common.linux_runtime verify jdk "$HOST_TRIPLET" "$JAVA_HOME"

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

bash scripts/verify-jdk-tools.sh "$work"
