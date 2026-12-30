# Package and publish MCP bundles in GitHub Actions

Use the [composite action](../action.yml) to get `bmcpb` in a build job. If you already publish a collection of release
files, keep that publisher. For a release that consists **only of MCP bundles**, the optional
[reusable workflow](../.github/workflows/publish-mcpb.yml) publishes the bundles and checksums to GitHub Releases.
Neither component publishes to an MCP registry or signs bundles.

## Use an existing generator (Paperless-ngx)

Add this step to the **build** job after checkout and tool setup, before running your packaging script:

```yaml
- uses: freeformz/bloody-mcpb@e46d433803039d70cf7b4cb6d3c07590848baeeb
```

The next step can call `bmcpb` on `PATH` or use the absolute executable path in `$MCPB`. There is no need for a Node.js
step solely for MCPB, a separate Blood setup step, a `bmcpb` release, or a write token.

In [paperless-ngx-mcp-code-mode](https://github.com/freeformz/paperless-ngx-mcp-code-mode/tree/v0.1.1),
`scripts/mcpb.sh` and `scripts/verify-release.sh` already use `$MCPB`. The outer `scripts/package.sh` currently
**overwrites** it. To use the action, replace the `actions/setup-node` step in the packaging jobs of both CI and release
with the step above. In `scripts/package.sh`, run the existing npm bootstrap only when `MCPB` is unset:

```bash
if [[ -z ${MCPB:-} ]]; then
  TOOLS=$(mktemp -d)
  trap 'rm -rf "$TOOLS"' EXIT
  cp scripts/mcpb-cli/package.json scripts/mcpb-cli/package-lock.json "$TOOLS/"
  (cd "$TOOLS" && npm ci --ignore-scripts --no-audit --no-fund)
  export MCPB="$TOOLS/node_modules/.bin/mcpb"
fi
```

Keep the GoReleaser, manifest stamping, checksum, verification, image and publication steps. This leaves the official
CLI as a local fallback. Use **only** the setup action for this case: the standalone publisher below would compete with
Paperless's existing release process.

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
      - uses: freeformz/bloody-mcpb@e46d433803039d70cf7b4cb6d3c07590848baeeb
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
    uses: freeformz/bloody-mcpb/.github/workflows/publish-mcpb.yml@926bedee49a365dd186030d778073765dedc851e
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
- **Runners:** Linux x86-64 or ARM64 and macOS ARM64 with Bash, Git, curl, tar and Clang 16+. The host OS does not
  restrict the target platforms of the servers being packaged.
- **Pinning:** the action builds the source from the pinned action revision, using a checksum-verified Blood toolchain
  and the package lock. Build files stay in the runner's temporary directory. The publisher pins the action revision
  used for validation. Review and update both references when upgrading.
