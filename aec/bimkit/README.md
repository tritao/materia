# BimKit

BimKit is split across three focused packages:

- **`bimkit.core`** ([`aec/bimkit/core`](core/README.md)): The single canonical, pure-data architectural BIM model (`Building`, `Storey`, `Space`, `Wall`, `Opening`, `Slab`, `Roof`, `Stair`, `Beam`, `Column`, `QuantitySchedule`, etc.). It has zero native CadKit dependencies.
- **`bimkit.geometry`** ([`aec/bimkit/geometry`](geometry/README.md)): Projects `bimkit.core.Building` snapshots directly into a CadKit `Document` (`LiveModel`), compiling all window and door 3D solids through ADR-006 `BlueprintCompiler` (`OpeningBlueprint` / `WindowBlueprint` / `DoorBlueprint`), layered walls and slabs, live incremental updates with undo/redo, and volume verification.
- **`bimkit`** (this package): The BIM schema vocabulary (`BimSchema`), wall/hosting metadata (`WallRole`, `WallLayers`, `HostRelationship`, `BimError`), and IFC4 STEP exporter (`IfcExporter`, `IfcWallPart`, `IfcCeiling`, `IfcSolidMesh`) operating directly on CadKit `Document`s. It depends only on `cadkit`.

## Projection & IFC4 Export

`bimkit.geometry.LiveModel` owns a `bimkit.core.Building` and its projected `cadkit.parametric.Document` (`live.cad`). BIM classification, wall authored features, and `bim.host` relationships live in typed CadKit properties and relationships. `DocumentCodec` persists CadKit geometry, definitions, and BIM properties directly.

Opening 3D solids go exclusively through ADR-006 `BlueprintCompiler` (`archkit.OpeningBlueprint` -> `WindowBlueprint` / `DoorBlueprint` -> `bimkit.geometry.OpeningDefinition.fromBlueprint`), producing CadKit subgraph definitions with named `body` (geometry) and `opening` (wall-cut tool) outputs.

`IfcExporter.encode(document, ...)` writes IFC4 STEP directly from a projected CadKit `Document` for `IfcProject`, `IfcSite`, `IfcBuilding`, `IfcBuildingStorey`, `IfcSpace`, `IfcWall`, `IfcSlab`, `IfcRoof`, `IfcStair`, `IfcBeam`, `IfcColumn`, `IfcWindow`, `IfcDoor`, `IfcWindowType`, `IfcDoorType`, `IfcOpeningElement`, `IfcRelVoidsElement`, `IfcRelFillsElement`, `IfcRelAggregates`, `IfcRelContainedInSpatialStructure`, `IfcRelDefinesByType`, and `IfcPropertySet` entities with deterministic compressed GUIDs.

## Examples & Tests

`aec/bimkit/examples/` (`HostedWall`, `RepeatedHostedWindows`, `BimBuildingFixture`) and `aec/bimkit/tests/src/BimKitSmoke.hx` exercise `bimkit.core.Building` -> `LiveModel` -> `BlueprintCompiler` opening solids -> `DocumentCodec` -> `IfcExporter`.
