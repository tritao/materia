# Casa Pátio · M3-D01 exterior floors

[Generate the exterior and installation sections](#reproduce) · [Editable house](examples/housing-t2-m3.hxd) · [Levels](examples/housing-m3-d01-levels.csv) · [Quantities](examples/housing-m3-d01-outdoor-parts.csv) · [Raft checks](examples/housing-m3-d01-deck-raft.csv) · [Costs](examples/housing-m3-d01-costs.csv)

The Pataias study assumes a 2% fall away from both doors. Rain can run off the outer edge. There is no channel at the façade. The ground slider compares a hypothetical elevation with the two edges. It does not change the IFC or simulate runoff.

| Door | Width × run | Fall | Paving at house | Outer edge |
| --- | --- | --- | --- | --- |
| D01 entrance | 1800 × 1500 | 30 | +144 | +114 |
| D02 terrace | 3600 × 2400 | 48 | +144 | +96 |

All dimensions are in mm relative to the raft top. The interior finish is +150. Edit outwardFall as a total drop in each floor record. If the run changes, adjust the drop to retain the slope. Concrete, bedding and paving maintain vertical thicknesses of 180, 30 and 20 mm respectively.

## Threshold and checks

Across the 76 mm separation, the trial detail uses a 6 mm flexible seal and a 70 mm cover supported by a web and ledge on the exterior slab. The high point is +145.52, leaving 4.48 mm to the interior finish. The 1 mm membrane laps 30 mm over the rebated threshold tray. IFC sections show 10.62 mm between cover and tray at the checked locations.

The two exterior assemblies have 14 IFC solids. The raft screen groups the two finish layers together per floor. All 12 bounds checks are clear. The slab edges nearest the house were 50.5 mm beyond the D01 raft. They now clear the finished raft edge by 92.5 mm. All seven opening assemblies remain under review, with 137 parts including 44 brackets.

Before construction, use surveyed ground and approach levels to check edge transitions, subgrade, runoff destination and the secondary tray outlet. Confirm the insulation and waterproofing interfaces, movement, attachment, loads, slip resistance and accessibility with the designer and suppliers. The cover has no approved anchors or machining.

## Allowance

The terrace and landing total 11.34 m² in plan and 2.0412 m³ of concrete. Applying PT44 at €215/m² to the extra 2.70 m² adds €580.50, bringing exterior paving, base and drainage to €2,438.10. The house subtotal stays at €124,588.37. The funding estimate including allowances rises by €667.57 to €169,310.44. The bespoke joint and site discharge still need quotes. The [raft edge](HOUSING-M3-EDGE.md) study has the current totals.

## Reproduce

The IFC export on this branch used the output null checks from `620a6f553` in `LiveModel.hx` and `SlabSolid.hx` during compilation. Those temporary changes were removed after the build. Use a checkout with those checks when rebuilding with the same compiler.

Follow [M3 regeneration](HOUSING-M3.md#regenerate) for the IFC and opening schedule. Use IfcOpenShell, NumPy and Shapely 2 for the sections.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxd"
for report in deck-raft costs installation; do
  "$hx" run --project aec/framingkit/examples -- --"$report" "$house" > "$out/$report.csv"
done
cp "$out/installation.csv" "$out/parts.csv"
python3 aec/archkit/ifc/tools/m3_installation.py "$out" "$out/cuts"
python3 aec/archkit/ifc/tools/m3_outdoors.py "$out/frame.ifc" "$out/outdoors"
```
