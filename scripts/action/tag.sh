#!/usr/bin/env bash
# Tags an action release from the repository root: a signed, fixed action-vX.Y.Z, named for the bmcpb release it
# installs, and the moving action-vX.Y unless a later patch of X.Y is already published. Only previews without --push.
# Pushing needs tag signing and verification set up (for SSH, gpg.ssh.allowedSignersFile).
# It does not check CI or release assets.
#
#   bash scripts/action/tag.sh [--push] MAJOR.MINOR.PATCH COMMIT
set -euo pipefail

fail() {
    echo "tag.sh: $*" >&2
    exit 1
}

push=
if [ "${1-}" = --push ]; then
    push=1
    shift
fi
number='(0|[1-9][0-9]*)'
semver="^${number}[.]${number}[.]${number}\$"
[[ $# == 2 && $1 =~ $semver ]] || fail "usage: tag.sh [--push] MAJOR.MINOR.PATCH COMMIT"
version=$1
series=${version%.*}
patch=${version##*.}
exact=action-v$version
minor=action-v$series
commit=$(git rev-parse --verify --quiet --end-of-options "$2^{commit}") || fail "not a commit: $2"

# One destination, the one inspected: several could accept the push only in part.
url=$(git remote get-url --all origin)
[[ $url != *$'\n'* && $(git remote get-url --push --all origin) == "$url" ]] ||
    fail "origin must have a single URL, the same for fetching and pushing"

# Ask origin rather than trusting a possibly stale origin/main.
git fetch --quiet --no-tags --no-prune origin refs/heads/main
git merge-base --is-ancestor "$commit" FETCH_HEAD || fail "$commit is not on origin/main"

# The tag names the bmcpb release it installs, and the reusable publisher must pin an action with the same setup.sh.
setup=scripts/action/setup.sh
release=$(git show "$commit:$setup" | sed -n 's/^release_version=//p')
[ "$release" = "$version" ] || fail "setup.sh at $commit installs bmcpb '$release', not $version"
# Everything after the @ on each use, in either step form, less a trailing comment: a second use or a suffix is refused.
pin=$(git show "$commit:.github/workflows/publish-mcpb.yml" |
    sed -n '/^[^#]*uses:.*freeformz\/bloody-mcpb@/{s/.*freeformz\/bloody-mcpb@//;s/ \{1,\}#.*//;p;}')
[[ $pin =~ ^[0-9a-f]{40}$ ]] || fail "publish-mcpb.yml at $commit must pin the action exactly once, by full commit SHA"
git merge-base --is-ancestor "$pin" "$commit" || fail "the publisher's pinned action $pin is not an ancestor of $commit"
[ "$(git rev-parse "$pin:$setup")" = "$(git rev-parse "$commit:$setup")" ] ||
    fail "the publisher's pinned action $pin has a different setup.sh"

# One snapshot of origin's tags decides everything. A peeled ^{} line follows its tag object and names the commit.
refs=$(git ls-remote --tags origin)
exact_commit='' minor_object='' minor_commit='' newer=''
sibling="^refs/tags/action-v${series//./[.]}[.]$number\$"
while read -r object ref; do
    case $ref in
    "refs/tags/$exact" | "refs/tags/$exact^{}") exact_commit=$object ;;
    "refs/tags/$minor") minor_object=$object minor_commit=$object ;;
    "refs/tags/$minor^{}") minor_commit=$object ;;
    esac
    # Patches compare by length, then digits, so .10 is later than .9 and no size overflows.
    if [[ $ref =~ $sibling ]]; then
        other=${BASH_REMATCH[1]}
        if ((${#other} > ${#patch})) || { ((${#other} == ${#patch})) && [[ $other > $patch ]]; }; then
            newer=${ref#refs/tags/}
        fi
    fi
done <<<"$refs"

new_exact=
if [ -z "$exact_commit" ]; then
    new_exact=1
    ! git rev-parse --verify --quiet "refs/tags/$exact" >/dev/null ||
        fail "a local $exact exists that origin does not have; inspect it and delete it first"
    echo "$exact: create at $commit"
else
    [ "$exact_commit" = "$commit" ] || fail "$exact is already published at $exact_commit; fixed tags never move"
    echo "$exact: already published"
fi
move_minor=
if [ -n "$newer" ]; then
    echo "$minor: unchanged, $newer is later"
elif [ -z "$new_exact" ] && [ "$minor_commit" = "$commit" ]; then
    echo "$minor: already at $commit"
else
    move_minor=1
    echo "$minor: ${minor_commit:-absent} -> $commit"
fi

if [ -z "$new_exact$move_minor" ]; then
    echo "Nothing to do."
    exit
fi
if [ -z "$push" ]; then
    echo "Preview only. Check CI (including action-test on main) and the release assets, then rerun with --push."
    exit
fi

# Sign in a throwaway repository that borrows this one's objects and signing settings, then copy only the tag object
# back. No local tag is created or moved.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git init --quiet --bare "$tmp"
git rev-parse --path-format=absolute --git-path objects >"$tmp/objects/info/alternates"
scratch=(--git-dir="$tmp")
for key in user.name user.email user.signingkey gpg.format gpg.program gpg.openpgp.program gpg.x509.program \
    gpg.ssh.program gpg.ssh.defaultKeyCommand; do
    if value=$(git config --get "$key"); then
        scratch+=(-c "$key=$value")
    fi
done

sign() {
    local name=$1
    shift
    git "${scratch[@]}" tag --sign "$@" "$name" "$commit" || fail "could not sign $name"
    object=$(git "${scratch[@]}" cat-file tag "refs/tags/$name" | git hash-object -t tag -w --stdin)
    # Some git releases (2.43) exit 0 and leave the tag unsigned when SSH signing fails.
    git verify-tag "$object" || fail "could not verify the signature of $name; nothing was pushed"
}

set --
if [ -n "$new_exact" ]; then
    sign "$exact" -m "bloody-mcpb GitHub Action v$version" \
        -m "The setup action and reusable publisher use bmcpb v$version."
    set -- "$object:refs/tags/$exact"
fi
if [ -n "$move_minor" ]; then
    sign "$minor" -m "bloody-mcpb GitHub Action v$series series" \
        -m "Moving minor tag for the latest stable action-v$series.x release. Currently $exact."
    # The lease names the tag object seen above (empty: absent), so a concurrent release makes the whole push fail.
    set -- "--force-with-lease=refs/tags/$minor:$minor_object" origin "$@" "$object:refs/tags/$minor"
else
    set -- origin "$@"
fi
git push --atomic --no-follow-tags "$@" ||
    fail "push reported failure but may have reached origin; check git ls-remote --tags origin (rerunning is safe)"
echo "Pushed to origin. Local tags are unchanged."
