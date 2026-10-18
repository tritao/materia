# SimKit

SimKit provides deterministic simulation orchestration and optional physics
backends for the Materia workspace. It consumes sibling SceneKit for stable
scene identities and synchronization, and sibling NativeKit through SceneKit.

The source is split into:

- `sim_core`: clocks, worlds, bodies, joints, snapshots, host integration, and
  scene synchronization;
- `sim_mujoco`: the MuJoCo physics backend.

Configure, build, and test from this directory:

```sh
git submodule update --init simkit/vendor/mujoco
cmake -S . -B build -GNinja -DCMAKE_BUILD_TYPE=Debug
cmake --build build
ctest --test-dir build -L sim --output-on-failure
```

The sibling checkout locations can be overridden with
`NKSIM_SCENEKIT_DIR` and `NKSCENE_NATIVEKIT_DIR`. Binding tools accept
`SCENEKIT_DIR`, `NATIVEKIT_DIR`, and `HAXEON_DIR`.

The [fidelity plan](plans/FIDELITY.md) defines Kinematic, Ideal and Physical
simulation, plus a diagnostic Test category. Its [SF0 survey and baseline](plans/FIDELITY_SURVEY.md) records the
current effect boundaries, check dependencies and performance measurements.

The [SF1 construction contract](sim_core/README.md#fidelity-and-model-layers-sf1)
exposes immutable session fidelity and model layers. Physical preserves current
execution. Ideal selects rigid position sources/transmissions with contacts;
Kinematic uses its separate replay session. Unsupported backend requests fail.

[SF2 replay](plans/FIDELITY_REPLAY.md) evaluates the existing execution-plan stream
at integer nanosecond times, with geometric stock/FK/collision consumers and no
physics world or device execution.

Acceptance cases declare their minimum semantics through `SimulationAcceptance`
and bind individual properties with `session.acceptance(name, minimum)`. Model-only
cases reject simulation construction; diagnostic Test comparisons cannot satisfy
an engineering minimum. See [Ideal and declared checks](plans/FIDELITY_CHECKS.md).

[Cross-level reference geometry](plans/FIDELITY_CONSISTENCY.md) checks independently
derived physical and numerical deviations at shared clocks.

[Editor fidelity](plans/FIDELITY_EDITOR.md) separates geometry scrubbing from
Physical Play and displays each presentation's actual level.
