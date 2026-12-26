# Full-Sheet 1220×2440 Class CNC Router

ADR-006 fixed-grammar HXON port of the full-sheet 1220×2440 class CNC router.

## Composition

- **Heavy Frame (`#frame`)**: `machinekit:extrusion-frame` (4040 series, 1600 × 2600 × 760 mm, `hasLevelingFeet = true`, `hasCrossBrace = true`).
- **Twin Y-Axis Drives (`#y_left`, `#y_right`)**: Shared `variant #y_axis` of `machinekit:linear-stage` (2000 mm belt-driven 80 mm servo stages seated flush on `top_rail_left` / `top_rail_right` at `z = 760 mm`, `x = ±780 mm`).
- **Wide X-Axis Gantry Bridge (`#x_bridge`)**: `machinekit:linear-stage` (1400 mm belt-driven 60 mm servo stage spanning flush across both Y carriages at `z = 842 mm`, rolled forward so the carriage faces `-Y`).
- **Z-Axis Ballscrew Stage (`#z_stage`)**: `machinekit:linear-stage` (250 mm ballscrew NEMA 23 stage seated flush against the X carriage at `y = -31 mm`).
- **Spindle Carriage Plate (`#spindle_plate`)**: Self-describing `parts/spindle-carriage-plate.part.hxon` (120 × 110 × 16 mm machined 6061-T6 plate exposing `z_mount`, `spindle_mount`, `dust_shoe_port`, `dust_duct_out`, and `cabinet_power`).
- **Spindle (`#spindle`)**: `machinekit:spindle` (2200 W, ER20 collet, water-cooled, 24,000 rpm) mated flush to the adapter plate with tool tip at `z = 807 mm` above the cross-braced frame top (`z = 760 mm`).
- **Services & Consumables**: Shielded VFD spindle power cable, closed-loop chiller coolant line, 100 mm dust-shoe extraction hose, drag-chain servo harnesses, EPDM vacuum-table gasket, igus drag chain, MDF spoilboards, and ER20 collet set.

## Files

- `materia.project.hxon` — Project manifest linking `sheet-router.assembly.hxon` and `parts/spindle-carriage-plate.part.hxon`.
- `sheet-router.assembly.hxon` — Fixed-grammar ADR-006 machine assembly.
- `parts/spindle-carriage-plate.part.hxon` — Self-describing parametric Z-carriage spindle plate.
- `materia.lock.hxon` — Deterministic component & blueprint SHA-256 lockfile.
