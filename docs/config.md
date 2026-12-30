# Launch configuration

`mcpb.resolve_launch` turns a bundle's `manifest.json` text into the command, arguments and environment that start
its MCP server on a given host. It does no I/O, logs nothing and runs nothing: the platform, directories and user
values are all passed in.

```blood
let context = mcpb.LaunchContext {
    platform: .Darwin,
    bundle_dir: "/path/to/unpacked/bundle",
    home: .Some("/Users/me"),
}
// Start from the manifest's defaults, then apply what the user chose.
context.values = mcpb.default_values(manifest_json, context)?
context.values.insert("api_key", .Text(key))
match mcpb.resolve_launch(manifest_json, context)? {
    .Ready(launch) => start(launch),           // launch.command, launch.args, launch.env
    .MissingConfig(names) => ask_for(names),   // required options still empty
    .NoLaunchConfig => host_managed(),         // no server.mcp_config (for example a "uv" server)
}
```

## API

| Item | Meaning |
|---|---|
| `resolve_launch(manifest_json, context) -> Resolution fails { Error }` | Resolve the launch configuration. |
| `default_values(manifest_json, context) -> Map<str, ConfigValue> fails { Error }` | Every default, expanded, keyed by option name in manifest order. `context.values` is ignored. |
| `missing_required(manifest_json, values) -> Vec<str> fails { Error }` | Required options that are still empty, in manifest order. |
| `Resolution` | `Ready(LaunchConfig)`, `MissingConfig(Vec<str>)` or `NoLaunchConfig`. |
| `LaunchConfig` | `command: str`, `args: Vec<str>`, `env: Map<str, str>` (manifest order). |
| `LaunchContext` | `platform`, `bundle_dir`, optional `home`, `desktop`, `documents`, `downloads`, and `values`. |
| `ConfigValue` | `Text(str)`, `Number(f64)`, `Bool(bool)`, `List(Vec<str>)`. |
| `Platform` | `Darwin`, `Win32`, `Linux`; `Platform.from_name(name)`, `.name()`, `.path_separator()`. |

`Error.message` names manifest paths, option names and environment variable names, never values. Invalid JSON is
reported by byte offset only.

## Validation

`resolve_launch` accepts raw JSON and checks the types of what it reads: `server.mcp_config`, the selected
platform override and `user_config`. It does **not** validate the manifest: unknown fields, other platforms'
overrides, required top-level fields, option `type`, `title`, `min`, `max` and `multiple` are ignored, and user
values are not checked against an option's `type`, `min` or `max`. Call `mcpb.parse_manifest` first when the manifest
has not been validated.

## Rules

- **Platform override:** the entry of `platform_overrides` for the platform replaces `command`, `args` and `env`
  one whole field at a time; nothing is merged. An empty override `command` keeps the base command.
- **Required:** a required option is missing when the supplied value is absent, `""`, `[]` or a list containing
  `""`. A `default` does not satisfy `required`, as in the reference implementation: a host that accepts defaults
  should put them in `values`, taking them from `default_values`.
- **Defaults:** used for options absent from `values`. They may use the built-in variables below, but not
  `${user_config.*}`.
- **Pre-filling:** get defaults from `default_values`, not from the manifest text: `values` are inserted verbatim, so
  a raw `${HOME}/Desktop` would reach the server unexpanded. A directory left unset in `context` still leaves its
  placeholder, so set every directory the host knows.
- **Variables:** `${__dirname}`, `${pathSeparator}`, `${/}`, `${HOME}`, `${DESKTOP}`, `${DOCUMENTS}`, `${DOWNLOADS}`
  and `${user_config.KEY}`, in `command`, every argument and every `env` value (not `env` names). Every key in
  `values` is available, declared or not.
- **Text form:** booleans are `true`/`false`; numbers are written as JavaScript writes them (`30`, not `30.0`).
- **Lists:** an argument that is exactly `${user_config.KEY}` becomes one argument per selection (none for an empty
  list). A list anywhere else is left as the placeholder.
- **Unresolved:** unknown names, unset directories and misplaced lists stay in the output as written.
- **One pass:** substituted text is never expanded again, so a value containing `${...}` stays literal.
- **Limit:** expansion fails beyond 1 MiB, for defaults and for the launch configuration each.

## Differences from the reference

The reference is `src/shared/config.ts` of [modelcontextprotocol/mcpb](https://github.com/modelcontextprotocol/mcpb)
v2.1.2. This library differs where noted:

- Defaults expand built-in variables, as the manifest specification describes; the reference inserts them raw.
- Substitution is one pass. The reference replaces variable by variable, so text inside one value can be expanded
  by a later variable.
- An argument that is exactly the placeholder of an empty string becomes `""`; the reference leaves the placeholder.
- The path separator follows from the platform rather than being passed separately.
- Wrongly typed fields fail instead of passing through, and expansion is bounded.

## Left to the host

- Appending `.exe` to a binary server's command on Windows (the specification assigns this to applications).
- Converting `/` in manifest paths to the platform's separator.
- Storing sensitive values securely. `LaunchConfig` and `ConfigValue` deliberately have no `Show` implementation;
  do not log `args`, `env` or the values from `default_values`.
