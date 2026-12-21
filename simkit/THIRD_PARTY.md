# Third-party code in simkit

## MuJoCo (physics engine)

- Source: our fork <https://github.com/tritao/mujoco>, branch `materia`, pinned
  submodule at `vendor/mujoco`, commit `b8f6aa6db35cc29358c801a9a17c3053bc970e63`
  (`3.13.0-170-gb8f6aa6d`).
- Upstream base: <https://github.com/google-deepmind/mujoco>, commit
  `dc8bb13649fa7d5b6c54403e5d3dc58fda84d820` (`3.13.0-168`).
- License: Apache-2.0 (`vendor/mujoco/LICENSE`).
- Use: compiled as a PIC static library (`MUJOCO_BUILD_SHARED=OFF`) and linked
  privately into `nativekit_sim_mujoco` (`sim_mujoco/CMakeLists.txt`).
  Examples, Simulate, Studio, tests, Python util, OpenUSD, and Filament are all
  disabled (`OFF`). On Linux shared builds, `verify_embedded_mujoco.cmake` and
  `--exclude-libs,ALL` keep MuJoCo symbols localized inside the plugin.

### Fork commits on `materia` (2 commits over upstream `dc8bb136`)

1. `acc06d31` — *Support embedding MuJoCo as PIC static library* (`CMakeLists.txt`):
   adds `option(MUJOCO_BUILD_SHARED ... ON)`; when `OFF`, builds `mujoco` as a
   `STATIC` library with `POSITION_INDEPENDENT_CODE ON` and skips the shared
   install target so `nativekit_sim_mujoco` embeds MuJoCo with no external `.so`
   dependency. Upstreamable.
2. `b8f6aa6d` — *Let an embedding Emscripten build choose bindings, threads and
   exceptions* (`CMakeLists.txt`): detects embedded builds
   (`CMAKE_SOURCE_DIR != PROJECT_SOURCE_DIR`) under Emscripten so JS bindings
   (`MUJOCO_BUILD_WASM_BINDINGS`), WASM tests, and threads default `OFF`; lets
   the parent build control `-O` flags; avoids adding `-fexceptions` when
   `-fwasm-exceptions` is already active; restricts the Studio host-tools
   warning to Studio/Filament builds. Upstreamable.

Updating: rebase the `materia` branch onto a new upstream commit/tag, update the
7 `vendor/mujoco-deps/*` submodules to match MuJoCo's `MUJOCO_DEP_VERSION_*`
pins (verified automatically by `sim_mujoco/VendoredMujocoDependencies.cmake`),
bump `vendor/mujoco` and this file, and rerun the SimKit and RobotKit MuJoCo
tests.

## MuJoCo vendored dependencies (`vendor/mujoco-deps/*`)

To keep clean configures offline and deterministic,
`sim_mujoco/VendoredMujocoDependencies.cmake` sets
`FETCHCONTENT_FULLY_DISCONNECTED=ON`, verifies each submodule HEAD against
MuJoCo's own `MUJOCO_DEP_VERSION_*` declarations, and points CMake `FetchContent`
at these 7 shallow submodules:

| Submodule (`vendor/mujoco-deps/`) | Upstream | Pinned Commit | License | License File |
|---|---|---|---|---|
| `ccd` | <https://github.com/danfis/libccd> | `7931e764a19ef6b21b443376c699bbc9c6d4fba8` | BSD-3-Clause | `BSD-LICENSE` |
| `lodepng` | <https://github.com/lvandeve/lodepng> | `17d08dd26cac4d63f43af217ebd70318bfb8189c` | Zlib | `LICENSE` |
| `marchingcubecpp` | <https://github.com/aparis69/MarchingCubeCpp> | `f03a1b3ec29b1d7d865691ca8aea4f1eb2c2873d` | Public Domain | Declared in `README.md` (no standalone `LICENSE` file upstream) |
| `miniz` | <https://github.com/richgel999/miniz> | `d10b03cc73475af673df40f06e5cefd1d5f940d9` | MIT | `LICENSE` |
| `qhull` | <https://github.com/qhull/qhull> | `d1c2fc0caa5f644f3a0f220290d4a868c68ed4f6` | Qhull (permissive) | `COPYING.txt` |
| `tinyobjloader` | <https://github.com/tinyobjloader/tinyobjloader> | `2945a967c5303b2c8c14174117c45f3302591150` | MIT | `LICENSE` |
| `tinyxml2` | <https://github.com/leethomason/tinyxml2> | `e6caeae85799003f4ca74ff26ee16a789bc2af48` | Zlib | `LICENSE.txt` |

MuJoCo test/benchmark dependencies (`gtest`, `abseil`, `benchmark`) are not
vendored because `MUJOCO_BUILD_TESTS` stays `OFF`.
