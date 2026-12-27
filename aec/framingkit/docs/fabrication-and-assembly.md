# Fabrication, workshop panels & assembly

[Pilot overview](casa-patio-overview.md) · [LGS structure](lgs-structure.md) · [Envelope & MEP](envelope-and-mep.md) · [Costs & RFQ](costs-and-procurement-pt.md)

This document consolidates Casa Pátio's prefabrication option (workshop wall panels + service frames), manufacturing family audit, bar/coil purchasing and delivery planning, sheet nesting, kit assembly workflow, and pre-release buildability checks.

## Workshop wall panels option

[housing-t2-panels.hxon](../examples/housing-t2-panels.hxon) (shared rules in [housing-panels.hxon](../examples/housing-panels.hxon); combined with Z roof in [housing-t2-workshop.hxon](../examples/housing-t2-workshop.hxon)) splits the walls into lorry-legal prefabricated panels without changing room dimensions.

| House | Panels | Largest | Heaviest | Extra steel cost (team) |
| --- | ---: | --- | ---: | ---: |
| **T2** (total 5.39 t: 1.62 t steel, 3.39 t layers, 0.39 t openings) | **23** | 6.08 × 3.0 m (front) | **797 kg** | +€370 (+€490 hired) |
| T1 ([housing-t1-panels.hxon](../examples/housing-t1-panels.hxon)) | 19 | — | 474 kg | +€290 |
| T3 ([housing-t3-panels.hxon](../examples/housing-t3-panels.hxon)) | 29 | — | 534 kg (`b20`) | +€373 (w/ Z roof: €143,844 team / €143,665 hired) |

- **Lorry limits:** 2.55 m width, 4.0 m height (1.1 m deck assumed). Side walls (~4.2 × 3.9 m) must split; 3.0 m panels lean ~21° on a rack while taller gable panels ride upright. Haulier must confirm vehicle, racks, and crane reach for 800 kg + rigging.
- **T2 combined with Z purlin roof** ([housing-m3-workshop-costs.csv](../examples/housing-m3-workshop-costs.csv), budget rates excluding workshop space, water frames, hatch, racks, and lifting): €131,253 team / €130,743 hired (vs €133,012 / €136,148 M3 lattice).

### Workshop vs site scope

| Item | Workshop | Site |
| --- | --- | --- |
| Exterior board, EPS & finish | Whole panel | Joint strips & corners (29.8 m² total over layers) |
| Windows & entrance door | 7 fitted, sealed & locked | Garden sliding door D02 (heavy, prone to twist) |
| Mineral wool & interior plasterboard (ext. walls) | 47.1 m² wool / 52.4 m² board | 45.3 m² wool / 52.9 m² board in open strips |
| Interior wall plasterboard | None | Both sides after service testing |
| Electrical conduits & boxes | Fitted w/ pull cords in 21 panels (42 of 54 cables start in panels) | Pull 27 unbroken home runs above ceiling + 27 device-to-device links |

**Open strips kept inside exterior panels:** 600 mm at bottom (drill access for raft anchors), 300 mm beside corners/junction walls (rivet access), above 2,800 mm (roof fixings & cable entries, hidden by ceiling).

### Three standard joints

1. **Wall to wall:** 6–8 rivets through touching end studs from inside (34 at panel splits, 184 wall-to-wall). Outside: taped board butt joint, 200 mm EPS infill strip, 400 mm mesh + finish overlapping 100 mm each side. Front/back panels own corners.
2. **Wall to raft:** 113 anchors drilled through bottom track from inside after plumbing. Still to design: levelling gap, packers/grout, airtight sill seal, and surveyed raft tolerance.
3. **Wall to roof:** Exterior finish stops at wall head; airtight rim board and EPS install after roof framing. Works with either lattice roof (80 modelled wall-to-roof fixings) or Z purlins (connections pending engineering).

### Workshop water & drain service frames (sheet M103)

