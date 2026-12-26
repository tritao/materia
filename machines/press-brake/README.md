# Hydraulic Servo Press Brake

ADR-006 pure-data sheet-metal press brake composed in the fixed HXON assembly grammar (`press-brake.assembly.hxon`).

## Architecture

- **Hydraulic Press Brake Ram** (`machinekit:press-ram`): 1250 mm bending width, 35 t capacity (343.2 kN), 140 mm stroke, V16 lower die opening, C-frame cheeks, synchronized twin proportional cylinders, and rear `backgauge_mount` face.
- **2-Axis CNC Backgauge**: `machinekit:linear-stage` X-axis (300 mm depth travel, 60 mm servo) bolted directly to `press_ram.backgauge_mount`, carrying a vertical R-axis `machinekit:linear-stage` (140 mm elevation travel, NEMA23).
- **Backgauge Finger Stop** (`parts/backgauge-finger.part.hxon`): self-describing parametric 4140 stepped finger stop mounted on the R-axis carriage.
- **Control Console & Safety**: side-mounted `machinekit:enclosure` housing hydraulic pump feeder, servo drives, and laser light-curtain safety loop.
- **Services & BOM**: proportional hydraulic pressure line, 3-phase mains & backgauge servo cables, Cat4 light-curtain interlock loop, segmented gooseneck punch & V-die tooling sets, and ISO VG46 hydraulic oil.

## Files

- `materia.project.hxon` — project manifest linking the assembly and backgauge finger part.
- `press-brake.assembly.hxon` — fixed-grammar ADR-006 assembly with exact mating poses, service connections, and BOM items.
- `parts/backgauge-finger.part.hxon` — self-describing parametric `.part.hxon` finger stop.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
