# LGS structure: walls, roofs & raft edge

[Pilot overview](casa-patio-overview.md) · [Envelope & MEP](envelope-and-mep.md) · [Fabrication & assembly](fabrication-and-assembly.md) · [Costs & RFQ](costs-and-procurement-pt.md)

This reference consolidates structural framing decisions for Casa Pátio across wall framing, roof systems (lattice cassettes vs Z purlins), and the concrete raft edge / ground floor build-up.

> Connectivity audits confirm member identities and fastener paths only. Member sizing, uplift, bracing, anchor edge capacity, and temporary works require independent structural engineering sign-off.

## Wall framing (baseline: W1)

The current M3 baseline uses **W1** (C150/U153 exterior at 600 mm centres, C90/U93 interior at 600 mm centres). Increasing exterior stud spacing from 400 mm (R2) to 600 mm cut 293.92 kg of wall steel (~€1,166 provisional saving) while keeping the same finishes and thermal build-up.

| Variant | Exterior framing | Wall pieces | Wall steel (kg) | Profiles | Blanks | Patterns | Rivets | Anchors |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| R2 ([housing-t2-r2.hxon](../examples/housing-t2-r2.hxon)) | C150/U153 @ 400 mm | 251 | 1,820.96 | 4 | 54 | 98 | 614 | 108 |
| **W1** ([housing-t2-w1.hxon](../examples/housing-t2-w1.hxon)) | **C150/U153 @ 600 mm** | **213** | **1,527.04** | **4** | **43** | **87** | **538** | **108** |
| W2 ([housing-t2-w2.hxon](../examples/housing-t2-w2.hxon)) | W1 + 4 reinforced windows | 227 | 1,592.25 | 4 | 46 | 93 | 606 | 108 |
| W3 ([housing-t2-w3.hxon](../examples/housing-t2-w3.hxon)) | C90/U93 @ 600 mm | 209 | 1,252.44 | 2 | 42 | 83 | 530 | 108 |

Key findings from [housing-walls.csv](../examples/housing-walls.csv):
- **W2:** Adds 14 pieces and 68 rivets for W01/W02/W03/W05. The D02 sliding door keeps its standard detail because doubled-track/cripple clearances fail at the current sill.
- **W3:** Shifts 60 mm from cavity wool to exterior EPS (80 → 140 mm), raising usable floor area from 84.82 to 85.94 m², but higher assumed EPS system rates (€86.43/m² vs €71.43/m²) made W3 more expensive than W1 unless EPS pricing drops below ~€81.64/m².
- **Long wall tracks:** Two `b1` bottom/top tracks span 10,953 mm in C150/U153 (10,893 mm in W3). Confirm roll-forming, lorry deck, and lifting limits before deciding on splices.

### Layered wall assemblies

| Assembly | Build-up (core outward) | Finished width |
| --- | --- | ---: |
| Exterior `#c2` | 153 mm core w/ 140 mm mineral wool; inside 12.5 mm gypsum; outside 12 mm board, 80 mm EPS, 6 mm render; 12 mm opening returns | 263.5 mm |
| Partition `#c1` | 93 mm core w/ 80 mm mineral wool; 12.5 mm gypsum both faces and door returns | 118 mm |

## Roof systems

### Lattice cassette options (R0–R3)

