# CoreXY Gantry

Pure ADR-006 declarative assembly for a high-speed CoreXY belt-driven XY gantry (`350 x 350 mm`) with a vertical Z-axis linear stage on a `3030` extrusion cube frame.

## Files

- `materia.project.hxon` — document project manifest
- `corexy.assembly.hxon` — fixed-grammar ADR-006 assembly composing `machinekit:extrusion-frame` (`3030`, `460 x 460 x 420 mm`), `machinekit:belt-drive` via shared `#v_corexy` variant (`GT2-6`, 20T pulleys), vertical Z `machinekit:linear-stage`, motor A/B electrical power harnesses, and GT2 timing belt + pulley BOM items
- `materia.lock.hxon` — deterministic package and occurrence `blueprintSha256` lockfile

## Verification

- Pure-data Host + Wasm-GC configurator gate: `machines/tests/cartesian/haxeon.toml`
- OCCT physical integrity (`BlueprintIntegrityBridge`, zero overlaps, zero floating fixed mates, zero handle leaks): `machines/tests/cartesian/haxeon.integrity.toml`
