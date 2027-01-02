# Releasing

Pushing a `v*` tag builds `bmcpb` on every supported platform and publishes a GitHub Release.

| Workflow | Runs on | What it does |
|---|---|---|
| [`build.yml`](../.github/workflows/build.yml) | called by the other two | Gates, builds, tests and packages every platform |
| [`ci.yml`](../.github/workflows/ci.yml) | pull requests, pushes to `main` | `build.yml` |
| [`release.yml`](../.github/workflows/release.yml) | `v*` tags, manual dispatch | `build.yml`, collects the assets, writes `SHA256SUMS`, publishes on a tag |

The gate is `blood pkg fetch`, then `check`, `lint` and `test` with `--frozen`
([`scripts/ci/gate.sh`](../scripts/ci/gate.sh)). Builds, including the Windows IR, use `--frozen` too: Blood resolves
dependencies only as locked and already fetched, without downloading any. This is not a network sandbox. Linux and macOS
also run the CLI tests in `tests/interop.sh`. Every platform must pass before anything is published.

## Cut a release

1. Set the new version in `package.blood`, `mcpb/package.blood`, the `version:` string in `cli.blood` and the matching
   expectation in `cli_tests.blood`.
2. Merge to `main` and wait for `ci` to pass.
3. Optionally do a dry run (below).
4. Tag the commit and push the tag:

   ```sh
   git tag v1.2.3
   git push origin v1.2.3
   ```

The tag must be `v` followed by the version in the root `package.blood`, and `bmcpb --version` must contain that
version. Otherwise the run fails before publishing. A version with a pre-release part, such as `1.2.3-rc.1`, is
published as a GitHub pre-release. Build metadata (`+...`) is not accepted.

If a run fails before the `publish` job, nothing has been published. If `publish` itself fails, delete any draft release
it left before running it again.

## Update the GitHub Action after publishing

CLI releases and action revisions are separate. Keep the action on the previous published binary while cutting a
new CLI release. Once the release is public:

1. Compare the raw Linux and macOS executables against the workflow's `release-assets` artifact and `SHA256SUMS`.
2. Update `release_version` and the three SHA-256 pins in `scripts/action/setup.sh` together. Commit the action.
3. Pin the new action commit in `.github/workflows/publish-mcpb.yml` in a subsequent commit. Update the action and
   publisher references in `docs/github-actions.md`. Preserve the pinned commits on `main` (do not squash them).
4. Merge to `main`. Check that `ci` and `action-test` pass there, on all three supported runners and including the
   reusable publisher's dry run, before tagging the action or updating consumers. An action pinned to a particular
   commit continues to install that revision's selected release.

### Tag the action

Action tags are signed, annotated and separate from CLI `v*` tags. They do not trigger the CLI release workflow.

- `action-vMAJOR.MINOR.PATCH` is the action that installs that `bmcpb` version. Never move or recreate it. An
  action-only fix after tagging is therefore available only by SHA until a new version is tagged.
- `action-vMAJOR.MINOR` moves to the latest stable patch in its series. Tagging an older patch never moves it backward.

For stable releases, run the [tag helper](../scripts/action/tag.sh) locally. Use a single fetch and push URL for
`origin` and configure Git to sign and verify tags (for SSH, set `gpg.ssh.allowedSignersFile`). CI tests the helper
but does not publish tags. Verify the release assets and CI results first (steps 1 and 4); the script checks neither.
From the repository root, use the version without `v` and replace `COMMIT` with the tested `main` commit SHA:

```fish
git fetch --no-tags origin main
bash scripts/action/tag.sh 0.1.2 COMMIT          # preview
bash scripts/action/tag.sh --push 0.1.2 COMMIT   # sign, then push to origin
```

The helper checks that the commit is on `origin/main`, that `scripts/action/setup.sh` installs the requested version,
and that the publisher pins an action with the same setup script. `--push` publishes the fixed tag and any minor tag
update atomically. If the minor tag changes concurrently, inspect the remote tags and preview again before retrying.

Local tags are left alone. If `git fetch --tags` rejects a moved minor tag, update just that tag:

```sh
git fetch origin '+refs/tags/action-v0.1:refs/tags/action-v0.1'
```

## Dry run

A manual run does everything except publish:

```sh
gh workflow run release.yml --ref main
gh run watch
gh run download <run-id> --name release-assets
```

The `publish` job runs only for a pushed tag, so a manual run never publishes, even when dispatched on a tag.

## Assets

For each platform, `bmcpb-VERSION-PLATFORM` (`.exe` on Windows) is the executable itself, and
`bmcpb-VERSION-PLATFORM.tar.gz` holds the executable, docs and license notices. `SHA256SUMS` covers all of them.

```sh
sha256sum -c SHA256SUMS --ignore-missing       # Linux
shasum -a 256 -c SHA256SUMS --ignore-missing   # macOS
```

