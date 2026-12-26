# Robotic Auto-Feed Screwdriving Cell

ADR-006 pure-data robotic auto-feed screwdriving workcell (`robot-screwdriver.assembly.hxon`) combining a slotted aluminum worktable, a Reach850 collaborative robot arm, an M4 vacuum-nose EC screwdriver head mounted at the exact analytical FK flange pose, and a self-describing vibratory screw feeder bowl.

## Architecture

- **Slotted Fastening Worktable**: `machinekit:worktable` (`kind = "slotted"`, `1400 x 900 x 850 mm`).
- **Reach850 Collaborative Arm**: `machinekit:robot-arm` (`armClass = "cobot"`, `reachMm = 850`, `payloadKg = 5`, `j2 = 20deg`, `j3 = 85deg`, `j5 = 75deg`) bolted flush to `bench.top_surface` at `(-260, 0, 850)` mm.
- **M4 Vacuum-Nose Screwdriver Head**: `machinekit:screwdriver-head` (`screwSize = "M4"`, `maxTorqueNm = 3.5 Nm`, `hasVacuumNose = true`, `strokeMm = 40 mm`) mounted flush at the exact analytical FK flange pose `(207.959, 0, 1230.396)` mm (`pitch = 180deg`), pointing straight down over the fixture zone with `144.4 mm` clearance above the bench.
- **Vibratory Screw Feeder Bowl** (`parts/screw-feeder-bowl.part.hxon`): self-describing parametric 304 stainless steel bowl feeder bolted flush on `bench.top_surface` at `(460, 220, 850)` mm with `screw_out`, `power_in`, and `air_in` ports.
- **Services & BOM**: 48V EC driver power, feeder controller power, 6-bar pneumatic + Venturi vacuum nose line, M4 screw delivery tube, wrist torque-IO harness, M4x12 screw boxes, S2 driver bit packs, EC torque controller, cobot controller, and Venturi vacuum generator.

## Files

- `materia.project.hxon` — project manifest linking the screwdriving cell assembly and vibratory feeder bowl part.
- `robot-screwdriver.assembly.hxon` — fixed-grammar ADR-006 assembly with exact FK mating poses, connections, BOM items, and promoted ports.
- `parts/screw-feeder-bowl.part.hxon` — self-describing parametric vibratory screw feeder `.part.hxon`.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
