# Casa Pátio cost comparisons

The [editable house](examples/housing-t2.hxon) is the baseline. The [Portugal rate catalogue](../archkit/catalogs/pataias-pt.tsv) contains 77 gross cost lines and three assumptions. Prices come from the [December feasibility study](examples/housing-budget.html), including its provisional allowances. Confirm actual quotes, tax treatment and site conditions before procurement.

## Compare in Materia

1. Open a copy of the T2 and select **Quantities → Compare costs · Pataias**. The first accepted model becomes the session baseline.
2. Select **Back to plan**, change the house and reopen **Quantities**. The panel compares the accepted geometry with the pinned snapshot. Use **Load baseline** to compare against another saved HXON without replacing the open design. **Replace baseline** pins the current geometry.
3. Choose **Save rate template** to write the default TSV. Edit a copy and select **Load rates**. The same prices apply to both sides. A failed import keeps the previous catalogue.
4. Choose **Export costs** to save quantities, gross line costs and changes in CSV. Negative deltas indicate reductions. Save each design as its own HXON and keep the TSV with the comparison. Baseline selection and imported rates last for the editor session.

The [M3 savings review](HOUSING-M3-SAVINGS.md) covers reduced VAT and possible cuts.

## Price entry

Use the [roof study](HOUSING-ROOFS.md) for panel and accessory rates. If you have a 54-, 63-, 65-, 68-, 69-, 70- or 74-line TSV, save a new template and transfer your offers. Review PT19–21 and PT55–63 together to avoid double counting.

See the [wall study](HOUSING-WALLS.md) for PT17 and PT31 and the new PT64 and PT65 allowances. Transfer rates by ID into the updated template. PT17 now measures only 80 mm EPS and PT31 covers partition fill and 140 mm exterior fill.

PT69 covers the [raft edge](HOUSING-M3-EDGE.md) and is zero for models without edge courses. PT70 covers the [roof rim](HOUSING-M3-ROOF.md) and is zero for roofs without one. PT71 prices each electrical terminal and PT72–74 the telecom network of the [electrical layout](HOUSING-M3-ELECTRICAL.md). PT72–74 are zero for models without telecom. PT66–68 cover the [buried rainwater drains](HOUSING-M3-RAINWATER.md). They are zero for models without a rain run. PT75–77 price the [Z purlin roof](HOUSING-M3-Z-ROOF.md) and are zero for cassette roofs. Its steel is priced fitted, so it does not count in PT03, PT04 or PT11.

Keep the header and first five columns intact. Preserve every ID exactly once. Use UTF-8, tab delimiters and decimal points. Enter gross unit prices in euros, including the applicable tax. Use the basis field for supplier, offer date and inclusions. Replace the three input values in the gross_eur column to change the reserve percentage, unpaid crew hours for the original 1,027 members and hourly time value.

For fixed rows, factor is the quantity. For measured rows, it multiplies the model quantity. For example, PT04 adds 5% of net steel mass for stock loss. The price per kg applies to that extra mass only. PT11 uses 200 hired hours per 1,027 members. This linear proxy ignores connection complexity, crew learning and site access. Replace it with actual productivity data when available.

### Net and ordered steel

**Count stock loss once. Price net steel with PT04, or loss-inclusive steel without it.**

| Lines | Mass priced | Stock loss |
| --- | --- | --- |
| PT02, PT03 | Net wall and cassette roof steel | PT04 adds 5% |
| PT75, PT76 | Net purlins, beams and posts at a fitted rate | None added. PT04 excludes this steel |

The catalogue has no ordered steel line. The bars in the [production study](HOUSING-PRODUCTION.md) include kerf, trim and offcuts, but that mass is for quotation only and never reaches a price. A TSV that points a line at another measure is rejected.

To enter a quote that already includes stock loss, such as a price for whole bars:

1. For PT02 and PT03, divide the line's total steel cost by its net kg and use the result as the rate. The model still multiplies by net kg, so a price per ordered kg would be too low.
2. Set the PT04 factor to 0 if the quote covers all PT02 and PT03 steel. If it covers only part, use 0.05 × (net kg still priced without loss ÷ `steel_kg`).
3. Record the basis in the basis field. The parser cannot tell whether a rate includes loss, so it does not catch a PT04 left in place.
4. Repeat steps 1 and 2 when the steel changes. The converted rate holds only for the model that was quoted.

If a later change prices ordered mass directly, it must leave that steel out of PT04 in the same change. `HousingStockLossTests` fails when a line priced by the kg is added or changes measure.

The services split preserves the original lot budgets to the cent at baseline. PT51–54 assign provisional variable shares of €35/m to water, €80/m to waste, €20/m to shared containment and €50/m to extraction. PT25, PT26 and PT29 retain the remaining fixed costs. PT71 takes €50 for each of the 33 baseline terminals out of PT26, so moving a template to these lines needs a new PT26 as well. For a single fixed offer set the respective variable rates to zero. Shared electrical routes measure containment, not conductor lengths.

## Plan purchases

