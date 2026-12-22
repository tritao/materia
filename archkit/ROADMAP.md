# ArchKit roadmap

ArchKit resolves HXD building models. This roadmap also covers how Materia edits
them and how BIMKit turns them into geometry, drawings and quantities.

**Next milestone — polygon foundations.** Follow angled exterior walls and shared
partitions, then verify concrete quantities at junctions.

[Editor guide](../app/ARCHKIT.md) · [HXD language](LANGUAGE.md) · [Architecture](ARCHITECTURE.md) · [Materia product roadmap](../docs/product/roadmap.md)

## Completed workflows

These workflows were exercised in the development workspace. Some implementation
files and examples still need integration. The clean-checkout check below tracks
what another contributor can reproduce from Git.

| Area | Working today |
| --- | --- |
| Building layout | Storeys, axis-aligned walls, shared boundaries, room detection, multipart spaces, split and merge, and [driving dimensions](examples/driving-dimensions.hxd). |
| Openings | Hosted doors and windows, [shared types](examples/opening-types.hxd), instance overrides, frames, trim, thresholds, marks and schedules. |
| Structure | Columns, beams, [structural frames](examples/framing.hxd), layered floors and walls, and light-gauge steel framing. |
| Foundations | Wall-following strips, column pads with optional pedestals, and rafts with thickened edges. Plan, section, 3D and concrete quantities follow edits. |
| Roofs | Flat, mono, gable and hip roofs, [valleys](examples/valley.hxd), skylights, dormers, chimneys, vents, pipes, edge trim and drainage. |
| Stairs | Straight and turning flights, landings, winders, stairwell cuts, handrails and upper-floor guards. |
| Editor | 2D plan, 3D view, HXD Code tab, Inspector, snapping, selection, undo and redo. |
| Documentation | Named sections and elevations, drawing sheets, SVG output, [room](examples/rooms.hxd), [opening](examples/opening-schedules.hxd) and material schedules, and CSV export. |

## Next priorities

### 1. Terrain and groundworks

- [x] Import CSV, TXT and XYZ points in metres. Preserve the local origin, datum and matching point IDs on replacement.
- [x] Author points in HXD and the Inspector. Triangulate existing ground, draw plan contours, show a 3D surface and cut section profiles.
- [x] Set the building datum relative to the site. Keep surveyed elevations fixed when the building moves.
- [x] Review column mapping, units, point codes, duplicate handling and the replacement summary before committing.
- [x] Place the project origin and local X axis with [two survey controls](examples/control.csv). Record a local grid or EPSG 3763 and preserve placement on replacement.
- [x] Read ASCII DXF model-space POINT elevations and LandXML CgPoints or one triangulated surface with supplied faces.
- [ ] Add persistent benchmark checks, true north, vertical datums and verified transformations between coordinate systems.
- [x] Trace one polygonal site boundary and multiple survey breaklines. Clip contours, sections and earthwork volumes to the [plot](examples/ridge-plot.hxd).
- [x] Read named 3D DXF boundary and breakline polylines and LandXML outer boundary and breakline point lists.
- [ ] Support survey holes, parcel setbacks, arbitrary DXF layer mapping, 3D contours and multiple LandXML surfaces with hidden faces. Check against independent survey controls.
- [ ] Support GeoTIFF elevation rasters, LAS/LAZ point clouds and GeoJSON/Shapefile parcels. Separate ground classification and sampling from surface editing.
- [ ] Coordinate georeferenced IFC models and share sampled existing and proposed surfaces with ProcessKit for excavation simulations.
- [x] Derive excavation from strip, pad and raft geometry with editable working clearance. Merge overlapping cuts.
- [x] Compare existing and proposed ground. Report cut and fill separately in m³ and avoid counting foundation excavation twice.
- [x] Grade one rectangular platform with independent X and Y slopes, cut and fill batters, and optional retaining stems.
- [x] Batter foundation excavations, merge overlapping slopes and measure retaining wall length, face area and stem volume.
- [x] Grade one sloping polygon with vertical edges and multiple exclusions. Report the graded area inside the survey.
- [x] Apply batters or mitred retaining walls to polygonal platforms and their exclusions.
- [x] Override individual edges and entire rings on a [mixed terrace](examples/mixed-terrace.hxd).
- [x] Grade multiple named platforms with independent slopes and elevations. Combine overlapping batters before measuring cut and fill.
- [x] Switch between open excavation and finished terrain. Measure formation fill and backfill separately after deducting buried foundation concrete.
- [x] Step strip bases along X or Y using the finished terrain. Keep [sections and quantities](examples/stepped-strips.hxd) consistent with excavation and backfill.
- [x] Trace [finished terrain runoff](examples/site-drainage.hxd), identify trapped catchments and route downhill channels to outlets.
- [ ] Add retaining wall bases and physical drain profiles. Check drainage against building footprints and connect roof downpipes.

