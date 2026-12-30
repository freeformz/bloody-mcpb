#!/bin/sh
# CLI integration tests for bmcpb, with optional differential checks against the official @anthropic-ai/mcpb CLI.
# See docs/testing.md.
#
#   sh tests/interop.sh                   bmcpb on its own
#   sh tests/interop.sh --upstream        also compare with @anthropic-ai/mcpb (installs it into the temp dir)
#   sh tests/interop.sh --upstream-only   check the fixtures and assumptions against upstream; no bmcpb needed
#
# BMCPB        path to the bmcpb executable (default: ./bmcpb)
# MCPB_BIN     an already installed upstream `mcpb` to use instead of installing one
# KEEP=1       keep the temporary directory

set -u

UPSTREAM_VERSION=2.1.2

run_bm=1
run_up=0
for arg in "$@"; do
	case $arg in
	--upstream) run_up=1 ;;
	--upstream-only) run_up=1 run_bm=0 ;;
	*)
		echo "usage: sh tests/interop.sh [--upstream | --upstream-only]" >&2
		exit 2
		;;
	esac
done

bm() { "$BMCPB" "$@"; }

if [ $run_bm -eq 1 ]; then
	BMCPB=${BMCPB:-./bmcpb}
	case $BMCPB in
	/*) ;;
	*) BMCPB=$PWD/$BMCPB ;;
	esac
	if [ ! -x "$BMCPB" ]; then
		echo "bmcpb not found at $BMCPB (run 'blood build', or set BMCPB)" >&2
		exit 2
	fi
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/mcpb-interop.XXXXXX") || exit 2
WORK=$(cd "$WORK" && pwd -P)
cleanup() {
	if [ -n "${KEEP:-}" ]; then
		echo "kept $WORK"
	else
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

passed=0
failed=0

pass() {
	passed=$((passed + 1))
	echo "ok - $1"
}

fail() {
	failed=$((failed + 1))
	echo "not ok - $1"
	if [ -s "$WORK/log" ]; then
		sed 's/^/    /' "$WORK/log"
	fi
}

# ok DESCRIPTION COMMAND...: the command succeeds.
ok() {
	desc=$1
	shift
	if "$@" >"$WORK/log" 2>&1; then pass "$desc"; else fail "$desc (status $?)"; fi
}

# refuses DESCRIPTION COMMAND...: the command fails with a message. A Blood trap (101), a signal or a missing command
# is a failure of the tool, not a refusal.
refuses() {
	desc=$1
	shift
	"$@" >"$WORK/log" 2>&1
	status=$?
	if [ $status -eq 0 ]; then
		fail "$desc (succeeded)"
	elif [ $status -eq 101 ] || [ $status -ge 126 ]; then
		fail "$desc (crashed with status $status)"
	elif [ ! -s "$WORK/log" ]; then
		fail "$desc (no error message)"
	else
		pass "$desc"
	fi
}

# exits STATUS DESCRIPTION ARGUMENT...: bmcpb exits with exactly STATUS (1 failure, 2 usage) and says why on stderr.
exits() {
	want=$1
	desc=$2
	shift 2
	bm "$@" >"$WORK/out" 2>"$WORK/log"
	status=$?
	if [ $status -eq "$want" ] && [ -s "$WORK/log" ]; then
		pass "$desc"
	else
		fail "$desc (status $status, want $want with a message on stderr)"
	fi
}

# in_dir DIRECTORY COMMAND...
in_dir() (
	cd "$1" || exit 1
	shift
	"$@"
)

# prints DESCRIPTION TEXT COMMAND...: the command succeeds and its output contains TEXT.
prints() {
	desc=$1
	text=$2
	shift 2
	if "$@" >"$WORK/log" 2>&1 && grep -F -q -- "$text" "$WORK/log"; then
		pass "$desc"
	else
		fail "$desc"
	fi
}

# The same files with the same bytes, and the same executable bits. Directories that hold no files are ignored.
same_files() {
	(cd "$1" && find . -type f | LC_ALL=C sort) >"$WORK/left" || return 1
	(cd "$2" && find . -type f | LC_ALL=C sort) >"$WORK/right" || return 1
	diff "$WORK/left" "$WORK/right" || return 1
	while IFS= read -r file; do
		cmp "$1/$file" "$2/$file" || return 1
		left=0
		right=0
		[ -x "$1/$file" ] && left=1
		[ -x "$2/$file" ] && right=1
		if [ $left -ne $right ]; then
			echo "executable bit differs: $file"
			return 1
		fi
	done <"$WORK/left"
}

# --- Hand-made ZIPs, for archives no well-behaved packer writes. ---

# shellcheck disable=SC2059 # the format is the escape being built
byte() { printf "\\$(printf '%03o' "$1")"; }
le16() {
	byte $(($1 & 255))
	byte $((($1 >> 8) & 255))
}
le32() {
	le16 $(($1 & 65535))
	le16 $((($1 >> 16) & 65535))
}
size_of() { wc -c <"$1" | tr -d ' '; }

# mkzip ARCHIVE [NAME UNIX_MODE CONTENT]...: stored (uncompressed) entries, names taken verbatim.
mkzip() {
	zip_out=$1
	shift
	: >"$zip_out"
	: >"$WORK/zip.cd"
	count=0
	while [ $# -ge 3 ]; do
		name=$1
		mode=$2
		printf '%s' "$3" >"$WORK/zip.data"
		shift 3
		printf '%s' "$name" >"$WORK/zip.name"
		size=$(size_of "$WORK/zip.data")
		name_size=$(size_of "$WORK/zip.name")
		offset=$(size_of "$zip_out")
		# A gzip trailer starts with the CRC-32 in the byte order ZIP wants.
		gzip -n -c <"$WORK/zip.data" | tail -c 8 | head -c 4 >"$WORK/zip.crc"
		{
			printf 'PK\003\004'
			le16 20 && le16 0 && le16 0 && le16 0 && le16 33
			cat "$WORK/zip.crc"
			le32 "$size" && le32 "$size" && le16 "$name_size" && le16 0
			cat "$WORK/zip.name" "$WORK/zip.data"
		} >>"$zip_out"
		{
			printf 'PK\001\002'
			le16 798 && le16 20 && le16 0 && le16 0 && le16 0 && le16 33
			cat "$WORK/zip.crc"
			le32 "$size" && le32 "$size" && le16 "$name_size"
			le16 0 && le16 0 && le16 0 && le16 0
			le32 $((mode << 16))
			le32 "$offset"
			cat "$WORK/zip.name"
		} >>"$WORK/zip.cd"
		count=$((count + 1))
	done
	cd_offset=$(size_of "$zip_out")
	cd_size=$(size_of "$WORK/zip.cd")
	{
		cat "$WORK/zip.cd"
		printf 'PK\005\006'
		le16 0 && le16 0 && le16 $count && le16 $count
		le32 "$cd_size" && le32 "$cd_offset" && le16 0
	} >>"$zip_out"
}

# --- Fixtures ---

# The smallest useful v0.4 manifest.
# shellcheck disable=SC2016 # ${__dirname} belongs to the manifest, not the shell
MANIFEST='{
  "manifest_version": "0.4",
  "name": "interop-example",
  "version": "1.2.3",
  "description": "Minimal v0.4 example",
  "author": { "name": "Example" },
  "server": {
    "type": "node",
    "entry_point": "server/index.js",
    "mcp_config": { "command": "node", "args": ["${__dirname}/server/index.js"] }
  }
}'

# expected/: what an archive of ex/ must hold. ex/ adds files both CLIs leave out.
EXPECTED=$WORK/expected
EX=$WORK/ex
mkdir -p "$EXPECTED/server" "$EXPECTED/assets dir" "$EXPECTED/node_modules/dep"
printf '%s\n' "$MANIFEST" >"$EXPECTED/manifest.json"
printf 'console.error("ready");\n' >"$EXPECTED/server/index.js"
printf '#!/bin/sh\nexit 0\n' >"$EXPECTED/server/run.sh"
chmod 755 "$EXPECTED/server/run.sh"
: >"$EXPECTED/server/empty"
printf 'spaces and UTF-8\n' >"$EXPECTED/assets dir/naïve ünï.txt"
printf '\000\001\002\377\376PK\003\004\000' >"$EXPECTED/assets dir/binary.bin"
i=0
while [ $i -lt 2000 ]; do
	echo "line $i of a compressible file"
	i=$((i + 1))
done >"$EXPECTED/assets dir/large.txt"
printf 'module.exports = 1;\n' >"$EXPECTED/node_modules/dep/index.js"

cp -R "$EXPECTED" "$EX"
mkdir -p "$EX/.git" "$EX/node_modules/.bin" "$EX/notes" "$EX/empty-dir"
echo ref >"$EX/.git/HEAD"
echo SECRET=1 >"$EX/.env"
echo log >"$EX/debug.log"
echo bin >"$EX/node_modules/.bin/tool"
echo '{}' >"$EX/package-lock.json"
echo note >"$EX/notes/todo"
echo tmp >"$EX/scratch.tmp"
printf '# comment\nnotes/\n*.tmp\n' >"$EX/.mcpbignore"

# Manifests that must be refused, one reason each.
BAD=$WORK/bad
mkdir -p "$BAD"
printf '{' >"$BAD/syntax.json"
echo '{"manifest_version":"0.4","name":"x"}' >"$BAD/missing-fields.json"
printf '%s\n' "$MANIFEST" | sed 's/"name": "interop-example",/"name": "interop-example", "bogus": 1,/' >"$BAD/unknown-key.json"
printf '%s\n' "$MANIFEST" | sed 's/"0\.4"/"9.9"/' >"$BAD/version.json"
printf '%s\n' "$MANIFEST" | sed 's/"type": "node"/"type": "cobol"/' >"$BAD/server-type.json"
printf '%s\n' "$MANIFEST" | sed 's/"version": "1\.2\.3"/"version": 123/' >"$BAD/field-type.json"
# Upstream's strict schema wants mcp_config for every server type, uv included.
printf '%s\n' "$MANIFEST" | sed -e 's/"type": "node",/"type": "uv",/' -e 's/"entry_point": "server\/index\.js",/"entry_point": "server\/index.js"/' \
	-e '/"mcp_config"/d' >"$BAD/uv-without-mcp-config.json"
BAD_NAMES="syntax missing-fields unknown-key version server-type field-type uv-without-mcp-config"

# A valid manifest that uses the file name validators expect.
mkdir -p "$WORK/minimal"
printf '%s\n' "$MANIFEST" >"$WORK/minimal/manifest.json"

mkzip "$WORK/plain.mcpb" manifest.json 0100644 "$MANIFEST" server/index.js 0100644 'ok'
mkzip "$WORK/bad-manifest.mcpb" manifest.json 0100644 '{"manifest_version":"0.4"}'
mkzip "$WORK/parent.mcpb" manifest.json 0100644 "$MANIFEST" ../escaped 0100644 x
mkzip "$WORK/dirs.mcpb" \
	manifest.json 0100644 "$MANIFEST" \
	server/ 040755 '' \
	server/index.js 0100644 'ok'

# --- bmcpb on its own ---

INIT_TYPES="node python binary uv"

if [ $run_bm -eq 1 ]; then
	echo "# bmcpb: $BMCPB"

	prints "--version" "bmcpb $(sh scripts/ci/version.sh)" bm --version
	ok "--help" bm --help
	exits 2 "an unknown command is a usage error" frobnicate
	exits 2 "unpack without a bundle is a usage error" unpack
	exits 2 "sign without --cert and --key is a usage error" sign a.mcpb b.mcpb

	for type in $INIT_TYPES; do
		ok "init -t $type" bm init "$WORK/init-$type" -t "$type" -n "my-$type" -a "Some One"
		ok "init -t $type writes a valid manifest" bm validate "$WORK/init-$type"
		prints "init -t $type records the name" "\"my-$type\"" cat "$WORK/init-$type/manifest.json"
		prints "init -t $type records the author" '"Some One"' cat "$WORK/init-$type/manifest.json"
	done
	ok "init with defaults creates the directory" bm init "$WORK/defaults/dir-name"
	prints "init names the bundle after the directory" '"dir-name"' cat "$WORK/defaults/dir-name/manifest.json"
	prints "init has a default author" '"Unknown Author"' cat "$WORK/defaults/dir-name/manifest.json"
	cp "$WORK/defaults/dir-name/manifest.json" "$WORK/before.json"
	exits 1 "init keeps an existing manifest" init "$WORK/defaults/dir-name" --name other
	ok "the existing manifest is unchanged" cmp "$WORK/before.json" "$WORK/defaults/dir-name/manifest.json"
	ok "init --force overwrites it" bm init "$WORK/defaults/dir-name" --force --name other --type python --author A
	prints "init --force wrote the new name" '"other"' cat "$WORK/defaults/dir-name/manifest.json"

	ok "validate accepts the minimal v0.4 manifest" bm validate "$WORK/minimal/manifest.json"
	ok "validate accepts a directory" bm validate "$WORK/minimal"
	ok "validate defaults to the current directory" in_dir "$WORK/minimal" bm validate
	for name in $BAD_NAMES; do
		exits 1 "validate refuses $name" validate "$BAD/$name.json"
	done
	exits 1 "validate refuses a missing file" validate "$WORK/absent.json"
	exits 1 "validate refuses a bundle with a bad manifest" validate "$WORK/bad-manifest.mcpb"

	ok "pack" bm pack "$EX" "$WORK/bm.mcpb"
	ok "validate accepts a bundle" bm validate "$WORK/bm.mcpb"
	ok "unpack its own archive" bm unpack "$WORK/bm.mcpb" "$WORK/bm-out"
	ok "roundtrip keeps files, bytes and modes, and leaves ignored files out" same_files "$EXPECTED" "$WORK/bm-out"
	prints "info shows the name" interop-example bm info "$WORK/bm.mcpb"
	prints "info shows the version" 1.2.3 bm info "$WORK/bm.mcpb"

	ok "repack of an unpacked bundle" bm pack "$WORK/bm-out" "$WORK/bm2.mcpb"
	ok "unpack the repacked bundle" bm unpack "$WORK/bm2.mcpb" "$WORK/bm-out2"
	ok "second roundtrip is unchanged" same_files "$EXPECTED" "$WORK/bm-out2"

	cp "$WORK/bm2.mcpb" "$WORK/keep.mcpb"
	exits 1 "pack does not overwrite" pack "$WORK/minimal" "$WORK/keep.mcpb"
	ok "the existing archive is unchanged" cmp "$WORK/bm2.mcpb" "$WORK/keep.mcpb"
	ok "pack -f overwrites" bm pack "$WORK/minimal" "$WORK/keep.mcpb" -f
	ok "pack --force overwrites" bm pack "$WORK/minimal" "$WORK/keep.mcpb" --force
	ok "the archive was replaced" bm unpack "$WORK/keep.mcpb" "$WORK/forced-out"
	ok "with the new contents" same_files "$WORK/minimal" "$WORK/forced-out"

	mkdir -p "$WORK/cwd"
	cp -R "$EXPECTED" "$WORK/cwd/bundle-dir"
	ok "pack names the archive after the directory" in_dir "$WORK/cwd" bm pack bundle-dir
	ok "the default archive is in the current directory" test -f "$WORK/cwd/bundle-dir.mcpb"
	mv "$WORK/cwd/bundle-dir.mcpb" "$WORK/cwd/named.mcpb"
	ok "unpack names the directory after the bundle" in_dir "$WORK/cwd" bm unpack named.mcpb
	ok "the default directory holds the bundle" same_files "$EXPECTED" "$WORK/cwd/named"
	ok "pack defaults to the current directory" in_dir "$WORK/cwd/bundle-dir" bm pack
	ok "the archive is named after the current directory" test -f "$WORK/cwd/bundle-dir/bundle-dir.mcpb"

	mkdir -p "$WORK/occupied"
	exits 1 "unpack refuses an existing directory" unpack "$WORK/bm.mcpb" "$WORK/occupied"
	ok "the existing directory is untouched" sh -c 'test -z "$(ls -A "$1")"' sh "$WORK/occupied"

	ok "clean" bm clean "$WORK/bm.mcpb" "$WORK/clean.mcpb"
	ok "a cleaned bundle is valid" bm validate "$WORK/clean.mcpb"
	ok "a cleaned bundle unpacks" bm unpack "$WORK/clean.mcpb" "$WORK/clean-out"
	ok "clean keeps the server" cmp "$EXPECTED/server/index.js" "$WORK/clean-out/server/index.js"
	exits 1 "clean does not overwrite" clean "$WORK/bm.mcpb" "$WORK/clean.mcpb"
	ok "clean -f overwrites" bm clean "$WORK/bm.mcpb" "$WORK/clean.mcpb" -f

	mkdir -p "$WORK/no-manifest" "$WORK/bad-bundle"
	echo x >"$WORK/no-manifest/file"
	cp "$BAD/missing-fields.json" "$WORK/bad-bundle/manifest.json"
	exits 1 "pack refuses a directory without a manifest" pack "$WORK/no-manifest" "$WORK/none.mcpb"
	exits 1 "pack refuses an invalid manifest" pack "$WORK/bad-bundle" "$WORK/invalid.mcpb"
	ok "a refused pack writes no archive" test ! -e "$WORK/none.mcpb" -a ! -e "$WORK/invalid.mcpb"
	exits 1 "pack refuses a missing directory" pack "$WORK/absent" "$WORK/absent.mcpb"

	printf 'not a zip' >"$WORK/junk.mcpb"
	head -c 100 "$WORK/bm.mcpb" >"$WORK/truncated.mcpb"
	for name in junk truncated missing; do
		exits 1 "validate refuses the $name archive" validate "$WORK/$name.mcpb"
		exits 1 "unpack refuses the $name archive" unpack "$WORK/$name.mcpb" "$WORK/$name-out"
		exits 1 "info refuses the $name archive" info "$WORK/$name.mcpb"
	done
	exits 1 "verify refuses an unsigned bundle" verify "$WORK/bm.mcpb"

	# Every escape target lies under jail/, so one search finds it.
	mkdir -p "$WORK/jail"
	cp "$WORK/parent.mcpb" "$WORK/jail/parent.mcpb"
	mkzip "$WORK/jail/nested.mcpb" manifest.json 0100644 "$MANIFEST" a/../../escaped 0100644 x
	mkzip "$WORK/jail/absolute.mcpb" manifest.json 0100644 "$MANIFEST" "$WORK/jail/escaped" 0100644 x
	mkzip "$WORK/jail/symlink.mcpb" manifest.json 0100644 "$MANIFEST" link 0120777 "$WORK/jail" link/escaped 0100644 x
	for name in parent nested absolute symlink; do
		exits 1 "unpack refuses the $name path escape" unpack "$WORK/jail/$name.mcpb" "$WORK/jail/$name"
	done
	ok "nothing was written outside the destination" \
		sh -c 'test -z "$(find "$1" -name escaped)"' sh "$WORK/jail"

	ok "unpack accepts a hand-made archive" bm unpack "$WORK/plain.mcpb" "$WORK/plain-out"
	ok "unpack accepts directory entries" bm unpack "$WORK/dirs.mcpb" "$WORK/dirs-out"
	ok "files under a directory entry are extracted" test -f "$WORK/dirs-out/server/index.js"
fi

# --- Differential checks against the official CLI ---

if [ $run_up -eq 1 ]; then
	if [ -z "${MCPB_BIN:-}" ]; then
		echo "# installing @anthropic-ai/mcpb@$UPSTREAM_VERSION into $WORK/upstream"
		if ! npm install --prefix "$WORK/upstream" --cache "$WORK/npm-cache" --ignore-scripts --no-audit --no-fund \
			"@anthropic-ai/mcpb@$UPSTREAM_VERSION" >"$WORK/log" 2>&1; then
			sed 's/^/    /' "$WORK/log"
			echo "could not install the upstream CLI" >&2
			exit 2
		fi
		MCPB_BIN=$WORK/upstream/node_modules/.bin/mcpb
	fi
	up() { "$MCPB_BIN" "$@"; }
	echo "# upstream: $MCPB_BIN"
	: >"$WORK/log"
	if [ "$(up --version 2>/dev/null)" = "$UPSTREAM_VERSION" ]; then
		pass "upstream is version $UPSTREAM_VERSION"
	else
		fail "upstream is version $UPSTREAM_VERSION"
	fi

	ok "upstream validates the minimal v0.4 manifest" up validate "$WORK/minimal/manifest.json"
	for name in $BAD_NAMES; do
		refuses "upstream refuses $name" up validate "$BAD/$name.json"
	done

	ok "upstream packs the example" up pack "$EX" "$WORK/up.mcpb"
	ok "upstream unpacks its own archive" up unpack "$WORK/up.mcpb" "$WORK/up-out"
	ok "upstream includes and excludes the expected files" same_files "$EXPECTED" "$WORK/up-out"
	ok "upstream unpacks a hand-made archive" up unpack "$WORK/plain.mcpb" "$WORK/up-plain"
	refuses "upstream refuses a path escape" up unpack "$WORK/parent.mcpb" "$WORK/up-jail/parent"
	refuses "upstream cannot unpack directory entries" up unpack "$WORK/dirs.mcpb" "$WORK/up-dirs"

	if [ $run_bm -eq 1 ]; then
		ok "bmcpb unpacks an upstream archive" bm unpack "$WORK/up.mcpb" "$WORK/bm-from-up"
		ok "bmcpb extracts the same files and modes from it" same_files "$WORK/up-out" "$WORK/bm-from-up"
		ok "bmcpb validates an upstream archive" bm validate "$WORK/up.mcpb"
		prints "bmcpb reads an upstream archive's info" interop-example bm info "$WORK/up.mcpb"

		ok "upstream unpacks a bmcpb archive" up unpack "$WORK/bm.mcpb" "$WORK/up-from-bm"
		ok "upstream extracts the same files and modes from it" same_files "$EXPECTED" "$WORK/up-from-bm"
		ok "upstream validates the unpacked bmcpb bundle" up validate "$WORK/up-from-bm/manifest.json"
		prints "upstream reads a bmcpb archive's info" "Not signed" up info "$WORK/bm.mcpb"
		ok "upstream unpacks a cleaned bundle" up unpack "$WORK/clean.mcpb" "$WORK/up-from-clean"
		ok "upstream validates a cleaned bundle" up validate "$WORK/up-from-clean"

		for type in $INIT_TYPES; do
			ok "upstream validates init -t $type" up validate "$WORK/init-$type/manifest.json"
		done
	fi
fi

echo "# $passed passed, $failed failed"
[ $failed -eq 0 ]
