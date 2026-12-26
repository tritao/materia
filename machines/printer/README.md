# Enclosed CoreXY 3D Printer

ADR-006 fixed-grammar HXON port of the enclosed CoreXY 3D printer.

## Composition

- **Enclosure (`#enclosure`)**: `machinekit:enclosure` (3030 series, 600 × 660 × 850 mm, safety door interlock + 125 mm roof fume extraction collar).
- **Motion Frame (`#frame`)**: `machinekit:extrusion-frame` (2020 series, 540 × 600 × 560 mm, cross-braced) seated flush inside the enclosure interior perimeter at `z = 0`.
- **CoreXY XY Gantry (`#gantry`)**: `machinekit:belt-drive` (`GT2-6`, 20T pulleys, 430 × 350 mm travel) mounted on top of the frame at `z = 560 mm`.
- **Z Axis (`#z_stage`)**: `machinekit:linear-stage` (300 mm ballscrew NEMA 17 stage mounted vertically against the rear inner rail at `y = 280 mm`).
- **Heated Print Bed (`#print_bed`)**: Self-describing `parts/print-bed.part.hxon` (350 × 350 × 12 mm MIC-6 aluminium plate with `rear_mount`, `build_surface`, and `heater_power` ports) cantilevered from the Z carriage.
- **Services & Consumables**: Motor A/B/Z + heated bed/extruder power connections, Capricorn PTFE guide tube, nozzle kit, and PEI spring-steel sheet.

## Files

- `materia.project.hxon` — Project manifest linking `printer.assembly.hxon` and `parts/print-bed.part.hxon`.
- `printer.assembly.hxon` — Fixed-grammar ADR-006 machine assembly.
- `parts/print-bed.part.hxon` — Self-describing parametric build plate.
- `materia.lock.hxon` — Deterministic component & blueprint SHA-256 lockfile.
