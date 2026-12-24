# Casa Pátio · M3-E01 roof drainage

[Editable house](examples/housing-t2-m3.hxon) · [Sizes and clearances](examples/housing-m3-f01-rainwater.csv) · [Quantities and costs](examples/housing-m3-g01-costs.csv) · [Exterior floors](HOUSING-M3-OUTDOORS.md)

Both gutters now drain through open gullies into one buried line on the west side. The line ends at a chamber near the southwest corner. **The final outfall is open** because no plot has been selected. Levels below include the lower ground and narrower raft from [M3-F01](HOUSING-M3-EDGE.md).

## What changed

| Item | M3-D01 | M3-E01 |
| --- | --- | --- |
| Gutters | 140 × 90 mm, 93% used | 150 × 100 mm, 72% used |
| Gap from finished wall to downpipe | 25 mm | 100 mm |
| Downpipe discharge | 100 mm above the raft edge | Open gully with its rim at finished ground |
| Below ground | None | 13.90 m of Ø110 pipe, two gullies, two access chambers |

The old downpipes ended on the raft edge, so roof water landed at the base of the wall. A straight drop from there would also have cut into the raft. The wider gap leaves 102 mm between the buried pipe and the finished raft edge. It needs longer brackets fixed through the external insulation.

| Point | X | Y | Pipe axis Z |
| --- | ---: | ---: | ---: |
| South gully | 176 | −315 | −569 |
| North gully | 176 | 8715 | −505 |
| Northwest chamber | −1000 | 9400 | −519 |
| Southwest chamber | −1000 | −1000 | −623 |

Dimensions are in mm from the raft top. Finished ground is at −150. The drains have at least 300 mm of cover. They run below the raft base at −480 but stay outside a 45° line from its edge, by 26 mm at the closest point. Sheet M102 shows the route.

## Basis

- Rain is 104.93 mm/h, from 259.26 × 5^−0.562. This is region A of [Decreto Regulamentar 23/95](https://files.diariodarepublica.pt/1s/1995/08/194b00/52845319.pdf), Annex IX, for the five-year return and five-minute duration in Art. 210. Art. 211 sets the roof runoff coefficient to 1.
- Each eave collects 54.80 m² in plan including the gutter, or 1.60 l/s.
- Gutter water is limited to 0.7 of the depth (Art. 227). Capacity follows the EN 12056-3 equations for level rectangular eaves gutters in [HR Wallingford SR 620](https://eprints.hrwallingford.com/495/1/Manual-roof-drainage-system-HRWallingford-SR620.pdf), including the reduction for length.
- Downpipes use the same manual's one-third-full limit on a 76 mm bore.
- Buried pipes are at least 100 mm with a fall between 5 and 40 mm/m (Arts. 246 and 247). The capacity assumes a 103.6 mm bore and a coefficient of 80.
- Rainwater stays separate from the foul drains (Art. 198).

The review compares these figures, the clearance to the raft, the soil cover and the trench depth beside the raft. The 300 mm cover is a trial minimum for a garden without vehicles. It does not cover bends, outlet losses, wind-driven rain or blockage. The IFC screen found no clashes among 148 service segments, and the 54 host reviews are unchanged.

## Cost

| Line | Quantity | Allowance |
| --- | ---: | ---: |
| PT66 buried drains at €32/m | 13.90 m | €444.72 |
| PT67 gullies at €95 | 2 | €190.00 |
| PT68 access chambers at €180 | 2 | €360.00 |

The €994.72 total sits with the exterior works, outside the house subtotal. See [M3-G01](HOUSING-M3-ROOF.md#cost) for the current house and funding totals. These rates are placeholders. PT62 still prices the gutter at €30/m, so ask for the 150 × 100 mm size and longer brackets explicitly.

## Before construction

1. Survey the ground and choose the outfall. At a 1% fall it must accept water 678 mm below the raft top, or 528 mm below finished ground, plus 10 mm for each metre beyond the southwest chamber.
2. If the water must soak away on the plot, test the soil first. One five-minute design storm brings about 0.96 m³ from the roof. That is not a soakaway size.
3. Confirm finished ground beside both gullies. The rim must stay 150 mm below the raft top and drain away from the wall.
4. Ask the gutter supplier for a front edge lower than the back, so that a blocked gutter spills outwards. The model draws both at the same height.
5. Check pipe cover beside the house, especially if vehicles may cross it. Confirm trench support next to the raft with the engineer.

## Reproduce

Run from the Materia root with Python 3.11 or later, IfcOpenShell and NumPy.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
out=$(mktemp -d)
for report in rainwater costs services electrical; do
  haxeon/scripts/haxeon run --project aec/framingkit/examples -- --"$report" "$house" > "$out/$report.csv"
done
haxeon/scripts/haxeon run --project aec/archkit/ifc -- "$house" "$out/frame.ifc"
haxeon/scripts/haxeon run --project aec/archkit/examples -- "$house" "$out/M102.pdf" af208
zones=aec/framingkit/examples/housing-m3-zones.csv
python3 aec/archkit/ifc/tools/coordinate_services.py "$out/frame.ifc" "$out/services.csv" "$out/coordination" --electrical "$out/electrical.csv" --zones "$zones"
python3 aec/archkit/ifc/tests/fixtures/verify_housing_services.py "$out/coordination/housing-services.ifc" "$out/services.csv" "$out/electrical.csv" "$zones"
```
