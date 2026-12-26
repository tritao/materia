# Vendored Manifold (v3.5.5)

- Upstream: <https://github.com/elalish/manifold>
- Release tag: `v3.5.5`
- Commit SHA: `32271a1a999ce721ffaf5ab10e9746ceeb696547`
- License: Apache-2.0 (see [`LICENSE`](LICENSE))

## Included Subset

Only the core C++17 solid-modeling and mesh Boolean library is vendored here:

- `include/manifold/*.h` (public headers + bundled `linalg.h`, excluding `cross_section.h`)
- `src/*.cpp`, `src/*.h` (core Manifold implementation, excluding `src/cross_section/`)
- `LICENSE`, `AUTHORS`

Built with `MANIFOLD_PAR=-1`, `MANIFOLD_NO_IOSTREAM`, `MANIFOLD_NO_FILESYSTEM`, and without
`MANIFOLD_CROSS_SECTION`, Python/JS/C bindings, or upstream tests. This subset requires
**zero external third-party dependencies** and compiles offline as a private static library
(`cadkit-manifold`) linked into `cadkit-core`.

## Updating

Copy the core `include/manifold/` and `src/` files (plus `LICENSE` and `AUTHORS`) from the
new upstream release tag, update this README and `core/cadkit/THIRD_PARTY.md`, and run
`./tools/test-native.sh cadkit`.
