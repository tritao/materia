# Kitchen cabinetry (`cabinetrykit`)

`cabinetrykit` provides one unified cabinet geometry and CNC panel-blank model
([CabinetModel](src/CabinetModel.hx)) that drives both wall-hosted base runs and
ADR-006 modular kitchen cabinet blueprints:

- **`CabinetModel`** (`CabinetSpec` → `CabinetPlan`): single source of truth for
  carcass gables, bottom/top decks, open-top front/back stretcher rails
  (`sink_base`, `hob_base`), back board, plinth rail / kickplate, adjustable
  shelves, single/double doors, sink/hob cutouts, gross board area (m²), edge
  banding (m), and hardware counts (hinges and shelf pins).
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

## Straight base run in HXON

An HXON `baseRun` inside an independent `partition` installs one row of
600 × 720 × 560 mm base carcasses. Give the run an ID, an offset along the wall,
a cabinet count and a side. Positive means the left side of the normalized
west-to-east or south-to-north baseline. The example uses four cabinets.

From the Materia root:

```sh
haxeon/scripts/haxeon run --project aec/cabinetrykit/examples --quiet -- > kitchen-cut-list.csv
haxeon/scripts/haxeon run --project app -- --project="$PWD/aec/cabinetrykit/examples/kitchen.hxon"
haxeon/scripts/haxeon test --project aec/cabinetrykit/tests
```

To check moving, resizing and turning the run in the editor, on a copy of the
same example and without a window:

```sh
haxeon/scripts/haxeon run --project app/tests/usability -- bimCabinetryJourney
```
