# BimKit

BimKit is organized into three layers with a single canonical semantic BIM model:

- **`bimkit.core`** ([`aec/bimkit/core`](core/README.md)): The headless, pure-Haxeon `Building` semantic model consumed by `archkit`, `framingkit`, `cabinetrykit`, `codes-pt`, and `bimkit.geometry`. All architectural authoring (`archkit` HXON `Building` documents and programmatic builders) targets `bimkit.core.Building`.
- **`bimkit.geometry`** ([`aec/bimkit/geometry`](geometry/README.md)): Projects `bimkit.core.Building` snapshots into CadKit solids, detailed joinery definitions (`OpeningDefinition`), layered walls and slabs, live incremental updates (`LiveModel`), and volume verification.
- **`bimkit`** (this package): The CadKit-backed BIM projection runtime, vocabulary (`BimSchema`), hosting and wall-cut mechanics (`BimDocument`, `WallRole`, `WallLayers`, `HostRelationship`), JSON persistence (`BimCodec`), and IFC4 STEP exporter (`IfcExporter`, `IfcWallPart`, `IfcCeiling`, `IfcSolidMesh`). It depends only on `cadkit`.

## CadKit Projection Runtime (`BimDocument`)

`BimDocument` is a typed façade over a normal CadKit `Document`. BIM classification and a wall's uncut authored feature live in typed element properties. Hosting lives in a core `bim.host` relationship with typed along, sill, output, and unhost-state properties. `DocumentCodec` persists BIM data together with geometry, definitions, and other document state; `BimCodec.encode()` and `BimCodec.decode()` delegate directly to the current `DocumentCodec` schema version.

The spatial façade creates geometry-free Project, Site, Building, Storey, and Space objects. Project → Site → Building → Storey is stored with `bim.aggregates`; Storey contents use `bim.contains`. BIM classes remain typed properties on generic CadKit elements. A Storey can reference separate CadKit Level datums for its base and top, and hierarchy/containment edits participate in document undo and redo.

Opening Types are authored CadKit subgraph definitions with typed length inputs and named `body`/`opening` outputs. `bimkit.geometry.OpeningDefinition` supplies rich joinery subgraphs from `bimkit.core.Opening`; `BimDocument.createWindowDefinition()` and `createDoorDefinition()` provide minimal rectangular subgraphs for direct `BimDocument` consumers and tests. Instances use CadKit's instance machinery and the same hosted-opening validation path, so type edits update shared instances and `makeUnique()` detaches one instance while copying the type's BIM properties.

The host adapter supports straight vertical walls whose local baseline follows +X (and polygon profile walls via `installProfileWall`), with rectangular opening cuts placed by distance along the baseline and sill height. Hosted instance placement is derived from those coordinates and parented to the wall. Opening resolution always uses the wall's uncut authored feature.

Use `resizeWall` for thickness changes so hosted opening tools follow the new wall depth. Direct edits that leave a tool too shallow, move an opening outside its wall, or overlap two openings fail validation before recompute commits geometry. Failed host edits discard their new graph nodes; committed earlier nodes remain inactive for undo and redo. The core relationship preserves authored host coordinates and the placement to restore on unhosting.

## IFC4 STEP Export (`IfcExporter`)

`IfcExporter` writes the supported subset as IFC4 STEP: Project/Site/Building/Storey/Space, Wall/Slab/Roof/Stair/Beam/Column/Footing/Window/Door, shared Window and Door Types, spatial aggregation, containment, hosted openings, decomposed parts (`IfcWallPart`) and ceilings (`IfcCeiling`), GlobalIds, quantities, and typed property sets. IFC GlobalIds use the `bim.globalId` property when supplied (for `bimkit.geometry`, derived via `IfcExporter.guidFor("archkit:" + buildingId + ":" + seed)`); otherwise the exporter derives stable IDs from the document and persistent object identities. Pass a `YYYY-MM-DDTHH:MM:SS` timestamp to `exportIfc` or `saveIfc` when the file header should record a specific export time; without one, export uses a fixed epoch timestamp for byte-stable output.

## Examples and Smoke Fixtures

`RepeatedHostedWindows` shows four instances of one window definition on two walls between levels. `BimBuildingFixture` exercises a two-storey `BimDocument` with save/reopen, shared type edits, `makeUnique()`, Level edits, rehosting, deletion, and undo/redo.

## Remaining `BimDocument` Direct Consumers

The legacy `facility.schema.hxon` / `BimHxonDocument` parallel authoring format has been retired in favor of `bimkit.core.Building`. Direct construction and inspection of `BimDocument` remains only in:

1. **`bimkit.geometry`** (`Materialize` / `LiveModel`): uses `BimDocument` internally as its CadKit solid-projection, hosting, undo/redo, and IFC export runtime.
2. **`manufacturing/machinekit/cadbridge/bim`** (`BimFrameBridge`, `WallBridge`, `WorkSurfaceBridgeTests`): bridges `BimDocument` walls and spatial hierarchies into RobotKit frames and ProcessKit `WorkSurface`s. Migrating `cadbridge-bim` to accept `bimkit.geometry.LiveModel` (or `bimkit.core.Building` + CadKit `Document`) removes the last non-AEC dependency on `BimDocument`.
3. **`app`** (`BimModelEditor`, `BimSpatialTree`, `BimTypeTree`, `BimInspectorDescriptors`, `BimEditorDemo`, `SceneCodec` `.materia.json` BIM section): provides the scene-level BIM tree/inspector panel and scene persistence. Migrating the scene panel and demo onto `bimkit.core.Building` + `LiveModel` would allow `BimDocument` to become an internal projection implementation detail of `bimkit.geometry`.
