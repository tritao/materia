# Materia MCP server

Offers the commands of these services to an MCP client over standard input and output:

| Commands | Service | Reads its changes back with |
| --- | --- | --- |
| `project.*` | `materia.project.commands.ProjectCommandService` | `project.read_assembly_hxon`, `project.save` |
| `arch.*` | `materia.arch.commands.ArchCommandService` | `arch.read_hxon`, `arch.save_plan` |
| `aec.*` | `materia.building.commands.AecCommandService` | `aec.check_house`, `aec.budget`, `aec.export_sheets`, `aec.export_ifc`, `aec.inspect_ifc`, `aec.export_millwork`, `aec.export_package`, `aec.site_check`, `aec.verify`, `aec.render` |
| `blueprint.*` | `materia.cad.blueprint.commands.BlueprintCommandService` | `blueprint.check`, `blueprint.inspect`, `blueprint.edit`, `blueprint.export`, `blueprint.populate_fasteners`, `blueprint.sweep_motion`, `blueprint.simulate_cycle` |
| `cad.*` | `materia.cad.commands.CadCommandService`, `materia.project.commands.DrawingCommandService` | Session: `cad.open_hxon` (`path`/`source`), `cad.validate_hxon` (`path`/`source`), `cad.read_hxon`, `cad.save_document`, `cad.undo`, `cad.redo`. Inspection: `cad.inspect` (`path`/`source` or the open part; `include`: `summary`, `bounds`, `mass`, `topology`, `faces`, `bodies`, `manifold`, `fast_preview`, `sheet_flat` (sheet-metal material and bend table); `density` for uniform-density mass). Editing: `cad.edit_hxon_field`, `cad.edit_face` (`push_pull`, `offset_sketch`, `offset_brep`, `delete_face`, `fillet_shaped`), `cad.set_material`. Export: `cad.export` (`step`, `stl`, `flat_dxf`, `flat_svg`, `svg_views`, `png_views`; `path`/`source` or the open part). Drawings: `cad.validate_drawing` (`path`/`source`), `cad.export_drawing`. |
| `assembly.*` | `materia.cad.commands.AssemblyCommandService` | `assembly.read_definition`, `project.save` |
| `cam.*` | `materia.cam.commands.CamCommandService` | `cam.list_tools`, `cam.compile_job`, `cam.verify_job`, `cam.export_gcode`, `cam.nest_sheet` |
| `cnc.*` | `materia.cnc.commands.CncCommandService` | `cnc.read_gcode`, `cnc.save_gcode` |
| `stock.*` | `materia.stock.commands.StockCommandService` | `stock.inspect` |
| `simulation.*` | `materia.sim.commands.SimulationCommandService` | `simulation.list_bodies` |

One session (`McpSession`) holds each document once: the project, the CAD part, the building plan, the CNC program with the
stock it cuts, and the simulation. The project's assembly is the one the `assembly.*` commands edit, so `project.*` and `assembly.*` commands see each other's
changes at once and share one undo history. `project.inspect_session` reports every open document as it is.

Changes live in the server's memory until a save command writes them, and it replaces a file only with `overwrite`:

- `project.save` writes a scene as `.mtrg`. Any other assembly becomes `.assembly.hxon`, where an edit changes only the
  fields it is about and keeps the comments and formulas of the rest, or the bare definition as `.assembly.json`. New HXON
  source holds components, occurrences and mates; an assembly opened from a definition that has more, such as joints, is
  saved as `.assembly.json`. The result's `leftOut` says what the format cannot hold.
