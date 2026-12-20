#!/usr/bin/env bash
set -euo pipefail

version=${OPENJDK_TAG#jdk-}
[[ $version =~ ^[0-9]+(\.[0-9]+)*\+[0-9]+$ ]]
[[ $OPENJDK_SOURCE_URL == "https://codeload.github.com/openjdk/jdk21u/tar.gz/$OPENJDK_COMMIT" ]]

# Build validates the selected hosts. Release always requires the full matrix.
case $1 in
    nightly-metadata) hosts=$(jq -er '.[].target' <<< "$TARGETS") ;;
    release-metadata) hosts=$(jq -er 'keys[]' ci/targets.json) ;;
    *) exit 1 ;;
esac

expected=$(printf 'OpenJDK tag: %s\nOpenJDK commit: %s\nOpenJDK source: %s\nOpenJDK source SHA-256: %s\n' \
    "$OPENJDK_TAG" "$OPENJDK_COMMIT" "$OPENJDK_SOURCE_URL" "$OPENJDK_SHA256")
assets=()
while IFS=- read -r arch os libc; do
    case $os in
        linux) system=Linux ;;
        macos) system=Darwin ;;
        windows) system=Windows ;;
        *) exit 1 ;;
    esac
    name="aosstudio-jdk-$2-$arch-$os${libc:+-$libc}.tar.gz"
    path="out/dist/$name"
    if [[ $1 == release-metadata ]]; then
        gh release download latest --pattern "$name" --dir out/dist
        assets+=("$name")
    else
        assets+=("$path")
    fi
    echo "Checking $name"
    metadata=$(tar -xzOf "$path" ./aosstudio-build-info.txt ./release | tr -d '\r')
    diff -u <(echo "$expected") <(grep -E '^OpenJDK (tag|commit|source|source SHA-256): ' <<< "$metadata")
    grep -Fxq "JAVA_RUNTIME_VERSION=\"$version\"" <<< "$metadata"
    grep -Fxq "OS_ARCH=\"$arch\"" <<< "$metadata"
    grep -Fxq "OS_NAME=\"$system\"" <<< "$metadata"
    grep -Fxq "LIBC=\"${libc:-default}\"" <<< "$metadata"
done <<< "$hosts"

{
    printf '%s\n' 'assets<<EOF' "${assets[@]}" EOF
    printf 'version=%s\nnotes=[Corresponding OpenJDK source](%s)\n' "$version" "$OPENJDK_SOURCE_URL"
} >> "$GITHUB_OUTPUT"
