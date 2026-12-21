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
