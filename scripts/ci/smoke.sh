#!/bin/sh
# Run the packaged executable on the target OS, including a filesystem and ZIP round trip.
#
#   scripts/ci/smoke.sh BINARY VERSION
set -eu

bin=${1:?usage: smoke.sh BINARY VERSION}
version=${2:?usage: smoke.sh BINARY VERSION}

help=$("$bin" --help 2>&1) || { echo "smoke: $bin --help failed: $help" >&2; exit 1; }
[ -n "$help" ] || { echo "smoke: $bin --help printed nothing" >&2; exit 1; }

out=$("$bin" --version 2>&1) || { echo "smoke: $bin --version failed: $out" >&2; exit 1; }
printf '%s\n' "$out"
if [ "$(printf '%s' "$out" | tr -d '\r')" != "bmcpb $version" ]; then
    echo "smoke: $bin --version did not match bmcpb $version" >&2
    exit 1
fi

bin=$(cd "$(dirname "$bin")" && pwd)/$(basename "$bin")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
(
    cd "$tmp"
    "$bin" init example --name example --author Tester
    mkdir -p example/server
    printf '%s\n' 'console.log("example")' >example/server/index.js
    "$bin" pack example example.mcpb
    "$bin" validate example.mcpb
    "$bin" unpack example.mcpb extracted
    cmp example/manifest.json extracted/manifest.json
    cmp example/server/index.js extracted/server/index.js
)