A [supply catalogue](../../core/supplykit/README.md) holds suppliers, products with their offers, and a general bill of materials. Applied to a house model it gives a shopping list, and it compares the materials in the cost lines with real offers. The [example](../../core/supplykit/examples/supplies.hxon) uses invented suppliers.

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --shopping "$PWD/core/supplykit/examples/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --offers "$PWD/core/supplykit/examples/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
```

`--shipments` takes the same files and compares shared shipments with buying here, for 1, 2, 5 and 10 houses. `--shopping` also takes a catalogue alone, for a list of equipment.

`--shopping` lists what to buy, part by part. `--offers` compares the parts that name a cost line. Add a date such as `2026-12-24` at the end to repeat an earlier result.

An item's `per` is any measure in the cost catalogue, such as `lining_m2`, or one of these counts from the model:

| Measure | Counts |
| --- | --- |
| `window_tilt_and_turn_1200x1200`, `door_sliding_1800x2100`, `internal_door_single_900x2100` | Openings by operation and size in millimetres |
| `fixture_shower`, `fixture_sink`, `fixture_water_heater` and other roles | Furniture with that `role` |
| `device_socket`, `device_switch`, `device_appliance`, `device_outlet`, `device_board`, `device_cabinet`, `device_street_entry`, `device_roof_entry` | Service points with that `device`. Main outlets count as outlets |
| `light_inside`, `light_outside` | Lights in a room, and all others |
| `wall_boxes` | Sockets, switches, appliances and outlets |
| `breaker_16a`, `rcbo_25a` and other ratings | Circuits in a group that shares a residual current switch, and circuits with a combined breaker of their own |
| `residual_switches` | Groups that share a residual current switch |
| `cable_2_5_m` and other sections | Cable along the routes by mm² of copper, without spare |
| `run_water_16_m`, `run_waste_50_m`, `run_electrical_20_m` and other diameters | Pipe, duct and conduit by system and diameter. Conduit inside a hollow skirting is left out |
| `water_outlets`, `water_tees`, `extract_runs` | Hot and cold connections at fixtures, branches in the pipes, and extract ducts |
| `room_living`, `room_bedroom`, `room_bath` and other uses | Rooms with that `use` |
| `wall_base_m` | Length of all walls |
| `wall_height_mm` | Height of the tallest storey, for the `cover` of a board |

The contracted column is the same materials supplied by a contractor at 6% VAT, so buying yourself saves money only below it. Set `contract = false` where that rate cannot apply. Neither report changes the rate catalogue or the house totals.

## What changes with the model

- Frame schedules supply section stock mass, blanks, channel metres, member counts, machining operations, rivets and anchors. Distinct blanks group profile, length at 0.001 mm and strip width. Distinct patterns also consider forming, slopes, brace rise and sorted local operations. These are comparison indicators. Use the fabrication schedule for manufacturing identity.
- The raft uses gross concrete volume. Wall layer pieces include returns. Roof quantities use the sloped area of the metal course. Floor, ceiling and skirting come from the room courses. Window area uses nominal openings. Door and shade costs use counts.
- This catalogue targets the single-storey Casa Pátio layer IDs and cassette roof. Recheck prices and coverage when changing assemblies, material grades, thicknesses or structural systems. The study does not detect every new unpriced feature.
- Self and hired assembly are alternatives. Finished house includes packages 01, either 02 or 03, and 04–08. Per-m² figures divide this amount by the planning grid. Funding adds the terrace and site packages 09–10 before applying the reserve once. Unpaid time appears only in the economic comparison. Land, financing, carport and abnormal site costs remain outside the estimate.

## Reproduce the worked comparison

Run from the Materia repository root. The command accepts either one HXON for a baseline report, or two in baseline and current order. Omit the prices flag to use the embedded rates.

```sh
house=framingkit/examples/housing-t2.hxon
out=$(mktemp -d)
sed 's/width = 1200mm height = 1200mm sill = 1050mm/width = 1000mm height = 1200mm sill = 1050mm/;s/width = 3600mm depth = 2400mm surface/width = 3600mm depth = 1800mm surface/' "$house" > "$out/compact.hxon"
haxeon/scripts/haxeon run --project framingkit/examples -- --costs --prices archkit/catalogs/pataias-pt.tsv "$house" "$out/compact.hxon" > "$out/comparison.csv"
```

The [worked comparison](examples/housing-comparison.csv) changes the four standard windows and reduces terrace depth from 2.4 m to 1.8 m. It is a sensitivity test. Keep the original design pending daylight, access, framing and service review.

| Measure | Baseline | Variant |
| --- | ---: | ---: |
| Standard and privacy window area | 6.12 m² | 5.16 m² |
| Terrace | 8.64 m² | 6.48 m² |
| Steel | 3,329.97 kg | 3,332.10 kg |
| Members | 1,027 | 1,022 |
| Machining operations | 7,260 | 7,240 |
| Self-assembled finished house | €129,370.22 | €129,020.11 |
| Self-assembly funding | €174,141.99 | €173,205.31 |
| Hired assembly funding | €179,224.99 | €178,252.47 |

The offline budget uses rounded initial quantities. Full model precision raises the baseline finished house by €0.18. Each native line rounds to cents after multiplication.
