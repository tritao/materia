# Casa Pátio · M3-G01 roof edges and condensation

[Editable house](examples/housing-t2-m3.hxon) · [Moisture check](examples/housing-m3-g01-roof-moisture.csv) · [Quantities and costs](examples/housing-m3-g01-costs.csv) · [Raft edge](HOUSING-M3-EDGE.md)

**Treat the loft as part of the heated house.** The roof panel does the insulating, the wall insulation runs up to meet it, and the ceiling keeps only a thin layer of wool.

## What was wrong

The walls stopped at the underside of the roof frame. This left a strip about 300 mm high open to the overhang on all four sides. Outside air could enter the loft, so the insulated panel did little. The 160 mm of ceiling wool kept the loft cold, and the ceiling has no vapour barrier. Closing the edges alone would trap room moisture against a cold steel sheet.

| Panel underside, edges closed | 160 mm wool | 45 mm wool |
| --- | ---: | ---: |
| Coldest month, 10.3 °C outside | 14.6 °C · 88% | 17.1 °C · 75% |
| Freezing night, 0 °C outside | 8.8 °C · **condensation** | 14.0 °C · 83% |
| Roof U-value | 0.13 | 0.20 W/m²K |

Humidity is relative humidity at the steel. The limits are 80% for the monthly mean, to avoid mould, and 100% for short cold spells. With the edges open, only the ceiling counts and the original roof was nearer 0.24 W/m²K. The new roof therefore insulates better than the old one did in practice.

## What changed

- A 12 mm airtight board and 80 mm EPS close the roof edge above every wall, in line with the wall sheathing and EPS. Together they cover 13.07 m² per layer.
- Ceiling wool drops from 160 to 45 mm. It stays mainly to limit sound passing between rooms through the loft.
- The 80 mm panel, steel, soffit, fascia and gutters are unchanged. There is no loft ventilation. Do not add vents.

## Build notes

1. Tape the airtight board to the wall sheathing before the panels go on. Compress a foam strip between the board and the panel.
2. At the gables, cut the board and EPS around the roof chords and seal each one. Check these seals before the soffit closes.
3. At the ridge, fill the joint between the panels with foam. Fit a sealed inner closure under it as well as the outer flashing.
4. Ask the panel supplier for a cut in the inner steel sheet above the rim. Without it the sheet carries cold from the overhang into the loft.
5. Seal the ceiling around lights, pipes and the loft hatch. Discharge every fan outside, never into the loft.
6. Let the screed dry with the windows open before closing the ceiling. Test airtightness while the seals are still reachable.

## Cost

| Line | Before | Now |
| --- | ---: | ---: |
| PT70 rim board, insulation and seals at €60/m² | — | €784.07 |
| House, self-assembled | €124,860.41 | **€125,644.48** |
| Funding including reserve | €170,767.21 | **€171,668.89** |

PT70 is a placeholder. PT33 still prices the ceiling with 160 mm of wool. Ask for the 45 mm price, which should recover part of this cost.

## Basis and limits

- Alcobaça belongs to the Oeste region, with a coldest-month mean of 10.3 °C and 1,165 degree days, in [Despacho 15793-F/2013](https://fenix.ciencias.ulisboa.pt/downloadFile/1126037345801449/Despacho%20(extrato)%2015793-F-2013.pdf). That is winter zone I1. Values are at the 99 m reference altitude.
- The maximum roof U-value in zone I1 is 0.40 W/m²K in [Portaria 138-I/2021](https://diariodarepublica.pt/dr/detalhe/portaria/138-i-2021-166296492). The full energy certificate is a separate check.
- The panel resistance is 3.39 m²K/W from [Alaço's C5-1000 sheet](https://media.adeo.com/media/4588508/media.pdf) of 20 November 2023. Confirm it against the current sheet.
- Rooms are at 20 °C with ordinary household moisture. The model assumes 85% outdoor humidity and a vapour excess of 810 Pa at 0 °C, falling to nil at 20 °C. These are assumptions to confirm with the energy specialist.
- The check is steady and one-dimensional. It leaves out the ridge, rim and panel joints, steel bridging, clear-sky cooling and summer heat. A building physicist should review those junctions before ordering.
- Results depend on working bathroom and kitchen extraction. A tenant who switches it off will raise the humidity.

Sheet A403 in the [review package](HOUSING-M3-PACKAGE.md) shows the eave, ridge and gable at 1:10.

## Reproduce

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
out=$(mktemp -d)
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --roof-moisture "$house" > "$out/moisture.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$house" > "$out/costs.csv"
haxeon/scripts/haxeon run --project aec/archkit/examples -- "$house" "$out/A401.pdf" db4
```
