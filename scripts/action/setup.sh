#!/usr/bin/env bash
# The body of action.yml: build bmcpb from the source around this script, expose it to later steps and, when
# INPUT_BUNDLE_DIR and INPUT_OUTPUT are set, pack and validate one bundle. Everything it builds with stays in a new
# directory under RUNNER_TEMP.
set -euo pipefail
unset CDPATH

fail() {
    echo "::error::bmcpb action: $*"
    exit 1
}

: "${RUNNER_TEMP:?}" "${GITHUB_WORKSPACE:?}" "${GITHUB_ENV:?}" "${GITHUB_PATH:?}" "${GITHUB_OUTPUT:?}"
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)

bundle_dir=${INPUT_BUNDLE_DIR:-}
output=${INPUT_OUTPUT:-}
bundle=

# Check the pack request before spending time on the build.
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
work=$(cd -P -- "$work" && pwd -P)
trap 'rm -rf "$work/toolchain" "$work/src" "$work/cache"' EXIT
mkdir "$work/src" "$work/bin"
cp "$root"/*.blood "$root/package.lock" "$work/src/"
cp -R "$root/mcpb" "$work/src/"

# An empty GITHUB_PATH keeps the toolchain off the caller's PATH.
GITHUB_PATH='' sh "$root/scripts/ci/install-blood.sh" "$work/toolchain"
(
    # The caller's Blood settings and caches must not affect this build.
    for name in $(compgen -v BLOOD_); do unset "$name"; done
    export XDG_CACHE_HOME="$work/cache"
    cd "$work/src"
    "$work/toolchain/blood" pkg fetch
    "$work/toolchain/blood" build -o "$work/bin/bmcpb"
)
cmp -s "$root/package.lock" "$work/src/package.lock" || fail "the build did not keep the locked dependencies"

bmcpb=$work/bin/bmcpb
version=$(cd "$work/src" && sh "$root/scripts/ci/version.sh")
[ "$("$bmcpb" --version)" = "bmcpb $version" ] || fail "the built bmcpb does not report version $version"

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
printf 'path=%s\nversion=%s\nbundle=%s\n' "$bmcpb" "$version" "$bundle" >>"$GITHUB_OUTPUT"