**Exterior walls carry zero water pipes.** Two prefabricated C90 frames ([housing-m3-service-frames.csv](../examples/housing-m3-service-frames.csv)) stand in front of the back wall with pipes behind the 41 mm steel layer (no holes needed):
- **Bathroom frame:** 1,882 × 1,450 × 150 mm (23 kg steel) — hot/cold runs, shower outlets, WC feed.
- **Laundry frame:** 1,382 × 1,450 × 150 mm (17 kg steel) — cold inlet, heater, washer connections.
- **Site joints:** 11 total (1 inlet, 2 frame-to-frame, 2 bath-to-riser, 2 heater, 2 WC/washer, 2 kitchen sink). Keep **12–13 mm** clearances in mind (pipe insulation >6 mm requires stud shift). Pressure-test in workshop and again on site before closing. Five drains rise from raft templates in front of frames (use adjustable couplings for small pour tolerances).

### Trial panel protocol

Before committing to closed-panel plasterboard, build **North 2 (`b6`)** (3.68 × 3.0 m, ~474 kg, window + 1 cable drop) plus a 600 mm sample of the adjacent panel:
1. Build flat and square; record diagonals.
2. Lift, load, drive, and unload.
3. Re-measure diagonals; inspect finish/board cracks and window operation.
4. Close joint strip, water-spray test, inspect interior for leaks.
5. Drill anchor, rivet corner through open strips, pull/test cable, and log hours vs site-built wall.
- Fallback rule: if plasterboard cracks or saves no hours → ship exterior-finished & open inside; if finish/window fails → ship steel, sheathing & conduits only.

```sh
base="$PWD/aec/framingkit/examples/housing-t2.hxon"
house="$PWD/aec/framingkit/examples/housing-t2-panels.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$base" "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$(mktemp -d)"
```

## Manufacturing audit & family grouping

The manufacturing audit classifies shop-cut steel (excluding bought-in Z purlins/girders, reconciled via `--steel`):
- **Blank:** same stock section, gauge, developed width, and cut length (nominal before bend deductions/kerf).
- **Family:** same blank plus role, orientation, sloped cuts, strip/fold geometry, and sorted local operations (6-decimal rounding; ignores placement/fastener IDs).
- **15 mm standardisation window:** diagnostic search only (not a manufacturing tolerance); links variants directly to a retained family without chaining.
- **M2 baseline note:** 817 pieces grouped into 53 blanks and 113 families (57 singletons); shifting 4 off-centre eave seats by 7 mm reduced families from 113 to 112. Always confirm machine support for 5.1/12 mm holes, dimples, swages, chamfers, web/lip notches, strips, folds, and bevels with sample parts before ordering.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
out=aec/framingkit/build/housing/manufacturing
mkdir -p "$out"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --manufacturing "$house" 15 > "$out/review.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --part-register "$house" > "$out/register.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --standardisation "$house" 15 > "$out/options.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --machining "$house" > "$out/machining.csv"
```

## Steel purchasing, bar batching & delivery limits

- **The 12,010 mm rule (exact 4-stud fit):** With 3 mm kerf per piece and 10 mm total bar trim, four 2,997 mm studs require `4 × (2,997 + 3) + 10 = 12,010 mm`. In the M2 lattice study (2,613.12 kg net channels), adding 12,010 mm bars cut ordered channel mass from 2,872.98 kg (96 pooled 6/12 m bars, 259.86 kg above net) to **2,658.95 kg** (90 bars, 45.83 kg above net — **7.45% saved**, vs 3,745.86 kg separate runs or 2,625.82 kg continuous feed with 1 m startup). Ask suppliers for both continuous-feed (coil) and 12,010 mm bar quotes.
- **Delivery screen:** A 12 m deck / 3,000 kg payload clears the M2 lattice house in one load (longest pieces: 10,953 mm wall tracks, 11,549 mm roof chords/ridge parts). A 6 or 9 m limit holds 30 pieces; an 11 m limit still holds 28 roof pieces. Check `HOLD_STOCK` (cannot fit bar) and `dispatch` holds independently.
- **Defaults:** `short=6000 long=12000 extra=0 kerf=3 trim=10 startup=1000 deck=12000 payload=3000` (mm / kg).

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
out=aec/framingkit/build/housing/production
mkdir -p "$out"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --production "$house" > "$out/standard.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --batch-plan "$house" > "$out/standard.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --production "$house" extra=12010 > "$out/extended.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --batch-plan "$house" extra=12010 > "$out/extended.csv"
```

