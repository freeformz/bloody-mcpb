# Package and publish MCP bundles in GitHub Actions

Use the [composite action](../action.yml) to get `bmcpb` in a build job. If you already publish a collection of release
files, keep that publisher. For a release that consists **only of MCP bundles**, the optional
[reusable workflow](../.github/workflows/publish-mcpb.yml) publishes the bundles and checksums to GitHub Releases.
Neither component publishes to an MCP registry or signs bundles.

## Choose a ref

The setup action and the reusable publisher both accept these refs:

| Ref | What you get |
|---|---|
| Full commit SHA | An immutable supply-chain pin. Used in the examples below. |
| `action-vMAJOR.MINOR.PATCH` | The action release that installs that `bmcpb` version. By policy, the tag never moves. |
| `action-vMAJOR.MINOR` | The latest stable patch in that series. The tag moves, so your workflow changes without an edit. |

For example, to follow the latest 0.1 patch in a setup step:

```yaml
- uses: freeformz/bloody-mcpb@action-v0.1
```

For the publisher, a fixed release looks like
`uses: freeformz/bloody-mcpb/.github/workflows/publish-mcpb.yml@action-v0.1.1` in the calling job.

Use SHA refs in release jobs, especially the publisher, which gets `contents: write`. Someone with write access to
this repository can change a tag. To find the commit behind one (keep the `^{}`; without it you get the tag object):

```sh
git ls-remote https://github.com/freeformz/bloody-mcpb 'refs/tags/action-v0.1.1^{}'
```

`action-v*` tags are separate from CLI `v*` tags, which don't say what the action installs: the action at `@v0.1.1`
installs `bmcpb` 0.1.0. A clone holding an older minor tag may reject `git fetch --tags`.

## Use an existing generator (Paperless-ngx)

Add this step to the **build** job after checkout and tool setup, before running your packaging script:

```yaml
- uses: freeformz/bloody-mcpb@0b7d0b2a78a969ca50170d32b80746ea47b34e27
```

The next step can call `bmcpb` on `PATH` or use the absolute executable path in `$MCPB`. There is no need for a Node.js
step solely for MCPB, a compiler or a write token. The action downloads the raw executable from
[the v0.1.1 release](https://github.com/freeformz/bloody-mcpb/releases/tag/v0.1.1). It compares the SHA-256 against
the digest stored in the action **before** running the binary. A missing asset, checksum mismatch or unexpected
version fails the step. There is no fallback to building from source.

For example, [Paperless-ngx](https://github.com/freeformz/paperless-ngx-mcp-code-mode) builds one server for each
of six platforms. Its CI and release packaging jobs can use this action once, then call `scripts/package.sh`.
That script needs to preserve the action's `MCPB` variable rather than installing the npm CLI over it, as it did
in Paperless v0.1.1. Both `scripts/mcpb.sh` and `scripts/verify-release.sh` use this path.

Keep the existing GoReleaser, manifest stamping, checksum, verification, image and publication steps. Use **only**
the setup action in this case, not a second publisher that would compete for the same GitHub Release.

## Pack one directory and publish a standalone release

The following caller expects `extension/` to contain a ready-to-run server and its `manifest.json`. Build or stage
that directory before the action. Keep credentials, `.git/` and unrelated files outside the directory, and change the
asset name to match your project. The action does not rewrite the manifest version or platform.

```yaml
name: MCP bundles
on:
  workflow_dispatch:
  push:
    tags: ['v*']
permissions:
  contents: read
jobs:
  bundle:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          persist-credentials: false
      - run: mkdir -p dist
      - uses: freeformz/bloody-mcpb@0b7d0b2a78a969ca50170d32b80746ea47b34e27
        with:
          bundle-dir: extension
          output: dist/weather.mcpb
      - uses: actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9
        with:
          name: bundles
          path: dist/*.mcpb
          if-no-files-found: error
  release:
    needs: bundle
    permissions:
      contents: write
    uses: freeformz/bloody-mcpb/.github/workflows/publish-mcpb.yml@3083c38b058c95e20d4ad72425589ca492fb6f43
    with:
      artifact: bundles
      publish: ${{ github.event_name == 'push' && github.ref_type == 'tag' }}
```

For multiple platforms, run the action once in setup mode, use `bmcpb pack` for each staged directory and upload the
resulting `*.mcpb` files as one flat artifact. Names must start with an ASCII letter or digit and use only letters,
digits, `.`, `-` or `_`. Do not include tarballs, nested folders or checksums. The publisher validates and unpacks each
bundle to check its contents before generating `SHA256SUMS`.
This checks ZIP integrity, not publisher identity. Blood cryptography is pre-alpha and unaudited.

No deployment credentials or `secrets: inherit` are needed. The `artifact` input defaults to `bundles` and `publish`
defaults to `false`. For validation alone, leave `publish` unset and grant only `contents: read`. The example above
publishes only on a pushed version tag such as `v1.2.3` or `v1.2.3-rc.1`. A manual run exercises validation only.
A publish request on a branch, a manual dispatch or a tag outside `vMAJOR.MINOR.PATCH[-PRERELEASE]` fails.
Pre-release tags produce GitHub pre-releases. A successful publish creates a new GitHub Release in **the calling
repository**. The workflow never overwrites an existing release. Use trusted tags only.

## Action contract

- **Setup only:** omit both inputs. **Pack:** pass both `bundle-dir` and `output`. Use a new `.mcpb` path outside the
  bundle directory. Its parent directory must already exist. Relative paths start at the caller's workspace.
- **Outputs:** `path` (absolute path to the CLI), `version` (without `v`) and `bundle` (absolute output path, empty
  in setup mode). The job also gets `MCPB` and `bmcpb` on `PATH` for subsequent steps.
- **Runners:** Ubuntu 24.04 x86-64 (AVX2) or ARM64, and macOS 15 ARM64. Requires Bash, curl and `sha256sum` or
  `shasum`. The runner OS does not restrict the target platforms of the servers being packaged.
- **Upgrading:** see [Choose a ref](#choose-a-ref). The reusable publisher pins its own setup action by SHA, whichever
  ref you call it by. When upgrading, update both the setup and publisher references.
