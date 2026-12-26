# BT30 Mineral-Cast Bench Mill

ADR-006 pure-data industrial CNC bench mill composed in the fixed HXON assembly grammar (`bench-mill.assembly.hxon`).

## Architecture

- **Monolithic Mineral-Cast Base** (`parts/mineral-cast-base.part.hxon`): self-describing parametric epoxy-granite bed and rear column casting with datum mounting and service ports.
- **3-Axis Ballscrew Motion System**: `machinekit:linear-stage` Y-axis (220 mm, 60 mm servo), X-axis (360 mm, 60 mm servo), and vertical Z-axis (260 mm, 80 mm servo).
- **Spindle Head**: `machinekit:mill-head` BT30 cartridge spindle (2200 W, 12,000 RPM, 120 mm quill travel, pneumatic power drawbar).
- **Safety Enclosure**: `machinekit:enclosure` 4040 modular guard enclosure (1400 x 1200 x 1900 mm) with interlocked front door, fume collar, and completely open interior around the mill.
- **Services & BOM**: VFD spindle power, axis servo power, pneumatic air-blast/drawbar supply, flood coolant loop, BT30 ER32 toolholders & pull studs, automatic way-oil pump, and consumables.

## Files

- `materia.project.hxon` — project manifest linking the assembly and mineral-cast base part.
- `bench-mill.assembly.hxon` — fixed-grammar ADR-006 assembly with exact mating poses, service connections, and BOM items.
- `parts/mineral-cast-base.part.hxon` — self-describing parametric `.part.hxon` base casting.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
