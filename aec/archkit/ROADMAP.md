# ArchKit roadmap

ArchKit resolves HXON building models. This roadmap also covers how Materia edits
them and how BIMKit turns them into geometry, drawings and quantities.

**Foundation modelling.** Plan editing now covers individual bearing spans
and polygon rafts. Independent IFC validation and construction detailing
remain open.

[Editor guide](../app/ARCHKIT.md) · [HXON language](LANGUAGE.md) · [Architecture](ARCHITECTURE.md) · [Materia product roadmap](../docs/product/roadmap.md)

## Completed workflows

These workflows were exercised in the development workspace. Some implementation
files and examples still need integration. The clean-checkout check below tracks
what another contributor can reproduce from Git.

| Area | Working today |
| --- | --- |
| Building layout | Storeys, axis-aligned walls, shared boundaries, room detection, multipart spaces, split and merge, and [driving dimensions](examples/driving-dimensions.hxon). |
| Openings | Hosted doors and windows, [shared types](examples/opening-types.hxon), instance overrides, frames, trim, thresholds, marks and schedules. |
| Structure | Columns, beams, [structural frames](examples/framing.hxon), layered floors and walls, and light-gauge steel framing. |
| Foundations | Wall-following strips, column pads with optional pedestals, and rafts with thickened edges. Plan, section, 3D and concrete quantities follow edits. |
| Roofs | Flat, mono, gable and hip roofs, [valleys](examples/valley.hxon), skylights, dormers, chimneys, vents, pipes, edge trim and drainage. |
| Stairs | Straight and turning flights, landings, winders, stairwell cuts, handrails and upper-floor guards. |
| Editor | 2D plan, 3D view, HXON Code tab, Inspector, snapping, selection, undo and redo. |
| Documentation | Named sections and elevations, drawing sheets, SVG output, [room](examples/rooms.hxon), [opening](examples/opening-schedules.hxon) and material schedules, and CSV export. |

## Next priorities

### 1. Terrain and groundworks

- [x] Pin survey benchmarks and warn about missing IDs or east, north and elevation changes before replacement.
- [ ] Add true north, vertical datums and verified transformations between coordinate systems.
- [x] Save [DXF layer mappings](examples/mapped-survey.hxon), import 3D polyline contours and review changes on reimport.
- [x] Select a [LandXML surface](examples/land-surfaces.hxon) by name, preserve hidden triangles as gaps and clip survey exclusions along mesh edges.
- [x] Draw, edit and remove survey holes in plan using existing survey points.
- [ ] Check imported survey surfaces against independent survey controls.

- [ ] Author terrain points with horizontal coordinates and elevations. Show the surface in plan, 3D and sections.
- [x] Place the building in plan. Set site X, Y, rotation and ground floor elevation while preserving survey points and property setbacks. Recalculate foundations and excavation.
- [x] Draw a separate [property line](examples/ridge-plot.hxon) or copy the survey outline. Edit per-edge setbacks and show the buildable area in plan.
- [x] Derive excavation from strip, pad and raft geometry with editable working clearance. Merge overlapping cuts.
- [ ] Compare existing and proposed ground. Report cut and fill separately in m³ and avoid counting foundation excavation twice.
- [x] Trace [finished terrain runoff](examples/site-drainage.hxon), identify trapped catchments and route downhill channels to outlets.
- [x] Set [downpipe heights from finished grade](examples/roof-to-site.hxon) and trace surface discharge to channels and outlets.
- [x] Locate channel crossings, runoff entering foundation footprints, trapped catchments and unresolved downpipes in plan.
- [x] Draw downhill channels and pick outlets on survey points with a live catchment and warning preview.
- [x] Cut [rectangular and trapezoidal channels](examples/channel-section.hxon) into the terrain, show them in 3D and sections, and report excavation volume.
- [x] Highlight channel cuts entering the building footprint and intersecting concrete in plan and section.
- [x] Add optional mitred retaining wall bases, staged excavation, concrete quantities and drainage clash checks.
- [ ] Add stepped foundations for sloping sites.

**First acceptance case.** Place a building across a slope, change one surveyed
elevation and inspect the same cut in section and 3D. Move the building datum,
undo, save and reopen. Check that the surveyed points stay fixed. For quantities,
compare a simple level excavation with a hand calculation before testing slopes.

### 2. Angled walls and polygonal rooms

- [x] Draw one [polygon room](examples/polygon-room.hxon) on an empty level. Derive mitred walls, a slab, usable area, room schedule, section cuts and plan sheet from one boundary.

