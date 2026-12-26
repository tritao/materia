# Casa Pátio · M3 review package

[Editable house](examples/housing-t2-m3.hxon) · [Open decisions](examples/housing-m3-release-review.csv) · [Electrical layout](HOUSING-M3-ELECTRICAL.md) · [Savings](HOUSING-M3-SAVINGS.md)

**One command writes the whole set from one model.** Use it for engineering review and quotes. It is not a construction issue until the decisions below are signed.

## Check a change

Run this after every edit. It reads the house file directly, so it needs no 3D export and cannot use an old one.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check "$house"
```

It reports service clashes, steel connections, the Portuguese rules and the cost. Add a second house file to list what changed in the cost. To compare with the last commit, save the old file first:

```sh
old=$(mktemp --suffix=.hxon)
git show HEAD:aec/framingkit/examples/housing-t2-m3.hxon > "$old"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check "$house" "$old"
```

The command fails when a run hits something, a connection is wrong or a rule is not met. Rules the model cannot settle are listed to decide and do not fail it. Steel strength is not checked. That needs the engineer. The clash check counts each part as a full box, so holes and notches do not count as free space. It skips rivets, door and window handles and outside shades.

### Check every version

The T1, the T3, the workshop panels and the Z roof share files with this house, so one edit can break a version you are not looking at. This checks them all and prints one line for each:

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check-all \
  "$PWD"/aec/framingkit/examples/housing-{t2-m3,t1,t3}*.hxon
```

It also fails when a version cannot be read, says why and still checks the others. A new version is included if its file name starts with `housing-t2-m3`, `housing-t1` or `housing-t3`.

### Canonical clean authoring style

New houses and studies should follow the clean HXON authoring style demonstrated in the canonical Casa Pátio T1, T2 and T3 files (full architectural, structural steel, raft, roof-panel, budget, and Portuguese-code parity with the legacy M3 files at ~8–11× fewer lines):

| File | Scope | Authoring highlights |
| --- | --- | --- |
| [housing-t1-clean.hxon](examples/housing-t1-clean.hxon) | T1 (7.2 × 8.4 m, 56 m² usable) | Imports shared `casa-patio-lgs.hxon` kit, native `#id` refs & `#id.field` expressions, face-hosted openings, ADR-006 components, declarative `mepCircuit` / `mepPipe` |
| [housing-t2-clean.hxon](examples/housing-t2-clean.hxon) | T2 (10.8 × 8.4 m, 85 m² usable) | Composes `casa-patio-lgs.hxon` + [kits/casa-patio-t2-plan.hxon](examples/kits/casa-patio-t2-plan.hxon) with Warren lattice gable roof |
| [housing-t2-clean-z-roof.hxon](examples/housing-t2-clean-z-roof.hxon) | T2 · Z purlin roof | Replaces lattice cassettes with Z150-2.0 purlins on 2 × IPE160 girders; declarative MEP auto-hops girders with 0 manual bridge waypoints |
| [housing-t2-clean-workshop.hxon](examples/housing-t2-clean-workshop.hxon) | T2 · Workshop panels & Z roof | Adds 5 lorry-safe `panelBreak` splits (23 shop panels) on top of the shared T2 plan and Z-purlin roof |
| [housing-t3-clean.hxon](examples/housing-t3-clean.hxon) | T3 (12.3 × 8.4 m, 96 m² usable) | Standalone T3 with second WC (RGEU art. 68), Bedroom 3 off Living, and 3 × `1200×1400` bedroom windows |

Verify all canonical clean houses and variants with:

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --check-all \
  housing-t1-clean.hxon housing-t2-clean.hxon housing-t3-clean.hxon \
  housing-t2-clean-z-roof.hxon housing-t2-clean-workshop.hxon
