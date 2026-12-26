# Gantry Welder

Pure ADR-006 declarative assembly for an automated MIG gantry welding workcell combining the coded `machinekit.welding.gantry-welder` blueprint (`WeldingFacet` arc torch + wire feed) with a 4040 extrusion worktable frame and floor-standing welding services.

## Files

- `materia.project.hxon` — document project manifest
- `gantry-welder.assembly.hxon` — fixed-grammar ADR-006 assembly composing `machinekit.welding.gantry-welder`, `machinekit:extrusion-frame` (`900 x 600 x 760 mm` worktable), `parts/mig-power-source.part.hxon`, `parts/gas-supply.part.hxon`, shielding gas hose + MIG arc power cable connections, and wire spool / contact tip / nozzle consumable BOM items
- `parts/mig-power-source.part.hxon` — self-describing ADR-006 350A MIG inverter power source enclosure
- `parts/gas-supply.part.hxon` — self-describing ADR-006 50L Ar/CO2 shielding gas cylinder
- `materia.lock.hxon` — deterministic package and occurrence `blueprintSha256` lockfile

## Verification

- Pure-data Host + Wasm-GC configurator gate: `machines/tests/cartesian/haxeon.toml`
- OCCT physical integrity (`BlueprintIntegrityBridge`, zero overlaps, zero floating fixed mates, zero handle leaks): `machines/tests/cartesian/haxeon.integrity.toml`
