# Materia MCP server

Offers the commands of these services to an MCP client over standard input and output:

| Commands | Service | Reads its changes back with |
| --- | --- | --- |
| `project.*` | `projectkit.commands.ProjectCommandService` | `project.read_assembly_hxon`, `project.save` |
| `arch.*` | `archkit.commands.ArchCommandService` | `arch.read_hxon`, `arch.save_plan` |
| `aec.*` | `buildingkit.commands.AecCommandService` | `aec.check_house`, `aec.budget`, `aec.export_sheets`, `aec.export_ifc`, `aec.inspect_ifc`, `aec.export_millwork`, `aec.export_package`, `aec.site_check`, `aec.verify` |
| `blueprint.*` | `componentkit.commands.BlueprintCommandService` | `blueprint.check`, `blueprint.inspect`, `blueprint.export` |
| `cad.*` | `cadkit.commands.CadCommandService`, `cadkit.commands.CadDirectCommandService`, `projectkit.commands.DrawingCommandService` | `cad.inspect` (`path`/`source` or the open part), `cad.edit_face` (`push_pull`, `offset_sketch`, `offset_brep`, `delete_face`), `cad.open_hxon` (`path`/`source`), `cad.validate_hxon` (`path`/`source`), `cad.validate_drawing` (`path`/`source`), `cad.read_hxon`, `cad.inspect_hxon`, `cad.inspect_topology`, `cad.check_fast_preview`, `cad.render_views_svg`, `cad.export_drawing`, `cad.save_document`, `cad.export_step`, `cad.export_stl`, `cad.export_sheet_flat` |
| `assembly.*` | `cadkit.commands.AssemblyCommandService` | `assembly.read_definition`, `project.save` |
| `cnc.*` | `cnckit.commands.CncCommandService` | `cnc.read_gcode`, `cnc.save_gcode` |
| `stock.*` | `stockkit.commands.StockCommandService` | `stock.inspect` |
| `simulation.*` | `nativekit.sim.commands.SimulationCommandService` | `simulation.list_bodies` |

One session (`McpSession`) holds each document once: the project, the CAD part, the building plan, the CNC program with the
stock it cuts, and the simulation. The project's assembly is the one the `assembly.*` commands edit, so `project.*` and `assembly.*` commands see each other's
changes at once and share one undo history. `project.inspect_session` reports every open document as it is.

Changes live in the server's memory until a save command writes them, and it replaces a file only with `overwrite`:

- `project.save` writes a scene as `.mtrg`. Any other assembly becomes `.assembly.hxon`, where an edit changes only the
  fields it is about and keeps the comments and formulas of the rest, or the bare definition as `.assembly.json`. New HXON
  source holds components, occurrences and mates; an assembly opened from a definition that has more, such as joints, is
  saved as `.assembly.json`. The result's `leftOut` says what the format cannot hold.
