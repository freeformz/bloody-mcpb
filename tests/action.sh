#!/usr/bin/env bash
# Local tests of the composite action's script. Builds nothing and needs no network: a stand-in curl "downloads" a
# local bmcpb, and only a temporary copy of the action is edited to expect its digest.
#
#   bash tests/action.sh                              uses ./bmcpb
#   BMCPB_TEST_BIN=/path/to/bmcpb bash tests/action.sh
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
fixture=${BMCPB_TEST_BIN:-$repo/bmcpb}
[[ $fixture == /* && -f $fixture && -x $fixture ]] || {
    echo "action test: need an executable bmcpb at an absolute BMCPB_TEST_BIN, or ./bmcpb: $fixture" >&2
    exit 2
}
reported=$("$fixture" --version)
fixture_version=${reported#bmcpb }

tmp=$(mktemp -d)
tmp=$(cd -P -- "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

fail() {
    echo "action test: $*" >&2
    [ ! -f "$tmp/log" ] || cat "$tmp/log" >&2
    exit 1
}

digest() {
    local sum
    if command -v sha256sum >/dev/null; then
        sum=$(sha256sum <"$1")
    else
        sum=$(shasum -a 256 <"$1")
    fi
    printf '%s\n' "${sum%% *}"
}

action="$tmp/the action"
mkdir -p "$action/scripts" "$tmp/path"
cp "$repo/action.yml" "$action/"
cp -R "$repo/scripts/action" "$action/scripts/"
setup="$action/scripts/action/setup.sh"

# The committed pin, which the stand-ins must not be able to satisfy by accident.
pinned=$(sed -n 's/^release_version=//p' "$setup")
[[ $pinned =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "no pinned release_version"
cp "$setup" "$tmp/setup.pinned"

# expect PLATFORM FILE: the copy of the action takes FILE, at the fixture's version, as PLATFORM's release.
expect() {
    sed -e "s/^release_version=.*/release_version=$fixture_version/" \
        -e "s/\(platform=$1 sha256=\)[^ ]*/\1$(digest "$2")/" "$tmp/setup.pinned" >"$setup"
    grep -q "platform=$1 sha256=$(digest "$2") " "$setup" || fail "could not set the digest for $1"
}

# Stand-ins. curl records its arguments and copies $tmp/asset; with $tmp/curl-fails it leaves a partial file and
# fails. uname reports $TEST_HOST_OS and $TEST_HOST_ARCH. chmod records that it was called.
cat >"$tmp/path/curl" <<'STUB'
#!/bin/sh
printf '%s\n' "$@" >"$TEST_TMP/curl.args"
out=
while [ $# -gt 0 ]; do
    [ "$1" != --output ] || out=$2
    shift
done
[ -n "$out" ] || exit 2
if [ -e "$TEST_TMP/curl-fails" ]; then
    printf partial >"$out"
    exit 22
fi
cp "$TEST_TMP/asset" "$out"
# A real download is not executable.
/bin/chmod a-x "$out"
STUB
cat >"$tmp/path/uname" <<'STUB'
#!/bin/sh
case $1 in
-s) echo "$TEST_HOST_OS" ;;
-m) echo "$TEST_HOST_ARCH" ;;
*) exit 2 ;;
esac
STUB
cat >"$tmp/path/chmod" <<'STUB'
#!/bin/sh
echo "$@" >>"$TEST_TMP/chmod.log"
exec /bin/chmod "$@"
STUB
# A bmcpb already on PATH must not be used.
printf '#!/bin/sh\nexit 1\n' >"$tmp/path/bmcpb"
/bin/chmod +x "$tmp/path"/*

host_os=Linux
host_arch=x86_64

# run BUNDLE_DIR OUTPUT: one use of the action in a fresh runner.
run() {
    rm -rf "$tmp/runner" "$tmp/log" "$tmp/curl.args" "$tmp/chmod.log" "$tmp/executed"
    mkdir -p "$tmp/runner/temp dir"
    : >"$tmp/runner/env"
    : >"$tmp/runner/path"
    : >"$tmp/runner/output"
    (
        cd "$workspace"
        env PATH="$tmp/path:$PATH" TEST_TMP="$tmp" TEST_HOST_OS="$host_os" TEST_HOST_ARCH="$host_arch" \
            RUNNER_TEMP="$tmp/runner/temp dir" GITHUB_WORKSPACE="$workspace" \
            GITHUB_ENV="$tmp/runner/env" GITHUB_PATH="$tmp/runner/path" GITHUB_OUTPUT="$tmp/runner/output" \
            INPUT_BUNDLE_DIR="$1" INPUT_OUTPUT="$2" bash "$setup"
    ) >"$tmp/log" 2>&1
}

value() { sed -n "s/^$1=//p" "$tmp/runner/output"; }

# A failed run leaves nothing for later steps and no temporary files.
nothing_left() {
    grep -q '^::error::bmcpb action:' "$tmp/log" || fail "no error for $1"
    [ -z "$(ls -A "$tmp/runner/temp dir")" ] || fail "left temporary files after $1"
    [ ! -s "$tmp/runner/output" ] || fail "wrote outputs for $1"
    [ ! -s "$tmp/runner/env" ] || fail "set the environment for $1"
    [ ! -s "$tmp/runner/path" ] || fail "changed PATH for $1"
}

cp "$fixture" "$tmp/asset"
expect linux-x86_64 "$fixture"

workspace="$tmp/work space"
mkdir -p "$workspace/my bundle/server" "$workspace/out dir"
echo 'not a Blood package' >"$workspace/package.blood"
echo 'console.log("example")' >"$workspace/my bundle/server/index.js"
before=$(cd "$workspace" && find . | LC_ALL=C sort)

# Requests that must be refused before anything is downloaded.
refused() {
    local why=$1
    shift
    if run "$@"; then fail "accepted $why"; fi
    [ ! -e "$tmp/curl.args" ] || fail "downloaded before refusing $why"
    nothing_left "$why"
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

host_os=Darwin host_arch=x86_64
refused "an Intel Mac" "" ""
host_os=Linux host_arch=riscv64
refused "an unsupported architecture" "" ""
host_os=MINGW64_NT host_arch=x86_64
refused "an unsupported system" "" ""
host_os=Linux host_arch=x86_64

# broken WHY: the download or the downloaded file is bad, and setup fails closed.
broken() {
    if run "" ""; then fail "accepted $1"; fi
    nothing_left "$1"
}

# payload VERSION: a stand-in release that records being run.
payload() {
    printf '#!/bin/sh\ntouch %q\necho "bmcpb %s"\n' "$tmp/executed" "$1" >"$tmp/asset"
}
unrun() {
    [ ! -e "$tmp/executed" ] || fail "ran the file after $1"
    [ ! -e "$tmp/chmod.log" ] || fail "made the file executable after $1"
}

touch "$tmp/curl-fails"
broken "a failed download"
unrun "a failed download"
rm "$tmp/curl-fails"

payload "$fixture_version"
broken "a tampered download"
unrun "a tampered download"
grep -q 'checksum mismatch' "$tmp/log" || fail "tampering was not reported as a checksum mismatch"

: >"$tmp/asset"
broken "an empty download"
unrun "an empty download"

# Correct digests, so these are run: that also shows the marker above would have caught it.
payload 999.0.0
expect linux-x86_64 "$tmp/asset"
broken "a release reporting another version"
[ -e "$tmp/executed" ] || fail "the payload did not record being run"
printf '#!/bin/sh\nexit 1\n' >"$tmp/asset"
expect linux-x86_64 "$tmp/asset"
broken "a release that does not run"

# The committed script, unedited, rejects anything but the released bytes.
cp "$tmp/setup.pinned" "$setup"
payload "$pinned"
broken "a tampered download against the committed digests"
unrun "a tampered download against the committed digests"

# Each supported host requests its own asset and checks its own digest.
cp "$fixture" "$tmp/asset"
for host in "Linux x86_64 linux-x86_64" "Linux aarch64 linux-arm64" "Linux arm64 linux-arm64" \
    "Darwin arm64 macos-arm64"; do
    read -r host_os host_arch platform <<<"$host"
    expect "$platform" "$fixture"
    run "" "" || fail "setup failed on $host_os $host_arch"
    want="https://github.com/freeformz/bloody-mcpb/releases/download/v$fixture_version/bmcpb-$fixture_version-$platform"
    [ "$(tail -n 1 "$tmp/curl.args")" = "$want" ] || fail "wrong URL for $host_os $host_arch"
done
for flag in --fail --location --retry '=https'; do
    grep -qxe "$flag" "$tmp/curl.args" || fail "curl was not given $flag"
done
[ "$(head -n 1 "$tmp/curl.args")" = -q ] || fail "curl may read a curlrc"
host_os=Linux host_arch=x86_64
expect linux-x86_64 "$fixture"

# A failed pack leaves no bundle and no outputs, and resumes workflow commands.
echo '{}' >"$workspace/my bundle/manifest.json"
if run "my bundle" "out dir/demo.mcpb"; then fail "packed an invalid manifest"; fi
[ ! -e "$workspace/out dir/demo.mcpb" ] || fail "left a bundle behind"
nothing_left "a failed pack"
token=$(sed -n 's/^::stop-commands:://p' "$tmp/log")
if [ -z "$token" ] || ! grep -qx "::$token::" "$tmp/log"; then fail "workflow commands were not resumed"; fi
rm "$workspace/my bundle/manifest.json"

run "" "" || fail "setup failed"
bmcpb=$(value path)
[[ $bmcpb == "$tmp/runner/temp dir/"*/bin/bmcpb && -x $bmcpb ]] || fail "wrong path output: $bmcpb"
[ "$(value version)" = "$fixture_version" ] || fail "wrong version output"
[ -z "$(value bundle)" ] || fail "bundle output is not empty"
[ "$(cat "$tmp/runner/env")" = "MCPB=$bmcpb" ] || fail "MCPB not set"
[ "$(cat "$tmp/runner/path")" = "$(dirname "$bmcpb")" ] || fail "PATH not set"
[ "$(ls -A "$(dirname "$(dirname "$bmcpb")")")" = bin ] || fail "download files were not removed"
[ "$(cd "$workspace" && find . | LC_ALL=C sort)" = "$before" ] || fail "setup changed the workspace"

"$bmcpb" init "$workspace/my bundle" --name example --author Tester >/dev/null
run "my bundle" "out dir/demo bundle.mcpb" || fail "packing failed"
bundle="$workspace/out dir/demo bundle.mcpb"
[ "$(value bundle)" = "$bundle" ] || fail "wrong bundle output: $(value bundle)"
"$(value path)" validate "$bundle" >/dev/null || fail "the bundle is not valid"

echo "action test: OK"