The lattice baseline evolved from 600 mm Warren trusses with decked sheet metal (R0) to **850 mm row centres with 80 mm PIR sandwich panels** (R2), referencing the [Alaço C5-1000 data sheet](https://alaco.pt/storage/uploads/base/ficheiros/6752b36dd125e851137477.pdf) (1,000 mm effective width, 12 kg/m², modelled as 150 kg/m³ bulk density).

| Variant | Form / pitch | Row centres | Roof steel (kg) | Slopes × strips | Order length | Net / order area |
| --- | --- | ---: | ---: | --- | ---: | ---: |
| R0 (legacy decked) | Gable 20% | 600 mm | 1,509 | — | — | 107.75 m² deck |
| R1 (decked) | Gable 20% | 850 mm | 1,147 | — | — | 107.75 m² deck |
| **R2 (M3 lattice)** | **Gable 20%** | **850 mm** | **1,147** | **2 × 12** | **4,666 mm** | **107.75 / 111.98 m²** |
| R3 (mono-pitch) | Mono 10% | 850 mm | 1,006 | 1 × 12 | 9,195 mm | 106.19 / 110.34 m² |

- Full-length strips eliminate end laps; final strip per slope trims to 549 mm width. The panel library supports 60, 80, and 100 mm thicknesses and optional length-cap laps (50–250 mm, centred over a chord only).
- R3 saved roof cost vs R2 but increased wall height and finishes, leaving the finished house ~€650 more expensive.
- Lattice cassettes have 11,549 mm chords; verify deck/panel restraint, wind uplift, and deflection at 850 mm row spacing.

### Z purlin roof option

[housing-t2-z-roof.hxon](../examples/housing-t2-z-roof.hxon) (shared rules in [housing-z-roof.hxon](../examples/housing-z-roof.hxon); cost diff in [housing-m3-z-roof-costs.csv](../examples/housing-m3-z-roof-costs.csv)) replaces 604 light roof members with bought-in Z purlins, hot-rolled girders/posts, and light ceiling carriers. Rooms, walls, panels, and roof slope stay unchanged.

| Part (T2) | Section | Quantity | Mass / length |
| --- | --- | ---: | ---: |
| Purlins (3 lines per slope) | Z 150 × 2.0 mm galvanised | 8 pieces | 69.1 m · 336 kg |
| Girders over living room (`x = 3.6, 7.2 m`) | IPE 160, 4.35 m each | 2 beams | 137 kg |
| Posts (walls/beams to purlins) | IPE 160 offcuts | 6 posts | 44 kg |
| Ceiling carriers (~1.2 m spacing) | C 90 × 0.84 mm | 12 pieces | 49.0 m |

Design rules (see also [ArchKit language reference](../../archkit/LANGUAGE.md)):
- Purlins span 3.6 m between gables, girders, and bedroom walls; roof panels span ~2.1 m between purlins.
- Girders sit on wall heads above the ceiling (zero lost ceiling height) and continue the `line` of supporting cross walls across the ridge, so they move with parametric room edits. `startOverhang` / `endOverhang` default to 50 mm past wall centres. Each beam must bear on two steel walls; over-span bays or beams are rejected.
- Small omega sections were too flexible across 2.1 m purlin bays, so the ceiling uses C90 × 0.84 mm carriers hanging `carrierRise` above wall heads to clear services.
- Roof edge drops ~150 mm, reducing fascia and halving insulated roof rim area to 6.0 m².
- Declarative MEP runs auto-hop girders in the canonical variants.

#### Where the steel is counted

Bought-in Z-roof steel has no shop machining schedule, so the registers separate shop vs bought-in scope and reconcile both in `steel-reconciliation.csv` (each member counted once):

| Scope (T2) | Registered in | Members | Net kg |
| --- | --- | ---: | ---: |
| Shop (walls) | `cut-list.csv`, `kit-list.csv` | 213 | 1,527.17 |
| Roof (bought-in) | `roof-steel.csv` | 28 | 578.55 |
| **All steel** | **`steel-reconciliation.csv`** | **241** | **2,105.72** |

#### Budget impact & T1/T3 variants (gross, 23% VAT)

| Variant | Purlins | Beams (girders) | Posts | Ceiling carriers | Self-assembled | Hired crew |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| **T2 lattice (M3)** | — | — | — | — | €133,012 | €136,148 |
| **T2 Z purlins** | 8 | 2 × IPE 160 | 6 | 12 | **€130,882** (−€2,130) | **€130,254** (−€5,894) |
| T1 lattice → Z purlins | 7 | 1 × IPE 160 | 3 | 8 | €112,825 → €111,128 | €114,596 → €110,195 |
| T3 lattice → Z purlins | 9 | 2 × IPE 160, 1 × IPE 200 | 9 | 14 | €145,262 → €143,471 | €149,103 → €143,173 |

Hired-crew savings assume labour drops proportionally with piece count (the least certain assumption — always request a combined wall + roof erection quote). Purlin (€6.26/kg fitted) and beam (€3.77/kg fitted) benchmarks derive from CYPE's Portuguese price generator ([cold-formed](https://geradordeprecos.info/obra_nova/Estruturas/Metalicas/Estruturas_para_coberturas/EAT010_Aco_enformado_em_frio__em_estrutura.html), [hot-rolled](https://geradordeprecos.info/obra_nova/Estruturas/Metalicas/Vigas/Aco_em_vigas.html)) with +25% small-job uplift and 23% VAT.

**Open engineering items before choosing Z purlins:**
1. Size purlins, beams, and posts; verify uplift, lateral-torsional buckling, and roof diaphragm bracing (replacing the lattice bracing).
2. Check point loads under girders/posts and add studs where required.
3. Detail and model connections, packers, hangers, and roof-rim cuts around purlin ends.

```sh
base="$PWD/aec/framingkit/examples/housing-t2.hxon"
house="$PWD/aec/framingkit/examples/housing-t2-z-roof.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$base" "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --steel "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$(mktemp -d)"
haxeon/scripts/haxeon run --project aec/bimkit/ifc -- "$house" z-roof.ifc
```

## Raft edge, ground level & floor build-up (M3-F01)

The raft top is the **Z = 0 datum**. The original raft projected 25.5 mm past the finished wall (creating a water-collecting ledge and uninsulated thermal bridge). In M3-F01 the raft stops flush under the wall sheathing, its edge is waterproofed and insulated, and finished ground sits **150 mm below raft top**.

### Edge section (room side outward)

| Item | Position / thickness | Purpose |
| --- | --- | --- |
| Raft face | 90 mm from wall axis | Aligned with exterior sheathing at 88.5 mm |
| Waterproofing | 2 mm on concrete | Continues DPM down the raft edge |
| XPS edge insulation | 60 mm (raft top to base) | Meets 80 mm wall EPS; eliminates exposed slab edge |
| Plinth coat | 6 mm | Protects XPS from impact, UV, and soil |
| Wall render | +16.5 mm beyond plinth | Drip edge shedding water clear of the joint |
| Finished ground | −150 mm below raft top | Keeps bottom track and wall EPS out of splash zone |

Narrowing the raft edge beam from 600 mm to **490 mm** reduces concrete volume from 24.51 m³ to **22.42 m³** while keeping the inner face at 400 mm from the wall axis (preserving all five drain sleeves, 817 steel members, and 108 anchors).

- **Sequence:** (1) Cast raft and coat outer face + top edge under track; (2) lay damp-proof strip under bottom tracks before drilling anchors, lapping with floor DPM and edge coat; (3) fix XPS after coating cures (no mechanical fixings penetrating coating below ground); (4) fit wall EPS base drip profile and seal EPS-to-XPS joint; (5) backfill with draining gravel sloping away from the house.
- **Thresholds & drains:** Entrance landing sits 264 mm above general ground (~5.3 m ramp at 5% avoids a step); terrace outer edge sits 246 mm above ground (needs one intermediate step or slope). Retaining edge/soil needed at slab edges.
- **Open checks:** Anchor edge distance drops from 200 mm to **90 mm** (model limit: 60 mm) — engineer must verify uplift/shear capacity, 490 mm beam reinforcement, local termite/rodent protection for buried XPS, and hygrothermal junction calculation.
- **Excavation sensitivity (G0 vs G1):** Changing perimeter working clearance from 450 mm to 300 mm shifts dig/backfill by 4.545 m³ each without changing net soil balance (24.51 m³); confirm actual geotechnical slope/trench requirements before assuming credits.

### Ground floor build-up (inside rooms, upward from raft top)

| Layer (`floorFinish = "aa1"`) | Thickness | Net area (T2) | Net volume |
| --- | ---: | ---: | ---: |
| Damp proof membrane `#aa2` | 1 mm | 84.823 m² | 0.085 m³ |
| Floor insulation `#aa3` | 80 mm | 84.823 m² | 6.786 m³ |
| Screed `#aa4` | 55 mm | 84.823 m² | 4.665 m³ |
| Tile adhesive `#aa5` | 4 mm | 84.823 m² | 0.339 m³ |
| Sand porcelain `#aa6` | 10 mm | 84.823 m² | 0.848 m³ |

Plus 69.4 m of 80 mm porcelain skirting (`#aa7`). Raised floor level generates sill channels and short studs below door openings (+10 steel pieces vs datum floor). Quantities exclude waste, laps, upstands, and threshold infill.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
out=$(mktemp -d)
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --base-detail b7 "$house" > "$out/b7.svg"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --floor-outlines "$house" > "$out/floor.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --floor-insulation "$house" > "$out/insulation.csv"
```
