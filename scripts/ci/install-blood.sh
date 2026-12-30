#!/bin/sh
# Install the pinned Blood toolchain into DEST after verifying the archive against a digest recorded here.
#
#   scripts/ci/install-blood.sh DEST
#
# To move to another release, change BLOOD_VERSION and all three digests together. The digests are the ones in that
# release's SHA256SUMS.txt at https://github.com/anomalyco/blood/releases.
set -eu

BLOOD_VERSION=0.0.19

dest=${1:?usage: install-blood.sh DEST}

case "$(uname -s) $(uname -m)" in
    "Linux x86_64")
        host=linux-x86_64
        want=1ed9c1a22f26a5de04901a0cd2ac4e5dc86fc74dc1151231d30cc01f88a1b9c8 ;;
    "Linux aarch64")
        host=linux-arm64
        want=248d179c4d42c238a05ab8508b5de2c9ee32782290532274e8056393e46d1e90 ;;
    "Darwin arm64")
        host=macos-arm64
        want=7cbb55dae59d7224e2d1fb1c6a204a4d360105c258f7a8a0e463637ced922128 ;;
    *)
        echo "install-blood: no pinned Blood toolchain for $(uname -s) $(uname -m)" >&2
        exit 1 ;;
esac

archive=blood-$BLOOD_VERSION-$host.tar.gz
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --retry-delay 2 -o "$tmp/$archive" \
    "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/$archive"

if command -v sha256sum >/dev/null 2>&1; then
    got=$(sha256sum "$tmp/$archive" | awk '{ print $1 }')
else
    got=$(shasum -a 256 "$tmp/$archive" | awk '{ print $1 }')
fi
if [ "$got" != "$want" ]; then
    echo "install-blood: SHA-256 mismatch for $archive: got $got, want $want" >&2
    exit 1
fi

mkdir -p "$dest"
dest=$(cd "$dest" && pwd)
# The archive is flat (blood, blood-dev, std-store/). tar keeps the file times that Blood uses to trust its std proof.
tar -xzf "$tmp/$archive" -C "$dest"

case "$("$dest/blood" --version)" in
    "blood $BLOOD_VERSION "* | "blood $BLOOD_VERSION") ;;
    *)
        echo "install-blood: installed compiler is not blood $BLOOD_VERSION" >&2
        exit 1 ;;
esac

if [ -n "${GITHUB_PATH:-}" ]; then
    printf '%s\n' "$dest" >> "$GITHUB_PATH"
fi
"$dest/blood" --version
