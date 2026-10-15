# CNC cabinet assembly concept

This example starts an end-to-end assembly workflow for a three-axis CNC
controller cabinet. It provides CAD geometry, a BOM, a connection map, a
validated operation graph, and an Inspector walkthrough. A separate placement
cell runs the first controller-module operation with a simulated robot and
contact gripper. Electrical tests and the remaining assembly operations are
still recipe steps.

## Product

The concept has 57 occurrences: an enclosure, removable backplate, cover, six
modules (controller, power, three drives and terminals), 20 M3 screws, 20 mounting
supports, and eight pre-made harness route envelopes. The purchased enclosure
includes its four backplate supports and four cover bosses. Module supports are
installed during the recipe. Module dimensions are authored concept envelopes,
not vendor specifications. All geometry uses millimetres; pose acceptance angles
use radians.

Backplate mounting holes, module support bores, flange clearance holes and screw
seats are represented in CAD. Harnesses are rigid route envelopes with named
endpoints, not deformable cables. No electrical rating, circuit design or
physical terminal/pin specification is implied by the connection map. Threads
remain semantic. Exported mass properties describe these simplified envelopes.

## Open in Materia

From the workspace root, build and launch the editor as usual:

```sh
./haxeon/scripts/haxeon build --project app/haxeon.json
./app/run-built.sh --project=./machinekit/examples/cabinet-assembly/materia.project.json
```

The default job shows the populated backplate on its horizontal fixture.
The project's job selector also offers the finished cabinet and the parts kit.
The Inspector's **Review next**, **Review again** and **Restart** actions replay
the recipe. Amber identifies the next operation's parts and green identifies
parts involved in previously reviewed operations. This highlights the chosen CAD
view; it does not move parts or animate an assembly operation. Selection alone
does not complete a step. Closing the project discards walkthrough progress.

In a fresh worktree, initialize Haxeon and CollisionKit's pinned dependencies and
bootstrap the Haxeon tools first. CadKit requires a prebuilt OCCT prefix; when
using the shared cache from another checkout, set `MATERIA_CACHE_DIR` to that
cache directory or `CADKIT_OCCT_DIR` to its matching OCCT prefix.

## Run and export

```sh
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- check
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- plan
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- walkthrough build/walkthrough.json
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- export build/export
```

The runner resolves relative output paths from the example directory. Export
creates `product.json` (parts, final target/mating frames, connectors, harness
endpoints and aggregated BOM), `assembly-recipe.json`, and `assembled.mtrg`,
`backplate.mtrg`, `kitted.mtrg`. The `.mtrg` files open directly in Materia without
executing source, but do not include the executable Inspector extension.
The workspace test runner includes this example as `cabinet-assembly`.

## Recipe and evidence

The 36 operations cover fixture setup; six sets of support installation,
placement and fastening; eight harness connections; inspection and bench test;
fixture release; backplate installation and fastening; inspection; cover
placement and fastening; and final acceptance. Module mounting branches can be
ready independently. Placement operations name their pick and target connectors
and a 40 mm approach distance; these are planning inputs, not certified paths.

`AssemblyRecipe` validates unique identities, resource references, acceptance
checks and acyclic prerequisites, and round-trips a versioned JSON format.
`AssemblyRun` records an entire operation only after every acceptance check
passes. Pose checks require finite, nonnegative position and angle errors within
the authored tolerances. Other checks receive a pass/fail result from the
appropriate tool, operator or test adapter; no observation is fabricated by the
run itself. A future fastening adapter must supply its validated tool process
and torque/angle acceptance criteria; the current Boolean check is not a
tightening simulation.

Each run has an evidence domain: `walkthrough`, `simulation` or `physical`.
Evidence from another domain is rejected. The CLI and Inspector only generate
synthetic walkthrough evidence. Calling `invalidate(operationId)` removes that
operation's record and every dependent record, so rework invalidates subsequent
inspection, testing and product acceptance while preserving independent work.
This API is an in-memory foundation; physical sensor adapters and persistent
production records are not implemented.

Finished-product mates are used only in the assembled view. Kitted and backplate
views have independent occurrences and no final assembly constraints. Staged
poses are authored previews, not contact-simulation outcomes. Cabinet plates,
module flanges, spacers and the enclosure now export authored convex solids
that retain their holes and cavity in contact and collision queries.

## Simulated controller placement

```sh
./app/run-built.sh --project=./machinekit/examples/cabinet-assembly/placement.project.json
```

Press **Play** to run pickup from the tray, contact-guided placement on the
prepared backplate's two standoffs, jaw opening, retreat, and **Verify seating**. The cell reuses the
850 mm cobot, pneumatic parallel gripper, robot controller, air supply, tray,
CAD-derived handling frames, motion planner and MuJoCo backend. The loose
controller is a dynamic rigid body held by jaw contacts. The fixture, backplate
and installed supports are the declared starting setup.

The `verifyPlacement` mission step reads the live part and target connector
frames after release. It requires position error at most **0.5 mm**, orientation
error at most **0.02 rad**, linear speed at most **3 mm/s**, and angular speed at
most **0.02 rad/s**, continuously for **0.25 s**. A **5 s** deadline refuses an
unsettled placement. Held parts, stale/missing observations and nonfinite
measurements cannot earn acceptance. Only measured seating results complete
`place-controller` in the simulation recipe report.

