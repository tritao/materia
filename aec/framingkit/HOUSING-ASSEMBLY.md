# Casa Pátio T2 · Assembly study M2-A01

This study records M2. Use the [M3 review package](HOUSING-M3-PACKAGE.md) for the current house.

[Generate the manual, labels and wall guide](#regenerate) · [Assembly sequence and kit checklist](examples/housing-assembly.md) · [Receiving register](examples/housing-kit-list.csv) · [House model](examples/housing-t2-m2.hxon)

This review uses loose machined members. The 100 kits organise 817 pieces of steel for receiving and staging. A kit groups parts for the same host, subassembly and delivery group. It has no structural meaning. The model retains the original eave-seat arrangement from the [manufacturing study](HOUSING-MANUFACTURING.md).

## Whole-house manual · M2-A01

[Generate the interactive manual](#regenerate), which also prints to PDF, or open the [house fixing register](examples/housing-house-fixings.csv). These cover the scheduled LGS walls and roof cassettes for the raft design. The manual generator excludes framed floor and ceiling systems.

1. Choose one of the 18 wall elevations or two roof cassettes on the assembly index. Each sheet labels the members listed below the drawing. Other members remain visible for context. Review the tracks, studs, openings and infill against the individual kit tags.
2. On each roof, review the seat and tie pairs, six lattice frames, transverse straps and ridge details. Follow U in the world direction shown on that sheet. The two slopes run in opposite directions along the eave. V runs uphill and W follows the outward normal. The origin is at the outer eave. Side and eave details use independent axis scales for clarity.
3. Search a tag such as K71-1 to locate its drawing and linked fixings. Select a dot or enter a J number to see the fastener ID and world coordinates. Use the tag buttons to follow the joint back to every participating member. The junction index groups shared fasteners by assembly pair.
4. Sign off against current shop information. J numbers apply to this manual revision. The individual wall guides use local P numbers. Join them by fastener ID. World coordinates identify the first audited bore and can differ from a member’s own bore centre through the material thickness. Use the machining schedule for individual operations.

| Connection | Unique fasteners |
|---|---:|
| Within walls | 354 |
| Wall to raft | 108 |
| Wall to wall | 184 |
| Within roof cassettes | 1,128 |
| Wall to roof | 80 |
| Ridge seam across both cassettes | 20 |
| **Total** | **1,874** |

The 20 ridge seam fasteners each link two tracks and two closures. Count each fastener once. A drawing can show several points in the same projection. Reconcile the tags in the register before checking a junction.

## Proposed preparation order

| Review stage | Hosts | Kits | Members | Nominal steel kg | Review before release |
|---|---:|---|---:|---:|---|
| 1 · Exterior walls | 9 | K1–K28 | 131 | 1,062.50 | Survey and anchor references, corners and temporary stability |
| 2 · Interior walls | 9 | K29–K42 | 82 | 464.54 | Wall junctions, openings and service interfaces |
| 3 · Roof cassette 1 | 1 | K43–K71 | 300 | 573.31 | Eave interface at b1 and shared ridge |
| 3 · Roof cassette 2 | 1 | K72–K100 | 304 | 573.55 | Eave interfaces at b6, b7, b8 and b9 and shared ridge |

Both roof cassettes belong to the same review stage. Confirm the paired roof sequence, temporary works, lifting and connection details with the responsible engineer. The table sets the order for checking and staging materials. It does not establish a safe erection order, approve lifts or authorise fabrication. All masses cover nominal steel stock only. They exclude hardware, boards, finishes, packing and lifting gear.

## Try one wall

1. Open the offline label page and select b1 on the locator. Seven kit cards cover the south wall. K1 and K2 each contain one 10,953 mm track. The other five kits contain the remaining 36 members.
2. Select Member labels. Check that the page shows 38 pieces. Enter K3 to isolate the six members in that kit. Print the selection at actual size on A4 with browser headers and footers disabled. Check one sheet against the stock before printing the full set.
3. Match the revision, storey, host, component ID and shop mark to the register and supplier drawings. BASE and FLIPPED carry the model orientation flag. Use the drawings for installed direction. Label cut dimensions are rounded for identification.
4. Record receipt and checking separately in the CSV. Keep exceptions against their original member IDs. A stock or delivery hold stays on its own card. Review LONG and HEAVY flags separately from those holds.

Family, kit and tag numbers can change after edits. Issue a new revision whenever the model or packing inputs change. Join the register to the [production schedule](examples/housing-batches.csv) by storey, host and member. The original host and shop mark remain available on every label.

## Packing comparison

| Nominal mass target | Kits | Long pieces | Long pieces also over mass target |
|---|---:|---:|---:|
| 50 kg | 100 | 30 | 0 |
| 35 kg | 116 | 30 | 0 |
| 25 kg | 129 | 30 | 26 |

All three runs use 24 pieces and 6,000 mm as grouping limits. Each oversize piece gets its own tag. The 50 kg case has 70 ordinary kits and 30 long singles. These are configurable logistics scenarios. They make no assumption about crew lifting capacity. The planner groups longest pieces first within a panel and keeps different roof lattice rows separate. A transverse strap uses its full developed span for the packing check.

## South wall b1 · M2-A01

[Generate the offline illustrated guide](#regenerate), which prints as nine A3 sheets. Review the tracks, full-height studs, headers and sills, infill, then the interfaces. Each view shows the member positions, kit tags and checks for that stage. Selecting a member highlights its current fixings. Select a row in the fixing register to locate it on the drawing.

The [fixing CSV](examples/housing-wall-b1-fixings.csv) counts each fastener ID once across mating parts. The 38 members have 72 internal fixings, 19 raft anchors and 50 connections to adjacent walls and roof framing. The guide places each internal joint at the later of its members’ review steps. Interface tags can refer to other kits.

Read dimensions in mm. Along starts at the trimmed wall origin and increases along world X for b1. Across is measured from the wall axis toward +Y. On Y-aligned walls along follows +Y and positive across follows −X. Z is relative to the storey. Check the across coordinate wherever points overlap in elevation. Use approved shop details for drilling, tolerances and installed orientation. The steps describe a review sequence only.

## Regenerate

Run from the Materia root. Use identical inputs for all outputs. The label page works without a network connection. The production study describes the [stock and delivery options](HOUSING-PRODUCTION.md).

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m2.hxon"
out=aec/framingkit/build/housing/assembly
mkdir -p "$out"
set -- revision=M2-A01 kitKg=50 kitCount=24 kitSpan=6000 deck=12000 payload=3000
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --assembly "$house" "$@" > "$out/review.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --kit-list "$house" "$@" > "$out/register.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --kit-labels "$house" "$@" > "$out/labels.html"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --wall-guide "$house" b1 "$@" > "$out/b1.html"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --wall-fixings "$house" b1 "$@" > "$out/b1-fixings.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --house-manual "$house" "$@" > "$out/manual.html"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --house-fixings "$house" "$@" > "$out/house-fixings.csv"
```

Use Print manual in the house guide or Print all in the wall guide to save an A3 landscape PDF with browser headers and footers disabled.

The revision defaults to DRAFT. Use up to 16 letters, numbers, dots, underscores or hyphens. The launcher accepts other framed HXON models. Review the support references and stage order for each project, particularly mixed floor and wall systems.
