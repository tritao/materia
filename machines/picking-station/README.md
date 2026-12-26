# Robotic Bin-Picking Station

ADR-006 pure-data bin-picking workcell (`picking-station.assembly.hxon`) combining a 3-shelf flow storage rack, a slotted packing bench, a Reach850 collaborative arm with a 4-cup 65 kPa vacuum head at the exact FK flange pose, and a kinematic `prismatic` tote-shuttle stage (`0..250 mm`) verified for collision-free swept clearance via `BlueprintIntegrityBridge.checkSweep`.

## Architecture

- **3-Tier Picking Flow Rack**: `machinekit:worktable` (`kind = "rack"`, `shelfCount = 3`, `1200 x 500 x 1500 mm`) positioned at `(0, 700, 0)` mm behind the packing bench.
- **Slotted Packing Bench**: `machinekit:worktable` (`kind = "slotted"`, `1400 x 800 x 850 mm`) at `(0, 0, 0)` mm.
- **Reach850 Collaborative Arm + 4-Cup Vacuum Head**: `machinekit:robot-arm` (`cobot`, `850 mm`, `5 kg`) mounted at `(-420, 150, 850)` mm with `machinekit:vacuum-head` (`cupCount = 4`, `cupDiameterMm = 30 mm`, `vacuumKpa = 65 kPa`) mounted flush at the exact analytical FK flange pose `(47.959, 150, 1230.396)` mm.
- **Kinematic Prismatic Tote Shuttle**: `machinekit:linear-stage` (`travel = 250 mm`, `drive = "belt"`, `series = "nema23"`) bolted to the front of the bench carrying `parts/picking-tote.part.hxon` via a `prismatic` mate (`#j_tote_shuttle`, `axis = "x"`, `min = 0mm`, `max = 250mm`, `value = 0mm`, `home = 0mm`). Swept clearance across the full `250 mm` stroke is verified with zero collisions.
- **Services & BOM**: 48V cobot & shuttle motor power, 65 kPa vacuum supply line, shuttle indexing IO, ESD rack totes, RGB-D overhead vision bar, picking cell controller, and multi-stage Venturi vacuum ejector.

## Files

- `materia.project.hxon` — project manifest linking the picking station assembly and picking tote part.
- `picking-station.assembly.hxon` — fixed-grammar ADR-006 assembly with exact FK poses, kinematic prismatic mate, connections, BOM items, and promoted ports.
- `parts/picking-tote.part.hxon` — self-describing parametric ESD picking tote `.part.hxon`.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