Run the repeatable evaluation from the workspace root:

```sh
./haxeon/scripts/haxeon run --project machinekit/tests/cabinet-placement/haxeon.json -- build/evaluation.json
# Or include the test in the workspace runner:
./haxeon/scripts/haxeon workspace test --workspace materia.workspace.json --only cabinet-placement --no-test-cache
```

The report is written to `machinekit/tests/cabinet-placement/build/evaluation.json`.
It records the nominal trial, eight seed-1337 trials with pickup translations up
to ±0.8 mm, pickup yaw up to ±0.008 rad, and fixture translations up to ±2 mm.
A separate control deliberately places the module 5 mm off target and must be
refused. Each successful trial records the observed grasp, elapsed simulation
time, measured errors/speeds/stable interval and recipe evidence. Input
translations use millimetres; measurement fields with `M`/`Mps` use SI metres.
The report explicitly identifies preinstalled fixture/support operations as
starting setup, not simulated installation.

Each trial also captures controller contact loads every five simulation ticks
(50 ms at the default timestep), plus the final observation. The trace records
world-axis net force, torque about the body-frame origin, active contact count,
and the largest individual contact force. The sampled maximum distinguishes jaw
pinch loads that can cancel in the net wrench; it is not a bound on transients
between samples. Successful trials additionally require the final upward
contact load to balance the CAD-derived controller weight within 3% or 0.02 N,
whichever is larger. These are MuJoCo solver measurements, not hardware sensor
readings. Missing force feedback fails the evaluation rather than becoming zero.

The cell now uses a **60 kPa** regulated supply, **50 mm/s** placement transport,
and **20 mm/s** approach/retreat. Its final **3 mm** search runs at **2 mm/s**.
`contactSeat` stops the planned search when a coherent physics capture measures
at least **0.5 N** of upward fixture support and mounting alignment within
**0.5 mm / 0.02 rad**. The arm holds the measured stop pose, waits for its axes
to settle, checks support/alignment again, and only then opens the jaws and
executes a newly checked retreat. Reaching nominal depth alone cannot release
the part. Final post-release seating verification remains a separate gate.

`ContactGuardedSkill` checks loads before starting and at every control tick.
The reference limits are **60 N** per counterpart body, **8 N** net force,
**0.5 N m** torque about the body-frame origin, and **30 ms** observation age.
The counterpart load sums individual contact-force magnitudes, so splitting a
contact patch or applying opposing contacts cannot hide load through vector
cancellation. Unavailable, invalid, stale or repeated feedback prevents further
child commands; an overload aborts the active motion. The guard does not issue
a gripper opening command. These are reference study settings, not supplier
ratings. They are checked at controller ticks, not continuously between ticks.

The evaluation also omits both physical standoffs in a missing-support case and
applies a real **12 N downward, one-tick disturbance** after 20 mm of carried
transport in an overload case. Both must refuse acceptance and retain the grasp;
the missing-support case must never issue the release sequence. Reports retain
the actual support-force and pose observations that authorized release, plus
each step's guarded peak counterpart load and fresh-observation count.

Scene artifacts use **v33** so older consumers cannot silently ignore these
execution requirements. Rebuild the editor and regenerate exported `.mtrg`
artifacts together when upgrading.

The contact-guided evaluation passed all nine intended placements in
**23.69–23.73 s** of simulated time each, with position errors
**0.0077–0.0091 mm**. The desktop editor also completed pickup, placement and
seating verification. These trials use known live poses and simplified rigid
geometry. They do not establish vision accuracy, hardware performance,
robustness to unknown poses or end-to-end cabinet assembly. Placement still
rests the module on support tops; it does not install screws. Fastening,
flexible wiring and electrical acceptance remain open.

`machinekit.component.DrilledCollision` constructs conservative convex solids
from rectangular drilled stock or hollow cylinders. Polygonal holes lie inside
their CAD circles and outer cylinder polygons enclose theirs, with a default
maximum radial approximation error of **0.01 mm** in this millimetre-based
example. Overlapping holes are subtracted as a union. These pieces require no
voxel decomposition or inflation that could close a small bore. Gauge tests
query the native collision backend: a centred gauge must fit, and the same
gauge shifted into surrounding material must collide. The assembly snapshot
adapter preserves these same authored pieces for independent fixtures.

## Next experiment

Extend the support-triggered stop with compliant alignment/insertion and bounded
recovery from a failed seat. Introduce perception error separately from physical pose variation.
Use this deterministic baseline and its acceptance check to compare a learned
recovery skill under uniform versus success-guided task sampling. Add fastening
only once seating succeeds over a substantially larger variation range.

## Full implementation scope

`assembly-plan.json` retains all eleven stages and their completion gates:
product definition, cell preparation, realistic seating, perception, fastening,
whole-backplate assembly, harness installation, enclosure closure, acceptance
testing, hardware transfer, and reliability/learning. Existing tests prove the
concept recipe and simulated controller placement; they do not prove the
remaining stages. Real supplier parts, electrical test criteria and a physical
cell remain required inputs for product-specific and hardware acceptance.
