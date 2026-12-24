# Casa Pátio · Groundworks and ground floor

[Interactive quote and insulation layouts](examples/housing-ground.html) · [G0 editable model](examples/housing-t2-g0.hxon) · [G1 editable model](examples/housing-t2-g1.hxon) · [Illustrative G1 rates](examples/housing-ground-g1.tsv)

**Keep W1 at €125,555.43 for budgeting.** The current installed allowances give no automatic saving for smaller dig volumes or board orders. W1 retains its 90.72 m² grid, 84.82328 m² net floor, 150 mm build-up and 108 anchors. These studies leave the raft and structural specification unchanged. They exclude the separate envelope and wet-core price scenarios.

## What we are buying

| W1 scope | Quantity | Gross allowance |
| --- | ---: | ---: |
| PT13 setup, welfare, excavation and disposal | lot | €4,300.00 |
| PT14 sub-base, drainage, blinding, formwork and sleeves | lot | €4,200.00 |
| PT15 reinforced raft including placing | 24.5088 m³ | €7,896.49 |
| **Foundation** | | **€16,396.49** |
| PT34 membrane, insulation and screed | 84.82328 m² | €3,308.11 |
| PT35 porcelain, adhesive and laying | 84.82328 m² | €3,901.87 |
| PT36 skirting | 69.4 m | €832.80 |
| **Ground floor** | | **€8,042.78** |
| **Combined** | | **€24,439.27** |

The 180 mm mat covers 98.56 m² and uses 17.7408 m³. A 600 mm wide perimeter thickening drops another 300 mm over 22.56 m², adding 6.768 m³. PT15 uses gross volume. Request concrete, reinforcement, placing and pumping separately against one engineer's schedule. Replace the bundled price when using the split. Every €10/m³ difference changes the estimate by €245.09. Reinforcement tonnage and any reduction require site data and structural design.

## Excavation sensitivity

Both examples add a synthetic flat 13 × 13 m surface at the top of the raft. This is a calculation boundary with placeholder coordinates. The two clearances expand the footprint and edge pits in the terrain model. The drawings use adjusted scales to include the surface.

| Quantity | G0 · 450 mm | G1 · 300 mm |
| --- | ---: | ---: |
| Excavation area | 117.37 m² | 110.92 m² |
| Excavation | 38.0466 m³ | 33.5016 m³ |
| Backfill volume | 13.5378 m³ | 8.9928 m³ |
| Net soil balance | 24.5088 m³ | 24.5088 m³ |

The 4.545 m³ reduction in each operation leaves the net balance unchanged. No disposal credit is assumed. The geometric balance excludes material suitability, bulking, compaction, additional formation for sub-base and blinding, temporary slopes and service trenches. Confirm topography, geotechnical conditions, groundwater, drainage, access, working space and excavation method before choosing a scenario. Neither clearance is a site instruction.

The W1 service schedule and connection audit matched both models byte for byte. The package carries the five W1 waste crossings at the raft top for review. Pipe envelopes are not sleeve sizes. Coordinate the openings with reinforcement, anchors, membrane and drainage details before pouring. See A402 for the section and anchor.svg for a local cut. The terrain itself has no new IFC verification.

## Floor stock

The six rooms resolve to seven rectangular finish areas including a narrow hall connection. Above the membrane the model contains 6.786 m³ of 80 mm insulation, 4.665 m³ of 55 mm screed, 0.339 m³ of 4 mm adhesive and 10 mm porcelain. Quantities exclude waste, laps, threshold infill and upstands.

| Long axis and batch | Boards | Purchased | Unused | Pieces |
| --- | ---: | ---: | ---: | ---: |
| X separate | 129 | 92.88 m² | 8.06 m² | 137 |
| X pooled | 126 | 90.72 m² | 5.90 m² | 137 |
| Y separate | 128 | 92.16 m² | 7.34 m² | 159 |
| Y pooled | 123 | 88.56 m² | 3.74 m² | 159 |

The assumed boards are 1,200 × 600 × 80 mm with a 3 mm cutting gap. Each rectangle starts at its minimum X and Y. Separate batches keep stock per rectangle. Pooling lets the cutter share stock across the whole floor. Select one axis and batch in insulation.csv. Identify a sheet by group and sheet number. Room coordinates are global millimetres. Sheet coordinates and dimensions are local to the board. Swap width and height in plan for Y. Check the 59 mm connecting strip, required joint patterns, board grade and order reserve with the supplier. These are purchasing estimates.

At an example €12/m², Y pooled saves €51.84 against X separate. Against X pooled, Y pooled saves only €25.92 for 22 more pieces. Ask the installer to price both pooled options.

## Price the difference

The calculator starts with zero credits. The test button applies illustrative marginal credits of €20/m³ for excavation and €24/m³ for backfill plus €12/m² of board. Against G0 with X separate, G1 with Y pooled then saves €199.98 on earthworks and €51.84 on insulation. With zero extra labour the combined package becomes €24,187.45 and the house €125,303.61. No supplier offer supports those rates yet.

For complete fixed quotes leave the credits at zero. For variable quotes confirm the baseline includes the original quantities. Enter extra handling once. The calculator converts credits into scenario-specific PT13, PT14 and PT34 prices and assigns extras to PT14. Save one TSV per selection. In Materia load the matching HXON and select **Quantities → Compare costs · Pataias → Load rates**. Both sides of a comparison share prices. Export each rate scenario separately.

## Reproduce from the Materia root

```sh
g0=framingkit/examples/housing-t2-g0.hxon
g1=framingkit/examples/housing-t2-g1.hxon
haxeon/scripts/haxeon run --project framingkit/examples -- --costs "$g0" "$g1" > ground.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --floor-outlines "$g1" > floor.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --floor-insulation "$g1" > insulation.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --costs --prices framingkit/examples/housing-ground-g1.tsv "$g1" > test-credit.csv
```
