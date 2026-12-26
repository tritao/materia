# Casa Pátio · Roof options for quotation

Use the [interactive price comparison](examples/housing-roofs.html) or the
[measured quantities and cost summary](examples/housing-roofs.csv). All options
start from the original kitchen and service layout. The wet-core saving has
not been applied. The planning grid, terrace, 160 mm ceiling insulation and
interior floor areas are unchanged.

| Editable model | Form / pitch | Nominal row centres | Roof steel | Roof package | Finished house¹ |
| --- | --- | ---: | ---: | ---: | ---: |
| [R0 original](examples/housing-t2.hxon) | Gable 20% | 600 mm | 1,509 kg | €16,387 | €129,370 |
| [R1 repeated](examples/housing-t2-r1.hxon) | Gable 20% | 850 mm | 1,147 kg | €14,848 | €127,757 |
| [R2 panel](examples/housing-t2-r2.hxon) | Gable 20% | 850 mm | 1,147 kg | €13,812 | €126,721 |
| [R3 mono](examples/housing-t2-r3.hxon) | Mono 10% | 850 mm | 1,006 kg | €12,687 | €127,371 |

¹ Team assembles the steel. Finished house excludes terrace, site allowances,
professional fees and reserve. The roof package sums roof steel PT03,
cover PT19–20, accessory balance PT21 and PT55–63. General freight, steel
assembly, fixings for the frame and setup remain in the house budget.
See the [cost method](HOUSING-COSTS.md).

## Decision

Seek quotes for R2 and R1 together. R2 saves €2,649.07 against R0 on the
finished house and €1,035.67 against R1. At €9.60 per net m² for installation
including panel fixings, the break-even panel supply price is approximately
€51.25 per ordered m². Reprice the extra handling, closures and fasteners
before selecting. R3 saves a further €1,125.23 on the roof package versus R2,
but the taller walls and associated finishes make the house €649.81 more
expensive. R3 also drains to one gutter and one downpipe in the model.

R1 reduces the repeated Warren lattice rows from eight to six per slope.
The joist layout runs parallel to the eaves. The chords remain 11.549 m long.
R2 reuses that frame. R3 has eleven rows on one face and no ridge connection.
The nominal spacing is an editable study parameter. The terminal bays adjust
to the support geometry. Neither connection counts nor cost savings establish
capacity. Before proceeding, have a structural engineer check spans, bearings,
deflection, restraint, uplift, bracing, anchorage, site loads and temporary
works. In particular, check the R1 deck at the wider spacing and the loss of
deck restraint under R2 and R3. Obtain supplier details for fixings, coatings
and wind zones. Review acoustics, condensation, ventilation, thermal bridges,
fire performance, ridge and flashing details and rainwater sizing.

## Panel schedule

The catalogue follows the [Alaço C5-1000 data sheet, 6 December 2024](https://alaco.pt/storage/uploads/base/ficheiros/6752b36dd125e851137477.pdf).
The selected nominal 80 mm panel uses 1,000 mm effective width and 12 kg/m².
The model represents a single equivalent layer with 150 kg/m³ bulk density.
Ribs, end cuts, closures and individual panel screws are outside the solid
model. Panel counts and cuts are in the separate CSV. Side overlap is already
included in the effective width. Full-length strips avoid end laps here.

| Quantity | R2 | R3 |
| --- | ---: | ---: |
| Slopes × strips | 2 × 12 | 1 × 12 |
| Order length rounded up | 4,666 mm | 9,195 mm |
| Final strip installed width per slope | 549 mm | 549 mm |
| Net area | 107.75 m² | 106.19 m² |
| Order area | 111.98 m² | 110.34 m² |
| Trim and length rounding | 4.23 m² | 4.15 m² |
| Ordered mass | 1,344 kg | 1,324 kg |

X follows the eave from each cassette origin. Upslope distance starts at its
low edge. The two gable faces use opposite local X directions. Assume no
reuse of side strips. Confirm handing, rib position, ridge setback, eave
drip, required factory cuts, transport and lifting before ordering.

The layout library supports 60, 80 and 100 mm C5 options. Match the exact
catalogue material name and layer thickness, and update the equivalent density
when changing panel type. Its default maximum is 20 m. For shorter transport
limits the library accepts a length cap and a 50–250 mm lap. It only splits
over a chord, with the overlap centred on that support. This is a geometric
check. The supplier must confirm lap joints, support width and sealing.

## Reprice or reproduce

Open a variant and use **Quantities → Compare costs · Pataias → Load baseline**.
Select R0. Use **Export roof panel cuts** for R2 or R3. Compare the same
catalogue on both sides. The [updated rates](../deliverykit/catalogs/pataias-pt.tsv)
assume €42/m² gross supply on ordered area and 0.30 h/m² at €32/h on net area.
These are provisional, independent of the product sheet. R0 and R1 keep the
deck and sheet covering rates. The earlier €3,200 accessory allowance is
split between a fixed balance and measured rake, ridge or high edge, gutters
and drops. Roof rivets exclude panel screws. Crew time is still proportional
to total frame member count and excludes roof covering labour.

From the Materia root, for example, run

```sh
house=framingkit/examples/housing-t2-r2.hxon
out=$(mktemp -d)
haxeon/scripts/haxeon run --project framingkit/examples -- --costs --prices archkit/catalogs/pataias-pt.tsv framingkit/examples/housing-t2.hxon "$house" > "$out/comparison.csv"
haxeon/scripts/haxeon run --project framingkit/examples -- --roof-panels "$house" > "$out/panels.csv"
haxeon/scripts/haxeon run --project archkit/examples -- "$house" "$out/sheets.pdf"
haxeon/scripts/haxeon run --project archkit/ifc -- --audit "$house" "$out/audit.csv"
```

The interactive HTML and summary CSV are snapshots of this study. Re-export
native comparisons after geometry or catalogue edits. Follow the [pilot export
steps](HOUSING-PILOT.md#first-checks-completed) for full IFC coordination.