## Sheet nesting (wall boards & floor insulation)

Pooling cut batches across the whole house rather than wall-by-wall or room-by-room yields significant stock savings (request pooled pricing explicitly; net-area contractors may retain offcut savings):
- **Wall boards (W1 study, [housing-envelope-cuts.csv](../examples/housing-envelope-cuts.csv)):** Using 1,200 × 2,400 mm and 1,200 × 3,000 mm sheets (3 mm kerf, 0 edge margin), pooling cut **143 → 112 sheets** (−64.08 m² purchased: exterior 12 mm board 47 → 36 sheets, interior 12.5 mm gypsum 96 → 76 sheets). Note: pooling increases long-sheet count (60 → 95); verify handling and stock premiums.
- **Floor insulation (80 mm boards, 1,200 × 600 mm, 3 mm kerf):** Pooling along Y dropped purchase count from 129 (X separate, 92.88 m²) to **123 sheets** (88.56 m², 3.74 m² unused) — modest savings (~€26–€52 at €12/m²).

```sh
house="$PWD/aec/framingkit/examples/housing-t2-w1.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --wall-boards "$house" > boards.csv
```

## Kit packing & assembly manuals

For loose-member deliveries, the kit planner groups parts within a host/subassembly by configurable mass/count/span caps (default `kitKg=50 kitCount=24 kitSpan=6000`). Oversize pieces receive individual tags; `revision` strings allow up to 16 chars (`[A-Za-z0-9._-]`). Print offline HTML labels and manuals to A4/A3 landscape PDF with browser headers/footers disabled.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
out=aec/framingkit/build/housing/assembly
mkdir -p "$out"
set -- revision=M3-A01 kitKg=50 kitCount=24 kitSpan=6000 deck=12000 payload=3000
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --assembly "$house" "$@" > "$out/review.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --kit-list "$house" "$@" > "$out/register.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --kit-labels "$house" "$@" > "$out/labels.html"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --wall-guide "$house" b1 "$@" > "$out/b1.html"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --wall-fixings "$house" b1 "$@" > "$out/b1-fixings.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --house-manual "$house" "$@" > "$out/manual.html"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --house-fixings "$house" "$@" > "$out/house-fixings.csv"
```

## Pre-release buildability checklist

Before ordering steel or starting site work, confirm:
1. **Plot & foundation:** Survey, soil/geotech, road/crane access, outfall invert, raft slab reinforcement, anchor edge capacity (90 mm), and waste sleeve template.
2. **Supplier tooling & sample bay:** Section drawings, grade/coating/gauge, tool sample for every operation, approved fasteners, label/packing sample, and a trial bay (jamb, rail, head, short stud, return) logging crew hours.
3. **Envelope & joinery:** Thermal/condensation review of raft edge, roof rim, ridge, and gable penetrations; D01/D02 threshold drainage and wind-driven rain detail; kitchen W02 sash-vs-tap clearance.
4. **Services & wet room:** Fixture-level plumbing heights (shower mixer, drain, WC clearance), extract termination outdoors, electrical loads/earth/protection/ITED cabinet depth, pressure test and airtightness test access.
5. **Single revision issue:** Confirm plans, elevations, fabrication schedules, IFC, and open-decision tracker all share the same model hash/revision before issuing to any contractor.
