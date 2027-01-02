# Testing

## Package tests

```sh
blood check
blood lint
blood test
```

Unit and property tests live next to the code in `*_tests.blood` files. Property tests use the `verify` package.
Without a target, `blood check` and `blood test` cover the whole workspace.
`blood-lint.json` enables Blood's `lexicon` checks for naming, style and redundant public APIs.

While working on the library, limit both to the `mcpb` package:

```sh
blood check mcpb
blood test mcpb
```

These skip the executable and its tests, so run the workspace commands before finishing a change.

## Action release tags

Run `bash tests/action-tags.sh` from the repository root with Git 2.34+ and `ssh-keygen`. The test uses temporary
repositories and a disposable signing key. It covers patch ordering, backfills, failed pushes and concurrent minor tag
updates without publishing to GitHub.

## CLI integration tests

`tests/interop.sh` runs the built `bmcpb` binary. It is a POSIX shell script and needs only the usual Unix tools
(including `gzip`). It writes only to a temporary directory, which it removes on exit.

```sh
blood build bmcpb.main -o bmcpb
sh tests/interop.sh
```

| Variable | Meaning |
|---|---|
| `BMCPB` | The executable to test. Default: `./bmcpb`. |
| `MCPB_BIN` | An installed upstream `mcpb` to compare with, instead of installing one. |
| `KEEP=1` | Keep the temporary directory and print its path. |

The script prints one `ok` or `not ok` line per check and exits 1 if any check fails, or 2 if it could not run.

It covers:

- `init` for every server type, `validate`, `pack`, `unpack`, `clean`, `info`, default paths and `--force`;
- pack and unpack roundtrips: file names, bytes, executable bits and excluded files;
- exit status 1 for invalid manifests, broken archives, existing outputs, and `verify` on an unsigned bundle;
- exit status 2 for usage errors;
- hostile archives: `..` and absolute paths and symlinks must be refused, with nothing written outside the destination;
- archives with directory entries, which Info-ZIP and many other tools write.

The hostile archives are built by the script itself, so no binary fixtures are checked in.

Signing is tested separately.

## Comparison with the official CLI

This needs Node.js, npm and network access:

```sh
sh tests/interop.sh --upstream        # everything above, then the comparison
sh tests/interop.sh --upstream-only   # fixtures and upstream behaviour; no bmcpb needed
```

The script installs `@anthropic-ai/mcpb@2.1.2` with `--ignore-scripts` into its temporary directory, with its own npm
cache, so nothing is installed globally. The package version is pinned, but npm resolves its dependencies at install
time. To reuse one installation across runs, install it yourself and set `MCPB_BIN` (fish):

```fish
set upstream (mktemp -d)
npm install --prefix $upstream --cache $upstream/cache --ignore-scripts --no-audit --no-fund @anthropic-ai/mcpb@2.1.2
env MCPB_BIN=$upstream/node_modules/.bin/mcpb sh tests/interop.sh --upstream
```

The comparison checks results, not output text or ZIP bytes:

- each CLI unpacks the other's archives to the same files and executable bits;
- both include and exclude the same files from the example directory;
- upstream accepts the manifests that `bmcpb init` writes;
- both refuse the same invalid manifests.

### By hand

Using the upstream CLI installed above on an archive made by `bmcpb`. Upstream `validate` takes a manifest or a
directory, not an archive, so unpack first:

```fish
set demo (mktemp -d)
./bmcpb init $demo/hello --type node --name hello --author "Example"
mkdir $demo/hello/server
echo 'console.error("ready")' >$demo/hello/server/index.js
./bmcpb pack $demo/hello $demo/hello.mcpb
$upstream/node_modules/.bin/mcpb info $demo/hello.mcpb
$upstream/node_modules/.bin/mcpb unpack $demo/hello.mcpb $demo/unpacked
$upstream/node_modules/.bin/mcpb validate $demo/unpacked
```

And the other way:

```fish
$upstream/node_modules/.bin/mcpb pack $demo/hello $demo/upstream.mcpb
./bmcpb validate $demo/upstream.mcpb
./bmcpb info $demo/upstream.mcpb
./bmcpb unpack $demo/upstream.mcpb $demo/from-upstream
```

A minimal v0.4 `manifest.json`:

```json
{
  "manifest_version": "0.4",
  "name": "hello",
  "version": "1.0.0",
  "description": "Minimal v0.4 example",
  "author": { "name": "Example" },
  "server": {
    "type": "node",
    "entry_point": "server/index.js",
    "mcp_config": { "command": "node", "args": ["${__dirname}/server/index.js"] }
  }
}
```

### Upstream 2.1.2 behaviour to know about

- `unpack` fails on an archive with directory entries. `bmcpb pack` must write file entries only.
- `validate` requires `server.mcp_config` for every server type, including `uv`.
- `info` exits 0 and reports "Not signed" for a file that is not a ZIP at all.

## Limitations

- The offline suite runs on macOS and Linux. Windows runners exercise the packaged CLI with a smaller smoke test.
- The cross-CLI fixtures target 0.4. The Blood tests also cover 0.1–0.3.
