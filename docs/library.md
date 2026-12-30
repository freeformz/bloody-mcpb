# Using `mcpb` from Blood

The library is a separate package in `mcpb/`. The executable is a consumer, not a dependency.
Use Blood 0.0.28. Add the following fields to your `Package` in `package.blood`, merging with
any existing dependencies. Pin a reviewed Git commit in place of `COMMIT` (full 40-character SHA):

```blood
deps: [Dep {
    name: "mcpb"
    source: .Git { url: "https://github.com/freeformz/bloody-mcpb.git", rev: "COMMIT", path: "mcpb" }
    caps: [.Fs]
}]
grants: [Grant { source: .Blood, via: ["mcpb", "tls"], caps: [.Fs] }]
```

In a workspace put `grants` in `workspace.blood`. Review these filesystem grants before running
`blood pkg lock`. `mcpb` uses filesystem access to pack and unpack directories. Blood's first-party
`tls` package requires its own grant, even when used for in-memory certificate operations. The grant's `source` says
where the granted package comes from (`.Blood` for `tls`); Blood 0.0.27 and later reject a grant without it.

## Example

```blood
namespace consumer

pub fn starter() -> mcpb.Manifest fails { mcpb.Error } {
    let text = mcpb.init_manifest("weather", "node", "Example Labs")?
    mcpb.parse_manifest(text)?
}

pub fn check_directory(path: str) -> mcpb.Manifest needs { std.sys.Fs } fails { mcpb.Error } {
    let bytes = mcpb.pack(path)?
    mcpb.inspect(bytes)?
}
```

`mcpb.Error.message` gives a diagnostic. The library doesn't print it or choose an exit code.
Use `blood map --sig 'mcpb.*' --docs` to browse the installed API.

- [Parse, validate and create manifests](manifest.md).
- [Resolve a server launch configuration](config.md) without running it. Treat resolved settings as secrets.
- [Pack, inspect, clean and unpack](archive.md). Archive functions operate on **unsigned ZIP bytes**.
  For signed bundles `mcpb.unsigned_size(bytes)?` identifies the unsigned prefix. This is framing only;
  stripping a signature is **not** verification.
- [Sign and verify](signatures.md). Blood cryptography is pre-alpha, unaudited and not suitable for
  production. A valid signature is not proof of a trusted publisher.
