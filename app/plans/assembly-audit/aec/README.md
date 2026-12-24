# AEC pieces as physical occurrences

Wave 1 review, 2026-12-24. **H** marks evidence at `921dcfef2`. **U** marks upstream `87cfe9e57`, which is unmerged.

**Conclusion.** Hosted cabinets and plain wall framing already generate enough data for stable physical occurrences with local and world poses. ProjectKit's nested `AssemblyDefinition` holds them unchanged. Freestanding kitchen cabinets lack a facing, so their world pose cannot be derived. Upstream M3 panels are groupings over the same members and do not carry a frame of their own.

## Verified results

The [prototype](prototype/tests/src/PhysicalView.hx) projects real generator output into `AssemblyDefinition`, flattens it with `AssemblyDefinitionFlattener`, and compares world poses with the placement arithmetic copied from [ArchitectureGeometry](../../../src/ArchitectureGeometry.hx). Nine [shared tests](prototype/tests/src/OccurrenceTests.hx) pass on H and U. Four [M3 tests](prototype/upstream/M3PanelTests.hx) pass on U.

### BOM lines, parts and instances

| Source | BOM lines | Distinct parts | Instances |
| --- | ---: | ---: | ---: |
| [Kitchen run](../../../../aec/cabinetrykit/examples/kitchen.hxon), H and U | 4 after grouping | 4 | 24 panels |
| [Panel break wall](../../../../aec/framingkit/examples/panel-break.hxon), steel, H and U | 1 | 13 | 31 members |
| Same wall, rivets | 2 | 2 | 60 |
| [Two wall systems](../../../../aec/framingkit/examples/wall-systems.hxon), steel, H and U | 2 | 8 | 21 members |
| Panelized M3, scheduled steel, U | not measured | 127 families | 836 members |

`BaseCabinets.cutList` and `SteelFraming.cutList` write one row per instance. `WallSheathing.takeoff` aggregates by host and specification. Its piece counts equal the projected steel and rivet instances. A takeoff line hides machining differences, which is why 1 line covers 13 machined parts.

### Repetition and poses

- Four cabinets share one six-panel subassembly with four part definitions. Cabinet 1's left side sits at (259, 330, 360) mm and cabinet 2's at (859, 330, 360) mm. The local pose inside the cabinet is identical.
- Turning the host wall north leaves local poses alone and moves the first panel to (-330, 259, 360) mm.
- All 83 steel members checked across three layouts match the viewport centre, box and open section side.
- Flattening copies definitions per path. The 4 shared parts become 16 flat definitions, so sharing must be read from the nested form.

### Identity

- `WallComponent.id` is unique within its host. In the two-wall example 9 of 12 member IDs occur in both walls, and shop mark `S0` occurs twice. `storey/host/component` is unique.
- Generator IDs contain `/`. The flattener rejects them as segments. The prototype swaps `/` for `|`, which BIMKit reserves.
- Cabinet IDs survive a move and a longer run.
- IDs name layout slots. The table shows what happens to them after an edit.

| Edit | Unchanged | Same ID, new place or size | Lost | New |
| --- | ---: | ---: | ---: | ---: |
| Add a window, steel | 24 | 1 | 6 | 10 |
| Add a window, boards | 30 | 10 | 12 | 16 |
| Stud spacing 400 to 600 mm, steel | 12 | 12 | 7 | 0 |
| M3 split into panels, wall steel (U) | 191 | 10 | 12 | 31 |
| M3 split into panels, boards (U) | 362 | 522 | 40 | 460 |

Board IDs use running indexes in `WallSheathing` and `WallInfill`. They are unsafe for saved selections, inspections or delivery records.

### Where data is missing

| Gap | Evidence |
| --- | --- |
| Freestanding cabinet facing | `Space.furniture` stores a label and a rectangle. Both standard cabinets in [housing-t2](../../../../aec/framingkit/examples/housing-t2.hxon) fit their 600 × 600 mm footprint in all 4 facings. `BaseCabinets.standardParts` gives 12 cut panels with local positions only. |
| Cabinet record | No type represents one cabinet. The prototype infers it from the ID prefix and the left side's position. |
| Cabinet handedness | `side = "negative"` reflects the layout. A real half turn puts the left side where the generator emits the right side. |
| Panel faces, grain and edges | Cut sizes fix the axes. Their signs are a prototype convention. |
| Fronts, hardware, cabinet joints | Absent from the generator, as its README states. |
| Rivet rotation | Only an axis exists. The prototype uses `AssemblyFrames.alongY`. |
| Role-specific steel poses | `CutMember` stores no frame. The rules live in `MachinedProfile.placementFor`, which depends on CadKit. The prototype skips 8 raking top tracks in M3 and counts them. |

