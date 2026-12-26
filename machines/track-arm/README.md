# 7-Axis Track-Mounted Robot Arm

ADR-006 pure-data 6-axis industrial serial robot arm riding on a 1500 mm 7th-axis linear track (`track-arm.assembly.hxon`).

## Architecture

- **Heavy 4040 Base Frame**: `machinekit:extrusion-frame` (2000 x 600 x 450 mm, `series = "4040"`, `hasLevelingFeet = true`, `hasCrossBrace = true`) supporting the full track span on its top cross-brace (`z = 450 mm`).
- **7th-Axis Linear Track**: `machinekit:linear-stage` (`travel = 1500`, `drive = "belt"`, `series = "80mm"`, `payloadKg = 60`, `position = 750 mm`) mounted flush on `base_frame.top_center` (`carriage` surface at `z = 532 mm`).
- **Track Riser Plate** (`parts/track-riser-plate.part.hxon`): self-describing parametric S355 steel adapter plate (220 x 220 x 24 mm) seated on `track.carriage` (`z in [532, 556]`), adapting the 130 x 100 mm carriage to the serial robot's 151.2 mm base diameter.
- **6-Axis Serial Arm**: `machinekit:robot-arm` (`armClass = "serial"`, `reachMm = 900`, `payloadKg = 10`, `inverted = false`) mounted flush on `riser_plate.arm_mount` at `z = 556 mm`.
- **Electric Parallel Gripper**: `machinekit:gripper` (`actuation = "electric"`, `strokeMm = 60`, `openingMm = 30`, `gripForceN = 200`) mounted at exact analytical FK `flange` pose `(214.806, 0, 1414.506)` mm, `pitch = 90deg`.
- **Services & BOM**: 80 mm track servo cable, continuous-flex energy-chain power & tool-IO umbilicals, 400V robot power, 7th-axis drag chain, M12 floor anchors, 7-axis coordinated controller, and teach pendant.

## Promoted Ports

- `base` (`base_frame.base_center`)
- `flange` (`arm.flange`)
- `tcp` (`gripper.tcp`)
- `carriage` (`track.carriage`)

## Files

- `materia.project.hxon` — project manifest linking the assembly and track riser plate part.
- `track-arm.assembly.hxon` — fixed-grammar ADR-006 assembly with exact FK mating poses, connections, BOM items, and promoted ports.
- `parts/track-riser-plate.part.hxon` — self-describing parametric `.part.hxon` carriage riser plate.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
