# `bmcpb` command line

`bmcpb` creates, checks, packs, unpacks, signs and verifies MCP Bundles (`.mcpb` files).

> **WARNING:** Blood cryptography is pre-alpha and unaudited. Do not use `sign`, `verify` or `unsign` for
> production. Verification checks integrity only, not trust: anyone can sign a bundle with a certificate
> they made themselves. The certificate chain, validity period, key usage and revocation are not checked.

## Build

```sh
blood build bmcpb.main -o bmcpb
```

`bmcpb` runs no other programs; it does not need OpenSSL or Node.js.

## Quick start

```sh
bmcpb init my-tool --type node --author "Ada Lovelace"
# add my-tool/server/index.js
bmcpb validate my-tool
bmcpb pack my-tool              # writes my-tool.mcpb in the current directory
bmcpb info my-tool.mcpb
bmcpb unpack my-tool.mcpb out   # creates out/
```

To sign, bring a PEM certificate and its unencrypted PEM private key:

```sh
bmcpb sign my-tool.mcpb my-tool.signed.mcpb --cert cert.pem --key key.pem
bmcpb verify my-tool.signed.mcpb
bmcpb unsign my-tool.signed.mcpb my-tool.plain.mcpb
```

## Commands

`bmcpb --help` lists the commands, `bmcpb <command> --help` shows one, and `bmcpb --version` prints the version.

| Command | What it does |
|---|---|
| `init [DIR]` | Writes `DIR/manifest.json`, creating `DIR` if needed. |
| `validate [PATH]` | Checks a manifest file, a directory holding `manifest.json`, or a bundle. |
| `pack [DIR] [OUTPUT]` | Packs a directory into a bundle. |
| `unpack BUNDLE [DIR]` | Extracts a bundle into a new directory. |
| `clean INPUT OUTPUT` | Writes a minimized copy of an unsigned bundle. |
| `info BUNDLE` | Shows a bundle's size, manifest summary and whether it is signed. |
| `sign INPUT OUTPUT --cert FILE --key FILE` | Writes a signed copy of an unsigned bundle. |
| `verify BUNDLE` | Checks a signed bundle's integrity and prints the certificate fingerprint. |
| `unsign INPUT OUTPUT` | Writes a copy of a signed bundle without its signature. |

`DIR` and `PATH` default to the current directory, except for `unpack` (below).

### `init`

| Option | Meaning | Default |
|---|---|---|
| `-t`, `--type TYPE` | `node`, `python`, `binary` or `uv` | `node` |
| `-n`, `--name NAME` | Extension name | the directory's name |
| `-a`, `--author NAME` | Author name | `Unknown Author` |
| `-f`, `--force` | Replace an existing `manifest.json` | off |

It writes only the manifest. Add the server files it names before using the bundle.

### `validate`

| `PATH` | Checked |
|---|---|
| a directory | `manifest.json` and, if it names a local `icon`, that this is a PNG file in the directory |
| a file starting like a ZIP archive (a bundle) | entry names and types, the manifest and the same for the icon |
| any other file | the manifest's schema only; no file it names is looked for |

A local icon is any `icon` that is not an `http://` or `https://` URL. Only its first bytes are read. Unlike the
reference tool, `validate` does not look for the icon next to a manifest file given by name: pass the directory.

For a directory, symbolic links at `manifest.json` or on the way to the icon are refused. Other files are not
looked at and `.mcpbignore` is not applied, so `pack` can still refuse a directory that validates.

Nothing is extracted or repacked. `validate` and `info` therefore accept bundles with names that Windows cannot
hold, such as `aux.js` or `Foo::Bar.3`, which `unpack` and `clean` refuse. Names that are unsafe anywhere, such
as absolute paths, drive letters, `..`, backslashes, control characters and links, are always refused. Checksums
of files other than the manifest are not verified.

For a signed bundle only the content is checked, and a note says that the signature was not.

### `pack`

`OUTPUT` defaults to `<directory name>.mcpb` in the current directory. `pack` leaves `*.mcpb` files and other
development files out, as the library's `pack` describes; add your own patterns in `.mcpbignore`.

With `--force`, an existing `OUTPUT` that lies inside `DIR` and does not end in `.mcpb` is still refused,
because it would be packed into its own replacement.

### `unpack`

`DIR` defaults to the bundle's file name without `.mcpb`, in the current directory. It must not exist: there
is no `--force`. A signed bundle is unpacked without checking its signature, and a note says so.

### `clean`, `sign`, `unsign`

`clean` validates and recompresses the bundle, applying file exclusions and
[conservative npm development dependency pruning](pruning.md). It preserves the manifest rather than trying to repair it.

`clean` refuses a signed bundle instead of silently dropping the signature; `unsign` it first. `sign` refuses
a bundle that is already signed or whose manifest does not validate, and writes nothing unless the new
signature verifies. `unsign` does not check the signature it removes.

### `verify`

```text
integrity: OK (trust NOT checked)
certificate SHA-256: <fingerprint>
```

It exits 1 if the bundle is unsigned or its signature is invalid. To decide whether to trust a bundle, compare
the fingerprint with one you got from the publisher by another route.

## Files

- No existing file is replaced without `-f`/`--force`. A new output is created exclusively, so a symbolic link
  at that path is not followed, and a failed write leaves no partial file behind.
- With `--force` the output is replaced atomically. A symbolic link at that path is replaced, not followed.
- Only regular files are read, up to the library's largest bundle (512 MiB plus its signature) or manifest
  (1 MiB). PEM files are limited to 1 MiB.
- Control and text-direction characters in names and paths are printed as `?`.

## Output and exit status

Results go to standard output. Errors (`error: ...`), notes and the cryptography warning go to standard error.

| Status | Meaning |
|---|---|
| 0 | Success |
| 1 | The command failed |
| 2 | The command line was not understood |

`--help` and `--version` exit 1, without a message, if a write to standard output reports an error. A closed pipe is
different: on Linux and macOS, `SIGPIPE` normally terminates `bmcpb`; if `SIGPIPE` is ignored, they exit 0. On macOS,
a standard output descriptor already closed at startup is not reported as a write error, so they also exit 0.
