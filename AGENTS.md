This is a Blood 0.0.30 workspace. The root `bmcpb` executable consumes the public `mcpb/` library.
Keep argument parsing, console output and process policy in the executable. Library operations should fail with
`mcpb.Error` and request only the services they use. Never log key material or resolved user settings.

Run `mise install` first. Without shell activation, use `mise exec -- blood` to run the pinned compiler.
Use `blood guide`, `blood guide packages`, `blood map --sig` and `blood show --docs` to check installed APIs.
Run `blood pkg fetch` on a clean checkout. Run `blood check`, `blood test`, `blood lint` and `blood build -o bmcpb`
from the workspace root. Prefer property tests for invariants and regression tests for interoperability.

Action tags (`action-vX.Y.Z` fixed, `action-vX.Y` moving to the latest stable patch) are independent of CLI `v*` tags.
Create them only with `scripts/action/tag.sh`, following `docs/releasing.md`. It previews unless given `--push`; push
only when asked, after release assets and `ci` and `action-test` on `main` are verified. Never move a fixed tag.

Keep changes original and Apache-2.0. Update user-facing docs with behavior changes, including compatibility limits.
Blood crypto is pre-alpha and unaudited: preserve the warning in help and documentation.
