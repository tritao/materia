# Third-party code in materia-scene

## meshoptimizer

- Upstream: <https://github.com/zeux/meshoptimizer>
- Vendored path: `scene_render/third_party/meshoptimizer/`, version 1.2
  (`MESHOPTIMIZER_VERSION 1020`), sourced from HashLink commit
  `d1eb613699d13dc2573bd6a8bd23ffcfc4fa75bc` (exact file hashes recorded in
  `scene_render/third_party/meshoptimizer/SOURCE.json`).
- License: MIT (`scene_render/third_party/meshoptimizer/LICENSE`), Copyright (c)
  2016–2026 Arseny Kapoulkine.
- Use: compiled directly into `nativekit_scene_render`
  (`scene_render/CMakeLists.txt`) for surface LOD simplification
  (`surface_lod.cpp`). Only four files are vendored and compiled:
  `meshoptimizer.h`, `simplifier.cpp`, `indexgenerator.cpp`, and
  `allocator.cpp`.

Updating: copy the updated source files from upstream or HashLink, refresh
`SOURCE.json` SHA-256 digests and this file, and run
`nativekit_scene_render_lod_tests`.
