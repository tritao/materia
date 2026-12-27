# Casa Pátio · Housing pilot overview & review package

[LGS roadmap](../ROADMAP.md) · [Framing workflows](../README.md) · [LGS structure](lgs-structure.md) · [Envelope & MEP](envelope-and-mep.md) · [Fabrication & assembly](fabrication-and-assembly.md) · [Costs & Portuguese RFQ](costs-and-procurement-pt.md)

**Casa Pátio** is the single-storey light-gauge steel (LGS) reference house for long-term rental in Pataias, Alcobaça, Portugal. The model serves as an end-to-end engineering, drawing, IFC, costing, and procurement testbed from editable HXON source through fabrication packages.

> Review models only. Structural sizing, anchor design, bracing, electrical calculations, thermal certification, plot survey, and supplier qualification remain open until signed off by the responsible designers.

## Brief & space schedule (T2)

- **Target:** Single-storey two-bedroom rental (~90 m² planning grid + independent 8.64 m² terrace; carport deferred).
- **Planning assumptions:** Flat 20 × 30 m study plot with living side facing south. Actual site, orientation, soil, wind exposure, setbacks, and utility levels remain unknown.
- **Durability principles:** Simple rectangular volume, 600 mm planning grid, aligned window heads at +2,250 mm above raft datum, repeated 1,200 × 1,200 mm (or 1,200 × 1,400 mm bedroom) windows, uniform 900 × 2,100 mm interior doors, single replaceable porcelain floor tile, accessible shutoffs, standard cabinet fronts, and robust washable finishes.

| Space (T2) | Planning grid (m²) | Materia usable (m²) |
| --- | ---: | ---: |
| Living, dining and kitchen | 45.36 | 43.246 |
| Bedroom 1 | 15.12 | 13.988 |
| Bedroom 2 | 15.12 | 13.988 |
| Bathroom | 5.67 | 5.058 |
| Laundry and storage | 4.05 | 3.527 |
| Hall | 5.40 | 5.018 |
| **House** | **90.72** | **84.823** |
| Outdoor terrace (separate) | 8.64 | — |

The 10.8 × 8.4 m T2 rectangle places two bedrooms either side of the shared bathroom/laundry wet core, with an open kitchen/dining/living zone facing the garden terrace. Finished floor sits at +150 mm above the raft top datum; ceiling underside sits at +2,650 mm above finished floor.

## Portuguese LGS catalog baseline