GeoKit holds the project coordinate frame. TerrainKit owns triangulation,
interpolation and contour generation. ArchKit binds the survey to HXD and
Materia provides import, selection and editing. Keep the original survey
independent from proposed grades and simulated digging.

**First acceptance case.** Place a building across a slope, change one surveyed
elevation and inspect the same cut in section and 3D. Move the building datum,
undo, save and reopen. Check that the surveyed points stay fixed. For quantities,
compare a simple level excavation with a hand calculation before testing slopes.

### 2. Angled walls and polygonal rooms

- [x] Draw one [polygon room](examples/polygon-room.hxd) on an empty level. Derive mitred walls, a slab, usable area, room schedule, section cuts and plan sheet from one boundary.

- [x] Host doors and windows on angled walls. Join [two polygon rooms](examples/shared-angled-wall.hxd) along a complete edge with straight exterior continuations.
- [ ] Agree on coordinate systems, tolerances, offsets and stable references across CadKit, DrawingKit, BIMKit and ArchKit.
- [x] Snap to angled walls and resolve [multiple adjoining rooms](examples/polygon-network.hxd), partial shared edges and T-junctions. Check reversed outlines and opening clearance.
- [x] Carry shared corners and T-junctions through wall rotations, preserve opening IDs and offsets, and reject conflicting edits atomically.
- [x] Display the selected wall’s interior angle in plan and edit it in the Inspector, including reentrant corners and attached branches.
- [x] Persist angle locks across edits and storey copies. Test chained locks, sliding T-junctions and conflicts with formulas and openings.
- [x] Display and edit polygon wall centreline lengths alongside start angles. Check attached branches, angle locks and hosted openings.
- [x] Persist wall length locks through corner edits, rotation, save and storey copies. Test sliding branches and combined angle and length locks.
- [x] Edit polygon wall lengths and angles from plan labels. Preview values, toggle locks and undo a combined edit in one step.
- [x] Drag polygon corners in plan with live previews, shared junctions, opening clearance and dimension locks.
- [x] Build [layered polygon floors](examples/polygon-floor.hxd) with separate solids, section layers and material quantities from the shared slab outline.
- [ ] Derive foundations and their drawings from the same polygon boundary model.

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
| Editor | Improve snapping and constraint feedback, give multipart rooms direct editing handles, and extend HXD reference navigation and completion. |
| Drawings | Extend existing section and elevation views with direct editing, construction details and clearer annotations. |
| BIM exchange | Exercise the [IFC exporter](ifc/src/Main.hx) with foundations, stairs, layered assemblies and openings. Compare element identities, units and quantities with an independent viewer. |

## Planned

### 3. Construction detailing

- [ ] Model wall-to-floor and wall-to-roof junctions, layer returns around openings, waterproofing and insulation continuity.
- [ ] Detail reinforcement and connections for foundations, columns and beams.
- [ ] Add balconies, terraces, parapets, suspended ceilings and floor finishes.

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