The executables are not code signed or notarized. After downloading a raw executable on Linux or macOS, `chmod +x` it.
macOS Gatekeeper and Windows SmartScreen may warn about unsigned downloads.

## Platforms

| Platform | Built on | Needs | Notes |
|---|---|---|---|
| `macos-arm64` | `macos-15` | macOS 15 or later | |
| `linux-x86_64` | `ubuntu-24.04` | Ubuntu 24.04 (tested), x86-64-v3 (AVX2) | |
| `linux-arm64` | `ubuntu-24.04-arm` | Ubuntu 24.04 (tested) | |
| `windows-x86_64` | `windows-2025` | x86-64-v3 (AVX2) | Experimental |
| `windows-arm64` | `windows-11-arm` | Windows 11 | Experimental |

Not built:

- **Intel macOS**: deliberately not supported.
- **32-bit Windows (x86)**: Blood has no `i686` target, so it cannot be built.
- **musl Linux** (such as Alpine): the Linux executables link against glibc.

### Linux

Linux builds run directly on Ubuntu 24.04. Older distributions may work but are not part of the test matrix.

### Windows

Blood publishes an experimental Windows x86-64 toolchain but no native Windows ARM64 toolchain.
We build both Windows executables with the same pinned Linux compiler in two steps:

1. The `linux-x86_64` job runs `blood build --frozen --emit ir --target <triple>` for both Windows targets.
2. A Windows runner compiles and links that LLVM IR with its own clang, lld-link, MSVC and Windows SDK
   ([`scripts/ci/link-windows.ps1`](../scripts/ci/link-windows.ps1)), then embeds the application manifest (UTF-8 code
   page and long paths).

The packaged executable must pass a smoke test on its target platform: help, version, `init`, `pack`, `validate`,
`unpack` and file comparisons. Blood's full test suite runs on the Unix hosts, not on Windows. A Windows-only failure
blocks publication for every platform.

## What is pinned

- **Blood 0.0.30**: [`mise.toml`](../mise.toml) names the version and [`mise.lock`](../mise.lock) records the URL and
  SHA-256 of the archive for Linux x86-64, Linux ARM64 and macOS ARM64. Builds install with
  [mise](https://mise.jdx.dev) in locked mode, which refuses a tool or platform missing from the lockfile and a download
  with another digest. CI does not cache the toolchain, and fails if `mise.lock` does not match `mise.toml`.
- **mise**: [`build.yml`](../.github/workflows/build.yml) pins the version of mise and the commit of
  [`jdx/mise-action`](https://github.com/jdx/mise-action). `min_version` in `mise.toml` rejects an older mise locally.
- **Blood packages**: `package.lock` records their commits and content hashes.
- **Actions**: referenced by commit SHA.

Runner images, and therefore clang and the system libraries, are not pinned. Builds are not reproducible byte for byte.
Blood refuses a clang older than it supports: for ARM64 Linux and macOS targets that is Clang 18 or Apple Clang 17,
which the `ubuntu-24.04-arm` and `macos-15` images provide; other targets need Clang 16.
Only the `publish` job can write to the repository, and it runs nothing that a build produced.

## Update Blood

Nothing moves to a new release by itself. To see whether there is one (fish):

```fish
mise outdated --bump   # the pinned and the newest release
```

Read the [release notes](https://github.com/anomalyco/blood/releases) first: Blood makes no compatibility promises
before 1.0. When skipping versions, review every intermediate release as well as the new one: its notes, its
`UPGRADE.md` migration sheet and its `api-diff.txt`. Then, in one change:

1. Set the version in `mise.toml`.
2. Run `mise lock`, then `mise install` and `mise lock --check`. Commit `mise.toml` and `mise.lock` together. Compare the
   three new digests with the release's `SHA256SUMS.txt`. Do not edit `mise.lock` by hand.
3. Move the dependencies to the matching tags with `blood pkg update`. Preview the migration across the whole range
   with `blood rewrite --to NEW --from OLD`, apply what those reviews call for, such as a newer minimum Clang, then run
   the checks below.
4. Update the version named in `README.md`, `AGENTS.md`, and `docs/`.
5. Refresh the notices in `licenses/blood/` from the same Blood tag.

To update mise or `jdx/mise-action`, change the `version` or the commit SHA (and its version comment) in both places in
`build.yml`. Keep `min_version` in `mise.toml` no newer than that `version`, and update the minimum named in `README.md`.

## Build the assets locally

From the repository root, with the tools and Clang [set up](../README.md#build):

```fish
sh scripts/ci/gate.sh
blood build --frozen -o bmcpb
sh scripts/ci/package.sh ./bmcpb (sh scripts/ci/version.sh) macos-arm64 dist   # name your own platform
```
