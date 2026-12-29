# Kitchen cabinetry (`materia-cabinetry`)

`materia-cabinetry` is a pure-data (`host`, `wasm32`, `wasm-gc`) kitchen millwork,
hardware BOM, 2D CNC panel nesting, and cabinetry-vs-MEP coordination kit:

- **`CabinetModel`** (`CabinetSpec` → `CabinetPlan`): single source of truth for
  carcass gables, bottom/top decks, open-top front/back stretcher rails
  (`sink_base`, `hob_base`), back board, plinth rail / kickplate, adjustable
  shelves, single/double doors, sink/hob cutouts, gross board area (m²), edge
  banding (m), and hardware counts.
- **`BaseCabinets`**: wall-hosted straight runs of 600 × 720 × 560 mm frameless
  base carcasses (`parts`, `standardParts`, `cutList`), verified against the
  captured FreeCAD Cabinetry body plan, plus blueprint-to-CNC projection
  (`fromBlueprint`, `fromSpec`, `fromPlan`, `cutListForBlueprints`,
  `boardAreaM2`).
- **`KitchenCabinetBlueprint`** (`cabinetrykit.kitchen-cabinet`): pure-data
  ADR-006 blueprint for `base`, `sink_base`, `hob_base`, `tall`, and `wall_unit`
  modules with typed `std.units.Length` parameters, 3D `FeatureGraph` geometry,
  worktop/MEP ports, `cabinetrykit.cabinetry` + `cabinetrykit.supply` facets,
  and direct CNC extraction (`defaultParams`, `plan`, `panelParts`, `cutList`).
- **`CabinetUnits` & `CabinetHardware`** ([CabinetUnits.hx](src/CabinetUnits.hx)):
  full pure-data millwork builders (`baseCabinet`, `wallCabinet`, `tallCabinet`,
  `countertop`, `fromCabinetPlan`) with 4-edge banding flags, grain direction,
  35 mm hinge cup bores, wall mounting rails, tall appliance niches with rear
  ventilation gaps, validated countertop sink/hob cutouts, and exact hardware
  BOM + edge-banding takeoff grouped by tape thickness (`0.4 mm` vs `2.0 mm`).
- **`PanelNesting`** ([PanelNesting.hx](src/PanelNesting.hx)): deterministic 2D
  guillotine sheet-stock nesting (`SheetBoardSpec.euroStandard` 2800 × 2070 mm,
  `plywoodStandard` 2440 × 1220 mm) grouped by `(material, thicknessMm)` with
  saw kerf, trim margins, optional grain-lock rotation control, utilization and
  waste metrics, plus AutoCAD R12 DXF (`toDxf`, round-trip verified through
  `materia.drawing.dxf.DxfReader.tryRead`) and SVG (`toSvg`) cutting sheets.
- **`CabinetMepAudit`** ([CabinetMepAudit.hx](src/CabinetMepAudit.hx)): pure-data
  coordination audit checking placed base/wall/tall runs and countertops against
  `materia.bim.core.ServiceBox`, `materia.bim.core.ServiceFrame`, and MEP service points
  (trapped sockets behind tall units or below worktops, plumbing/drain points
  hitting vertical gables, service frame collisions, wall cabinets overlapping
  extraction/electrical zones, and `< 450 mm` worktop / `< 650 mm` hob
  overhead clearances).

## Straight base run in HXON

An HXON `baseRun` inside an independent `partition` installs one row of
600 × 720 × 560 mm base carcasses. Give the run an ID, an offset along the wall,
a cabinet count and a side. Positive means the left side of the normalized
west-to-east or south-to-north baseline. The example uses four cabinets.

From the Materia root:

```sh
haxeon/scripts/haxeon run --project aec/cabinetry/examples --quiet -- > kitchen-cut-list.csv
haxeon/scripts/haxeon run --project app -- --project="$PWD/aec/cabinetry/examples/kitchen.hxon"
haxeon/scripts/haxeon test --project aec/cabinetry/tests
haxeon/scripts/haxeon test --project aec/cabinetry/tests --target wasm32
haxeon/scripts/haxeon test --project aec/cabinetry/tests --target wasm-gc
```

To check moving, resizing and turning the run in the editor, on a copy of the
same example and without a window:

```sh
haxeon/scripts/haxeon run --project app/tests/usability -- bimCabinetryJourney
```
