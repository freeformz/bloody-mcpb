#!/usr/bin/env bash
# The body of action.yml: download the pinned bmcpb release binary for this runner, verify it, expose it to later
# steps and, when INPUT_BUNDLE_DIR and INPUT_OUTPUT are set, pack and validate one bundle. Nothing is compiled.
# Everything it writes, apart from the bundle, stays in a new directory under RUNNER_TEMP.
set -euo pipefail
unset CDPATH

fail() {
    echo "::error::bmcpb action: $*"
    exit 1
}

# The release to download, and the SHA-256 of its raw executable for each supported runner. The pin is independent of
# the version of the sources around this script; change the version and all three digests together.
release_version=0.1.0
host="$(uname -s) $(uname -m)"
case $host in
"Linux x86_64") platform=linux-x86_64 sha256=6bdc08cbd5eaaf2f888fe58edbff0ffd22cd636e91b5f8cf53e2f59d3fe9a806 ;;
"Linux aarch64" | "Linux arm64") platform=linux-arm64 sha256=640c204339ea2c5fe1df5b84f32409c6091e7fdf6baad58758a59a92cf5d393b ;;
"Darwin arm64") platform=macos-arm64 sha256=c03a75b32c43005669f80f3cd2728f42a83dc2093e0bb686cbbfead457814644 ;;
*) fail "no bmcpb release for this runner: $host" ;;
esac
url=https://github.com/freeformz/bloody-mcpb/releases/download/v$release_version/bmcpb-$release_version-$platform

: "${RUNNER_TEMP:?}" "${GITHUB_WORKSPACE:?}" "${GITHUB_ENV:?}" "${GITHUB_PATH:?}" "${GITHUB_OUTPUT:?}"

bundle_dir=${INPUT_BUNDLE_DIR:-}
output=${INPUT_OUTPUT:-}
bundle=

# Check the pack request before downloading anything.
if [ -n "$bundle_dir$output" ]; then
    [ -n "$bundle_dir" ] && [ -n "$output" ] || fail "bundle-dir and output must be given together"
    # Line breaks would let a path add entries to GITHUB_OUTPUT or issue workflow commands.
    [[ $bundle_dir$output != *[$'\n\r']* ]] || fail "bundle-dir and output must not contain line breaks"
    [[ $output == *.mcpb ]] || fail "output must end in .mcpb"
    [[ $bundle_dir == /* ]] || bundle_dir=$GITHUB_WORKSPACE/$bundle_dir
    [[ $output == /* ]] || output=$GITHUB_WORKSPACE/$output

    [ -d "$bundle_dir" ] || fail "bundle-dir is not a directory: $bundle_dir"
    bundle_dir=$(cd -P -- "$bundle_dir" && pwd -P)
    parent=$(dirname -- "$output")
    [ -d "$parent" ] || fail "the parent directory of output does not exist: $parent"
    parent=$(cd -P -- "$parent" && pwd -P)
    bundle=${parent%/}/$(basename -- "$output")
    [[ $bundle != *[$'\n\r']* ]] || fail "output resolves to a path with line breaks"
    [ ! -e "$bundle" ] && [ ! -L "$bundle" ] || fail "output already exists: $bundle"

    # Compare files rather than names, which also covers symlinks and case-insensitive filesystems.
    ancestor=$parent
    while :; do
        [ ! "$ancestor" -ef "$bundle_dir" ] || fail "output must not be inside bundle-dir: $bundle"
        [ "$ancestor" != / ] || break
        ancestor=$(dirname -- "$ancestor")
    done
fi

work=$(mktemp -d "${RUNNER_TEMP%/}/bmcpb.XXXXXX")
# Nothing is left behind unless the whole setup succeeds.
ready=
trap '[ -n "$ready" ] || rm -rf -- "$work"' EXIT
work=$(cd -P -- "$work" && pwd -P)
mkdir "$work/bin"

# -q must come first: it keeps a curlrc on the runner from changing the request. No credentials are sent.
download=$work/download
printf 'Downloading %s\n' "$url"
curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --retry 5 --retry-connrefused --connect-timeout 30 --max-time 300 --output "$download" "$url" ||
    fail "could not download $url"

# Verify before the file is made executable or run.
if command -v sha256sum >/dev/null; then
    actual=$(sha256sum <"$download")
else
    actual=$(shasum -a 256 <"$download")
fi
[ "${actual%% *}" = "$sha256" ] || fail "checksum mismatch for $url: expected $sha256, got ${actual%% *}"

printf 'Verified SHA-256: %s\n' "$sha256"
bmcpb=$work/bin/bmcpb
mv -- "$download" "$bmcpb"
chmod +x "$bmcpb"
reported=$("$bmcpb" --version) || fail "the downloaded bmcpb does not run"
[ "$reported" = "bmcpb $release_version" ] || fail "the downloaded bmcpb does not report version $release_version"

if [ -n "$bundle" ]; then
    # bmcpb prints names taken from the bundle directory, so the runner must not read commands from its output.
    token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
    printf '::stop-commands::%s\n' "$token"
    status=0
    if "$bmcpb" pack "$bundle_dir" "$bundle" 2>&1; then
        # pack created this file, so it is ours to remove if it turns out to be invalid.
        "$bmcpb" validate "$bundle" 2>&1 || {
            status=1
            rm -f -- "$bundle"
        }
    else
        status=1
    fi
    printf '::%s::\n' "$token"
    [ "$status" = 0 ] || fail "could not pack and validate the bundle"
fi

printf 'MCPB=%s\n' "$bmcpb" >>"$GITHUB_ENV"
printf '%s\n' "$work/bin" >>"$GITHUB_PATH"
printf 'path=%s\nversion=%s\nbundle=%s\n' "$bmcpb" "$release_version" "$bundle" >>"$GITHUB_OUTPUT"
ready=1
