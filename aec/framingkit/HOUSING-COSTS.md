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

The services split preserves the original lot budgets to the cent at baseline. PT51–54 assign provisional variable shares of €35/m to water, €80/m to waste, €20/m to shared containment and €50/m to extraction. PT25, PT26 and PT29 retain the remaining fixed costs. PT71 takes €50 for each of the 33 baseline terminals out of PT26, so moving a template to these lines needs a new PT26 as well. For a single fixed offer set the respective variable rates to zero. Shared electrical routes measure containment, not conductor lengths.

## Plan purchases

A supply catalogue holds suppliers, products with their offers, and a general bill of materials for our houses. Applied to a house model it gives a shopping list, and it compares the materials in the cost lines with real offers. The [example](examples/supplies/supplies.hxon) uses invented suppliers. Keep real offers in private files.

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --shopping "$PWD/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --offers "$PWD/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
```

`--shopping` lists what to buy, part by part. `--offers` compares the parts that name a cost line. Add a date such as `2026-12-24` at the end to repeat an earlier result.

- **Files.** The main file imports the others, so suppliers, each product category and the bill of materials can be separate. References such as `#plasterboard` must exist.
- **Offers.** Enter the price as quoted, for one pack, and the VAT it already includes. Leave `price`, `vat`, `freight` or `duty` out until it is known. `freight` is the whole order to the site without VAT, in the offer's currency.
- **Delivered cost.** Every offer takes the same steps: whole packs, VAT removed, currency converted, freight, duty on goods and freight, then VAT at the direct purchase rate. If `vat` is left out, the full VAT is added to be safe.
- **Best offer.** A current price beats an old one, then the lowest delivered total wins. A price is old after 90 days or without a date. Offers marked `suitable = false` never win. Neither do imports without freight, or without duty from outside the EU.
- **Items.** `amount` is the product units for each unit of `per`, waste included. `per` is any measure in the cost catalogue, such as `lining_m2` or `internal_doors`. Without it the amount is for one house. Say in `basis` what you assumed.
- **Cost lines.** A part with a `cost` ID splits that allowance, in gross euros per unit: `labour`, and `sundries` for screws and other small items. The rest is materials. The contracted column is the same materials supplied by a contractor at 6% VAT, so buying yourself saves money only below it. Set `contract = false` where that rate cannot apply.

Neither report changes the rate catalogue or the house totals.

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