- [x] Combine polygon rooms with rectangular rooms and standalone walls on one level. Refuse overlaps, and check picking, sections, solids, strips and rafts.
- [x] Host doors and windows on angled walls. Join [two polygon rooms](examples/shared-angled-wall.hxon) along a complete edge with straight exterior continuations.
- [ ] Agree on coordinate systems, tolerances, offsets and stable references across CadKit, DrawingKit, BIMKit and ArchKit.
- [x] Snap to angled walls and resolve [multiple adjoining rooms](examples/polygon-network.hxon), partial shared edges and T-junctions. Check reversed outlines and opening clearance.
- [x] Carry shared corners and T-junctions through wall rotations, preserve opening IDs and offsets, and reject conflicting edits atomically.
- [x] Display the selected wall’s interior angle in plan and edit it in the Inspector, including reentrant corners and attached branches.
- [x] Persist angle locks across edits and storey copies. Test chained locks, sliding T-junctions and conflicts with formulas and openings.
- [x] Display and edit polygon wall centreline lengths alongside start angles. Check attached branches, angle locks and hosted openings.
- [x] Persist wall length locks through corner edits, rotation, save and storey copies. Test sliding branches and combined angle and length locks.
- [x] Edit polygon wall lengths and angles from plan labels. Preview values, toggle locks and undo a combined edit in one step.
- [x] Drag polygon corners in plan with live previews, shared junctions, opening clearance and dimension locks.
- [x] Build [layered polygon floors](examples/polygon-floor.hxon) with separate solids, section layers and material quantities from the shared slab outline.
- [x] Derive [level strips](examples/polygon-strips.hxon) under polygon walls and shared partitions. Check plan, section, sheet, 3D geometry and concrete quantities.
- [x] Measure [polygon strip excavation](examples/polygon-excavation.hxon), working clearance, buried concrete and backfill on surveyed terrain.
- [x] Step [polygon strips](examples/stepped-polygon.hxon) along X or Y using surveyed grades. Check the angled partition in section and reconcile concrete, excavation and backfill.
- [x] Combine [column pads and polygon strips](examples/polygon-pad.hxon) at angled and stepped intersections. Count concrete and excavation once.
- [x] Add [per-wall bearing overrides](examples/polygon-bearing.hxon) for polygon strips. Preserve continuous support through junctions and resolve partial shared spans.
- [x] Show and edit bearing settings for individual shared spans in plan.
- [x] Model [polygon rafts](examples/polygon-raft.hxon) with projected edges, courtyard downstands, sections, sheets and excavation.

**Acceptance case.** Edit a non-rectangular building with a shared partition and
a hosted opening. Check room identity and dimensions in plan, 3D, sections,
elevations, schedules and exported sheets after editing, undo and reopening.

## Partially implemented

| Area | Remaining work |
| --- | --- |
| Foundations | Rafts currently use the lowest room footprint and replace strips and pads. Handle standalone supports, reinforcement and construction details. Keep structural sizing assumptions explicit. |
| Roofs | Extend existing hip valleys and dormer joins to intersections between independent roofs. Connect roof terminals to services and openings through ceilings. |
| Stair guards | Expose glass clearances, divide runs into equal panels under a maximum width and check short flights, inside turns, landings and slab edges for overlaps. |
| Stair construction and editing | Add mounting options, rail profiles, smooth corner transitions and upper-guard overrides. Add riser and turn handles, live pitch and headroom feedback, stairwell previews and illustrated presets. |
| Editor | Improve snapping and constraint feedback, give multipart rooms direct editing handles, and extend HXON reference navigation and completion. |
| Drawings | Extend existing section and elevation views with direct editing, construction details and clearer annotations. |
| BIM exchange | Exercise the [IFC exporter](ifc/src/Main.hx) with foundations, stairs, layered assemblies and openings. Compare element identities, units and quantities with an independent viewer. |

## Planned

### 3. Construction detailing

- [ ] Model wall-to-floor and wall-to-roof junctions, layer returns around openings, waterproofing and insulation continuity.
- [ ] Detail reinforcement and connections for foundations, columns and beams.
- [x] Assign layered floor finishes per room and schedule finish materials.
- [x] Generate skirting along room walls and schedule installed lengths.
- [x] Set suspended ceiling height and layers per room and schedule ceiling materials.
- [x] Add wall-hosted balconies and terraces with layered surfaces and solid perimeter guards.
- [x] Add glass and metal deck railings with shared corner posts, editable post spacing and material quantities.
- [x] Connect [parapet scuppers](examples/scuppers.hxon) to collectors and hollow downpipes.
- [x] Add flat roof parapets with per-edge controls and [material quantities](examples/parapet.hxon).

### 4. Building services

- [ ] Route plumbing, drainage, electrical circuits and HVAC systems.
- [ ] Derive openings from service routes and update them when hosts or routes move.
- [ ] Report clashes with structure and link each issue to the affected elements in plan and 3D.

## Experimental and research

- [ ] Prototype curved walls and compare arc-based and segmented representations for offsets, hosted openings and quantity accuracy.
- [ ] Evaluate terrain interpolation and handling of breaklines, retaining edges and sparse survey data against known reference surfaces.

## Integration and regression checks

- [ ] Integrate outstanding dimension and viewport edits with the constraint model.
- [ ] From a clean checkout, build the desktop editor and run the native, WebAssembly, BIM geometry and viewport suites.
- [ ] Preserve axis-aligned workflows alongside new geometry. Cover shared boundaries, constrained openings, undo, reopening and exported drawings.
- [ ] Keep reference cases for strip intersections, overlapping pads, raft courtyards, roof openings and stair guard clearances.

When a workflow moves to **Completed**, link a reproducible example or test and
record any remaining limitation under **Partially implemented**. Keep the
[editor guide](../app/ARCHKIT.md) current with the controls users will see.
