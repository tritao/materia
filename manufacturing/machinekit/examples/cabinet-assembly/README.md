# CNC Cabinet Assembly Example

Kinematic planning, CAD fastening discovery, tool-changer execution, harness qualification, and process-recipe verification for a concept CNC control cabinet built on MachineKit, CadBridge, MotionKit, and ProcessKit.

## Product & Recipe Scope

- **Product (`CabinetProduct.hx`)**: 57 CAD occurrences including a drilled aluminium backplate (`DrilledCollision`), steel enclosure and cover, six control modules (`controller`, `psu`, `drive-x`, `drive-y`, `drive-z`, `terminals`) on tapped M3 supports (`CabinetTappedSupport`), 20 M3 socket-head fasteners, and 8 routed wiring harnesses (`CabinetParts.CabinetHarness`).
- **Recipe (`AssemblyRecipe`)**: 36 ordered operations spanning fixture setup, support installation, module placement, M3 fastening, harness routing, bench electrical verification (`test-backplate`), enclosure closure, and final acceptance (`accept-product`). Rework invalidation (`AssemblyRun.invalidate`) clears downstream inspections and acceptance records atomically.
- **Tool Set (`CabinetToolSet.hx`)**: Four interchangeable end effectors on a Reach-850 cobot arm (`CobotArm`):
  - `gripper`: 32 mm parallel gripper for controller/PSU/drive modules
  - `terminals`: 25 mm small parallel gripper for terminal blocks
  - `driver`: M3 vacuum-nose screwdriver (`ScrewdriverBit.forSocketScrew`)
  - `lifter`: four-cup vacuum panel lifter (`CabinetLifterTool`) for backplate and cover transfer

## Planning Architecture (Track A — Pure Kinematic + Collision + Clocked Process)

All 36 operations execute in one persistent `KinematicCell` (`CadKinematicCell`) with conservative collision proxies (`CabinetCollisionProxies`), certified joint-space path planning (`CabinetPathPlanner`), explicit 3D pose qualification (`AssemblyPoseInput`), tool dock exchange (`CabinetToolExchange`), shared clocked screwdriving (`CabinetControllerSequence` + `PlanningScrewdriver` + `ScrewdrivingRunner`), and typed process tests (`CabinetProcessProgram` / `CabinetProcessExecution`).

This branch covers **kinematic planning, collision clearance, and clocked process-model execution** only; full-cell MuJoCo force-seating and physical helical thread tightening are tracked separately and are not claimed by these planning gates.

## Commands

Build and run the CAD/recipe self-check:

```bash
HAXEON_COMPILER_SERVER=0 haxeon build --project manufacturing/machinekit/examples/cabinet-assembly/haxeon.toml
HAXEON_COMPILER_SERVER=0 haxeon run --project manufacturing/machinekit/examples/cabinet-assembly/haxeon.toml -- check
```

Run the consolidated sharded planning checks (all 26 planning suites + `CabinetChecks`, `CabinetProductCollisionChecks`, `CabinetScrewToolChecks`, and `CabinetFullSequence`):

```bash
HAXEON_COMPILER_SERVER=0 haxeon run --project manufacturing/machinekit/examples/cabinet-assembly/haxeon.checks.toml -- --list
HAXEON_COMPILER_SERVER=0 haxeon run --project manufacturing/machinekit/examples/cabinet-assembly/haxeon.checks.toml -- --shard 1/4
```

Other CLI subcommands on `CabinetAssembly`:

- `plan` — print the topological 36-operation assembly plan
- `walkthrough [REPORT.json]` — run a synthetic walkthrough report
- `export DIRECTORY` — export `assembly-recipe.json`, `product.json`, and `assembled.mtrg` / `kitted.mtrg` / `backplate.mtrg`
- `fastening-map OUTPUT.json` — export discovered controller M3 fastening connections
- `ui-extension REQUEST.json RESPONSE.json` — stateless `materia.project-ui.v1` walkthrough panel

## Project Entrypoints (`materia.project.hxon`)

- `backplate` (default variant): populated backplate on fixture with walkthrough UI extension
- `assembled`: finished concept cabinet with final mates
- `kitted`: independent kitted parts and fixture