```

## Change a room

One number is enough. Each room starts where its neighbour ends, and the living room is as wide as the three rooms behind it. Walls, services, the kitchen run, the bedroom furniture and the beams of the [Z purlin roof](HOUSING-M3-Z-ROOF.md) follow.

| To change | Edit |
| --- | --- |
| Living room depth | `depth` of `a1` |
| Bedroom 1 or 2 width | `width` of `a2` or `a6` |
| Depth of the back of the house | `depth` of `a2` |
| Hall | `width` and `depth` of `a3` |
| Bathroom width, taken from the laundry | `width` of `a4` |

To move a socket, change `along` on the socket and its conduit follows. Run the check afterwards. An edit is refused when furniture no longer fits or a beam or purlin would span too far. A beam can also land on a cable, which the check reports.

## The one-bedroom house

[Casa Pátio T1](examples/housing-t1.hxon) is the T2 without bedroom 2: 7.2 by 8.4 m between wall centres, with 56 m² usable. The file builds on the T2 and holds only the differences, so the walls, roof, doors, kitchen, bathroom and laundry are described once. A change to them in the T2 file changes both houses. Check both after an edit.

| Different in the T1 | Why |
| --- | --- |
| No east windows | The television, data outlets and air conditioning use that wall |
| Living room window and garden door moved | The south wall is 3.6 m shorter |
| Water heater on an outside wall | The laundry is now at the end of the house |

Fixed allowances in the price list, such as plumbing setup, are still the T2's. The T1 cost is therefore probably a little high. It also comes with [workshop panels](HOUSING-M3-PANELS.md#the-one-bedroom-house) and the [Z purlin roof](HOUSING-M3-Z-ROOF.md#the-one-bedroom-house), alone or together.

## The three-bedroom house

[Casa Pátio T3](examples/housing-t3.hxon) is the T2 made 1.5 m longer: 12.3 by 8.4 m between wall centres, with 96 m² usable. It also holds only the differences.

| Different in the T3 | Why |
| --- | --- |
| A second WC beside the laundry | From three bedrooms, article 68 of the RGEU asks for two separate bathroom spaces |
| Bedroom 3 at the front, opening off the living room | The hall already ends at bedroom 2 |
| Bedroom 3 is 450 mm wider than bedroom 2 | The living room may be at most twice as long as it is wide |
| Living room air conditioner on the front wall | Its east wall is now an inside wall |
| Its own socket circuit for bedroom 3 | A circuit takes eight points |

Open points:

- The ceiling and roof cross a wider opening between the living room and the hall, 4.65 m instead of 3.6 m. The engineer must check the ridge there.
- One roof tie is skipped at the gable end of each slope on the lattice roof (`b20` and `b6`). `connection-audit.csv` lists both as review items.
- The living room may grow 300 mm deeper only with a larger window in bedroom 3.
- Fixed allowances in the price list are the T2's, so the T3 cost is probably a little low.

It also comes with [workshop panels](HOUSING-M3-PANELS.md#the-three-bedroom-house) and the [Z purlin roof](HOUSING-M3-Z-ROOF.md#the-three-bedroom-house), alone or together.

## Make the package

Run from the Materia root. PDF export needs `uv`.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
out="$PWD/aec/framingkit/build/housing/package"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$out"
cp aec/framingkit/examples/housing-m3-release-review.csv "$out/open-decisions.csv"
haxeon/scripts/haxeon run --project aec/archkit/ifc -- "$house" "$out/house.ifc"
```

The last command adds the 3D model and takes several minutes. `index.md` lists every sheet and file. Its revision comes from the house file, so any edit gives a new one. Drawing code can change too, so record the Materia commit with each issue. Send a complete folder and never mix revisions.

## Who needs what

