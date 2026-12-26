# Gantry Picker

Pure ADR-006 declarative assembly for an overhead belt-driven XYZ pick-and-place gantry with a 4-cup pneumatic vacuum suction end-effector (`machinekit:vacuum-head`).

## Files

- `materia.project.hxon` — document project manifest
- `gantry-picker.assembly.hxon` — fixed-grammar ADR-006 assembly composing `machinekit:extrusion-frame` (`4040`, `1000 x 800 x 600 mm`), Y/X/Z belt-driven `machinekit:linear-stage` axes, `machinekit:vacuum-head` (`PneumaticFacet` suction array), `parts/vacuum-ejector.part.hxon`, pneumatic vacuum hose + motor power connections, and pneumatic tubing/fittings/spare cup BOM items
- `parts/vacuum-ejector.part.hxon` — self-describing ADR-006 Venturi vacuum ejector manifold part
- `materia.lock.hxon` — deterministic package and occurrence `blueprintSha256` lockfile

## Verification

- Pure-data Host + Wasm-GC configurator gate: `machines/tests/cartesian/haxeon.toml`
- OCCT physical integrity (`BlueprintIntegrityBridge`, zero overlaps, zero floating fixed mates, zero handle leaks): `machines/tests/cartesian/haxeon.integrity.toml`
