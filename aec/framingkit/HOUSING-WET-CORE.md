# Casa Pátio T2 · Shared wet core

Open the [variant](examples/housing-t2-wet-core.hxon) in Materia, choose
**Quantities → Compare costs · Pataias → Load baseline** and select the
[original house](examples/housing-t2.hxon). Both designs retain 84.823 m²
usable space, the 8.64 m² terrace and the same frame and openings.

## What moved

See [sheets A101, M101 and E101](examples/housing-t2-wet-core.pdf).
The sink and dishwasher now occupy the end of the kitchen nearest the bathroom.
The west window gets a longer worktop and the pantry sits beside the fridge.
The hob, bathroom fixtures, washer and hot-water cupboard stay in place.
The bathroom and laundry already share a partition. This option keeps the
hall between the kitchen and bathroom to avoid rebuilding the partitions.

Supply branches rise from the basin connection, run above the hall and drop
into the sink unit. The dishwasher taps the cold drop. Below the raft, kitchen
waste joins the basin branch before the shower and WC junctions. Only the
north outlet remains. The former west outlet is removed. The dishwasher feed
and counter socket exchange routes with their device IDs preserved.

## Cost decision

| Quantity | Original | Shared |
| --- | ---: | ---: |
| Cold water | 23.76 m | 16.41 m |
| Hot water | 21.96 m | 13.71 m |
| Heater to sink along hot pipe | 17.15 m | 13.18 m |
| Waste | 10.62 m | 12.81 m |
| Electrical containment | 137.32 m | 137.32 m |
| Extract | 5.87 m | 5.87 m |
| Self-assembled finished house | €129,370.22 | €128,999.49 |
| Self-assembly funding with 15% reserve | €174,141.99 | €173,715.65 |
| Hired frame funding with 15% reserve | €179,224.99 | €178,798.65 |

The [comparison](examples/housing-wet-core-comparison.csv) applies the
[Portugal catalogue](../deliverykit/catalogs/pataias-pt.tsv) to both designs.
PT51 saves €546.00 in supply runs at €35/m. PT52 adds €175.27 of drainage at
€80/m. The resulting €370.73 saving is provisional. The model holds kitchen
and external work allowances flat. The counter module grows from 900 to
1,400 mm. If that and any plumbing extras together cost over €370.73 more
than the credit for eliminating the west connection, the saving disappears.

Keep both options for quotation. Ask the plumber to compare the two outlet
arrangements with actual invert levels, access for cleaning, venting, branch
sizing and pressure at simultaneous demand. Confirm support and maintenance
access above the hall, insulation and cupboard clearances. Check the west
window, worktop height, pantry door and dishwasher opening with the kitchen
supplier. Site and utility conditions remain unknown.

## Verification and reproduction

The cut list, machining, material takeoff and connection audit match the
original steel issue byte for byte. The audit covers 1,027 members and 2,286
matched fasteners. The coordination model reuses that building IFC with
updated service solids. The editable furniture layout appears on the sheets.
The envelope screen flags no potential clashes. Review the 54 host crossings
including the relocated kitchen raft sleeve. No automatic cuts are made.
The screen does not validate plumbing performance, appliance clearances,
reinforcement or installation tolerances.

Run the [pilot export steps](HOUSING-PILOT.md#first-checks-completed) with
`house=framingkit/examples/housing-t2-wet-core.hxon` and a new output directory.
Generate the cost report from the Materia repository root.

```sh
haxeon/scripts/haxeon run --project framingkit/examples -- --costs \
  --prices archkit/catalogs/pataias-pt.tsv framingkit/examples/housing-t2.hxon \
  framingkit/examples/housing-t2-wet-core.hxon > comparison.csv
```