| Reader | Files |
| --- | --- |
| Structural engineer | `drawings.pdf`, `house.ifc`, `assembly-manual.html`, `cut-list.csv`, `machining.csv`, `connection-audit.csv`, `raft-edge.csv` |
| Steel supplier | [Request text](PATAIAS-RFQ.md), `cut-list.csv`, `machining.csv`, `kit-list.csv`, `wall-panels.csv`, `house.ifc`. Add `roof-steel.csv` from the [Z purlin roof](HOUSING-M3-Z-ROOF.md) and the [panel house](HOUSING-M3-PANELS.md) package |
| Window supplier | [Request text](PATAIAS-VAOS.md), `openings.csv`, `opening-installation.csv`, sheets A201 and A501 |
| Façade and roof | [Request text](PATAIAS-ENVOLVENTE.md), sheets A201, A401, A402 and A403, `wall-boards.csv`, `roof-panels.csv`, `roof-moisture.csv` |
| Plumber and electrician | [Request text](PATAIAS-SERVICOS.md), sheets A101, M101, M102, M104, E101, E102 and E103, [reserved zones](examples/housing-m3-zones.csv), `services.csv`, `electrical.csv`, `board.csv`, `rules-pt.csv`, `cables.csv`, `rainwater.csv`, and `service-frames.csv` and sheet M103 for the [panel house](HOUSING-M3-PANELS.md) |
| Kitchen and bathroom | [Request text](PATAIAS-COZINHA.md), sheets A101 and M101, `services.csv` |
| Owner | `index.md`, `costs.csv`, `open-decisions.csv` |

Remove `costs.csv` before sending the folder to a supplier.

## Order of work

This is the proposed order for review. The engineer sets bracing, lifting and safe erection.

1. **Ground.** Survey, set levels, then lay drains, sleeves and the two rainwater gullies. Keep finished ground 150 mm below the raft top.
2. **Raft.** Pour with the 490 mm edge beam. Check flatness and wall lines before drilling anchors. Apply edge waterproofing, XPS and plinth coat.
3. **Exterior walls.** Receive kits against `kit-list.csv`. Stand and brace the nine walls, then join the corners.
4. **Interior walls.** Stand the nine walls and check door openings.
5. **Roof frame.** Fit the two cassettes as a pair with the ridge closed. Keep the walls braced until the engineer releases them.
6. **Sheathing and roof edge.** Board the walls. Fit and tape the airtight rim board, then seal every roof chord that crosses a gable.
7. **Roof panels.** Lay them over a compressed foam strip. Foam the ridge joint and fit its inner closure before the outer flashing.
8. **Weathertight.** Install windows, exterior insulation, render, fascia, soffit, gutters and downpipes.
9. **Services.** Run water, waste, extract ducts and cables. Pressure-test pipes and test airtightness while the seals are visible.
10. **Inside.** Fill the walls, board them, then lay floor insulation, screed and tiles. Dry the house before closing the ceiling and its 45 mm wool.
11. **Fit out.** Waterproof the bathroom, then fit the kitchen, sanitary ware, doors and equipment. Commission the fans before handover.

The steel steps follow the stages in `assembly-manual.html`. Trial one wall bay, one eave and one ridge before ordering the full kit.

## Permit application

This writes a separate folder for the Portuguese permit application, with drawings and drafts in Portuguese. See the [Portuguese rules package](../codes-pt/README.md) for the details file and what is missing.

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --submission-pt "$house" "$PWD/aec/framingkit/build/housing/pedido" details.txt
```

## Decisions still open

The register holds 23 decisions with an owner and the evidence needed. All are open. The first 17 carry over from M2 and the last six come from the raft edge, rainwater, roof and service studies.

| Before | Decisions |
| --- | --- |
| Committing to a plot | M3-01 |
| Freezing the design | M3-02 to M3-05, M3-23 |
| Pouring the raft | M3-06, M3-07, M3-18, M3-19 |
| Ordering steel | M3-08 to M3-12, M3-22 |
| Ordering the envelope and windows | M3-13, M3-14, M3-20, M3-21 |
| Fit-out, issue and handover | M3-15 to M3-17 |

## What the drawings leave out

- Sheet A403 names every material at the raft edge, eave, ridge and gable. Tapes, foam strips, flashings and fixings are described in the [roof](HOUSING-M3-ROOF.md) and [raft edge](HOUSING-M3-EDGE.md) notes and are not drawn.
- The set has no reinforcement, anchor design, bracing plan, electrical schematic or plot drawing. Those come from the appointed designers.
- M102 stops at the last chamber on the west side because the plot is unknown.
