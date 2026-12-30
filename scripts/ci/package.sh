#!/bin/sh
# Turn one built executable into the two release assets for its platform, smoke testing the archived copy:
#
#   OUTDIR/bmcpb-VERSION-PLATFORM[.exe]     the executable itself
#   OUTDIR/bmcpb-VERSION-PLATFORM.tar.gz    bmcpb[.exe], docs and licenses in a directory of the same name
#
#   scripts/ci/package.sh BINARY VERSION PLATFORM OUTDIR
#
# Run from the repository root on a machine that can execute BINARY.
set -eu

bin=${1:?usage: package.sh BINARY VERSION PLATFORM OUTDIR}
version=${2:?missing VERSION}
platform=${3:?missing PLATFORM}
outdir=${4:?missing OUTDIR}

case "$platform" in
    windows-*) ext=.exe ;;
    *) ext= ;;
esac
stem=bmcpb-$version-$platform

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$outdir" "$tmp/stage/$stem" "$tmp/unpacked"
cp "$bin" "$outdir/$stem$ext"
cp "$bin" "$tmp/stage/$stem/bmcpb$ext"
chmod 0755 "$outdir/$stem$ext" "$tmp/stage/$stem/bmcpb$ext"
cp LICENSE README.md "$tmp/stage/$stem/"
cp -R docs licenses "$tmp/stage/$stem/"

# COPYFILE_DISABLE stops macOS tar from adding "._" metadata files.
COPYFILE_DISABLE=1 tar -czf "$outdir/$stem.tar.gz" -C "$tmp/stage" "$stem"

tar -xzf "$outdir/$stem.tar.gz" -C "$tmp/unpacked"
sh scripts/ci/smoke.sh "$tmp/unpacked/$stem/bmcpb$ext" "$version"
