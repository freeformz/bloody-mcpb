# Pruning development dependencies

`clean` removes installed npm packages that only the root `package.json`'s `devDependencies` lead to. `pack` does not
prune, and there is no separate function or option. Everything is decided from the bytes of the bundle: nothing is read
from disk, fetched or executed.

The reference tool prunes during `clean` too. This implementation is deliberately more cautious, so its output can hold
packages that the reference tool deletes.

## What is removed

Dependencies are resolved as Node resolves them, searching `node_modules` from the package outwards, so nested versions
and `@scope/name` packages are told apart. A package's files are removed when the root `devDependencies` lead to it
and none of the following do:

- `dependencies`, `optionalDependencies`, `peerDependencies` or bundled dependencies of the root `package.json`;
- the same fields of any other project's `package.json` in the bundle (for example `server/package.json`), or of a
  package installed in such a project;
- an installed package that the root `devDependencies` do not lead to, listed or not;
- a `package.json` in a subdirectory of a package that stays;
- a `node_modules/<name>` path in any string of `manifest.json`, or the manifest's `icon`.

A package that stays also keeps the packages it is nested in, and everything those need. Files that belong to no
package, such as `node_modules/.package-lock.json`, stay. Other exclusions apply as usual: see
[Bundle archives](archive.md).

Cleaning a cleaned bundle changes nothing.

## When nothing is pruned

If any part of the tree is not understood, `clean` still succeeds but keeps every package:

- there is no root `package.json`, or it declares no `devDependencies`;
- an installed package has no `package.json`;
- the `package.json` of the root, of another project or of an installed package is not a UTF-8 JSON object, is larger
  than 1 MiB, repeats a dependency field or has one of an unexpected shape;
- a file sits directly in `node_modules` or in a scope directory (names starting with `.` are fine);
- there is a pnpm store (`node_modules/.pnpm`);
- there are more than 32 nested packages, a `package.json` more than 64 directories deep, more than 262,144
  declared dependencies or more than 64 MiB of `package.json` files.

No message says which of these applied, or whether anything was pruned.

`package.json` files under a dot directory of `node_modules`, or inside a package's subdirectories (test fixtures, say),
need not be valid.

## Limitations

- Only declared dependencies count. Code that loads a package it does not declare, including the extension's own code
  loading one listed only in `devDependencies`, breaks when that package is removed. JavaScript is not inspected, and
  paths in `manifest.json` that are assembled from pieces are not recognized.
- Peer dependencies are always kept when a kept package names them, optional ones included.
- Only packages below `node_modules` are removed. Yarn Plug'n'Play and symbolic-link layouts are not supported.
- `package.json` and `manifest.json` are not rewritten: removed packages are still listed in `devDependencies`.
