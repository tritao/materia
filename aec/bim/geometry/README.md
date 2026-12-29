# BimKit Geometry

`materia.bim.geometry` projects a [BimKit Core building](../core) directly into a CadKit `Document` with solids (`LiveModel`) and compiles opening 3D solids via ADR-006 `BlueprintCompiler`. The [standalone test](tests/src/GeometryTests.hx) creates a building directly from Haxeon and edits it without HXON.

For a single export, call `Materialize.build(building)` and close the returned CadKit `Document` after use. For interactive updates, keep one `LiveModel` per building. The caller owns its lifetime and must close it on success and failure.

```haxe
final live = new materia.bim.geometry.LiveModel(building);
final ifc = live.exportIfc();
live.apply(editedBuilding);
final updated = live.exportIfc();
_ = live.undo();
_ = live.redo();
live.close();
```

`LiveModel.apply` diffs the new building against the previous one, updates unchanged elements in place, rebuilds changed elements, checks every solid's volume before committing the transaction, and rolls back if the projection callback throws.
