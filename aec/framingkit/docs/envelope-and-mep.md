# Envelope, roof physics, drainage & MEP

[Pilot overview](casa-patio-overview.md) · [LGS structure](lgs-structure.md) · [Fabrication & assembly](fabrication-and-assembly.md) · [Costs & RFQ](costs-and-procurement-pt.md)

This document consolidates Casa Pátio's thermal/moisture roof strategy, roof drainage, RTIEBT/ITED electrical layout, heating and cooling loads, joinery and wet-core standards, and service penetration coordination.

## Heated unventilated loft & roof edge (M3-G01)

**Treat the loft as part of the heated envelope.** Leaving the ~300 mm strip above walls open defeated the 80 mm roof panel; simply closing the edge while keeping 160 mm ceiling wool trapped room moisture against a cold inner steel sheet (no vapour barrier at ceiling).

| Panel underside (edges closed, 20 °C indoor) | 160 mm ceiling wool | **45 mm ceiling wool (M3)** |
| --- | ---: | ---: |
| Coldest month (10.3 °C outdoor) | 14.6 °C · 88% RH | **17.1 °C · 75% RH** |
| Freezing night (0 °C outdoor) | 8.8 °C · **condensation** | **14.0 °C · 83% RH** |
| Roof U-value (I1 max: 0.40 W/m²K) | 0.13 W/m²K | **0.20 W/m²K** |

Limits: 80% monthly mean RH (mould), 100% short cold-spell RH.

- **Changes:** 12 mm airtight rim board + 80 mm EPS close the roof edge above every wall (13.07 m² per layer on lattice roof; 6.0 m² on Z purlin roof), aligned with wall sheathing/EPS. Ceiling wool drops from 160 to 45 mm (retained mainly for room-to-room acoustics). **No loft ventilation — do not add vents.**
- **Critical build notes:**
  1. Tape airtight rim board to wall sheathing before roof panels; compress foam strip between board and panel.
  2. At gables, cut board and EPS tightly around roof chords/purlins and seal every penetration before soffits close.
  3. Foam the ridge joint; install a sealed inner closure beneath the outer ridge flashing.
  4. Request a **factory cut in the panel's inner steel sheet** above the rim line to break the thermal bridge from the overhang into the loft.
  5. Seal ceiling around lights, pipes, and laundry hatch; **every extract fan discharges outdoors, never into the loft**.
  6. Dry the screed with windows open before closing the ceiling; run blower-door / airtightness check while seals remain visible.
