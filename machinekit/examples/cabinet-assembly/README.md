# CNC cabinet assembly concept

This example starts an end-to-end assembly workflow for a three-axis CNC
controller cabinet. It provides CAD geometry, a BOM, a connection map, a
validated operation graph, and an Inspector walkthrough. It does not run a robot
or perform electrical tests.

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
poses are authored previews, not contact-simulation outcomes. The existing
single-hull collision approximation must be replaced or decomposed for physical
insertion experiments.

## Next experiment

Add a robot, tray and gripper to the fixture; implement controller-module pickup,
approach, alignment and seating with measured acceptance. Establish reachability,
collision and contact checks before fastening. Then randomize pickup and fixture
poses and compare the baseline against a learned insertion/recovery skill,
using uniform versus success-guided reset sampling.