- `cad.save_document` writes the part and `arch.save_plan` the plan. `--project`, `--part` and `--building` open these files.
  `--building` and `--project` also open a [variant](../../core/projectkit/authoring/README.md#document-variants) of a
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
- `aec.export_ifc` (`path` or `source`, optional `output_path`, optional `source_path`): exports a building to pure-data IFC4 STEP (`.ifc`, zero OCCT, Wasm-safe) via `bimkit.IfcExporter`. Writes atomically to `output_path` when supplied, or returns the IFC4 STEP text inline in `ifc`. Returns `building_id`, `building_label`, `output_path`, `byte_length`, `storey_count`, `wall_count`, `opening_count`, and `ifc`.
- `aec.inspect_ifc` (`path` or `source`, optional `strict_warnings`): parses and validates an IFC4 STEP (`.ifc`) file or inline source using the pure-data `bimkit.IfcReader` (zero OCCT, Wasm-safe). Returns `ok`, `schema`, `file_name`, `author`, `organization`, `originating_system`, `entity_count`, `project_name`, `site_count`, `building_count`, `storey_count`, `storey_names`, `element_count`, `element_counts`, `property_set_count`, `quantity_set_count`, `error_count`, `warning_count`, and `diagnostics`.
- `aec.export_millwork` (`path` or `source`, `output_dir`, optional `source_path`): analyzes cabinetry/millwork and writes `cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`, and nested AutoCAD R12 CNC `sheet-*.dxf` cutting diagrams to `output_dir`. Returns counts (`unit_count`, `panel_count`, `sheet_count`, `utilization_percent`, `hardware_item_count`, `edge_banding_m`, `mep_errors`, `mep_warnings`), `files`, and `summary`.
- `aec.export_package` (`path` or `source`, `output_dir`, optional `source_path`, optional `catalog_path`, optional `formats`: subset of `"pdf" | "svg" | "dxf" | "ifc"`): builds and saves a full `BuildingPackage` delivery folder (`drawings.pdf`, per-sheet `.pdf` PDF/A-2b, `.svg`, and `.dxf` drawings, pure-data IFC4 STEP `model.ifc`, BOQ/budgets, steel cut lists, House Assembly Manual, schedules, `rules-pt.csv`, and `index.md`). Returns `revision`, `output_dir`, `sheet_count`, `files`, `total_cost_ex_vat`, `total_cost_inc_vat`, `team_total_inc_vat`, `hired_total_inc_vat`, `ok`, `problems`, and `summary`.
- `aec.site_check` (`path` or `source`, optional `source_path`): loads a multi-building `Site` `.hxon` document via `SiteDocument` and runs `SiteCheck` and `SiteBudget`. Returns `buildings` (`id`, `label`, `x`, `y`, `z`, `yaw`), `problems`, `ok`, `coverage_ratio`, `budget_inc_vat`, and `earthworks`.
- `aec.verify` (`path` or `source`, optional `source_path`, `catalog_path`, `max_cost` in EUR including VAT, `max_steel_kg`, `strict_warnings`): runs the engineering gate of `materia verify` on a building or a `Site`, told apart by the root block or the `.site.hxon` extension. Returns `passed`, `kind` (`"building"` or `"site"`), `target_id`, `target_label`, `checks` (`name`, `status`: `"pass" | "warn" | "fail" | "skip"`, `summary`, `issues`), `metrics`, and `summary`. A failed check is a result with `passed` false; only a document that does not load, or a wrong argument, is an error.

The `blueprint.*` commands run headless verification, inspection, and production artifact export directly on ADR-006 `ComponentAssembly` `.assembly.hxon` machines (auto-discovering sibling `.part.hxon` files, sub-assemblies, and `materia.lock.hxon` lockfiles, with optional `params` overrides):

- `blueprint.check` (`path` or `source`, optional `source_path`, `params`, `sweep_samples`, `floor_z`): evaluates the `ComponentAssembly`, verifies any sibling `.lock.hxon` lockfile (`pinned` / `missing` / `drifted` / `corrupted`), compiles all occurrences through `BlueprintCompiler`, and runs Layer 2 `BlueprintIntegrity.check` plus full-stroke kinematic `checkSweep` when bounded kinematic joints exist.
- `blueprint.inspect` (`path` or `source`, optional `source_path`, `params`): returns assembly `id`/`name`, typed `parameters` (with value, unit, and `min`/`max` hints), resolved `occurrences` (component ref, world pose, OCCT world bounds, ports), kinematic `joints`, overall `bounds`, aggregated `bom`, `connections`, and `promoted_ports`.
- `blueprint.export` (`path` or `source`, `format`: `"step" | "stl" | "bom-json" | "bom-csv" | "mjcf" | "pdf" | "svg" | "dxf" | "bundle"`, optional `output_path`, `output_dir`, `source_path`, `params`, `linear_deflection`, `overwrite`): exports exact OCCT STEP, binary STL, schema-v1 BOM JSON, RFC-4180 BOM CSV, MuJoCo MJCF XML, multi-view HLR 2D drawing sheets (PDF/SVG/DXF), or a full 8-artifact `bundle` directory.

The `cnc.*` and `stock.*` commands check a milling program before it reaches a machine:

1. `cnc.set_tool`, `cnc.set_work_offset`, `cnc.set_home` and `cnc.set_travel` describe the machine; a program's first move
   comes from its home. `cnc.check_gcode` lists the problems of a program with their lines, and `cnc.open_gcode` opens a
   valid one.
2. `stock.create` starts a block with given corners, or one around the open CAD part.
3. `stock.cut_program` cuts the open program from it, and reports the volume each tool removed and the lines where a rapid
   move, a shank or a holder went into material.
4. `stock.compare_part` gives the volume left on the CAD part and the volume cut into it, with the lines that did.

These commands take millimetres. The stock, the machine and the CAD part share one coordinate system, so a work offset is
where the program's zero is on the part. The volumes are as exact as the stock's `resolution` is fine.

Arguments that do not fit a tool's schema are answered with the JSON-RPC error `-32602`. A command that refuses returns a
result with `isError`, whose `structuredContent.error` has the stable `code` and the `message`.

```sh
haxeon/scripts/haxeon run --project tools/mcp -- --building "$PWD/aec/archkit/examples/stack.hxon"
```

An MCP client can start the server with that command: the program reads the command's own input, and the build reports its
progress on the error stream, so the output carries only the protocol. To start without checking the build each time, build
the server once and give the client the program instead:

```sh
haxeon/scripts/haxeon build --project tools/mcp
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl --building aec/archkit/examples/stack.hxon
```

`haxeon run` starts the server in `tools/mcp`, so give it absolute paths. `--help`, after the `--` of `haxeon run`, lists
the files the server can open at the start. Use `--domains cad,project` (or `aec`, `arch`, `assembly`, `cnc`, `stock`,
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

# Render a 4-view orthographic SVG preview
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
