# Third-party code in robotkit

## MCAP (C++ recording format)

- Upstream: <https://github.com/foxglove/mcap>
- Git submodule: `vendor/mcap`, commit `1420296ffcfdcde4b6894c0c1aba0ad083f93dde`.
- License: MIT (`vendor/mcap/LICENSE`).
- Use: header-only C++ implementation (`cpp/mcap/include`), exposed as interface
  target `robotkit_mcap_headers` in `robotkit/CMakeLists.txt` for deterministic
  telemetry recording and playback. Other language implementations, CLI tools,
  and tests in the submodule are not built.

## LZ4 (compression library for MCAP)

- Upstream: <https://github.com/lz4/lz4>
- Git submodule: `vendor/lz4`, commit `ebb370ca83af193212df4dcbadcc5d87bc0de2f0`
  (v1.10.0).
- License: **dual-licensed repository** — the library under `lib/` is
  **BSD-2-Clause** (`vendor/lz4/lib/LICENSE`), while `programs/`, `tests/`, and
  `examples/` are **GPL-2.0-or-later** (`vendor/lz4/LICENSE`).
- Audited compiled subset (`robotkit/CMakeLists.txt`): RobotKit builds static
  target `robotkit_lz4` exclusively from four BSD-2-Clause C files under `lib/`:
  `lib/lz4.c`, `lib/lz4frame.c`, `lib/lz4hc.c`, and `lib/xxhash.c` (plus their
  matching `lib/*.h` headers). Upstream CMake/Makefiles, `programs/`, `tests/`,
  and all GPL-2.0-or-later sources are never compiled or linked. Passing
  `-DRK_USE_SYSTEM_LZ4=ON` links a system `liblz4` instead.

## Unitree G1 pretrained locomotion policy (reference asset)

- Upstream: <https://github.com/unitreerobotics/unitree_rl_gym>, commit `276801e`.
- Vendored path: `tools/humanoid/policies/unitree-g1/` (`policy.onnx` exported
  from `deploy/pre_train/g1/motion.pt`, with `LICENSE` and `NOTICE`).
- License: BSD-3-Clause (`tools/humanoid/policies/unitree-g1/LICENSE`). As
  recorded in `tools/humanoid/policies/unitree-g1/NOTICE`, upstream does not
  explicitly confirm whether trained weights fall under the code license;
  verify with Unitree before redistributing the weights outside this repository.

## Optional prebuilt dependency (not vendored)

- ONNX Runtime: optionally fetched at configure time only when
  `-DRK_BUILD_POLICY=ON` or `-DRK_BUILD_INFERENCE=ON` (both `OFF` by default).
  Licensed under MIT (<https://github.com/microsoft/onnxruntime>).
