# Multi-Machine CNC Tending Cell

ADR-006 pure-data multi-machine CNC tending workcell (`machine-tending.assembly.hxon`) combining cross-machine `.assembly.hxon` sub-assembly composition (`machines/robot-arm/robot-arm.assembly.hxon` wrapped via `ComponentAssembly.asDescriptor`), a BT30 2.2 kW CNC milling station, a slotted parts infeed table, a 4040 safety enclosure, and a kinematic `prismatic` billet tending drawer (`0..200 mm`) verified via `BlueprintIntegrityBridge.checkSweep`.

## Architecture

- **Tending Cell Safety Enclosure**: `machinekit:enclosure` (`2600 x 1800 x 2200 mm`, `4040` series, safety interlock door + 125 mm roof extraction collar).
- **6-Axis Industrial Robot Arm Sub-Assembly**: reuses `machines/robot-arm/robot-arm.assembly.hxon` registered as `machines.robot-arm@1.0.0` via `ComponentAssembly.asDescriptor` (welded steel pedestal + `serial` 900 mm / 10 kg robot arm + `electric` 60 mm 2-jaw gripper), rolling up all 7 sub-assembly BOM lines automatically into the workcell BOM.
- **CNC Milling Station**: `parts/cnc-column-base.part.hxon` (GG25 cast-iron bed & rear vertical column) carrying `machinekit:mill-head` (`BT30`, `2200 W`, `12000 RPM`, pneumatic power drawbar) bolted flush to `cnc_base.head_mount` at `(720, 180, 1160)` mm (`yaw = 180deg`).
- **Slotted Parts Infeed Table & Kinematic Prismatic Drawer**: `machinekit:worktable` (`kind = "slotted"`, `600 x 900 x 800 mm`) supporting `parts/tending-drawer-tray.part.hxon` via a `prismatic` mate (`#j_tending_drawer`, `axis = "y"`, `min = 0mm`, `max = 200mm`, `value = 0mm`, `home = 100mm`), verified collision-free across the entire `200 mm` travel via `BlueprintIntegrityBridge.checkSweep`.
- **Services & BOM**: 400V robot mains, 230V CNC & spindle VFD power, 6.5-bar drawbar & air-blast line, Cat3 PLd safety interlock-IO bus, anodized billet trays, BT30-ER32 toolholders, cell safety PLC, pneumatic CNC vise, mist extractor, plus all rolled-up robot-arm sub-assembly BOM lines.

## Files

- `materia.project.hxon` — project manifest linking the tending cell assembly, CNC column base part, and billet shuttle drawer tray part.
- `machine-tending.assembly.hxon` — fixed-grammar ADR-006 assembly composing the `machines.robot-arm` sub-assembly, CNC mill, enclosure, infeed table, and kinematic prismatic drawer.
- `parts/cnc-column-base.part.hxon` — self-describing parametric cast-iron CNC mill base and column `.part.hxon`.
- `parts/tending-drawer-tray.part.hxon` — self-describing parametric aluminum billet shuttle drawer `.part.hxon`.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
