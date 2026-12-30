#!/usr/bin/env bash
# Runs the shell steps of .github/workflows/publish-mcpb.yml locally, with stand-ins for bmcpb and gh, so nothing is
# ever published. Needs bash, ruby (to read the YAML) and sha256sum. Run from the repository root:
#
#   bash tests/publish-mcpb.sh
set -euo pipefail

workflow=.github/workflows/publish-mcpb.yml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for id in request verify release; do
  ruby -ryaml -e '
    steps = YAML.load_file(ARGV[0])["jobs"].values.flat_map { |job| job["steps"] }
    puts steps.find { |step| step["id"] == ARGV[1] }.fetch("run")
  ' "$workflow" "$id" > "$work/$id.sh"
done

mkdir "$work/bin"
cat > "$work/bin/bmcpb" <<'END'
#!/bin/sh
case $1 in
    validate) if grep -q invalid "$2"; then exit 1; fi ;;
    unpack)
        mkdir "$3" || exit 1
        if grep -q corrupt "$2"; then exit 1; fi ;;
    *) exit 1 ;;
esac
END
cat > "$work/bin/gh" <<'END'
#!/bin/sh
if [ "$1" = api ]; then
    [ "$2" = "repos/$GH_REPO/commits/refs/tags/$TAG" ] || exit 1
    echo "$TAG_SHA"
else
    printf '%s\n' "$@" > "$GH_LOG"
fi
END
chmod +x "$work/bin/bmcpb" "$work/bin/gh"

export PATH="$work/bin:$PATH" MCPB="$work/bin/bmcpb"
export RUNNER_TEMP="$work/temp" BUNDLES="$work/bundles" GITHUB_OUTPUT="$work/output" GH_LOG="$work/gh.log"
export GH_REPO=owner/repo GITHUB_SHA=pushed TAG_SHA=pushed
failures=0

# expect pass|fail DESCRIPTION STEP [NAME=VALUE...]
expect() {
  local want=$1 what=$2 step=$3 got=pass
  shift 3
  env "$@" bash "$work/$step.sh" > "$work/log" 2>&1 || got=fail
  if [[ $got != "$want" ]]; then
    echo "FAIL: $what: expected $want, got $got"
    cat "$work/log"
    failures=$((failures + 1))
  fi
}

check() {
  local what=$1
  shift
  if ! "$@"; then
    echo "FAIL: $what"
    failures=$((failures + 1))
  fi
}

request() {
  local want=$1 what=$2 publish=$3 event=$4 ref=$5 artifact=${6-bundles}
  expect "$want" "$what" request DELETED="${DELETED:-false}" ARTIFACT="$artifact" PUBLISH="$publish" EVENT="$event" REF="$ref"
}
request pass "dry run on a branch" false pull_request refs/pull/1/merge
request pass "dry run on a tag" false push refs/tags/v1.2.3
request pass "publish a tag" true push refs/tags/v1.2.3
request pass "publish a pre-release tag" true push refs/tags/v1.2.3-rc.1
DELETED=true request fail "deleted tag" true push refs/tags/v1.2.3
request fail "missing version segment" true push refs/tags/v1.2.3-rc..1
request fail "publish a branch" true push refs/heads/main
request fail "publish a branch named like a tag" true push refs/heads/v1.2.3
request fail "publish on dispatch" true workflow_dispatch refs/tags/v1.2.3
request fail "publish a tag that is not a version" true push refs/tags/v1
request fail "publish build metadata" true push refs/tags/v1.2.3+1
request fail "empty artifact name" false push refs/tags/v1.2.3 ""

reset() {
  rm -rf "$BUNDLES" "$RUNNER_TEMP" "$GITHUB_OUTPUT" "$GH_LOG"
  mkdir -p "$BUNDLES" "$RUNNER_TEMP"
}

reset
expect fail "empty artifact" verify

for name in notes.txt manifest.json .hidden.mcpb -option.mcpb 'a b.mcpb' 'a#label.mcpb' $'a\n::error::x.mcpb' SHA256SUMS; do
  reset
  echo PK > "$BUNDLES/good.mcpb"
  echo PK > "$BUNDLES/$name"
  expect fail "unsafe name $(printf '%q' "$name")" verify
done

reset
mkdir "$BUNDLES/dir.mcpb"
echo PK > "$BUNDLES/dir.mcpb/a.mcpb"
expect fail "nested bundle" verify

reset
echo PK > "$work/outside"
ln -s "$work/outside" "$BUNDLES/link.mcpb"
expect fail "symlink" verify

reset
echo '{}' > "$BUNDLES/manifest.mcpb"
expect fail "bare manifest named .mcpb" verify

reset
echo 'PK invalid' > "$BUNDLES/bad.mcpb"
expect fail "bundle that bmcpb rejects" verify

# Nothing that was extracted may stay behind.
extracted() {
  find "$RUNNER_TEMP" -name 'unpack.*'
}

reset
echo 'PK corrupt' > "$BUNDLES/bad.mcpb"
expect fail "bundle that does not unpack" verify
check "a failed extraction is removed" test -z "$(extracted)"

reset
echo PK1 > "$BUNDLES/b_1.0.0-rc.1_linux_amd64.mcpb"
echo PK2 > "$BUNDLES/A.mcpb"
expect pass "good bundles" verify
check "extracted files are removed" test -z "$(extracted)"
SUMS=$(sed '1d;$d' "$GITHUB_OUTPUT")
export SUMS
check "the output lists both bundles" test "$(grep -c . <<<"$SUMS")" = 2

released() {
  local prerelease=$1
  printf '%s\n' release create "$TAG" --verify-tag --title "$TAG" --generate-notes "--prerelease=$prerelease" \
    A.mcpb b_1.0.0-rc.1_linux_amd64.mcpb "$RUNNER_TEMP/SHA256SUMS" | diff - "$GH_LOG"
}
export TAG=v1.2.3
expect pass "release" release
check "gh arguments for a release" released false
export TAG=v1.2.3-rc.1
expect pass "pre-release" release
check "gh arguments for a pre-release" released true
check "SHA256SUMS matches the validated set" test "$(cat "$RUNNER_TEMP/SHA256SUMS")" = "$SUMS"

echo PK3 > "$BUNDLES/extra.mcpb"
expect pass "file added after validation" release
check "a file added after validation is not uploaded" released true

rm "$GH_LOG"
expect fail "tag moved after the push" release TAG_SHA=moved
expect fail "tag cannot be read" release TAG_SHA=
check "gh release is not run for a moved tag" test ! -e "$GH_LOG"

echo changed >> "$BUNDLES/A.mcpb"
expect fail "bundle changed after validation" release
rm "$BUNDLES/A.mcpb"
expect fail "bundle missing after validation" release
check "gh is not run when verification fails" test ! -e "$GH_LOG"

if ((failures > 0)); then
  echo "$failures failed"
  exit 1
fi
echo "publish-mcpb: all checks passed"
