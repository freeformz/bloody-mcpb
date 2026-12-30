#!/bin/sh
# Smoke test a built executable: --help prints something, --version names VERSION, and both exit 0.
#
#   scripts/ci/smoke.sh BINARY VERSION
set -eu

bin=${1:?usage: smoke.sh BINARY VERSION}
version=${2:?usage: smoke.sh BINARY VERSION}

help=$("$bin" --help 2>&1) || { echo "smoke: $bin --help failed: $help" >&2; exit 1; }
[ -n "$help" ] || { echo "smoke: $bin --help printed nothing" >&2; exit 1; }

out=$("$bin" --version 2>&1) || { echo "smoke: $bin --version failed: $out" >&2; exit 1; }
printf '%s\n' "$out"
case "$out" in
    *"$version"*) ;;
    *) echo "smoke: $bin --version does not mention $version" >&2; exit 1 ;;
esac
