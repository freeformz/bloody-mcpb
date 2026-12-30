#!/usr/bin/env bash
# Runs scripts/action/tag.sh against temporary local repositories, signing with a temporary SSH key. Git writes only to
# those and may only reach local remotes. Needs bash, git 2.34 or newer and ssh-keygen. Run from the repository root:
#
#   bash tests/action-tags.sh
set -euo pipefail

# Inside a hook, or with GIT_DIR and friends set, the commands below would otherwise act on a real repository.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars) GIT_NAMESPACE GIT_TEMPLATE_DIR
export GIT_ALLOW_PROTOCOL=file

script=$PWD/scripts/action/tag.sh
work=$(mktemp -d)
work=$(cd -P "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT
cd "$work"
failures=0

# Keep the maintainer's configuration, hooks and signing key out.
unset SSH_AUTH_SOCK
export HOME="$work" XDG_CONFIG_HOME="$work" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$work/gitconfig"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test
export GIT_COMMITTER_EMAIL=test@example.com
ssh-keygen -q -t ed25519 -N '' -f "$work/key"
printf 'test@example.com %s\n' "$(cat "$work/key.pub")" >"$work/signers"
git config --global gpg.format ssh
git config --global user.signingkey "$work/key"
git config --global gpg.ssh.allowedSignersFile "$work/signers"
git config --global init.defaultBranch main

origin=$work/origin.git
git init -q --bare "$origin"
git init -q "$work/repo"
cd "$work/repo"
[[ $(git rev-parse --absolute-git-dir) == "$work/repo/.git" ]] || exit 1
git remote add origin "$origin"
mkdir -p scripts/action .github/workflows

commit() {
    git add -A
    git commit -q --allow-empty -m "$1"
    git rev-parse HEAD
}

# release VERSION: a setup action commit, then a commit pinning it in the publisher. Sets $pin and $head.
release() {
    echo "release_version=$1" >scripts/action/setup.sh
    pin=$(commit "action $1")
    echo "      - uses: freeformz/bloody-mcpb@$pin" >.github/workflows/publish-mcpb.yml
    head=$(commit "pin $1")
}

# expect pass|fail DESCRIPTION ARG...
expect() {
    local want=$1 what=$2 got=pass
    shift 2
    bash "$script" "$@" >"$work/log" 2>&1 || got=fail
    if [[ $got != "$want" ]]; then
        echo "FAIL: $what: expected $want, got $got"
        cat "$work/log"
        failures=$((failures + 1))
    fi
}

# check DESCRIPTION COMMAND...
check() {
    local what=$1
    shift
    if ! "$@" >/dev/null 2>&1; then
        echo "FAIL: $what"
        failures=$((failures + 1))
    fi
}

# same DESCRIPTION EXPECTED ACTUAL
same() {
    if [[ $2 != "$3" ]]; then
        echo "FAIL: $1: expected '$2', got '$3'"
        failures=$((failures + 1))
    fi
}

remote() { git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' refs/tags; }
local_tags() { git for-each-ref --format='%(refname) %(objectname)' refs/tags; }
target() { git --git-dir="$origin" rev-parse --verify --quiet "refs/tags/$1^{commit}" || echo absent; }

release 0.1.9
first=$head
git push -q origin main

for version in 1.2 v0.1.0 01.1.0 0.01.0 0.1.00 0.1.0-rc.1 0.1.0+build 0.1.x '0.1.0 '; do
    expect fail "malformed version '$version'" --push "$version" "$first"
done
expect fail "missing commit" 0.1.9
expect fail "extra argument" 0.1.9 "$first" extra
expect fail "--push out of place" 0.1.9 "$first" --push
expect fail "unknown commit" --push 0.1.9 nonsense
expect fail "version other than release_version" --push 0.1.10 "$first"
check "version mismatch is explained" grep -q "installs bmcpb '0.1.9', not 0.1.10" "$work/log"
same "rejected requests publish nothing" "" "$(remote)"

# Pruning configuration must not cost the maintainer a local tag or tracking ref.
git config fetch.prune true
git config fetch.pruneTags true
git config remote.origin.prune true
git config remote.origin.pruneTags true
git tag keep "$first"
git update-ref refs/remotes/origin/gone "$first"
expect pass "preview" 0.1.9 main
check "local tag is not pruned" git rev-parse --verify refs/tags/keep
check "tracking ref is not pruned" git rev-parse --verify refs/remotes/origin/gone
git tag -d keep >/dev/null
same "preview publishes nothing" "" "$(remote)"
same "preview creates no local tags" "" "$(local_tags)"

# push.followTags must not carry other annotated tags along.
git config push.followTags true
git tag -a -m stray stray "$first"
expect pass "first release" --push 0.1.9 "$first"
same "first fixed tag" "$first" "$(target action-v0.1.9)"
same "first moving tag" "$first" "$(target action-v0.1)"
same "stray tag stays local" absent "$(target stray)"
check "fixed tag is signed" git --git-dir="$origin" verify-tag action-v0.1.9
check "moving tag is signed" git --git-dir="$origin" verify-tag action-v0.1
git tag -d stray >/dev/null
same "no local tags are written" "" "$(local_tags)"
# A moving tag of the maintainer's own must survive every later release.
git tag -a -m mine action-v0.1 "$first"
mine=$(git rev-parse refs/tags/action-v0.1)

before=$(remote)
expect pass "rerun" --push 0.1.9 "$first"
check "rerun does nothing" grep -q 'Nothing to do' "$work/log"
same "rerun leaves origin alone" "$before" "$(remote)"

git config --add remote.origin.pushurl "$origin"
expect pass "a push URL equal to the fetch URL" 0.1.9 "$first"
git config --add remote.origin.pushurl "$work/elsewhere.git"
expect fail "several push URLs" --push 0.1.9 "$first"
check "several URLs are explained" grep -q 'single URL' "$work/log"
git config --replace-all remote.origin.pushurl "$work/elsewhere.git"
expect fail "push URL other than the fetch URL" --push 0.1.9 "$first"
git config --unset-all remote.origin.pushurl

release 0.1.10
second=$head
expect fail "commit not pushed to main" --push 0.1.10 "$second"
check "unpushed commit is explained" grep -q 'not on origin/main' "$work/log"
release 0.1.9
again=$head
git push -q origin main
# A stale origin/main must not matter.
git update-ref refs/remotes/origin/main "$first"
expect fail "published patch at another commit" --push 0.1.9 "$again"
check "fixed tag conflict is explained" grep -q 'fixed tags never move' "$work/log"
same "nothing changed by rejected releases" "$before" "$(remote)"
expect pass ".10 after .9" --push 0.1.10 "$second"
same ".10 is later than .9" "$second" "$(target action-v0.1)"

release 0.1.2
older=$head
git push -q origin main
expect pass "backfill" --push 0.1.2 "$older"
same "backfilled fixed tag" "$older" "$(target action-v0.1.2)"
same "backfill does not move the moving tag" "$second" "$(target action-v0.1)"
before=$(remote)
expect pass "rerun of an older release" --push 0.1.9 "$first"
same "an older release never moves the moving tag" "$before" "$(remote)"

release 0.10.0
other=$head
git push -q origin main
expect pass "another series" --push 0.10.0 "$other"
release 0.1.11
third=$head
git push -q origin main
# A patch too large for shell arithmetic is still later.
huge=refs/tags/action-v0.1.100000000000000000000
git --git-dir="$origin" update-ref "$huge" "$first"
expect pass "huge later patch" 0.1.11 "$third"
check "huge patch is later" grep -q 'unchanged, action-v0.1.1000' "$work/log"
git --git-dir="$origin" update-ref -d "$huge"
expect pass "release beside another series" --push 0.1.11 "$third"
same "series moves" "$third" "$(target action-v0.1)"
same "other series is untouched" "$other" "$(target action-v0.10)"

# A moving tag left behind is repaired without touching the fixed tag.
fixed=$(git --git-dir="$origin" rev-parse refs/tags/action-v0.1.11)
git --git-dir="$origin" update-ref refs/tags/action-v0.1 "$(git --git-dir="$origin" rev-parse refs/tags/action-v0.10)"
expect pass "repair the moving tag" --push 0.1.11 "$third"
same "repaired moving tag" "$third" "$(target action-v0.1)"
same "fixed tag object is kept" "$fixed" "$(git --git-dir="$origin" rev-parse refs/tags/action-v0.1.11)"

release 0.1.12
uses="      - uses: freeformz/bloody-mcpb@$pin"
publisher=.github/workflows/publish-mcpb.yml
for bad in "$uses
      - name: again
        uses: freeformz/bloody-mcpb@main" "${uses}0" "$uses-rc" "$uses
$uses" "$uses
      - uses: freeformz/bloody-mcpb@main"; do
    printf '%s\n' "$bad" >"$publisher"
    bad_pin=$(commit "bad pin")
    git push -q origin main
    expect fail "inexact publisher pin '$bad'" 0.1.12 "$bad_pin"
    check "inexact pin is explained" grep -q 'exactly once' "$work/log"
done
printf '      - name: set up\n        uses: freeformz/bloody-mcpb@%s # v0.1.12\n' "$pin" >"$publisher"
commented=$(commit "commented pin")
git push -q origin main
expect pass "publisher pin with a comment" 0.1.12 "$commented"

release 0.1.12
# The publisher still pins the setup.sh from before this change, though both name the same release.
echo '# changed' >>scripts/action/setup.sh
changed=$(commit changed)
git push -q origin main
expect fail "publisher pins a different setup.sh" --push 0.1.12 "$changed"
check "different setup.sh is explained" grep -q 'has a different setup.sh' "$work/log"

release 0.1.12
fourth=$head
git push -q origin main
before=$(remote)
tags=$(local_tags)

git config user.signingkey "$work/no-such-key"
expect fail "signing failure" --push 0.1.12 "$fourth"
git config --unset user.signingkey
same "signing failure leaves origin alone" "$before" "$(remote)"
same "signing failure leaves local tags alone" "$tags" "$(local_tags)"

git config gpg.ssh.allowedSignersFile /dev/null
expect fail "unverifiable signature" --push 0.1.12 "$fourth"
check "unverifiable signature is explained" grep -q 'could not verify the signature' "$work/log"
git config --unset gpg.ssh.allowedSignersFile
same "unverifiable signature leaves origin alone" "$before" "$(remote)"

printf '#!/bin/sh\nexit 1\n' >"$origin/hooks/pre-receive"
chmod +x "$origin/hooks/pre-receive"
expect fail "rejected push" --push 0.1.12 "$fourth"
rm "$origin/hooks/pre-receive"
same "rejected push leaves origin alone" "$before" "$(remote)"
same "rejected push leaves local tags alone" "$tags" "$(local_tags)"

# Move the remote tag after the script has read it, by way of the signing program, to exercise the lease.
moved=$(git --git-dir="$origin" rev-parse refs/tags/action-v0.10)
cat >"$work/racing-keygen" <<END
#!/bin/sh
git --git-dir='$origin' update-ref refs/tags/action-v0.1 $moved
exec ssh-keygen "\$@"
END
chmod +x "$work/racing-keygen"
git config gpg.ssh.program "$work/racing-keygen"
expect fail "concurrent move of the moving tag" --push 0.1.12 "$fourth"
git config --unset gpg.ssh.program
same "concurrent move wins" "$moved" "$(git --git-dir="$origin" rev-parse refs/tags/action-v0.1)"
same "push is atomic" absent "$(target action-v0.1.12)"
same "lease failure leaves local tags alone" "$tags" "$(local_tags)"

git tag -a -m local action-v0.1.12 "$first"
tags=$(local_tags)
expect fail "unpublished local fixed tag" --push 0.1.12 "$fourth"
same "local fixed tag is not overwritten" "$tags" "$(local_tags)"
git tag -d action-v0.1.12 >/dev/null
expect pass "release after failures" --push 0.1.12 "$fourth"
same "release after failures moves" "$fourth" "$(target action-v0.1)"
same "local moving tag is never touched" "$mine" "$(git rev-parse refs/tags/action-v0.1)"

# A commit that origin/main no longer contains.
release 0.1.13
removed=$head
git push -q origin main
git push -q --force origin "$first:refs/heads/main"
git update-ref refs/remotes/origin/main "$removed"
expect fail "commit removed from main" --push 0.1.13 "$removed"
check "removed commit is explained" grep -q 'not on origin/main' "$work/log"

if ((failures > 0)); then
    echo "$failures action tag test(s) failed"
    exit 1
fi
echo "action tag tests passed"
