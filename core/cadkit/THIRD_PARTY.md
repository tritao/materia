# Third-party code in cadkit

## Open CASCADE Technology (OCCT)

- Upstream: <https://github.com/Open-Cascade-SAS/OCCT>
- Vendored source: `third_party/occt`, pinned at stable release `V8_0_1`.
- License: LGPL-2.1-only with the Open CASCADE Exception 1.0 (full texts at
  `third_party/occt/LICENSE_LGPL_21.txt` and
  `third_party/occt/OCCT_LGPL_EXCEPTION.txt`).
- Use: headless CAD modeling, B-Rep topology, Booleans, STEP/IGES/DXF/mesh
  exchange, and tessellation linked by `cadkit-core` (`CMakeLists.txt`). Only
  the headless Foundation, Modeling Data, Modeling Algorithms, and Data
  Exchange modules are built; visualization, OpenGL/VTK, Tcl/Tk, Draw, and
  samples are disabled.
- Build model: desktop builds consume a prebuilt install of `third_party/occt`
  via `CADKIT_OCCT_DIR` (or a shared cache built once with
  `cadkit/scripts/build-occt-prefix.sh`), or opt into compiling from source via
  `-DCADKIT_BUILD_OCCT_FROM_SOURCE=ON`.
- Compliance note: OCCT is Materia's only LGPL dependency. The open stack
  publishes full source; commercial or closed-source distributions that link
  `cadkit-core` must link OCCT dynamically or provide relinking materials per
  LGPL-2.1 §6 and the OCCT Exception 1.0 (see `docs/OPEN_CORE.md` §5).

Updating: replace `third_party/occt` with the new upstream release tag, rebuild
the cached prefix with `cadkit/scripts/build-occt-prefix.sh`, update this file
and `cadkit/README.md`, and run `ctest` for `cadkit`.

## Manifold

- Upstream: <https://github.com/elalish/manifold>
- Vendored source: `vendor/manifold`, pinned at stable release `v3.5.5`
  (`32271a1a999ce721ffaf5ab10e9746ceeb696547`).
- License: Apache-2.0 (full text at `vendor/manifold/LICENSE`; bundled
  `include/manifold/linalg.h` is public domain / Unlicense).
- Use: fast-preview watertight mesh Booleans behind the unified `FeatureGraph`
  C ABI (`ManifoldFeatureGraphExecutor`, `cad_feature_graph_execute_manifold_mesh`).
- Build model: minimal C++17 core subset (`MANIFOLD_PAR=-1`, no CrossSection,
  no bindings/tests, zero external dependencies) compiled offline as a static
  library linked privately into `cadkit-core`.

Updating: replace the core `include/manifold/` and `src/` files in
`vendor/manifold` from the new upstream release tag, update
`vendor/manifold/README.md` and this file, and run `./tools/test-native.sh cadkit`.