Reference sections come from [FERMAC's catalog](https://fermac.pt/download/Catalogo.pdf#page=3) (3, 6, and 12 m stock lengths plus custom cuts). All four wall profiles use 1.5 mm steel, 43 mm flanges, and 15 mm lips on C sections (`ChannelCatalog.hx` retains legacy presets separately).

| Role | Catalog candidate | HXON study profile | Core |
| --- | --- | --- | ---: |
| Interior partitions | LSF02 C90 / LSF01 U93 | `FERMAC-LSF02` / `FERMAC-LSF01` | 93 mm |
| Exterior walls | LSF04 C150 / LSF03 U153 | `FERMAC-LSF04` / `FERMAC-LSF03` | 153 mm |
| Roof (lattice option) | Confirm supplier truss system | `C90S41` Warren lattice cassettes | 300 mm |
| Roof (purlin option) | Galvanized Z + hot-rolled girders | Z150 × 2.0 mm + IPE 160 / IPE 200 | — |

The model treats U tracks as having the nominal internal dimension of their mating C webs with flush rivets. Confirm real bend radii, coating, tolerances, tooling, and fastener hardware with the fabricator.

## Canonical HXON variants

All new houses and studies should follow the clean HXON authoring style demonstrated in the canonical Casa Pátio variants (shared kit imports, native `#id` references and expressions, face-hosted openings, ADR-006 components, declarative `mepCircuit` / `mepPipe`).

| File | Scope | Footprint / usable | Highlights |
| --- | --- | --- | --- |
| [housing-t1.hxon](../examples/housing-t1.hxon) | T1 | 7.2 × 8.4 m · 56 m² | Omits bedroom 2; east wall carries TV/data/AC; water heater on exterior wall |
| [housing-t2.hxon](../examples/housing-t2.hxon) | T2 | 10.8 × 8.4 m · 85 m² | Composes `casa-patio-lgs.hxon` + [casa-patio-t2-plan.hxon](../examples/kits/casa-patio-t2-plan.hxon); Warren lattice gable roof |
| [housing-t2-z-roof.hxon](../examples/housing-t2-z-roof.hxon) | T2 · Z purlin roof | 10.8 × 8.4 m · 85 m² | Z150-2.0 purlins on 2 × IPE160 girders; declarative MEP auto-hops girders |
| [housing-t2-workshop.hxon](../examples/housing-t2-workshop.hxon) | T2 · Workshop panels + Z roof | 10.8 × 8.4 m · 85 m² | Adds 5 lorry-safe `panelBreak` splits (23 shop panels) on shared T2 plan |
| [housing-t3.hxon](../examples/housing-t3.hxon) | T3 | 12.3 × 8.4 m · 96 m² | Adds second WC (RGEU art. 68), bedroom 3 off living room, dedicated socket circuit, 3 × 1,200 × 1,400 mm bedroom windows |

Variant deltas to keep in mind:
- **T1:** Fixed price allowances (e.g., plumbing setup) remain T2's, so T1 estimates skew slightly high. Also available as [housing-t1-panels.hxon](../examples/housing-t1-panels.hxon), [housing-t1-z-roof.hxon](../examples/housing-t1-z-roof.hxon), and [housing-t1-workshop.hxon](../examples/housing-t1-workshop.hxon).
- **T3:** Living/hall opening widens from 3.6 m to 4.65 m (engineer must check ridge or add centre IPE 200 beam in Z-roof variant). Two gable-end lattice roof ties (`b20`, `b6`) are flagged for review in `connection-audit.csv`. Fixed allowances remain T2's, so T3 estimates skew slightly low. Also available as [housing-t3-panels.hxon](../examples/housing-t3-panels.hxon), [housing-t3-z-roof.hxon](../examples/housing-t3-z-roof.hxon), and [housing-t3-workshop.hxon](../examples/housing-t3-workshop.hxon).

### Parametric room resizing

Each room starts where its neighbour ends, and the living room spans the three rear rooms. Walls, services, kitchen run, bedroom furniture, and Z-roof beams update automatically:

| To change | Edit |
| --- | --- |
| Living room depth | `depth` of `a1` |
| Bedroom 1 or 2 width | `width` of `a2` or `a6` |
| Depth of the back rooms | `depth` of `a2` |
| Hall | `width` and `depth` of `a3` |
| Bathroom width (taken from laundry) | `width` of `a4` |

Move a socket via its `along` value; its conduit follows. Edits are refused if furniture no longer fits or a beam/purlin exceeds its allowed span.

## Verify & generate the review package

Run all commands from the Materia repository root. `--check` reads the HXON directly (no 3D export needed) and reports service clashes, steel connections, Portuguese code checks, and cost totals. It fails on clashes, bad connections, or failed mandatory rules; rules needing human judgment are listed without failing.

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"

# Check one model (pass a second HXON to diff costs)
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check "$house"

# Diff against HEAD
old=$(mktemp --suffix=.hxon)
git show HEAD:aec/framingkit/examples/housing-t2.hxon > "$old"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check "$house" "$old"

# Check all canonical clean houses and variants
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check-all \
  housing-t1.hxon housing-t2.hxon housing-t3.hxon \
  housing-t2-z-roof.hxon housing-t2-workshop.hxon
```

Generate the complete review package (PDF/A-2b sheets via pure-Haxe `drawingkit.SheetPdf`, CSV registers, and optional IFC4 export):

```sh
house="$PWD/aec/framingkit/examples/housing-t2.hxon"
out="$PWD/aec/framingkit/build/housing/package"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$out"
cp aec/framingkit/examples/housing-m3-release-review.csv "$out/open-decisions.csv"
haxeon/scripts/haxeon run --project aec/bimkit/ifc -- "$house" "$out/house.ifc"
```

Generate a Portuguese permit submission folder (see [codes-pt](../../codes-pt/README.md) for the details file format and missing inputs):

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --submission-pt "$house" "$PWD/aec/framingkit/build/housing/pedido" details.txt
```

`index.md` inside the package lists every sheet and file. Revisions derive from the house file hash; always record the Materia commit and send a complete folder without mixing revisions.

### Distribution matrix

| Reader | Files to send |
| --- | --- |
| Structural engineer | `drawings.pdf`, `house.ifc`, `assembly-manual.html`, `cut-list.csv`, `machining.csv`, `connection-audit.csv`, `raft-edge.csv` |
| Steel supplier | [RFQ Lot 1–2](costs-and-procurement-pt.md#lote-12--estrutura), `cut-list.csv`, `machining.csv`, `kit-list.csv`, `wall-panels.csv`, `house.ifc` (+ `roof-steel.csv` for Z purlin roof) |
| Window supplier | [RFQ Vãos](costs-and-procurement-pt.md#vãos-caixilharia-e-portas), `openings.csv`, `opening-installation.csv`, sheets A201 and A501 |
| Façade & roof | [RFQ Envolvente](costs-and-procurement-pt.md#envolvente-cobertura-fachada-e-águas-pluviais), sheets A201, A401–A403, `wall-boards.csv`, `roof-panels.csv`, `roof-moisture.csv` |
| Plumber & electrician | [RFQ Serviços](costs-and-procurement-pt.md#serviços-técnicos), sheets A101, M101, M102, M104, E101–E103, [housing-m3-zones.csv](../examples/housing-m3-zones.csv), `services.csv`, `electrical.csv`, `board.csv`, `rules-pt.csv`, `cables.csv`, `rainwater.csv` (+ `service-frames.csv` & M103 for panel house) |
| Kitchen & bathroom | [RFQ Cozinha/WC](costs-and-procurement-pt.md#cozinha-eletrodomésticos-e-wc), sheets A101 and M101, `services.csv` |
| Owner | `index.md`, `costs.csv`, `open-decisions.csv` (remove `costs.csv` before sending to suppliers) |

## Proposed order of work

1. **Ground:** Survey, set levels, lay drains, sleeves, and rainwater gullies; keep finished ground 150 mm below raft top.
2. **Raft:** Pour with 490 mm edge beam; verify flatness and wall lines before anchors; apply waterproofing, XPS, and plinth coat.
3. **Exterior walls:** Receive kits against `kit-list.csv`, stand and brace the 9 walls, join corners.
4. **Interior walls:** Stand the 9 walls and verify door openings.
5. **Roof frame:** Install cassettes as a paired ridge-closed system (or Z purlins/girders once connections are engineered); keep bracing until engineer releases.
6. **Sheathing & roof rim:** Board walls, tape airtight rim board, seal every roof chord crossing a gable.
7. **Roof panels:** Lay over compressed foam strip; foam ridge joint; fit inner closure before outer flashing.
8. **Weathertight:** Windows, external insulation, render, fascia, soffit, gutters, downpipes.
9. **Services:** Water, waste, extract ducts, cables; pressure-test pipes and test airtightness while seals are accessible.
10. **Inside:** Cavity wool, plasterboard, floor insulation, screed, tiles; dry house before closing ceiling and its 45 mm wool.
11. **Fit out:** Bathroom waterproofing, kitchen, sanitary ware, doors, equipment; commission fans before handover.

Trial one wall bay, one eave, and one ridge before ordering the full kit.

## Open decisions & package exclusions

[housing-m3-release-review.csv](../examples/housing-m3-release-review.csv) tracks **23 open decisions** across project gates:

| Gate | Decision IDs |
| --- | --- |
| Committing to a plot | M3-01 |
| Freezing the design | M3-02 to M3-05, M3-23 |
| Pouring the raft | M3-06, M3-07, M3-18, M3-19 |
| Ordering steel | M3-08 to M3-12, M3-22 |
| Ordering envelope & windows | M3-13, M3-14, M3-20, M3-21 |
| Fit-out, issue & handover | M3-15 to M3-17 |

The drawing package intentionally omits tapes/foam strips/flashings/fixings (documented in [envelope-and-mep.md](envelope-and-mep.md) and [lgs-structure.md](lgs-structure.md)), reinforcement schedules, anchor calculations, bracing plans, electrical schematics, and plot drawings (all provided by appointed designers). M102 stops at the west access chamber until a plot and outfall are selected.