- `cad.save_document` writes the part and `arch.save_plan` the plan. `--project`, `--part` and `--building` open these files.
  `--building` and `--project` also open a [variant](../../core/project/authoring/README.md#document-variants) of a
  building or an assembly. `arch.save_plan` and `project.save` then write the changes to a variant file in the same folder,
  and never to a file it builds on. `project.save` to an `.assembly.json` file writes the whole composed assembly.
- `cnc.save_gcode` writes the open program as LinuxCNC G-code, with its canned cycles and cutter compensation worked out.

A `tools/call` with a `progressToken` in its `_meta` gets `notifications/progress` messages before its answer from the commands
that can run long: `simulation.step` counts ticks, and `stock.cut_program` moves. Each sends at most a hundred. A program that
calls the handlers itself passes a `ProgressReporter`, which gets typed events.

An edit of an assembly opened from HXON needs a `#id` on the source block it changes. A scene takes new occurrences only of
components it has geometry for. The simulation is a simplified one without contacts, for diagnosis only.

The `aec.*` commands run headless AEC verification, budgeting, sheet export, and multi-building site checks directly on `.hxon` files or inline sources (with optional `source_path` for resolving `import` statements):

- `aec.check_house` (`path` or `source`, optional `source_path`): loads the building with structural framing enabled and runs `BuildingCheck`, `ResolvedFraming`, `ServiceReview.clashes`, `ConnectionAudit`, and Portuguese building-code checks (`codes-pt`). Returns `building`, `framing`, `clashes`, `steel_audit`, `codes_pt`, `problems`, and `ok`.
- `aec.budget` (`path` or `source`, optional `source_path`, optional `catalog_path`): computes the reconciled `BuildingBudget` (and residential team-vs-hired rate-sheet totals when present, plus optional `SupplyCatalog` / `SupplyPlan` pricing). Returns `grand_total_ex_vat`, `grand_total_inc_vat`, `team_total_inc_vat`, `hired_total_inc_vat`, `accounted_count`, `unresolved_count`, `reconciled`, and per-chapter `chapters`.
- `aec.export_sheets` (`path` or `source`, `output_path` or `output_dir`, `format`: `"pdf" | "svg" | "dxf"`, optional `sheet_id`, optional `source_path`): auto-generates delivery sheets via `DrawingSet.createDeliverySet` when the building has no authored sheets, composes them with `Sheets.compose`, and writes a single sheet (`sheet_id` → `output_path`) or full set (multi-page PDF or per-sheet `.svg`/`.dxf` files in `output_dir`). Returns `format`, `sheet_count`, `sheet_ids`, `sheet_numbers`, and `files`.
- `aec.export_ifc` (`path` or `source`, optional `output_path`, optional `source_path`): exports a building to pure-data IFC4 STEP (`.ifc`, zero OCCT, Wasm-safe) via `materia.bim.IfcExporter`. Writes atomically to `output_path` when supplied, or returns the IFC4 STEP text inline in `ifc`. Returns `building_id`, `building_label`, `output_path`, `byte_length`, `storey_count`, `wall_count`, `opening_count`, and `ifc`.
- `aec.inspect_ifc` (`path` or `source`, optional `strict_warnings`): parses and validates an IFC4 STEP (`.ifc`) file or inline source using the pure-data `materia.bim.IfcReader` (zero OCCT, Wasm-safe). Returns `ok`, `schema`, `file_name`, `author`, `organization`, `originating_system`, `entity_count`, `project_name`, `site_count`, `building_count`, `storey_count`, `storey_names`, `element_count`, `element_counts`, `property_set_count`, `quantity_set_count`, `error_count`, `warning_count`, and `diagnostics`.
- `aec.export_millwork` (`path` or `source`, `output_dir`, optional `source_path`): analyzes cabinetry/millwork and writes `cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`, and nested AutoCAD R12 CNC `sheet-*.dxf` cutting diagrams to `output_dir`. Returns counts (`unit_count`, `panel_count`, `sheet_count`, `utilization_percent`, `hardware_item_count`, `edge_banding_m`, `mep_errors`, `mep_warnings`), `files`, and `summary`.
- `aec.export_package` (`path` or `source`, `output_dir`, optional `source_path`, optional `catalog_path`, optional `formats`: subset of `"pdf" | "svg" | "dxf" | "ifc"`): builds and saves a full `BuildingPackage` delivery folder (`drawings.pdf`, per-sheet `.pdf` PDF/A-2b, `.svg`, and `.dxf` drawings, pure-data IFC4 STEP `model.ifc`, BOQ/budgets, steel cut lists, House Assembly Manual, schedules, `rules-pt.csv`, and `index.md`). Returns `revision`, `output_dir`, `sheet_count`, `files`, `total_cost_ex_vat`, `total_cost_inc_vat`, `team_total_inc_vat`, `hired_total_inc_vat`, `ok`, `problems`, and `summary`.
- `aec.site_check` (`path` or `source`, optional `source_path`): loads a multi-building `Site` `.hxon` document via `SiteDocument` and runs `SiteCheck` and `SiteBudget`. Returns `buildings` (`id`, `label`, `x`, `y`, `z`, `yaw`), `problems`, `ok`, `coverage_ratio`, `budget_inc_vat`, and `earthworks`.
- `aec.verify` (`path` or `source`, optional `source_path`, `catalog_path`, `max_cost` in EUR including VAT, `max_steel_kg`, `strict_warnings`): runs the engineering gate of `materia verify` on a building or a `Site`, told apart by the root block or the `.site.hxon` extension. Returns `passed`, `kind` (`"building"` or `"site"`), `target_id`, `target_label`, `checks` (`name`, `status`: `"pass" | "warn" | "fail" | "skip"`, `summary`, `issues`), `metrics`, and `summary`. A failed check is a result with `passed` false; only a document that does not load, or a wrong argument, is an error.
- `aec.render` (`path` or `source`, `output_path`, optional `source_path`, `width`, `height`, `views`, `azimuth_deg`, `elevation_deg`, `section_axis`, `section_offset_mm`, `show_edges`, `show_axes`, `perspective`, `show_grid`, `background`, `backend`: `auto|gpu|cpu`, `include_framing`, `include_services`): renders any building `.hxon` or multi-building `Site` `.hxon` to a shaded multi-angle or custom-orbit PNG using `HeadlessSceneRenderer` (with CPU fallback).

The `blueprint.*` commands verify, inspect, edit, export, motion-sweep and cycle-simulate ADR-006 `ComponentAssembly` `.assembly.hxon` machines headlessly. Each call is stateless: it takes a file `path` or inline `source` (with `sourcePath` naming where it would live, so that sibling `.part.hxon` files and sub-assemblies resolve).

- `blueprint.check` (`path` or `source`, optional `source_path`, `params`, `sweep_samples`, `floor_z`): evaluates the `ComponentAssembly`, verifies any sibling `.lock.hxon` lockfile (`pinned` / `missing` / `drifted` / `corrupted`), compiles all occurrences through `BlueprintCompiler`, and runs Layer 2 `BlueprintIntegrity.check` plus full-stroke kinematic `checkSweep` when bounded kinematic joints exist.
- `blueprint.inspect` (`path` or `source`, optional `sourcePath`, `params`, `variant`, `include`): returns the asked sections in one answer; `include` defaults to `summary`, `poses`, `mates`.
  - `summary`: identity, resolved/unresolved counts, diagnostics, `parameters`, `variants`, overall bounds, connections, promoted ports.
  - `poses`: every occurrence's `id`, `componentId`, `bodyName`, `positionMm`, `quaternion`, world bounds and ports.
  - `mates`: kind, both ends with their `TopologyAnchor` status (`ResolvedExact`, `ResolvedAlias`, `ResolvedRelative`, `ResolvedGeometric`, `Ambiguous`, `Missing`), and the `dof` the mate leaves.
  - `mass`: total mass, centre of gravity, principal inertia, and each occurrence's mass and material.
  - `bom`: `lines` of identical occurrences (`componentId`, `material`, `quantity`, `unitMassKg`, `totalMassKg`) and the `purchasing` lines.
  - `clashes`: rest interference and fixed-mate contact from `BlueprintIntegrity`.
  - `joints`: kinematic joints with axes, limits, values and home.
- `blueprint.edit` (`mode`, `path` or `source`, `write`): edits losslessly, recompiles, and returns `{ ok, mode, id, source, wrotePath, resolvedCount, unresolvedCount, diagnostics }`. With `write`, the file is written only when `ok`. A field of another mode is refused.
  - `insert`: `componentId`, `id`, `label`, `positionMm`, `inputs` (`[{name, value}]`).
  - `add_mate`: `kind` (`fixed`, `coaxial`, `planar`, `parallel`, `perpendicular`, `distance`, `angle`, `revolute`, `prismatic`), `fromInstance`, `fromPort`, `toInstance`, `toPort`, `offsetMm`, `angleDeg`, and for joints `mateAxis`, `min`, `max`. A `fixed` mate also clears the moved occurrence's authored pose.
  - `add_pattern`: `kind` (`linear`, `circular`, `grid`, `mirror`), `sourceOccurrence`, `count`, `spacingMm`, `axis`, `count2`, `spacing2Mm`, `axis2`, `centerMm`, `totalAngleDeg`, `planeOriginMm`, `planeNormal`.
  - `set_param`: `name`, `value` (HXON expression).
  - `set_material`: `id`, `material` (a built-in material ID or alias).
- `blueprint.export` (`path` or `source`, `format`, `outputPath`, optional `sourcePath`, `variant`, `params`, `linearDeflection`, `overwrite`, and shaded render options `width`, `height`, `views`, `azimuthDeg`, `elevationDeg`, `sectionAxis`, `sectionOffsetMm`, `showEdges`, `perspective`, `showGrid`, `background`, `backend`: `auto|gpu|cpu`, `explode`, `explodeMode` for `render_png`): `format` is `step`, `stl`, `bom_json`, `bom_csv`, `mjcf`, `drawing_pdf`, `drawing_svg`, `drawing_dxf`, `render_png` (headless GPU `SceneRenderer` with CPU fallback, including 3D exploded views with dashed trail lines), or `bundle` (all 8 manufacturing/drawing artifacts into the directory `outputPath`).
  - `render_png`, `drawing_svg`, `drawing_dxf`, `drawing_pdf` and the drawings in `bundle` also take `explode` (0–1, default 0: assembled) and `explodeMode` (`mate_axis`, the default: mated parts slide off their parents along the mate axis; or `radial`); drawings also take `autoBalloons` (default true). An exploded sheet draws trail lines (DXF layer `EXPLODE_TRAILS`), balloons the items around one view, lists `MASS (kg)` in the parts list where masses are known, and omits the generated dimensions, which would measure the spread-out parts.
- `blueprint.populate_fasteners` (`path` or `source`, optional `sourcePath`, `outputPath`, `overwrite` (default true), `headStyle`: `auto|shcs|hex|countersunk`, `includeWashers` (false), `includeNuts` (true), `parametricMates` (true)): adds ISO screws (4762, 4017, 10642), washers and nuts to the coaxial holes of the assembly. A threaded face fixes the size of its tapped hole; diameters decide only for unthreaded bores. A counterbore takes a socket head cap screw and a 90° countersink a countersunk screw; `headStyle` applies to flat faces. With `parametricMates` each fastener is mated to a named hole face (`from = "<occurrence>.face-max:<name>"` or `face-min:`; `face:<selector>` is the face's own frame), so it follows edits of the parts; holes without a persistent face name, such as imported ones, get world coordinates. Screw lengths are not revised by later edits. Returns `ok`, `insertedCount`, `skippedExisting`, `matches`, `insertedOccurrences`, `warnings`, `source` and `outputPath`; a second run adds nothing.
- `blueprint.sweep_motion` (`path` or `source`, optional `sourcePath`, `variant`, `params`, `stepsPerJoint` (2–25, default 5), `includeCorners` (default true, for 2–4 joints), `maxSamples` (default 64), `linearAccelMs2` (2), `angularAccelRadS2` (5), `frictionCoeff` (0.15), `jointRanges` as `[{joint, min, max}]`, `renderOutputPath`, `renderWidth`, `renderHeight`, `renderFrames` (2–8, default 4), `perspective`, `backend`): moves every uncoupled kinematic joint through its limits (an unlimited one through ±50 mm, ±90°, or ±180° if `continuous`) without recompiling a solid, and returns `ok`, `assemblyName`, `sampleCount`, `jointCount`, `sweptEnvelope`, `occurrenceEnvelopes`, `dynamicClashes` (`a`, `b`, `firstClashQ`, `worstClashQ`, `maxOverlapVolumeMm3`, `clashSampleCount`, `midStrokeOnly`), `midStrokeClashCount`, `actuatorLoads` (`movedMassKg`, `movedOccurrences`, `staticLoad` and `peakDynamicLoad` in `N` or `N*m`, `worstPoseQ`), `warnings`, and `renderOutputPath`. When `renderOutputPath` is set, writes a horizontal keyframe filmstrip PNG with shared framing and alert-red clash highlighting. Gravity is along -Z. Only the sampled poses are checked, so a thin obstacle between two samples is missed; envelopes of parts turned by other than right angles are the box around the turned box. Joints inside flexible sub-assemblies are not swept.
- `blueprint.simulate_cycle` (`path` or `source`, optional `sourcePath`, `variant`, `params`, `waypoints`, `jointLimits`, `frictionCoeff` (0.15), `sampleIntervalSeconds` (0.05, clamped to 0.01–0.5), `maxSamples` (200), `checkClashes` (true), `renderOutputPath`, `renderWidth`, `renderHeight`, `renderFrames` (2–8, default 4), `perspective`, `backend`): times a cycle through two or more `waypoints` (`{label, joints: [{joint, value}], dwellSeconds, speedScale}`, mm or degrees; an omitted joint holds its previous value, or home at the first). Each move is a synchronized point-to-point trapezoid under each joint's `jointLimits` (`{joint, maxVelocity, maxAccel, ratedLoad, peakLoad}`; defaults 500 mm/s and 2000 mm/s², or 180°/s and 720°/s²), and `speedScale` applies to the move that arrives at its waypoint. Returns `ok`, `totalCycleTimeSeconds`, `motionTimeSeconds`, `dwellTimeSeconds`, `cyclesPerHour`, `bottleneckJoint`, `bottleneckSharePercent`, `sampleCount`, `segments`, `sweptEnvelope`, `trajectoryClashes` (with `firstClashTimeSeconds`, `segmentIndex`, `worstClashQ`), `limitViolations`, `actuatorMetrics` (`rmsLoad` and `peakLoad` in `N` or `N*m` over the whole cycle including dwells, `speedAtPeakLoad`, `peakPowerW`, `averagePowerW`, `thermalOverload`, `peakOverload`), `warnings`, and `renderOutputPath`. When `renderOutputPath` is set, writes a horizontal keyframe filmstrip PNG across the cycle duration with shared framing and alert-red clash highlighting. The waypoints are run once: add the return move to count it. Clashes are seen only at the sampled times, ramp transitions and waypoints included. Loads are gravity (-Z), sliding friction and inertia, with coupled joints reflected onto their drivers; centrifugal, Coriolis and inertial cross-coupling between independent joints are not modelled.

`cad.export` (`format`, `outputPath`, optional `path` or `source`, `body`, `overwrite`, `deflection` for `stl`, `width`/`height` for `svg_views`/`png_views`, and `views`, `azimuthDeg`, `elevationDeg`, `sectionAxis`, `sectionOffsetMm`, `showEdges`, `background`, `backend`: `auto|gpu|cpu` for `png_views`) writes a part as STEP, binary STL, a sheet-metal flat-pattern DXF or SVG, a 4-view wireframe SVG, or a headless shaded multi-angle PNG. Without `path` or `source` it exports the open part.

The `cam.*` commands are stateless: each reads the documents it names (`path` or inline `source`) and closes them.

- `cam.list_tools` (optional `kind`, `material`): the built-in cutting tools, with recommended `rpm`, feeds (mm/min) and stepdown for `material`.
- `cam.compile_job` (`path` or `source`, optional `partSource`, `dialect`: `linuxcnc` | `grbl`, `includeGcode`): compiles a `.job.hxon` against its `.part.hxon`, checking fixtures and stock bounds. Returns per-operation speeds, depths, times, forces and powers, warnings, and move and G-code line counts.
- `cam.verify_job` (`path` or `source`, optional `partSource`, `dialect`, `resolutionMm` = 0.5, `toleranceMm` = 0.05): cuts the compiled program from the job's declared stock in 3D and compares what is left with the job's part. Returns `passed`, removed, leftover and gouged volumes, the `gougingLines` of the G-code, and `rapid`, `shank` and `holder` contacts (`contactCount`, the first 100 in `contacts`), with the times and loads of `cam.compile_job`. It passes when there is no contact and no gouging line. A job without a `part` is checked for contacts only.
- `cam.export_gcode` (the inputs of `cam.compile_job`, `outputPath`, `overwrite`): writes the G-code atomically. GRBL output pauses with `M0` for each tool change and has no `G64`.
- `cam.nest_sheet` (`parts`: `[{path | source, body, quantity}]`, `sheetWidthMm`, `sheetHeightMm`, `kerfMm` = 2, `marginMm` = 5, `outputDxfPath`, `overwrite`): nests sheet-metal flat patterns and flat XY plates. Parts of different materials or thicknesses go on separate sheets. A placement gives the lower-left corner of the turned blank; a blank too large for the sheet counts in `unplacedCount`. The DXF holds the sheets side by side, with arcs as 0.1 mm chords and without bend lines.

The `cnc.*` and `stock.*` commands check a milling program before it reaches a machine:

1. `cnc.configure_machine` describes the machine: `tools`, `workOffsets`, `home`, and `travel` or `clearTravel`. It
   changes all of what it is given or nothing, and refuses a machine the open program cannot run on. A program's first move
   comes from the home. `cnc.check_gcode` lists the problems of a program (`path` or `source`) with their lines, and
   `cnc.open_gcode` (`path` or `source`) opens a valid one.
2. `stock.create` starts a block with given corners, or one around the open CAD part.
3. `stock.cut_program` cuts the open program from it, and reports the volume each tool removed and the lines where a rapid
   move, a shank or a holder went into material.
4. `stock.compare_part` gives the volume left on the CAD part and the volume cut into it, with the lines that did.

These commands take millimetres. The stock, the machine and the CAD part share one coordinate system, so a work offset is
where the program's zero is on the part. The volumes are as exact as the stock's `resolution` is fine.

Arguments that do not fit a tool's schema are answered with the JSON-RPC error `-32602`. A command that refuses returns a
result with `isError`, whose `structuredContent.error` has the stable `code` and the `message`.

```sh
haxeon/scripts/haxeon run --project tools/mcp -- --building "$PWD/aec/arch/examples/stack.hxon"
```

An MCP client can start the server with that command: the program reads the command's own input, and the build reports its
progress on the error stream, so the output carries only the protocol. To start without checking the build each time, build
the server once and give the client the program instead:

```sh
haxeon/scripts/haxeon build --project tools/mcp
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl --building aec/arch/examples/stack.hxon
```

`haxeon run` starts the server in `tools/mcp`, so give it absolute paths. `--help`, after the `--` of `haxeon run`, lists
the files the server can open at the start. Use `--domains cad,project` (or `aec`, `arch`, `assembly`, `cam`, `cnc`, `stock`,
`simulation`) to expose only the command domains your client needs.

## Direct CLI mode (`check`, `inspect`, `render`, `export`, `verify`)

The same binary also runs file-first headless commands directly (printing JSON and exiting without starting an MCP server):

```sh
# Validate any .part.hxon, ADR-006 or legacy .assembly.hxon, .drawing.hxon, .ifc, .site.hxon, or building .hxon
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl check bracket.part.hxon
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl check machines/xyz-stage/xyz-stage.assembly.hxon
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl check bracket.drawing.hxon
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl check house.ifc --strict-warnings
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl check estate.site.hxon

# Inspect dimensions, topology, mass, fast-preview, ADR-006 parameters/occurrences/joints/bounds/BOM, drawing sheets, IFC4 models, sites, or rooms
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl inspect bracket.part.hxon --topology --mass --fast-preview
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl inspect machines/picking-station/picking-station.assembly.hxon --param rack_shelves=4
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl inspect bracket.drawing.hxon
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl inspect house.ifc --human
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl inspect estate.site.hxon

# Render a headless shaded multi-angle PNG (surfaceless GPU SceneRenderer with CPU fallback) or a 4-view wireframe SVG
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render bracket.part.hxon --out preview.png
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render bracket.part.hxon --out section.png --section-axis y --azimuth 35 --elevation 25
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render machines/xyz-stage/xyz-stage.assembly.hxon --out xyz-stage.png --background dark
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render machines/xyz-stage/xyz-stage.assembly.hxon --out xyz-sweep.png --sweep-frames 4 --views iso --perspective
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render machines/cnc-router/jobs/mount-plate.job.hxon --out mount-plate-cut.png --cut-stock --resolution 1.0 --views iso --perspective
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render house.hxon --out house.png --perspective --grid
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render estate.site.hxon --out estate.png --azimuth 35 --elevation 30 --perspective
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render scene.mtrg --out scene.png
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl render bracket.part.hxon --out preview.svg

# Export ADR-006 machines (step, stl, bom-json, bom-csv, mjcf, pdf, svg, dxf, bundle), parts, 2D drawings, AEC sheets/IFC, or full AEC delivery packages
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export machines/xyz-stage/xyz-stage.assembly.hxon --format step --out xyz-stage.step
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export machines/xyz-stage/xyz-stage.assembly.hxon --format bundle --out exports/xyz-stage
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export bracket.part.hxon --out bracket.step
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export bracket.drawing.hxon --out bracket-drawing.pdf
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export house.hxon --out sheets.pdf
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export house.hxon --format ifc --out house.ifc
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl export house.hxon --package exports/house-package
```

### `verify`: the engineering gate

`verify` exits with 0 when every check passes and with 1 otherwise, and prints a JSON report, or a readable one with
`--human`. The document selects the checks:

| Document | Checks | Limits |
| --- | --- | --- |
| `.project.hxon`, `.assembly.hxon` | `lockfile`, `geometry`, `jobs`, `cycle_time`, `bom` | `--max-cycle-time` (s), `--max-mass` (kg), `--max-cost` (USD) |
| building `.hxon` | `architecture`, `codes_pt`, `framing`, `millwork_mep`, `budget` | `--max-mass` (kg of steel), `--max-cost` (EUR with VAT) |
| `.site.hxon`, or a `.hxon` with a `Site` root | `site_urbanism`, `buildings`, `site_budget` | the same, over all buildings |
| `.ifc` | pure-data IFC4 STEP parse, header, references, GlobalIds, spatial hierarchy, containment | `--strict-warnings` |

```sh
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl verify machines/cnc-router/materia.project.hxon --max-cycle-time 600
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl verify house.hxon --max-cost 130000 --max-mass 3000 --human
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl verify estate.site.hxon --catalog supplies.hxon --strict-warnings
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl verify house.ifc --strict-warnings --human
```

On buildings and sites, warnings do not fail a check unless `--strict-warnings` is given. Rules that the model cannot
settle and that a designer has to decide count as warnings. `--catalog` prices general buildings. A house is priced by the
housing rate sheet with the team assembling its frame, which the catalog does not change. MCP clients call the same gates as
`project.verify` and `aec.verify`.
