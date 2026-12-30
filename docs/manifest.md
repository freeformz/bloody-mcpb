# Manifests

The `mcpb` package parses, validates and creates the `manifest.json` of an MCP bundle. The reference for what is valid
is the schema of the `@anthropic-ai/mcpb` npm package, version 2.1.2. None of this needs a file system: you pass and
get text.

## API

```blood
pub fn parse_manifest(text: str) -> Manifest fails { Error }
pub fn init_manifest(name: str, kind: str, author: str) -> str fails { Error }

pub struct Manifest {
    pub manifest_version: str,
    pub name: str,
    pub version: str,
    pub server_type: str,
    pub entry_point: str,
    pub description: str,
    pub display_name: str,
    pub author_name: str,
    pub icon: str,
}
```

`Manifest` holds strings only; a field the manifest leaves out is empty. `manifest_version` is set even when the
manifest only has the deprecated `dxt_version`. To read a field that `Manifest` does not have, parse the same text with
`std.json` after `parse_manifest` accepts it.

```blood
let manifest = mcpb.parse_manifest(text)?
let line = "${manifest.name} ${manifest.version} (${manifest.server_type})"
```

`init_manifest` returns indented JSON that ends in a newline. `kind` is `node`, `python` or `binary` (manifest version
0.3), or `uv` (version 0.4). `name` and `author` must not be blank. The description, the version `1.0.0` and the server's
file names are placeholders to edit. It only makes the manifest, not the server files or `pyproject.toml`.

### Errors

`Error.message` has one `path: problem` line per problem, for example:

```text
server.mcp_config.args[1]: expected a string
user_config.api_key.title: required field is missing
```

At most 32 problems are listed. Invalid JSON, an unsupported version and a duplicate key are reported alone. Keys in
paths are cut after 64 bytes, and keys with unusual characters are quoted and escaped, so that a message can be
printed to a terminal.

## Rules

`manifest_version` (or else `dxt_version`) selects the rules. When both are present they must be equal. Objects are
closed: an unknown field is an error, except where the schema has a map (`env`, `platform_overrides`, `user_config`,
`_meta`). An optional field may be left out but may not be `null`.

| Field | Versions | Rule |
|---|---|---|
| `manifest_version`, `dxt_version` | all | `"0.1"`, `"0.2"`, `"0.3"` or `"0.4"`; one is required |
| `name`, `version`, `description` | all | required strings |
| `$schema`, `display_name`, `long_description`, `icon`, `license` | all | strings |
| `author` | all | required: `name`, optional `email` (an email address) and `url` (a URL) |
| `repository` | all | `type` and `url` (a URL), both required |
| `homepage`, `documentation`, `support` | all | URLs |
| `screenshots`, `keywords` | all | arrays of strings |
| `server` | all | `type`, `entry_point` and `mcp_config`, all required |
| `server.type` | all | `node`, `python`, `binary`; `uv` from 0.4 |
| `server.mcp_config` | all | `command` (required), `args`, `env` (string values), `platform_overrides` |
| `platform_overrides.*` | all | any of `command`, `args`, `env`; any platform name |
| `tools` | all | `name` (required), `description` |
| `prompts` | all | `name` and `text` (required), `description`, `arguments` (strings) |
| `tools_generated`, `prompts_generated` | all | booleans |
| `compatibility` | all | `claude_desktop`, `platforms` (`darwin`, `win32`, `linux`), `runtimes` (`python`, `node`) |
| `user_config.*` | all | `type`, `title`, `description` (required), `required`, `default`, `multiple`, `sensitive`, `min`, `max` |
| `user_config.*.type` | all | `string`, `number`, `boolean`, `directory`, `file` |
| `user_config.*.default` | all | string, number, boolean or array of strings |
| `privacy_policies` | 0.2+ | array of URLs |
| `icons` | 0.3+ | `src` and `size` (`WIDTHxHEIGHT`) required, optional non-empty `theme` |
| `localization` | 0.3+ | `resources` (contains `${locale}`, any case) and `default_locale` (BCP 47 shape), both required |
| `_meta` | 0.3+ | an object of objects with any contents |

URL fields accept absolute URLs of any scheme. Blood's WHATWG URL parser checks internationalized hostnames
using IDNA. For example, it accepts `http://１２７.0.0.1` but rejects `http://⒈com`. An email address is ASCII
`local@host.tld`, the same shape the reference accepts.

Version 0.4 is experimental upstream and may change.

## Differences from the reference

`parse_manifest` is stricter than the npm schema in these cases:

- **Duplicate keys** are refused. JavaScript keeps the last one, so two readers of one signed bundle could disagree.
- **Numbers too large for an `f64`**, such as `1e400`, are refused. JavaScript reads them as infinity and accepts them.
- **Nesting** deeper than `std.json.MAX_DEPTH` (128) is refused.

An unpaired `\uD800`-style surrogate escape is read as U+FFFD.

The reference `mcpb validate` command also checks the icon file: that a local `icon` exists and is a PNG, and that the
path is not absolute and does not use `${__dirname}`. Those are checks on the bundle, not on the document, and
`parse_manifest` does not make them. Nor does it check that `entry_point` or any other path is safe or exists. Code that
opens such a path must check it.

## Where the npm schema and the specification's prose disagree

The schema wins, so that a manifest accepted here is accepted by the reference tools:

- A `uv` server **needs `mcp_config`**, although `MANIFEST.md` calls it optional and the upstream `hello-world-uv`
  example leaves it out. `init_manifest` writes one that runs `uv run`.
- `compatibility` accepts no other client names than `claude_desktop`.
- `localization.resources` and `default_locale` are both required; the prose gives them defaults.

Like the reference, the parser does not check that `version` is a semantic version, that version constraints parse,
that `min` is not above `max`, that a `default` matches its option's `type`, or that `${user_config.KEY}` names a
declared option.
