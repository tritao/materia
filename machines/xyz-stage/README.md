# XYZ Stage

Pure ADR-006 declarative assembly for a benchtop 3-axis Cartesian positioning stage (`200 x 150 x 100 mm` stroke).

## Files

- `materia.project.hxon` — document project manifest
- `xyz-stage.assembly.hxon` — fixed-grammar ADR-006 assembly composing `machinekit:extrusion-frame` (`4040`, `600 x 500 x 400 mm`) with stacked X, Y, and Z `machinekit:linear-stage` (`nema17` ballscrew) modules, motor power bus connections, and limit-switch / cable-chain BOM items
- `materia.lock.hxon` — deterministic package and occurrence `blueprintSha256` lockfile

## Verification

- Pure-data Host + Wasm-GC configurator gate: `machines/tests/cartesian/haxeon.toml`
- OCCT physical integrity (`BlueprintIntegrityBridge`, zero overlaps, zero floating fixed mates, zero handle leaks): `machines/tests/cartesian/haxeon.integrity.toml`
