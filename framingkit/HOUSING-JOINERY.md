# Casa Pátio · Windows, doors and shading

[Compare installed offers](examples/housing-joinery.html) · [Portuguese enquiry draft](PATAIAS-VAOS-OPCOES.md) · [W1 detail requirements](PATAIAS-VAOS.md)

**Quote W1 and O1 first.** Both retain the tilt setting, four repeated clear windows, the privacy window and the same modelled glass area. Ask for the supplier's stock finish. White is a test colour and carries no assumed discount in the standard catalogue. Keep O3 as a kitchen alternative if the tap conflicts with the inward swing. Obtain the actual tap height and location and a sash sweep before deciding.

| Editable model | Exterior finish and window operation | Window panes | Modelled glass | Test package | Test house |
| --- | --- | ---: | ---: | ---: | ---: |
| [W1](examples/housing-t2-w1.hxd) | Graphite, tilt-and-turn | 5 | 4.438 m² | €9,333 | €125,555.43 |
| [O1](examples/housing-t2-o1.hxd) | White, tilt-and-turn | 5 | 4.438 m² | €8,994 | €125,216.43 |
| [O2](examples/housing-t2-o2.hxd) | White, side-hung casements | 5 | 4.438 m² | €8,814 | €125,036.43 |
| [O3](examples/housing-t2-o3.hxd) | O1 with sliding W02 | 6 | 4.389 m² | €9,068 | €125,290.43 |

## What is already standard

- W01, W02, W03 and W05 are 1,200 mm square. W04 alone uses 600 mm square privacy glazing. All heads align at 2,250 mm above the raft and all windows retain a 20 mm sill with 40 mm projection.
- D03–D06 use the same 900 × 2,100 mm white interior door. The schedule separates D03 from the other three by swing. Confirm handing from the plan. D01 has the same nominal size with a different frame, panel and threshold. D02 stays a 1,800 mm sliding terrace door.
- The three hoods share 600 mm projection and 40 mm model thickness. Quote one section in three lengths totalling 3.9 m and 2.34 m². A hypothetical 4 m blank leaves 100 mm before kerfs and edge trims. Confirm available lengths, support design and sealing. There is no credit for removing shade or reducing coverage.

## How to read the prices

W1 uses PT22 at €525/m² over 6.12 m² of nominal window openings, PT23 at €1,650 per exterior door, PT24 at €320 per hood and PT38 at €465 per interior door. These allowances total €9,333 and give **identical costs for every model**. The comparison above uses explicit test inputs for O1–O3. No supplier prices have been received.

The calculator's test offers assign €721 per repeated white tilt-and-turn window, €676 per large casement, €795 for the kitchen slider and €270 for privacy glazing. They allow €1,250 for D01, €1,950 for D02 and €200 per metre of hood, with interior rates unchanged. The €339 difference from W1 to O1 includes €59 for windows, €100 for exterior doors and €180 for hoods. It cannot be attributed to colour alone. O2 gives up tilt for another €180 in this example. O3 costs €74 more than O1 and loses 0.048661 m² of glass at W02.

Enter complete gross unit prices, then save the price breakdown and a separate Materia TSV for each selected offer. Use **Quantities → Compare costs · Pataias → Load rates** with the corresponding HXD. Export the cost totals separately. Both sides of a single Materia comparison use the same rates. Recalculate the effective rates after any changes to geometry or quantities. The example uses W1 elsewhere with no envelope, groundworks or wet-core credits.

## Review and verification

The figures measure closed window pane faces, excluding the glazed terrace door. Nominal opening area and 24 mm glazing allowance stay constant. Neither determines daylight, ventilation, thermal or solar performance. Request declared product data, confirm the feasibility of a single wide sash, and review access, bedroom ventilation, weather seals, cleaning, replacement hardware and actual site orientation. The IFC check covers closed geometry. Frame colours and hardware choices are specified in the HXD and schedules.

All variants keep the W1 frame. Each connection audit matches 817 members and 1,874 matched fasteners. The review package includes A101 and A501 in each eight-sheet set, individual opening and grouped quotation CSVs, plus the test rates and cost exports. O3 adjusts the A501 window section scale to accommodate the longer type label.

Regenerate both schedules from the Materia root. The grouped report separates hoods and keeps the individual marks for matching against the full schedule.

```sh
house=framingkit/examples/housing-t2-o1.hxd
haxeon/scripts/haxeon run --project framingkit/examples -- --openings "$house" > openings.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --opening-lots "$house" > lots.csv
python3 archkit/ifc/tests/fixtures/verify_housing_openings.py issue.zip openings.csv lots.csv
```
