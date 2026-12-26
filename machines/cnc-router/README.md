# Desktop CNC Router

Pure ADR-006 declarative assembly for a twin-Y gantry desktop CNC router featuring a shared `variant` for the twin Y axes, a real self-describing `.part.hxon` machined NEMA 23 mounting plate, and a 2.2 kW ER20 water-cooled spindle.

## Files

- `materia.project.hxon` — document project manifest
- `cnc-router.assembly.hxon` — fixed-grammar ADR-006 assembly composing `machinekit:extrusion-frame` (`4040`, `800 x 1000 x 750 mm`), twin Y `machinekit:linear-stage` axes sharing `#v_y_stage`, X and Z `machinekit:linear-stage` modules, `parts/nema-mount-plate.part.hxon`, `machinekit:spindle` (`2200 W`, `ER20`, water-cooled), VFD power + coolant loop + twin-Y stepper bus connections, and drag-chain / ER20 collet set / VFD BOM items
- `parts/nema-mount-plate.part.hxon` — self-describing ADR-006 machined aluminum mounting plate with exported dimensions, pilot recess, counterbored M5 bolt pattern, datum + topology ports, and material/purchasing facets
- `materia.lock.hxon` — deterministic package and occurrence `blueprintSha256` lockfile

## Verification

- Pure-data Host + Wasm-GC configurator gate: `machines/tests/cartesian/haxeon.toml`
- OCCT physical integrity (`BlueprintIntegrityBridge`, zero overlaps, zero floating fixed mates, zero handle leaks): `machines/tests/cartesian/haxeon.integrity.toml`
