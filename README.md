# bloody-mcpb

`bmcpb` builds, inspects and unpacks [MCP Bundles](https://github.com/modelcontextprotocol/mcpb).
It's a native [Blood](https://github.com/anomalyco/blood) executable backed by a reusable
[`mcpb` library](docs/library.md). Neither requires Node.js to work with bundles. Running the server
inside a bundle may still require its own runtime.

> **Experimental.** Bundle signatures use Blood's pre-alpha, **unaudited** cryptography.
> Do not use it for production signing or trust decisions. `verify` checks signature integrity,
> not the publisher's identity or certificate trust. The reference CLI's `verify` command does **not**
> recognize these signatures. See [interoperability results](docs/signatures.md#interoperability).

## Install

[GitHub Releases](https://github.com/freeformz/bloody-mcpb/releases) are published from version tags.
Choose the `.tar.gz` for macOS ARM64, Linux x86-64/ARM64 or Windows x86-64/ARM64, verify its
[checksum](docs/releasing.md#assets), then extract it. The archive contains `bmcpb` (`bmcpb.exe` on Windows),
these docs and license notices. Raw executables are available separately.

## GitHub Actions

[Use `bmcpb` in another repository](docs/github-actions.md) to run an existing generator through `$MCPB`,
pack a staged directory, or publish validated `.mcpb` assets and `SHA256SUMS` to a GitHub Release.
The action downloads a prebuilt release binary and checks its pinned SHA-256. No compiler or write access is
needed for packaging. Publication is a separate, opt-in job.

Pin a commit SHA, or use an action tag: `action-v0.1.1` (fixed release) or `action-v0.1` (latest stable 0.1.x).
CLI `v*` tags don't select the binary the action installs. See [Choose a ref](docs/github-actions.md#choose-a-ref).

## Build

On Linux x86-64/ARM64 or macOS ARM64, use [mise](https://mise.jdx.dev) 2026.12.21 or newer and Clang: 16 or newer on
Linux x86-64, 18 or newer on Linux ARM64, and Apple Clang 17 or newer (or Clang 18 or newer) on macOS. `BLOOD_CC` selects
a compiler other than the default. mise installs
[Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), as pinned in `mise.toml`, and checks the
download against `mise.lock`. From the repository root:

```sh
mise trust       # once per checkout: allow mise to read mise.toml
mise install
```

The commands below expect mise to be [activated in your shell](https://mise.jdx.dev/getting-started.html#activate-mise).
Without that, prefix each with `mise exec --`. See [Update Blood](docs/releasing.md#update-blood) to change the pin.

```sh
blood pkg fetch
blood check
blood test
blood build -o bmcpb
./bmcpb --help
```

## Make a bundle

Start with an existing Node MCP server directory named `weather`:

```sh
./bmcpb init weather --type node --name weather --author 'Example Labs'
# Edit weather/manifest.json to point at the server's actual entry point.
./bmcpb validate weather
./bmcpb pack weather weather.mcpb
./bmcpb info weather.mcpb
./bmcpb unpack weather.mcpb unpacked-weather
```

`init` writes a manifest, not a server. Include the files and dependencies the server needs.
Review the directory before packing: keep credentials and signing keys **outside** it. Use a new
output directory for extraction. Inspecting a manifest or unpacking a bundle never starts the server.

## Compatibility

The reference is [`@anthropic-ai/mcpb` 2.1.2](https://github.com/modelcontextprotocol/mcpb/tree/v2.1.2).
The file formats, not the JavaScript API or command syntax, are the compatibility target.
The upstream [manifest spec](https://github.com/modelcontextprotocol/mcpb/blob/v2.1.2/MANIFEST.md)
labels **0.3** current; the [0.4 schema](https://github.com/modelcontextprotocol/mcpb/blob/v2.1.2/src/schemas/0.4.ts)
is experimental and adds `uv` support.

- [Command reference](docs/cli.md) · [Library usage](docs/library.md)
- [Manifest versions](docs/manifest.md) · [Launch configuration](docs/config.md)
- [Archive handling and exclusions](docs/archive.md) · [Signatures](docs/signatures.md)
- [Testing and interoperability](docs/testing.md) · [Releases and supported platforms](docs/releasing.md)

## License

[Apache License, Version 2.0](LICENSE). Independent implementation, not affiliated with Anthropic or the MCP project.
Binaries include code from [Blood 0.0.30](licenses/blood/LICENSE); see its
[third-party notices](licenses/blood/THIRD-PARTY-NOTICES.md).
