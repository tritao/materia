# BimKit

BimKit is split across four focused packages:

- **`bimkit.core`** ([`aec/bimkit/core`](core/README.md)): The single canonical, pure-data architectural BIM model (`Building`, `Storey`, `Space`, `Wall`, `Opening`, `Slab`, `Roof`, `Stair`, `Beam`, `Column`, `QuantitySchedule`, etc.). It has zero native CadKit dependencies and targets `host`, `wasm32`, and `wasm-gc`.
- **`bimkit`** (this package): Pure-data, Wasm-safe BIM schema vocabulary (`BimSchema`, `BimError`) and IFC4 STEP exporter (`IfcExporter`, `IfcGeometry`, `IfcWallPart`, `IfcCeiling`, `IfcSolidMesh`) operating directly on `bimkit.core.Building` with zero native/CadKit dependencies (`host`, `wasm32`, `wasm-gc`).
- **`bimkit.geometry`** ([`aec/bimkit/geometry`](geometry/README.md)): Projects `bimkit.core.Building` snapshots into a native CadKit `Document` (`LiveModel`, `WallRole`, `WallLayers`, `HostRelationship`), compiling window and door 3D solids through ADR-006 `BlueprintCompiler` (`OpeningBlueprint` / `WindowBlueprint` / `DoorBlueprint`), layered walls and slabs, live incremental updates with undo/redo, and volume verification.
- **`bimkit.ifc`** ([`aec/bimkit/ifc`](ifc/haxeon.toml)): IFC export CLI (`BuildingIfc`, `FabricationIssue`, `SolidClashCli`) composing `archkit`, `framingkit.authoring`, `bimkit.geometry`, and `framingkit.geometry` to export buildings with decomposed framing to IFC4.

## Pure-Data IFC4 Export

`IfcExporter.exportBuilding(building, ?options)` writes IFC4 STEP directly from a `bimkit.core.Building` (with zero native/OCCT dependencies) for `IfcProject`, `IfcSite`, `IfcBuilding`, `IfcBuildingStorey`, `IfcSpace`, `IfcWall`, `IfcSlab`, `IfcFooting`, `IfcRoof`, `IfcStair`, `IfcBeam`, `IfcColumn`, `IfcWindow`, `IfcDoor`, `IfcWindowType`, `IfcDoorType`, `IfcOpeningElement`, `IfcRelVoidsElement`, `IfcRelFillsElement`, `IfcRelAggregates`, `IfcRelContainedInSpatialStructure`, `IfcRelDefinesByType`, `IfcMaterialLayerSet`, and `IfcPropertySet` entities with deterministic compressed GUIDs.

Native consumers (`bimkit.geometry.LiveModel` and `bimkit.ifc`'s `BuildingIfc`) pass optional `IfcExportOptions` carrying OCCT B-rep tessellations (`solidMeshes`, `joineryMeshes`), decomposed framing/sheathing/fastener parts (`wallParts`), and suspended ceilings (`ceilings`).

## Examples & Tests

- `aec/bimkit/tests/src/PureIfcExporterTests.hx` verifies pure-data `IfcExporter.exportBuilding` across `host`, `wasm32`, and `wasm-gc`.
- `aec/bimkit/examples/` (`HostedWall`, `RepeatedHostedWindows`, `BimBuildingFixture`) and `aec/bimkit/geometry/tests/src/BimGeometrySmokeTests.hx` exercise `bimkit.core.Building` -> `LiveModel` -> `BlueprintCompiler` opening solids -> `DocumentCodec` -> `IfcExporter`.
