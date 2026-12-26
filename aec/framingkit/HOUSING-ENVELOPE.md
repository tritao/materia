# Casa Pátio · W1 envelope purchasing study

[Compare offers and inspect sheets](examples/housing-envelope.html) · [Cut schedule](examples/housing-envelope-cuts.csv) · [Editable W1](examples/housing-t2-w1.hxon)

Keep the [W1 wall assembly](HOUSING-WALLS.md) for quotation. Ask the installer for a single cutting batch across walls, with separate stacks by material, thickness and grade. Confirm whether the installed rate already includes offcut reuse. A contractor quoting by net area may retain all the savings.

## W1 cost breakdown

| Scope | Basis | Gross allowance |
| --- | ---: | ---: |
| PT17 completed 80 mm EPS system | 112.87 m² | €8,062.41 |
| PT32 room linings, joints and paint | 224.39 m² | €7,629.38 |
| PT02 wall steel | 1,527.04 kg | €6,047.08 |
| PT16 sheathing, barrier and tapes | 117.56 m² | €4,467.41 |
| PT18 access, reveals, base seals and trims | lot | €2,300.00 |
| PT31 mineral wool | 145.10 m² | €2,176.47 |
| **Wall package** | | **€30,682.75** |

The study preserves the geometry, layer thicknesses, coatings, ceiling and existing IFC and drawings. No credit for deleting wet-area protection, thinning insulation or reducing finish quality. Obtain a written scope for washable finishes, wet-area boards, waterproofing, impact protection and façade details. W1 models a single gypsum product. Split the stock by any required grades before ordering.

## Purchase quantities

| Product | Pieces | By wall, short + long | Pooled, short + long | Reduction |
| --- | ---: | ---: | ---: | ---: |
| Exterior board 12 mm | 154 | 23 + 24 | 1 + 35 | 23.76 m² |
| Gypsum 12.5 mm | 266 | 60 + 36 | 16 + 60 | 40.32 m² |
| **Total** | **420** | **143 sheets** | **112 sheets** | **64.08 m²** |

The short and long sheets measure 1,200 × 2,400 and 1,200 × 3,000 mm. The assumed cutting gap is 3 mm with no edge margin or breakage reserve. Purchased area falls from 455.04 to 390.96 m² for 341.96 m² installed. Confirm availability, long-sheet premiums, access and lifting before selecting. The pooled plan uses 95 long sheets versus 60 by wall.

The schedule uses two independent batches for comparison. Order only one. Within a batch identify sheets by product, material, thickness, group and sheet number. Coordinates are millimetres from a sheet corner with X across its width. Marks link to the model. The diagram shows the length horizontally. Blank rectangles include gable trimming. Use model geometry for final profiles, joint placement and edge support review. The calculation does not validate installation or account for damaged stock.

## What the rates mean

| Editable catalogue | Wall package | Finished house | Saving vs W1 | Funding |
| --- | ---: | ---: | ---: | ---: |
| [W1 baseline](../deliverykit/catalogs/pataias-pt.tsv) | €30,682.75 | €125,555.43 | — | €169,754.98 |
| [E1 pooled boards](examples/housing-envelope-e1.tsv) | €30,196.03 | €125,068.71 | €486.72 | €169,195.26 |
| [E2 pooled boards and EPS target](examples/housing-envelope-e2.tsv) | €29,470.27 | €124,342.95 | €1,212.48 | €168,360.63 |

These are sensitivity tests, with no verified supplier offers. E1 assumes W1 was priced by wall, the team captures all avoided board purchases and both lengths cost the same per square metre. At illustrative prices of €12/m² exterior and €5/m² gypsum, the by-wall split leaves €2,635.73 for remaining exterior work and €6,117.38 for remaining lining work. Replace those residual amounts along with the board prices when actual quotes arrive. Extra sorting, handling and delivery above €486.72 would consume the board saving at these prices.

E2 tests a €65/m² installed EPS offer against €71.43/m² with the same scope. The additional €725.76 is a negotiation target. The remaining gap to €110,000 is €14,342.95. Keep the W1 budget until scope and offers are confirmed.

## Reproduce in Materia

Open W1, use **Quantities → Compare costs · Pataias → Load rates** and load one TSV at a time. Compare exported totals across catalogues. Both columns in one export share the loaded prices. The calculator converts lot and sheet costs into effective W1 net rates and assigns extra logistics to PT16. Recalculate for any other geometry.

From the Materia root, regenerate the schedule and one price scenario with the following commands.

```sh
house=framingkit/examples/housing-t2-w1.hxon
haxeon/scripts/haxeon run --project framingkit/examples -- --wall-boards "$house" > boards.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --costs --prices framingkit/examples/housing-envelope-e1.tsv "$house" > e1.csv
```

The board estimator tries three descending orders (width, height and area) with two cut directions. It keeps orientation fixed and uses the smallest fitting free rectangle. Each sheet can shorten to 2,400 mm if every cut fits. The lowest purchased area wins, then the smaller sheet count. This is a practical estimate with no guarantee of optimality. The interactive report is a snapshot of W1.
