# 6-Axis Industrial Robot Arm

ADR-006 pure-data 6-axis industrial serial robot arm on a welded steel pedestal (`robot-arm.assembly.hxon`), exposing promoted `base`, `flange`, and `tcp` ports for workcell sub-assembly composition.

## Architecture

- **Welded Steel Pedestal** (`parts/robot-pedestal.part.hxon`): self-describing parametric S355 steel pedestal (460 x 460 mm floor plate, 240 mm cylindrical column, 320 mm top flange, 700 mm height) with `floor_mount`, `top_flange`, `power_bus`, and `io_panel` datum ports.
- **6-Axis Serial Arm**: `machinekit:robot-arm` (`armClass = "serial"`, `reachMm = 900`, `payloadKg = 10`, `inverted = false`) bolted flush to `pedestal.top_flange`.
- **Electric Parallel Gripper**: `machinekit:gripper` (`actuation = "electric"`, `strokeMm = 60`, `openingMm = 30`, `gripForceN = 200`) mounted at the exact analytical forward-kinematics `flange` pose `(214.806, 0, 1558.506)` mm, `pitch = 90deg`.
- **Services & BOM**: 400V servo power umbilical, controller-to-wrist tool-IO bus, 24V electric gripper power, 6-axis robot controller cabinet, 10-inch teach pendant, dress-pack kit, and M16 floor anchors.

## Promoted Ports

- `base` (`pedestal.floor_mount`)
- `flange` (`arm.flange`)
- `tcp` (`gripper.tcp`)
- `power_in` (`pedestal.power_bus`)

## Files

- `materia.project.hxon` — project manifest linking the assembly and robot pedestal part.
- `robot-arm.assembly.hxon` — fixed-grammar ADR-006 assembly with exact FK mating poses, connections, BOM items, and promoted ports.
- `parts/robot-pedestal.part.hxon` — self-describing parametric `.part.hxon` welded steel pedestal.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
