# Casa Pátio · Wall framing for quotation

**Quote W1 alongside R2.** W1 keeps the R2 sections and finishes and removes 293.92 kg of wall steel. The provisional saving is €1,165.72, leaving €15,555.43 above the €110,000 finished-house target. The original wet core and R2 gable specification are common to this comparison. R2 remains the reference pending design review.

[Try supplier rates](examples/housing-walls.html) · [Quantities and costs](examples/housing-walls.csv) · [Blank counts by profile and cut length](examples/housing-wall-blanks.csv)

| Editable model | Exterior framing | Wall steel | Wall package | Finished house | Funding estimate |
| --- | --- | ---: | ---: | ---: | ---: |
| [R2](examples/housing-t2-r2.hxon) | C150/U153 at 400 mm | 1,820.96 kg | €31,788.22 | €126,721.15 | €171,095.56 |
| [W1](examples/housing-t2-w1.hxon) | C150/U153 at 600 mm | 1,527.04 kg | €30,682.75 | €125,555.43 | €169,754.98 |
| [W2](examples/housing-t2-w2.hxon) | W1 with four reinforced windows | 1,592.25 kg | €30,927.01 | €125,813.06 | €170,051.26 |
| [W3](examples/housing-t2-w3.hxon) | C90/U93 at 600 mm | 1,252.44 kg | €31,062.79 | €126,103.19 | €170,384.91 |

The [cost model](HOUSING-COSTS.md) assumes team assembly of machined profiles. The wall subtotal includes PT02, PT16–18, PT31–32 and PT64–65. Stock waste, kit fixings and joinery are counted elsewhere in the house. Fixings remain a lot allowance. The funding figure adds project and site allowances and reserve. Unpaid assembly time is tracked separately.

## Workshop comparison

| Model | Wall pieces | Profiles | Blanks | Machining patterns | Operations | Rivets | Anchors |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| R2 | 251 | 4 | 54 | 98 | 1,460 | 614 | 108 |
| W1 | 213 | 4 | 43 | 87 | 1,308 | 538 | 108 |
| W2 | 227 | 4 | 46 | 93 | 1,436 | 606 | 108 |
| W3 | 209 | 2 | 42 | 83 | 1,292 | 530 | 108 |

- Centres are nominal. End bays and openings adjust the spacing. Partitions remain C90/U93 at 600 mm. W1 reduces the estimated whole-frame workload by 11.84 hours using the piece-count proxy.
- W2 adds 14 pieces, 68 rivets and €257.63 to W1 for W01, W02, W03 and W05. The D02 slider retains its original detail because the doubled-track and cripple clearance check fails at the current sill. Request a separate detail for that opening.
- W3 has 86 C90 blanks at 2,997 mm. Blanks group the profile and length rounded to 0.001 mm. Machining patterns also distinguish holes, notches and forming. Keep individual marks for assembly.
- All options still have two long wall tracks, 10.953 m in R2/W1/W2 and 10.893 m in W3. Confirm rolling, loading, delivery and handling limits. Any splice needs its own design and an updated schedule.

## Why the lightest option costs more than W1

W3 moves 60 mm of thickness from cavity wool to exterior EPS. The steel reference lines stay fixed. Usable area increases from 84.82 to 85.94 m² on the same 90.72 m² grid, and ordered roof panels increase from 111.984 to 112.704 m². This changes both quantities and rates. No thermal equivalence is assumed.

PT64 assumes €86.43/m² for the 140 mm finished EPS system, €15 above PT17. PT65 assumes €11/m² for 80 mm exterior fill, €4 below PT31. These are sensitivity inputs. With the other rates held fixed, W3 catches W1 at about €81.64/m² for PT64. Ask for complete installed system prices including fixings, reveals and base details.

## Design review

Each new model passed the connection audit. W1, W2 and W3 respectively have 817, 831 and 813 total members and 1,874, 1,942 and 1,866 matched fasteners. The IFC service screen found zero potential clashes per model across 141 segments. Each has 54 host crossings for review, 34 electrical devices and 10 circuit groups.

The bath and laundry extracts move to X = 4,000 and 6,500 mm respectively, and the cooker route to Y = 3,450 mm for the revised stud layout. Check the hood connection, sleeves, sealing and all flagged penetrations. W3 also moves the E101 viewport up 3 mm to fit the sheet.

Before selection, obtain engineering checks for site loads, stud capacity, roof bearing alignment, opening details, bracing, anchorage, board support and temporary stability. Check thermal bridges, moisture, acoustics, fire and corrosion protection with the proposed supplier. The comparisons and geometric checks are for review only.

## Reproduce the comparison

Use **Quantities → Compare costs · Pataias** with R2 as the loaded baseline, or run from the Materia root.

```sh
for variant in w1 w2 w3; do
  haxeon/scripts/haxeon run --project framingkit/examples -- --costs \
    --prices archkit/catalogs/pataias-pt.tsv framingkit/examples/housing-t2-r2.hxon \
    "framingkit/examples/housing-t2-$variant.hxon" > "$variant.csv"
done
```
