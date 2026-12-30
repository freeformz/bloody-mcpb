#!/usr/bin/env bash
# Local tests of the composite action's script. Needs the pinned Blood on PATH, Clang, and network access for the
# locked packages. Instead of downloading a toolchain, a copy of the action gets a stand-in installer that uses the
# installed one.
#
#   bash tests/action.sh
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
want=$(sed -n 's/^BLOOD_VERSION=//p' "$repo/scripts/ci/install-blood.sh")
blood=$(command -v blood) || { echo "action test: blood is not on PATH" >&2; exit 2; }
case $("$blood" --version) in
"blood $want" | "blood $want "*) ;;
*)
    echo "action test: need blood $want" >&2
    exit 2
    ;;
esac

tmp=$(mktemp -d)
tmp=$(cd -P -- "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

fail() {
    echo "action test: $*" >&2
    [ ! -f "$tmp/log" ] || cat "$tmp/log" >&2
    exit 1
}

action="$tmp/the action"
mkdir -p "$action/scripts/ci" "$tmp/path"
cp -R "$repo/action.yml" "$repo"/*.blood "$repo/package.lock" "$repo/mcpb" "$action/"
cp -R "$repo/scripts/action" "$action/scripts/"
cp "$repo/scripts/ci/version.sh" "$action/scripts/ci/"
printf '#!/bin/sh\nexec %q "$@"\n' "$blood" >"$tmp/blood"
# shellcheck disable=SC2016 # expanded by the stand-in installer
printf '[ -z "${GITHUB_PATH:-}" ] || exit 1\nmkdir -p "$1"\ncp %q "$1/blood"\nchmod +x "$1/blood"\n' "$tmp/blood" \
    >"$action/scripts/ci/install-blood.sh"
# Neither a bmcpb on PATH nor sources in the caller's workspace may be used.
printf '#!/bin/sh\nexit 1\n' >"$tmp/path/bmcpb"
chmod +x "$tmp/path/bmcpb"

# run BUNDLE_DIR OUTPUT: one use of the action in a fresh runner.
run() {
    rm -rf "$tmp/runner" "$tmp/log"
    mkdir -p "$tmp/runner/temp dir"
    : >"$tmp/runner/env"
    : >"$tmp/runner/path"
    : >"$tmp/runner/output"
    (
        cd "$workspace"
        env PATH="$tmp/path:$PATH" RUNNER_TEMP="$tmp/runner/temp dir" GITHUB_WORKSPACE="$workspace" \
            GITHUB_ENV="$tmp/runner/env" GITHUB_PATH="$tmp/runner/path" GITHUB_OUTPUT="$tmp/runner/output" \
            INPUT_BUNDLE_DIR="$1" INPUT_OUTPUT="$2" bash "$action/scripts/action/setup.sh"
    ) >"$tmp/log" 2>&1
}

value() { sed -n "s/^$1=//p" "$tmp/runner/output"; }

workspace="$tmp/work space"
mkdir -p "$workspace/my bundle/server" "$workspace/out dir"
echo 'not a Blood package' >"$workspace/package.blood"
echo 'console.log("example")' >"$workspace/my bundle/server/index.js"
before=$(cd "$workspace" && find . | LC_ALL=C sort)

# Requests that must be refused before anything is built.
refused() {
    local why=$1
    shift
    if run "$@"; then fail "accepted $why"; fi
    grep -q '^::error::bmcpb action:' "$tmp/log" || fail "no error for $why"
    [ -z "$(ls -A "$tmp/runner/temp dir")" ] || fail "built before refusing $why"
    [ ! -s "$tmp/runner/output" ] || fail "wrote outputs for $why"
}
: >"$workspace/taken.mcpb"
ln -s "my bundle/server" "$workspace/link"
refused "bundle-dir alone" "my bundle" ""
refused "output alone" "" "demo.mcpb"
refused "a missing bundle-dir" "missing" "demo.mcpb"
refused "an output without .mcpb" "my bundle" "demo.zip"
refused "an existing output" "my bundle" "taken.mcpb"
refused "an output in a missing directory" "my bundle" "missing/demo.mcpb"
refused "an output in bundle-dir" "my bundle" "my bundle/demo.mcpb"
refused "an output in bundle-dir through a symlink" "my bundle" "link/demo.mcpb"
refused "a line break" "my bundle" $'demo\nbundle=x.mcpb'
rm "$workspace/taken.mcpb" "$workspace/link"

# A failed pack leaves no bundle and no outputs, and resumes workflow commands.
echo '{}' >"$workspace/my bundle/manifest.json"
if run "my bundle" "out dir/demo.mcpb"; then fail "packed an invalid manifest"; fi
[ ! -e "$workspace/out dir/demo.mcpb" ] || fail "left a bundle behind"
[ ! -s "$tmp/runner/output" ] || fail "wrote outputs after a failed pack"
token=$(sed -n 's/^::stop-commands:://p' "$tmp/log")
if [ -z "$token" ] || ! grep -qx "::$token::" "$tmp/log"; then fail "workflow commands were not resumed"; fi
rm "$workspace/my bundle/manifest.json"

run "" "" || fail "setup failed"
bmcpb=$(value path)
version=$(cd "$repo" && sh scripts/ci/version.sh)
[[ $bmcpb == "$tmp/runner/temp dir/"*/bin/bmcpb && -x $bmcpb ]] || fail "wrong path output: $bmcpb"
[ "$(value version)" = "$version" ] || fail "wrong version output"
[ -z "$(value bundle)" ] || fail "bundle output is not empty"
[ "$(cat "$tmp/runner/env")" = "MCPB=$bmcpb" ] || fail "MCPB not set"
[ "$(cat "$tmp/runner/path")" = "$(dirname "$bmcpb")" ] || fail "PATH not set"
[ "$(ls -A "$(dirname "$(dirname "$bmcpb")")")" = bin ] || fail "build files were not removed"
[ "$(cd "$workspace" && find . | LC_ALL=C sort)" = "$before" ] || fail "setup changed the workspace"

"$bmcpb" init "$workspace/my bundle" --name example --author Tester >/dev/null
run "my bundle" "out dir/demo bundle.mcpb" || fail "packing failed"
bundle="$workspace/out dir/demo bundle.mcpb"
[ "$(value bundle)" = "$bundle" ] || fail "wrong bundle output: $(value bundle)"
"$(value path)" validate "$bundle" >/dev/null || fail "the bundle is not valid"

echo "action test: OK"
