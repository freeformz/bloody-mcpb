#!/bin/sh
# Print the version in package.blood. With a tag name, also require the tag to be "v" followed by that version.
#
#   scripts/ci/version.sh [TAG]
set -eu

tag=${1:-}
version=$(sed -n 's/.*[[:space:]{,]version:[[:space:]]*"\([^"]*\)".*/\1/p' package.blood | head -n 1)

# MAJOR.MINOR.PATCH with an optional pre-release. Build metadata ("+...") is not accepted.
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
if ! printf '%s\n' "$version" | grep -Eq "$semver"; then
    echo "version: package.blood version '$version' is not a semantic version" >&2
    exit 1
fi
if [ -n "$tag" ] && [ "$tag" != "v$version" ]; then
    echo "version: tag '$tag' does not match package.blood version '$version' (want 'v$version')" >&2
    exit 1
fi
if ! grep -Fq "version: \"$version\"" mcpb/package.blood; then
    echo 'version: library and executable package versions differ' >&2
    exit 1
fi
printf '%s\n' "$version"
