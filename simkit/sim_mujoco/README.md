# NativeKit MuJoCo adapter

`NativeKit::sim_mujoco` is the first engine adapter for `NativeKit::sim_core`.
It is disabled by default and uses the vendored MuJoCo `main` submodule when
enabled:

```text
NK_BUILD_SIM_MUJOCO=ON
```

Initialize the dependency in a fresh checkout with:

```sh
git submodule update --init vendor/mujoco
```

Set `NK_SIM_MUJOCO_USE_VENDORED=OFF` to consume an installed MuJoCo CMake
package instead. `NK_MUJOCO_TARGET` can select a non-default package target.

The adapter exposes only NativeKit simulation handles. MuJoCo's `mjSpec`,
`mjModel`, `mjData`, and numeric IDs remain implementation details of this
module. Structural body and joint changes rebuild the internal model; ordinary
ticks use the compiled model/data pair.

The current adapter supports free bodies plus fixed, revolute, and prismatic
NativeKit joints.

A childless kinematic root has a free joint with nominal mass and gravity
compensation. It is placed along its prescribed trajectory before every
MuJoCo substep, so contacts see its actual velocity while its own motion
remains pinned. Kinematic roots carrying articulated links stay welded; SimKit
adds the root twist to the reported link velocities. A body without explicit
inertial properties has its centre of mass at its origin.

A held session object switches its childless free body between dynamic and
kinematic motion in the live model. The switch updates mass, inertia, and
gravity compensation, then calls `mj_setConst` to recompute mass dependent
solver constants. The live joint state is restored afterwards. The object's
original collision pairs remain active while held, including across a model
rebuild, and contacts with
static and kinematic bodies; those contacts cannot move the held object, while
contacts with dynamic bodies can push them.

Position, velocity, and effort targets are batched through
the internal backend seam and applied through private MuJoCo actuators and
`mjData.ctrl`. MuJoCo actuator objects and types are intentionally not part of
the NativeKit API.

Unloaded velocity targets have a finite first-order response before force limits
and contacts. `MujocoSimWorld.velocityResponseRate()` reports the native solver's
rate in inverse seconds so process timing references can include speed-change
and stopping transients without duplicating the solver constant.

Haxeon consumers use `bindings/nativekit-sim-mujoco.hxi` and the thin
`nativekit.sim.MujocoSimWorld` façade. It creates a MuJoCo-backed world while
returning the engine-neutral `Shape`, `Body`, `Joint`, `StepResult`, and
`SimSnapshot` types from `sim_core`; joint targets are staged and sent in one
native batch at the next step. Binding checks are available through
`tools/check-hxi.sh`, `tools/check-haxeon.sh`, and
`tools/check-haxeon-runtime.sh`.

Contact wrench feedback uses `mj_contactForce` after the final physics substep
and state refresh. MuJoCo's contact-frame force and torque are rotated into
world axes, retaining action/reaction direction and frictional components.
The shared SimKit snapshot/frame APIs retain those loads at capture time.
Informational kinematic/static proximity records remain unmeasured. Native
tests check weight and friction balance, moment-arm torque, snapshot lifetime,
frame/reset consistency and the absence of invented proximity forces; the typed
runtime tests also distinguish free-flight zero loads from unavailable feedback.

Compound boxes and convex meshes represent a union. Before constraint creation,
the adapter discards a candidate face normal only when another collision-equivalent
piece of the same body covers that face's local neighbourhood. This also removes
ghost side normals at the exposed top edge of a tiled plate. Exposed top faces,
bore walls and genuine bore edges remain collidable; separate bodies are never
combined. The proof uses convex face directions and active support planes rather
than inflating geometry or suppressing measured forces after the solve.

The per-model hull cache uses NativeKit's source vertices, transformed into the
compiled geometry frame. MuJoCo's independent mesh normalization and float storage
can otherwise open numerical cracks between authored pieces. Authored gaps remain
gaps. When source metadata is absent, hull planes are reconstructed from the actual
compiled vertices rather than older polygon normals. Topology rebuilds replace
the cache and model destruction removes it. Pair-only geometry, mismatched masks,
curved source shapes and unproven coverage retain the normal collision response.
Same-body relative geometry is fixed, so the cache also precomputes candidate
covering planes and face-vertex projection bounds. Runtime classification uses
the current witness with the same neighbourhood proof; tests compare cached and
uncached decisions across seams, exposed edges and partially covered bore faces.
When native quantization puts a contact witness just beyond an authored face
edge, it is mapped to the nearest point on that face within the measured maximum
compiled-vertex displacement. Coverage still uses the authored hulls and strict
tolerance; source mapping cannot enlarge another piece or bridge a real gap.
`nativekit_sim_mujoco_boundary_tests` checks these distinctions, compiled face
centroids, numerical seam drift, real narrow gaps and measured annular support loads.

With examples enabled, the headless falling-body/hinge and stacking demos are
built as `nativekit_sim_mujoco_falling_hinge` and
`nativekit_sim_mujoco_stacked_boxes`. With tests enabled,
`nativekit_sim_mujoco_benchmark` measures fixed-step throughput for a 64-body
stack.
