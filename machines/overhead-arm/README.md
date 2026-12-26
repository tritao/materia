# Overhead Inverted Robot Arm

ADR-006 pure-data inverted Reach900 6-axis industrial robot arm suspended from a tall 4040 overhead gantry frame (`overhead-arm.assembly.hxon`).

## Architecture

- **4040 Overhead Gantry Frame**: `machinekit:extrusion-frame` (1600 x 1400 x 1900 mm, `series = "4040"`, `hasLevelingFeet = true`, `hasCrossBrace = true`) providing a clear work envelope beneath the arm.
- **Overhead Mount Plate** (`parts/overhead-mount-plate.part.hxon`): self-describing parametric S355 steel mounting plate (260 x 260 x 20 mm) bolted flush beneath the gantry's top cross-brace (`z in [1840, 1860]`).
- **Inverted 6-Axis Serial Arm**: `machinekit:robot-arm` (`armClass = "serial"`, `reachMm = 900`, `payloadKg = 10`, `inverted = true`) suspended from `mount_plate.arm_mount` at `z = 1840 mm` in a downward-pointing ready pose (`j2 = -30deg`, `j3 = 75deg`, `j5 = -45deg`).
- **Electric Parallel Gripper**: `machinekit:gripper` (`actuation = "electric"`, `strokeMm = 60`, `openingMm = 30`, `gripForceN = 200`) mounted at exact inverted FK `flange` pose `(38.558, 0, 905.319)` mm, `roll = 180deg`.
- **Services & BOM**: gantry festoon power riser, 400V servo umbilical, wrist tool-IO bus, C-track cable festoon kit, robot controller, teach pendant, and 4040 heavy corner gussets.

## Promoted Ports

- `base` (`frame.base_center`)
- `flange` (`arm.flange`)
- `tcp` (`gripper.tcp`)
- `cabinet_in` (`frame.cabinet_in`)

## Files

- `materia.project.hxon` — project manifest linking the assembly and overhead mount plate part.
- `overhead-arm.assembly.hxon` — fixed-grammar ADR-006 assembly with exact inverted FK mating poses, connections, BOM items, and promoted ports.
- `parts/overhead-mount-plate.part.hxon` — self-describing parametric `.part.hxon` overhead mount plate.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
