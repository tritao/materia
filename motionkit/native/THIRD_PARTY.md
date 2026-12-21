# Third-party native code

## Ruckig Community

- Upstream: <https://github.com/pantor/ruckig>
- Git submodule: `vendor/ruckig`, release tag `v0.19.4` at
  `a8db97a4e9c55e5160a3855f739fa3b270df8e4c`.
- License: MIT; full text at `vendor/ruckig/LICENSE`.
- Language: C++20, linked statically into `motionkit_core`.

The build disables `BUILD_CLOUD_CLIENT`, examples, Python bindings, tests and
benchmarks before adding the submodule. The audited compiled sources are
`brake.cpp`, `position_first_step{1,2}.cpp`,
`position_second_step{1,2}.cpp`, `position_third_step{1,2}.cpp`,
`velocity_second_step{1,2}.cpp`, and `velocity_third_step{1,2}.cpp`, all under
`src/ruckig/`. `src/ruckig/cloud_client.cpp` and the bundled HTTP/JSON
dependencies are not compiled or linked; a CMake check rejects that source if
upstream build defaults change. MotionKit uses only offline `calculate` with
no intermediate waypoints.

## TOPP-RA C++

- Source: our fork <https://github.com/tritao/toppra>, branch `materia`, pinned
  submodule at `vendor/toppra`, commit `558a3404cfd5839ad3539d07e4b5cbd361812848`
  (`0.6.10-23-g558a340`).
- Upstream base: <https://github.com/hungpham2511/toppra>, tag `0.6.10`
  (`8121e9af72f5aa589b515aa15e0dc408344c3220`).
- License: MIT; full text at `vendor/toppra/LICENSE`.
- Dependency: Eigen 3, MPL-2.0, provided through `Eigen3::Eigen` (see below).

The audited compiled C++ sources are `constraint.cpp`,
`constraint/linear_joint_velocity.cpp`,
`constraint/linear_joint_acceleration.cpp`, `solver.cpp`,
`solver/seidel.cpp`, `geometric_path.cpp`,
`geometric_path/piecewise_poly_path.cpp`, `algorithm.cpp` and
`algorithm/toppra.cpp`, all below `cpp/src/toppra/`. The CMake source
filter excludes qpOASES, GLPK, Python bindings, Pinocchio, torque and
Cartesian constraints, and parametrizer implementations. Only the Seidel
LP solver is constructed by MotionKit.

### Fork commits on `materia` (23 commits over upstream `0.6.10`)

Upstreamable bugfixes, numerical hardening, performance work, and features (20 commits):

