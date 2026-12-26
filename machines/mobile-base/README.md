# Differential-Drive Mobile Robot

ADR-006 fixed-grammar HXON port of the differential-drive autonomous mobile robot base.

## Composition

- **Chassis (`#chassis`)**: `machinekit:mobile-chassis` (700 × 520 mm, 160 mm hub-motor traction wheels, front/rear swivel casters, 48 V / 600 Wh LiFePO4 bay, 40 kg rated payload, `top_deck` at `z = 176 mm`).
- **Equipment & Sensor Deck (`#sensor_deck`)**: Self-describing `parts/sensor-deck.part.hxon` (660 × 480 × 12 mm machined 6061-T6 deck plate exposing `bottom_mount`, `top_mount`, `charge_bus`, `cabinet_bus`, and forward `lidar_mount` ports).
- **Payload Mast (`#payload_frame`)**: `machinekit:extrusion-frame` (2020 series, 480 × 400 × 420 mm) offset to the rear (`x = -40 mm`, `z = 188 mm`) leaving an unobstructed forward LiDAR shelf.
- **Services & Consumables**: 48 V Anderson SB50 charger harness, 48 V/24 V traction & payload distribution loom, dual-channel E-stop switch, spare LiFePO4 battery pack, smart dock charger, and planar LiDAR sensor kit.

## Files

- `materia.project.hxon` — Project manifest linking `mobile-base.assembly.hxon` and `parts/sensor-deck.part.hxon`.
- `mobile-base.assembly.hxon` — Fixed-grammar ADR-006 machine assembly.
- `parts/sensor-deck.part.hxon` — Self-describing parametric equipment/sensor deck.
- `materia.lock.hxon` — Deterministic component & blueprint SHA-256 lockfile.
