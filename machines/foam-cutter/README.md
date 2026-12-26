# 4-Axis Hot-Wire Foam Cutter

ADR-006 fixed-grammar HXON port of the 4-axis twin-tower CNC hot-wire foam cutter.

## Composition

- **Base (`#table`)**: `machinekit:worktable` (`slotted`, 1400 × 1400 × 750 mm) resting on `z = 0`.
- **Twin Horizontal Axes (`#stage_x`, `#stage_u`)**: Shared `variant #horiz_axis` of `machinekit:linear-stage` (800 mm belt-driven NEMA 23 stages seated flush on the table top at `z = 750 mm`, `y = ±630 mm`).
- **Twin Vertical Towers (`#tower_y`, `#tower_v`)**: Shared `variant #vert_tower` of `machinekit:linear-stage` (500 mm ballscrew NEMA 17 stages mounted vertically on the X/U carriages with inward-facing carriages at `y = ±608 mm`).
- **Cutting Bow (`#bow`)**: `machinekit:hotwire-bow` (`wireSpanMm = 1144 mm`, `wirePowerW = 160 W`, `wireDiameterMm = 0.35 mm`) mated flush between both tower carriages.
- **Services & Consumables**: Hot-wire heating power bus + 4-axis motor harnesses, NiCr 80/20 wire spools, tension springs, and silicone cable loom.

## Files

- `materia.project.hxon` — Project manifest pointing to `foam-cutter.assembly.hxon`.
- `foam-cutter.assembly.hxon` — Fixed-grammar ADR-006 machine assembly.
- `materia.lock.hxon` — Deterministic component & blueprint SHA-256 lockfile.