1. `c3075998` — Seidel: accept a constraint violated within the relative tolerance.
2. `e1b879b5` — Use the controllable set's control at its upper bound in the forward pass.
3. `46526792` — Land forward-pass steps that reach the controllable set's bound on it.
4. `8e9fe000` — Update `HISTORY.md` (#302 degenerate-stage fixes, commits 1–3).
5. `05e08091` — Take control bounds by reference in `LinearConstraint::allocateParams`.
6. `4a5f139b` — Replace solver constraint records on re-initialization instead of appending.
7. `56f3c2bd` — Validate gridpoints before mutating `m_N` in `setGridpoints`.
8. `5519c234` — Reset `m_initialized` when replacing an algorithm's solver.
9. `a2102fcf` — Track solver initialization generation when sharing a `SolverPtr`.
10. `2d3b919f` — Seidel: bound rounding error of rows when eliminating a fixed coordinate.
11. `147a9855` — Seidel: solve problems with an exactly fixed coordinate in 1D.
12. `bc8f5e12` — Seidel: start coordinates absent from the objective at a finite in-bounds value.
13. `8dc87fe6` — Skip forward-pass LP where the certified backward upper-bound control suffices.
14. `8add1ed8` — Add `computeControllableSetsFromSquaredSpeed` / `computePathParametrizationFromSquaredSpeed` for exact terminal squared-velocity intervals.
15. `783c3413` — Replay recorded solver failures from a `.case` corpus with seeded equivalent variants.
16. `0877e19a` — Bind polynomial coefficient matrices by `const auto&` instead of copying.
17. `a00801ee` — Add `eval_single_into` to evaluate paths into caller-owned storage without temporaries.
18. `ec873cb3` — Seidel: write stage rows with `.noalias()` instead of temporary vectors.
19. `d97baed2` — Reuse constraint-record and stage-matrix capacity across solver re-initializations.
20. `558a3404` — Retain the original forward-pass LP controls in `ParametrizationData`.

Fork-specific windowed-planning APIs (3 commits):

21. `5b43d562` — Add `releaseSolverWorkspace` and `computeForwardFromControllableSets` for windowed planning with a shared solver workspace.
22. `cf1d0528` — Add `updateControllableSetsFromSquaredSpeed` for incremental streaming window updates.
23. `11a85f36` — Add `prepareSolverWorkspace` for speculative helper-thread window setup (candidate to drop on next rebase if unused).

Updating: rebase `materia` onto a new upstream tag, rerun TOPP-RA's C++ unit and
regression-corpus tests plus MotionKit's timing tests, bump the submodule, and
update this list.

## Eigen 3.4.0

- Upstream: <https://gitlab.com/libeigen/eigen>.
- Git submodule: `vendor/eigen`, release tag `3.4.0` at
  `3147391d946bb4b6c68edd901f2add6ac1f31f8c`.
- License: MPL-2.0 (`vendor/eigen/COPYING.MPL2`). Eigen's source tree also
  contains optional GPL/LGPL modules (`COPYING.GPL`, `COPYING.LGPL`), which
  Materia does not include or link; only header-only MPL-2.0 core/dense/sparse
  headers are consumed.
- Use: header-only linear algebra library exposed as `Eigen3::Eigen` via a
  generated `Eigen3Config.cmake` in `motionkit/native/CMakeLists.txt`, shared
  across MotionKit, TOPP-RA, Descartes Light, EAIK, and ProxQP on both desktop
  and Emscripten builds. Upstream Eigen CMake, tests, and BLAS/LAPACK backends
  are not built.

## Descartes Light core

- Upstream: <https://github.com/swri-robotics/descartes_light>.
- Git submodule: `vendor/descartes_light` at
  `49e2ee3305b5d7ba5018f28cf706e0dc71ecf6cf`.
- License: Apache-2.0; full text at `vendor/descartes_light/LICENSE.Apache-2.0`.
  This commit does not ship a separate `NOTICE` file.
- Dependency: Eigen 3. OpenMP is optional.

The build never enters upstream CMake, ROS packaging, tests, or the BGL/Boost
component. `src/descartes_instantiations.cpp` includes the three core ladder
graph implementation headers (`ladder_graph.hpp`, `ladder_graph_dag_search.hpp`,
`ladder_graph_solver.hpp`) and instantiates only their `double` classes. No
upstream `.cpp` files are compiled. The local `vendor/shims/console_bridge/console.h`
captures core diagnostics, and `vendor/shims/no_openmp/omp.h` satisfies its
header include when OpenMP is absent. The pinned core uses OpenMP pragmas but
calls no `omp_*` functions.


## EAIK production C++ core

- Upstream: <https://github.com/OstermD/EAIK>.
- Git submodule: `vendor/eaik` at
  `3d973f6b7e7c87ca32928ec5b7eb5e50d956a7f5`.
- License: BSD-3-Clause; full text at `vendor/eaik/LICENSE`.
- Nested dependency: `CPP/external/ik-geo`, upstream
  <https://github.com/OstermD/ik-geo>, pinned by EAIK at
  `fea1d2e7e3fa4c5e3777c37b0af0e0612b3a13e9`.
  License: BSD-3-Clause; full text in its `LICENSE`.
- Eigen: MotionKit's existing pinned Eigen, provided by `Eigen3::Eigen`.
  EAIK's separate Eigen submodule is neither initialized nor built.

The production build enters only `CPP/src` and its IK-Geo C++ subproblem
dependency. Python bindings, wheels and upstream tests are excluded. The C++
source set includes EAIK/remodeling utilities, 1R–6R decompositions and IK-Geo
subproblems. All three upstream targets use position-independent code.
`MK_BUILD_EAIK_SPIKE=ON` builds the optional compiled-model parity executable
and its non-gating 100,000-target timing report. The original OPW comparison
and adoption decision are retained in `../plans/EAIK_SPIKE_RESULTS.md`; OPW's
implementation/vendor and the handwritten UR inverse are removed.
Emscripten targets enable C++ exception handling so unknown decompositions are
rejected through the same checked error path as native.


## ProxQP sparse solver

- Reuses KinematicsKit's pinned proxsuite v0.7.3, commit
  `b93d7778ffc3299d84b5cb0851022a29bf24a596`, at
  `../../kinematicskit/native/vendor/proxsuite`.
- BSD-2-Clause; full text at that submodule's `LICENSE`.
- Header-only sparse QP and its linalg/helpers headers, from redundancy_qp.cpp,
  with MotionKit's Eigen and KinematicsKit's generated-version stand-in.
- No upstream CMake, Python, serialization, parallel solver, SIMD extras or
  uninitialized upstream submodules are used.
