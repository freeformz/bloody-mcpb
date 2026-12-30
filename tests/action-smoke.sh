#!/bin/sh
# End-to-end checks of the composite action in action.yml, run by .github/workflows/action-test.yml.
#
#   sh tests/action-smoke.sh stage    write an example extension into the workspace, before the action runs
#   sh tests/action-smoke.sh check    check what the action left behind
#
# GITHUB_WORKSPACE   a git checkout of this repository
# RUNNER_TEMP        a scratch directory outside the workspace
# BUNDLE_DIR         the action's bundle-dir input, relative to the workspace
# OUTPUT             the action's output input, relative to the workspace
#
# check also reads MCPB and PATH as the action left them, and its outputs as BMCPB_PATH, BMCPB_VERSION and
# BMCPB_BUNDLE.
set -eu

: "${GITHUB_WORKSPACE:?}" "${RUNNER_TEMP:?}" "${BUNDLE_DIR:?}" "${OUTPUT:?}"
cd "$GITHUB_WORKSPACE"

# What the bundle must hold, kept outside the workspace to compare with the input and the archive.
pristine=$RUNNER_TEMP/action-smoke-expected

die() {
	echo "action-smoke: $*" >&2
	exit 1
}

stage() {
	mkdir -p "$pristine/server" "$BUNDLE_DIR" "$(dirname "$OUTPUT")"
	cat >"$pristine/manifest.json" <<'JSON'
{
  "manifest_version": "0.3",
  "name": "action-smoke",
  "version": "1.0.0",
  "description": "Synthetic bundle for testing the action",
  "author": { "name": "Example" },
  "server": {
    "type": "node",
    "entry_point": "server/index.js",
    "mcp_config": { "command": "node", "args": ["${__dirname}/server/index.js"] }
  }
}
JSON
	printf 'console.error("action smoke");\n' >"$pristine/server/index.js"
	cp -R "$pristine/." "$BUNDLE_DIR/"
}

check() {
	: "${MCPB:?the action did not set MCPB}"
	: "${BMCPB_PATH:?empty path output}" "${BMCPB_VERSION:?empty version output}" "${BMCPB_BUNDLE:?empty bundle output}"

	case $BMCPB_PATH in
	/*) ;;
	*) die "path output is not absolute: $BMCPB_PATH" ;;
	esac
	[ -f "$BMCPB_PATH" ] && [ -x "$BMCPB_PATH" ] || die "path output is not an executable: $BMCPB_PATH"
	[ "$MCPB" = "$BMCPB_PATH" ] || die "MCPB is '$MCPB', not the path output '$BMCPB_PATH'"
	found=$(command -v bmcpb) || die "bmcpb is not on PATH"
	[ "$found" -ef "$BMCPB_PATH" ] || die "PATH finds '$found', not the path output '$BMCPB_PATH'"

	# The action pins a released CLI, not the development version in package.blood.
	version=$(sed -n 's/^release_version=//p' scripts/action/setup.sh)
	[ "$BMCPB_VERSION" = "$version" ] || die "version output is '$BMCPB_VERSION', not '$version'"
	reported=$("$MCPB" --version)
	[ "$reported" = "bmcpb $version" ] || die "--version printed '$reported', not 'bmcpb $version'"

	case $BMCPB_BUNDLE in
	/*) ;;
	*) die "bundle output is not absolute: $BMCPB_BUNDLE" ;;
	esac
	[ -f "$BMCPB_BUNDLE" ] && [ "$BMCPB_BUNDLE" -ef "$OUTPUT" ] || die "bundle output is not $OUTPUT: $BMCPB_BUNDLE"

	# unzip is independent of bmcpb, so this does not take the packer's word for what it wrote.
	unzipped=$RUNNER_TEMP/action-smoke-unzipped
	rm -rf "$unzipped"
	unzip -q "$BMCPB_BUNDLE" -d "$unzipped"
	diff -r "$pristine" "$unzipped" || die "the archive does not match the input"
	diff -r "$pristine" "$BUNDLE_DIR" || die "the input directory changed"

	# The action adds the bundle to the workspace and nothing else, not even ignored build products.
	git diff --exit-code HEAD || die "tracked files changed"
	want=$(printf '%s\n' "$BUNDLE_DIR/manifest.json" "$BUNDLE_DIR/server/index.js" "$OUTPUT" | LC_ALL=C sort)
	got=$(git ls-files --others | LC_ALL=C sort)
	[ "$got" = "$want" ] || die "unexpected files in the workspace:
$got"

	echo "action-smoke: ok"
}

case ${1:-} in
stage) stage ;;
check) check ;;
*)
	echo "usage: sh tests/action-smoke.sh stage | check" >&2
	exit 2
	;;
esac