- **Basis & limits:** Climate zone I1 / Oeste (Alcobaça, 10.3 °C coldest-month mean, 1,165 degree days, [Despacho 15793-F/2013](https://fenix.ciencias.ulisboa.pt/downloadFile/1126037345801449/Despacho%20(extrato)%2015793-F-2013.pdf)); U-max per [Portaria 138-I/2021](https://diariodarepublica.pt/dr/detalhe/portaria/138-i-2021-166296492); panel R = 3.39 m²K/W ([Alaço C5-1000](https://media.adeo.com/media/4588508/media.pdf)). Steady 1D check only — a building physicist must review ridge/rim/gable junctions, steel bridging, and summer heat.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --roof-moisture "$house"
```

## Roof drainage & buried rainwater (M3-E01)

Both eaves drain through open gullies at finished ground into one separate buried Ø110 rainwater line on the west side (kept separate from foul drains per DR 23/95 Art. 198). Final outfall awaits plot selection.

| Item | Size / position | Check |
| --- | --- | --- |
| Gutters (2 × eaves, 54.80 m² plan each) | 150 × 100 mm rectangular (ask for lower front spill edge) | 72% depth used at 1.60 l/s (limit 0.7 depth) |
| Downpipes | 76 mm bore, 100 mm off finished wall | 1/3-full limit; long brackets through EPS |
| Buried pipe (west line) | 13.90 m Ø110 (103.6 mm bore), 5–40 mm/m fall | ≥300 mm cover; outside 45° raft base line (+26 mm min clearance) |
| Gullies & chambers | 2 open gullies (rim −150 mm) + 2 access chambers (NW, SW) | SW invert at Z −623 mm |

- **Basis:** Region A rainfall 104.93 mm/h (5-yr, 5-min, [Decreto Regulamentar 23/95](https://files.diariodarepublica.pt/1s/1995/08/194b00/52845319.pdf) Annex IX, Arts. 210–211, 227, 246–247); EN 12056-3 level gutter equations ([HR Wallingford SR 620](https://eprints.hrwallingford.com/495/1/Manual-roof-drainage-system-HRWallingford-SR620.pdf)).
- **Before construction:** Survey outfall (needs −678 mm below raft top at SW chamber + 10 mm/m beyond at 1% fall); if using a soakaway, test soil infiltration (one 5-min storm delivers ~0.96 m³). Confirm 300 mm cover against vehicle loading and trench support beside raft. Check [housing-m3-f01-rainwater.csv](../examples/housing-m3-f01-rainwater.csv) for exact coordinates.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --rainwater "$house"
```

## Electrical & telecom layout (M3, RTIEBT / ITED)

The earlier M1/M2 shared-conduit layout did not meet Portuguese wiring rules and is replaced by **per-circuit conduit routing inside stud bays plus a 20 × 80 mm hollow divided skirting** around living room, hall, and bedrooms (bathroom and laundry keep tile skirting).

- **Routing rules:**
  1. Main runs travel above the ceiling from the board in two layers 40 mm apart where crossing.
  2. Each drop enters its wall just above the ceiling board and runs between two studs (**zero new steel holes**).
  3. One drop feeds a room's sockets; power continues socket-to-socket in the hollow skirting (with power/data divider).
  4. Oven, hob, and dishwasher each have a dedicated conduit from the board.
  5. **No hidden junctions above the ceiling** — every power joint sits inside a device box (connector blocks required at lights/switches); all 7 data cables run unbroken from the telecom cabinet.
  6. One 600 × 600 mm laundry ceiling hatch accesses main runs and fan ducts.
- **Two flush boxes (front wall, between entry door and living window):**
  - Electrical board: **360 × 640 × 100 mm** reserved (36 modules: 31 used, 5 free; fits flush Hager `VU36ET`, ~60 mm cavity behind for wool).
  - Telecom cabinet: **450 × 600 × 130 mm** reserved (must provide 100 mm clear internal depth + dedicated power socket; ~30 mm cavity behind).

### Circuits (sheet E103 baseline — confirm by electrical engineer)

| Circuits | Protection | Cable | Notes |
| --- | ---: | ---: | --- |
| 01–02 lights, 12 fans | 10 A | 1.5 mm² | Dedicated fan circuit protects the unventilated roof |
| 03–05 sockets, 06–07, 09–10, 14–15 | 16 A | 2.5 mm² | Circuit 14 feeds both bedroom ACs; 15 towel heater (+ empty conduit for floor mat) |
| 13 living AC | 20 A | 4.0 mm² | Dedicated |
| 11 oven | 25 A | 4.0 mm² | Dedicated |
| 08 hob | 32 A | 6.0 mm² | Dedicated |

Seven circuits share two RCDs (split so one trip never kills all lights); eight have individual RCBOs. 45 points use ~402 m of cable before spare. Telecom provides 7 outlets (3 co-located behind TV for data/coax/fibre on three 25 mm conduits; 1 each in dining, kitchen, and both bedrooms) plus 40 mm street and roof entry conduits. Bathroom socket and heater stay ≥600 mm from the shower tray.

### Portuguese rules screen (`rules-pt.csv`)

Generated via [codes-pt](../../codes-pt/README.md) against RTIEBT ([Portaria 949-A/2006](https://data.dre.pt/eli/port/949-a/2006/09/11/p/dre/pt/pdf)) and [ITED 4th edition](https://www.anacom.pt/streaming/ManualITED4edicao_2019.pdf?contentId=1476941&field=ATTACHED_FILE). Helper screen only — does not replace the signed project:
- Passes: voltage drop (3% lights / 5% rest inside house; meter-to-board feeder still to add), ≤8 points/circuit, cable ampacity, ITED outlet counts, cabinet socket, 3 × 25 mm main TV conduits, 40 mm street/roof conduits.
- **To confirm:** Cabinet 100 mm clear internal depth; supply/earth/contracted power; outdoor unit vs indoor unit AC feeds; outdoor light switching; doorbell & smoke alarms.

See [housing-m3-board.csv](../examples/housing-m3-board.csv) and [housing-m3-cables.csv](../examples/housing-m3-cables.csv).

## Heating & cooling loads

One small split air conditioner per main room suffices (south-facing entrance assumption):

| Room | Stay warm (2 °C out) | Warm up | Stay cool | Selection |
| --- | ---: | ---: | ---: | --- |
| Living & kitchen (+ hall) | 1.4 kW | 2.3 kW | 2.5 kW | **12,000 BTU (3.5 kW)** (~2.8 kW dry cooling) |
| Each bedroom | 0.5 kW | 0.8 kW | 0.6 kW | **Smallest unit sold** (prioritize low min output & quietness) |
| Bathroom | 0.1 kW | 0.2 kW | 0.1 kW | 500–750 W towel heater (1,500 W only warms faster) |
| Hall & laundry | 0.1 kW | 0.3 kW | 0.1 kW | Served indirectly |

- **Placement (sheet M104):** Indoor units mount high on exterior walls (living: east wall north of window; bedrooms: north wall beside windows) with outdoor units directly behind on ground mounts (short through-wall pipe runs; condensate drains drop 20 mm through wall to ground, separate from waste). Seal wall penetrations at airtight layer.
- **Multi-split warning:** Check minimum output before selecting one outdoor unit for three rooms — a single bedroom at night needs far less than typical multi-split minimums.
- **Orientation check:** With the garden door facing east or west, living cooling rises to ~3 kW and bedroom loads to ~0.9 kW — fit external shading before upsizing equipment.
- **Basis:** 10-year Monte Real hourly weather ([Open-Meteo](https://open-meteo.com/en/docs/historical-weather-api); 1,132 degree days vs 1,165 code value), 63% wool bridging deduction at steel studs, window U = 1.5 W/m²K (garden door 1.8), 60 m³/h living / 30 m³/h bedroom ventilation + 0.2 ACH infiltration.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --heat-loads "$house"
```

## Joinery, kitchen & wet-core standards

### Openings (doors, windows & shade hoods)

- **Standard sizes (M3):** D01 entry (1,000 × 2,100 mm, ≥770 mm clear passage, ochre opaque panel), D02 terrace slider (1,800 × 2,100 mm, 2-leaf), D03–D06 interior (900 × 2,100 mm white single leaf), W01/W02/W06 (1,200 × 1,200 mm tilt-and-turn), W03/W05 bedroom windows (1,200 × 1,400 mm tilt-and-turn), W04 bathroom privacy (600 × 600 mm). All heads align at +2,250 mm; 24 mm glazing allowance; 20 mm sill with 40 mm projection.
- **Options to quote alongside graphite tilt-and-turn base:** White frames (O1), side-hung casements (O2), sliding kitchen W02 if tap conflicts with inward swing (O3).
- **Shade hoods:** Three optional 600 mm-projection hoods (1,000 / 1,200 / 1,800 mm wide over D01, W01, D02), 40 mm thick, quoted from one common section.
- **Thresholds:** Near-flush D01/D02 (6 mm step down, 2% outward fall, 76 mm gap to exterior slab) — require supplier drainage, sill pan, and wind-driven rain detail.

### Modular kitchen & wet core (K2 baseline)

The earlier shared wet core (eliminating the west kitchen waste outlet) is baked into the K2 modular layout and M3 houses:
- **Kitchen L-run:** Two 2,400 × 600 mm arms (2.88 m² worktop before cutouts; west arm owns corner). Four standard 600 mm base cabinets, 600 mm sink bay, hob bay, dishwasher bay, 600 × 600 mm corner, separate 600 × 600 mm pantry, and 650 × 650 mm fridge space. Sink and dishwasher sit on the return nearest the bathroom, leaving the west window over prep space.
- **Bathroom & laundry:** 1,000 × 900 mm shower (NW corner, reaches W04 reveal — detail waterproofing!), 600 × 450 mm basin, WC (680 × 700 mm space; **verify 31 mm gap to shower tray**), washing machine (620 × 700 mm), 150 L DHW heat-pump cylinder space (560 × 700 mm).
- **CabinetryKit scope:** `cabinetrykit` generates the four plain 600 × 720 × 560 mm storage carcasses (20 thick pieces on two 2,750 × 1,220 × 18 mm sheets + 4 backs on one 2,440 × 1,220 × 6 mm sheet, 10 mm edge margin, 3 mm kerf). Sink/hob/corner units, pantry, fronts, hardware, and worktop machining require separate quotes.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-k2.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --fitout "$house"
haxeon/scripts/haxeon run --project aec/cabinetrykit/examples -- --housing-cuts "$house"
```

## Service penetration coordination workflow

Use `coordinate_services.py` (Python 3.11+, IfcOpenShell, NumPy) against the IFC4 framing export to screen every pipe, duct, and conduit against steel, openings, roof, and each other using expanded bounding boxes:

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
out=$(mktemp -d)
for report in rainwater costs services electrical; do
  haxeon/scripts/haxeon run --project aec/framingkit/examples -- --"$report" "$house" > "$out/$report.csv"
done
haxeon/scripts/haxeon run --project aec/bimkit/ifc -- "$house" "$out/frame.ifc"
zones=aec/framingkit/examples/housing-m3-zones.csv
python3 aec/bimkit/ifc/tools/coordinate_services.py "$out/frame.ifc" "$out/services.csv" "$out/coordination" \
  --electrical "$out/electrical.csv" --zones "$zones"
python3 aec/bimkit/ifc/tests/fixtures/verify_housing_services.py \
  "$out/coordination/housing-services.ifc" "$out/services.csv" "$out/electrical.csv" "$zones"
```

- Blocked axis-aligned runs suggest 2-bend offsets (100/200/300 mm) in `via_xyz_mm`; gravity waste and diagonal runs require manual redesign.
- Supplier hole proposals can be tested via `--supplier-rules path.csv` with header `revision,run,segment,member_guid,x_mm,y_mm,z_mm,hole_mm,reference` (revision-locked; matched proposals stay on `HOLD` and still require engineering approval before any steel is cut).
