# Bundle archives

An `.mcpb` bundle is a ZIP file with a `manifest.json` at its root. The `mcpb` namespace reads and writes unsigned
bundles. Behaviour follows the reference tool, [modelcontextprotocol/mcpb](https://github.com/modelcontextprotocol/mcpb)
v2.1.2, except where noted below.

## Functions

```blood
pub fn pack(directory: str) -> Vec<u8> needs { std.sys.Fs } fails { Error }
pub fn unpack(data: [u8], directory: str) needs { std.sys.Fs } fails { Error }
pub fn clean(data: [u8]) -> Vec<u8> fails { Error }
pub fn inspect(data: [u8]) -> Manifest fails { Error }
pub fn validate_directory(directory: str) -> Manifest needs { std.sys.Fs } fails { Error }
pub fn validate_bundle(data: [u8]) -> Manifest fails { Error }
```

- `pack` validates `manifest.json` (the exact bytes it packs) and the icon, and returns the bundle bytes. Writing
  them to a file is the caller's job.
- `unpack` extracts into a directory that must not exist yet, creating missing parents. It does not require a
  manifest.
- `clean` validates the manifest and the icon, then repacks without excluded files and directory entries. The bundle's own
  `.mcpbignore`, if it carries one, applies too. It also [prunes npm development dependencies](pruning.md).
- `inspect` returns the validated manifest without extracting anything.
- `validate_directory` checks the manifest and local icon without walking the tree or applying exclusions.
- `validate_bundle` checks what `inspect` does plus the icon. Only its PNG signature is read, not the whole icon.
  To check all file checksums, unpack the bundle.

None of them accept a signed bundle: remove the signature block first.

## Exclusions

`Ignore` implements the gitignore-style matching used by `.mcpbignore`:

```blood
let ignore = mcpb.Ignore.defaults()
ignore.add("notes/\n!keep.log")
ignore.excludes_file("notes/todo.txt") // true: the file or one of its directories is excluded
ignore.excludes("notes", true)         // true: this entry itself, `true` meaning it is a directory
```

The defaults drop version control data, `.env*`, logs, source maps, lock files, editor and tool configuration,
TypeScript declarations, earlier `.mcpb` files and every `node_modules/.bin` and `.cache`. Other `node_modules` files
are kept, so install production dependencies only before packing. As in the reference tool, matching ignores ASCII
case. A leading UTF-8 byte order mark in `.mcpbignore` is skipped.

The reference tool drops `.bin` and `.cache` only from the top-level `node_modules`. They are dropped at every depth
here because npm fills nested `.bin` directories with symbolic links, which `pack` refuses.

## Icon

When the manifest has an `icon` that is not an `http://` or `https://` URL, both validation functions, `pack` and `clean` require a relative
path, without `${__dirname}`, to a PNG file (checked by its signature). Unlike the reference tool, which looks in the
source directory, the file must also be part of the bundle: an excluded icon is an error. The `icons` list is not
checked, as in the reference tool.

## Archive form

The ZIP reader accepts padding made up of NUL bytes after the archive comment, as produced by some streaming ZIP writers.
Padding counts toward the bundle size limit. The writer does not add padding.

`pack` and `clean` write file entries only, sorted by path, with `/` separators, UTF-8 names, Unix permission bits
and a fixed 1980 timestamp. The same input therefore gives byte-identical output. Files are deflated at level 9, or
stored when that is not smaller.

## Safety

- Entry paths must be relative and normalized: no `..`, `.`, empty segments, backslashes or control characters.
- So that a bundle extracts the same way on Windows, paths containing `:<>"|?*` characters, names ending in a dot or space, and
  reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `CONIN$`, `CONOUT$`, `COM0`-`COM9`, `LPT0`-`LPT9` and the
  superscript `¹²³` forms, in any case and with any extension) are refused by `pack`, `unpack` and `clean`.
  `inspect` and `validate_bundle` allow nonportable names but still reject drive letters and unsafe paths.
  Entry names always use `/`; filesystem paths use the host's separators.
- Link and special-file entries, and paths used as both a file and a directory, are refused. `unpack` and `clean`
  also enable Blood's ZIP path and symlink checks. If the ZIP reader rejects an entry first, the error may not
  include its name.
- All of this is checked before `unpack` writes anything. Files are created exclusively, and the destination is
  removed again if extraction fails, for example on a checksum mismatch.
- `pack` refuses symbolic links, special files and non-UTF-8 names that are not excluded. The reference tool
  follows links.
- Limits: 65,536 entries, 256 MiB per file, 512 MiB of contents, 512 MiB per bundle, 1,024-byte paths, 255-byte
  names and 1 MiB for `manifest.json` and `.mcpbignore`. The whole bundle is held in memory.

## Limitations

- Archive functions neither create nor verify [signatures](signatures.md).
- Symbolic links outside the excluded paths are refused. This rules out trees built from links, such as `node_modules`
  installed by pnpm or packages linked by `npm link` or workspaces. Install real files before packing (for pnpm,
  `node-linker=hoisted`), or exclude the links if the server does not need them.
- Ignore patterns are not fully compatible with git or the reference tool. POSIX classes such as `[[:alpha:]]` are
  not supported: the brackets are read as an ordinary set of characters, so the rule silently matches something else.
  `***` is read like `*`, within one path segment. Use `[a-z]`, `*` or `**` instead.
- `clean` requires a valid manifest and preserves its contents. It does not attempt to repair invalid manifests.
- Neither `pack` nor `clean` checks that the entry point or other files the manifest names, apart from `icon`, are
  present.
- Empty directories are not packed, though `unpack` creates directory entries made by other tools.
- Permission bits are not available from in-memory filesystem layers, where files get `0644`.
- Another process changing the source or destination tree during `pack` or `unpack` is not defended against.
