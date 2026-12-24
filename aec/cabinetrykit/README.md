# Straight kitchen cabinetry

An HXON `baseRun` inside an independent `partition` installs one row of
600 × 720 × 560 mm base carcasses. Give the run an ID, an offset along the wall,
a cabinet count and a side. Positive means the left side of the normalized
west-to-east or south-to-north baseline. The example uses four cabinets.

The same six part records per cabinet drive selectable 3D panel previews and a
CSV cut list. The carcass, back and plinth blanks use the FreeCAD Cabinetry
defaults and are checked against the captured FreeCAD body plan. The preview uses
rectangular blanks; plinth notches, fronts, countertop, hardware, end treatments and machining are outside
this straight carcass example.

From the Materia root:

```sh
haxeon/scripts/haxeon run --project cabinetrykit/examples --quiet -- > kitchen-cut-list.csv
haxeon/scripts/haxeon run --project app --define archkit_editor -- --project="$PWD/cabinetrykit/examples/kitchen.hxon"
haxeon/scripts/haxeon test --project cabinetrykit
```

For the editor transaction smoke check:

```sh
out=$(mktemp -d)
ARCHKIT_CABINET_TEST_OUTPUT="$out/moved.hxon" REFERENCE_EDITOR_WORKSPACE="$out/workspace.json" \
  haxeon/scripts/haxeon run --project app/tests/archkit -- \
  --snapshot --project="$PWD/cabinetrykit/examples/kitchen.hxon"
```