## Upstream M3 panels

- `ShopPanel.all` gives 23 panels holding 232 wall members and 113 anchors, matching the [checked-in register](../../../../aec/framingkit/examples) `housing-m3-wall-panels.csv` (U).
- `ShopPanel` stores a member count and tests each centre against the seam. That result agrees with `CutMember.panel` for every panel. It has a start station and balance point, with no member list or pose.
- All 23 steel layouts differ. Panels are single instances in this house, and reuse happens at the part level.
- Of 1,344 boards, 573 are fitted in the workshop. Another 54 site pieces cross a panel seam, so they belong to the wall and to neither panel.
- `PartFamily.pattern` in `ManufacturingAudit` is an existing definition key. `ProductionPiece.key` is an existing `storey/host/component` occurrence key, and the projection reproduces it. `PartFamily` includes role and flip, so it splits more finely. H has none of these types.
- The projection matches the viewport for 224 M3 wall members on U.
- Members, rivets, boards and anchors total 4,111. `AssemblyDefinitionCodec.MAX_PARTS` is 4,096 and the codec rejects the full set.

## Proposed design

This section is untested beyond the prototype.

1. Add a read-only `PhysicalPiece` view beside the generators with storey, host, component, part key, local frame and source. Keep the building document as the only editable source, following [ADR-001](../../../../core/componentkit/ADR-001-component-authoring.md).
2. Map that view to `AssemblyDefinition` in an adapter outside the AEC kits. `framingkit` and `cabinetrykit` have no ProjectKit dependency today and should stay that way.
3. Nest by building structure. Use wall, then cabinet or workshop panel, then piece. Treat a panel as a delivery grouping with a derived frame, and leave seam pieces on the wall.
4. Move the pure frame rules of `placementFor` into `framingkit` so views and CAD share one source.
5. Keep three outputs separate. Procurement lines come from takeoff, definitions from the part key and instances from the occurrence path. Fasteners stay as counted patterns until a consumer needs each one.
6. Start after the upstream merge and build on `PartFamily` and `ProductionPiece`. No M3 data exists on H.

The first consumer could be the read-only view in milestone 1 of the [consolidation plan](../../ASSEMBLY_CONSOLIDATION.md). AEC pieces have no joints and should not enter the mate solver.

## Open decisions

- Should furniture gain a facing, or should every cabinet become a hosted run?
- Which name replaces "assembly"? BIMKit uses it for wall layers, FramingKit's `AssemblyPlan` for kits and ProjectKit for mechanisms.
- What must survive an edit? Slot IDs suit regeneration. Fabrication tags need a revision or a persistent ID.
- Is a mirrored cabinet the same product?
- Should the 4,096 limit rise, or should large buildings load per storey or wall?

## Limits of this check

Floors, roof cassettes, purlins, openings, anchors and board poses are outside the projection. Pose checks use generated numbers and the section outline. No CAD solids, app or IFC output were run, and the existing FramingKit suites were not rerun. The existing CabinetryKit suite passes on H (3 tests).

## Run

```sh
HAXEON_NATIVE_READY=1 haxeon/scripts/haxeon test --project app/plans/assembly-audit/aec/prototype/tests
```

The local SDK sources match pin `df4ceab38`. For U, build a scratch snapshot. The Haxeon copy must be a built checkout at `b980faf37`.

```sh
mkdir /tmp/aec-u
git archive 87cfe9e57 aec core materia.workspace.toml app/haxeon.toml manufacturing/machinekit/haxeon.toml | tar -x -C /tmp/aec-u
cp -a /path/to/built/haxeon /tmp/aec-u/haxeon
app/plans/assembly-audit/aec/prototype/run-upstream.sh /tmp/aec-u
```
