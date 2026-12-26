# Reach850 Collaborative Robot Arm

ADR-006 pure-data Reach850 collaborative 6-axis robot arm mounted on a slotted aluminum worktable (`cobot-arm.assembly.hxon`), exposing promoted `base`, `flange`, and `tcp` ports for workcell sub-assembly composition.

## Architecture

- **Slotted Worktable**: `machinekit:worktable` (`kind = "slotted"`, 1200 x 800 x 850 mm) resting on the floor (`z = 0`).
- **Reach850 Cobot Arm**: `machinekit:robot-arm` (`armClass = "cobot"`, `reachMm = 850`, `payloadKg = 5`, `inverted = false`) bolted flush to `bench.top_surface` at `z = 850 mm`.
- **Electric Parallel Gripper**: `machinekit:gripper` (`actuation = "electric"`, `strokeMm = 50`, `openingMm = 25`, `gripForceN = 140`) mounted at the exact analytical forward-kinematics `flange` pose `(202.872, 0, 1660.811)` mm, `pitch = 90deg`.
- **Services & BOM**: 48V DC power umbilical, 24V internal wrist gripper power, ISO/TS 15066 dual-channel safety-IO loop, wrist force-torque sensor, 48V cobot controller, hand-guiding teach pendant, and M10 T-nut mounting kit.

## Promoted Ports

- `base` (`bench.floor_mount`)
- `flange` (`cobot.flange`)
- `tcp` (`gripper.tcp`)
- `work_surface` (`bench.top_surface`)

## Files

- `materia.project.hxon` — project manifest pointing to the cobot arm assembly.
- `cobot-arm.assembly.hxon` — fixed-grammar ADR-006 assembly with exact FK mating poses, power & safety-IO connections, BOM items, and promoted ports.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
