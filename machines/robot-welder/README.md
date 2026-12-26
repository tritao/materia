# 6-Axis MIG Robot Welding Cell

ADR-006 pure-data 6-axis MIG robotic welding workcell (`robot-welder.assembly.hxon`) demonstrating multi-level `.assembly.hxon` sub-assembly composition (`ComponentAssembly.asDescriptor`), an open-interior 4040 fume enclosure, a grounded steel welding table with `WeldingFacet.workReturn`, and a self-describing MIG torch EOAT.

## Architecture

- **Welding Safety & Fume Enclosure**: `machinekit:enclosure` (`2200 x 1600 x 2100 mm`, `4040` series, safety interlock door + 125 mm roof fume extraction collar) with a 100% clear interior volume.
- **6-Axis MIG Welding Robot Sub-Assembly** (`parts/welding-robot-unit.assembly.hxon`): registered via `ComponentAssembly.asDescriptor` (`machines.robot-welder.welding-robot-unit@1.0.0`), composing:
  - `parts/welder-pedestal.part.hxon` — welded S355 steel pedestal (700 mm height, power/welding/gas/IO bulkheads).
  - `machinekit:robot-arm` — 6-axis serial welding arm (`900 mm` reach, `10 kg` payload, `j2 = 20deg`, `j3 = 85deg`, `j5 = 75deg`, downward tool flange at `(495.486, 0, 1102.772)` mm).
  - `parts/mig-torch-eoat.part.hxon` — self-describing 350A MIG torch EOAT (`machinekit.welding` + `machinekit.purchasing` facets) bolted flush at the exact analytical FK flange pose (`pitch = 180deg`).
- **Grounded Steel Welding Table**: `machinekit:worktable` (`kind = "weld"`, `1000 x 800 x 800 mm`, `WeldingFacet.workReturn` + Dinse-50 ground lug) positioned beneath the torch workspace.
- **Services & Consumables BOM**: 400V mains power, 500A work-return loop, Ar/CO2 shielding gas feed, 125 mm fume exhaust duct, safety interlock harness, ER70S-6 wire spools, CuCrZr contact tips, Ar/CO2 gas cylinder, 350A MIG inverter power source, and HEPA fume extractor (plus rolled-up sub-assembly BOM lines).

## Files

- `materia.project.hxon` — project manifest linking the root workcell assembly, welding robot sub-assembly, pedestal part, and MIG torch EOAT part.
- `robot-welder.assembly.hxon` — top-level workcell assembly composing the sub-assembly, weld table, and safety enclosure.
- `parts/welding-robot-unit.assembly.hxon` — reusable 6-axis MIG welding robot sub-assembly.
- `parts/welder-pedestal.part.hxon` — self-describing welded steel pedestal `.part.hxon`.
- `parts/mig-torch-eoat.part.hxon` — self-describing 350A MIG welding torch EOAT `.part.hxon`.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
