# Casa Pátio · Kitchen and bathroom

[Compare the plans and installed offers](examples/housing-kitchen.html) · [Measured summary](examples/housing-kitchen.csv) · [K2 sheet placements](examples/housing-kitchen-cuts.csv) · [Portuguese enquiry draft](PATAIAS-COZINHA.md)

**Quote K2 alongside K1.** Both place the dishwasher and sink on the return nearest the bathroom, leaving the west kitchen window over prep space. They share the basin supply branches and use a single north waste outlet. The comparison starts from W1, including its 600 mm wall centres, panel gable roof and revised extracts. The [earlier shared wet core](HOUSING-WET-CORE.md) is already included in K1 and K2. Do not add its saving again.

| Editable model | Worktops | Water supply | Waste | Finished house | Change vs W1 |
| --- | ---: | ---: | ---: | ---: | ---: |
| [W1](examples/housing-t2-w1.hxon) | 2,650 + 2,100 mm | 45.72 m | 10.62 m | €125,555.43 | — |
| [K1 shared services](examples/housing-t2-k1.hxon) | 2,650 + 2,600 mm | 30.12 m | 12.81 m | €125,184.70 | −€370.73 |
| [K2 modular](examples/housing-t2-k2.hxon) | 2,400 + 2,400 mm | 30.36 m | 12.73 m | €125,179.95 | −€375.48 |

## Choosing between K1 and K2

K1 keeps an 800 mm sink bay, the original 1,000 × 950 mm shower footprint and a 690 × 450 mm basin. Its longer counter adds 500 mm of worktop to W1. K2 moves the cabinets to the finished wall lines and uses four ordinary 600 mm storage bases, a separate 600 mm sink bay, a hob bay, a dishwasher bay and a corner. The pantry and fridge remain separate. The west worktop owns the corner. With 600 mm depth, the two K2 rectangles total 2.88 m² before cutouts. Allow additional stock for joint preparation, scribes, finished edges and any overhang.

K2 uses a 1,000 × 900 mm shower against the northwest bathroom corner and a 600 × 450 mm basin at the west wall. Service offsets keep the bathroom connection coordinates. Confirm outlet locations with actual products. The shower reaches the W04 window wall. Review privacy, reveal waterproofing, screen fixings and cleaning access. Check door movement, WC access, fridge ventilation and the working space between hob and sink with the proposed appliances. The plan rectangles represent space reservations.

For long-term rental, request replaceable standard fronts, accessible hinges and drawer runners, sealed sink and hob cut edges, a removable plinth, replaceable traps and accessible shut-offs. Ask for the same wet-area waterproofing scope and warranty in both offers. No reduction in waterproofing or wall tile allowance is assumed.

## Costs

The four fixed scopes total €13,040. PT39 allows €5,500 for cabinets, worktops, sink and taps. PT40 allows €3,000 for appliances and washer. PT42 allows €3,100 for bathroom and laundry fittings. PT37 allows €1,440 for 20 m² of waterproofing and wall tile. The interactive report accepts gross installed totals and exports effective rates for the selected layout. Export each offer separately because Materia applies a loaded catalogue to both models.

K2 saves €537.60 on water and €6.55 on the cooker duct, offset by €168.67 more waste pipe. Electrical containment length stays unchanged. K2 beats K1 by just €4.75 before supplier differences. A premium above €375.48 relative to W1 would consume the entire modelled advantage. The cost study excludes other provisional discounts, additional fees, reserve and terrace. No supplier offer has been received.

## CabinetryKit scope

The standard cut list uses the same CabinetryKit part generator as hosted base runs. K2 includes f102, f106, f108 and f132. Each 600 × 720 × 560 mm carcass uses two sides, a top, bottom, back and plinth rail. The cutting study fits the 20 thick pieces on two assumed 2,750 × 1,220 × 18 mm sheets and the four backs on one 2,440 × 1,220 × 6 mm sheet. It allows a 10 mm perimeter and 3 mm between blanks. Backs and rails turn through 90 degrees. Confirm stock, grain, edging and cut allowances before machining. P on the diagram means plinth rail.

The counts only cover plain storage units. Sink, hob and corner construction, pantry, appliance openings, fronts, hardware, fixings, moisture details, plinth notches and worktop machining need separate drawings and quotes. The housing takeoff uses Casa Pátio fixture IDs. A broken or misaligned L-shaped run raises a review flag in the cost measures and prevents the fitout CSV export.

## Review package

The frame audits match W1 with 817 members and 1,874 matched fasteners. The coordinated IFCs use the W1 frame export and the revised service schedules. Each has 136 service segments, 34 electrical devices, 10 circuits, zero potential clashes in the screen and 54 crossings for review. Review waste falls, sleeves, pipe access and service penetrations. The IFCs cover framing and services. Use the HXON, A101, M101, E101 and CSVs for fixture footprints and cabinet blanks.

Run from the Materia root to reproduce the K2 quantities.

```sh
house=framingkit/examples/housing-t2-k2.hxon
haxeon/scripts/haxeon run --project framingkit/examples -- --fitout "$house" > fitout.csv
haxeon/scripts/haxeon run --project cabinetrykit/examples -- --housing-cuts "$house" > carcasses.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --costs framingkit/examples/housing-t2-w1.hxon "$house" > comparison.csv
```
