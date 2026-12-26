# BimKit Geometry

`bimkit.geometry` projects a [BimKit Core building](../core) into a [BimDocument](../README.md) with CadKit solids. It depends only on these two packages. The [standalone test](tests/src/GeometryTests.hx) creates a building directly from Haxeon and edits it without ArchKit or HXON.

For a single export, call `Materialize.build(building)` and close the returned document after use. For interactive updates, keep one LiveModel per building. The caller owns its lifetime and must close it on success and failure.

```haxe
import bimkit.geometry.LiveModel;

final live = new LiveModel(building);
live.apply(revisedBuilding);
final updated = live.model.exportIfc();
_ = live.model.undo();
_ = live.model.redo();
live.close();
```

Use LiveModel as the sole writer. It stages changes, recomputes, verifies solids and runs an optional projection callback inside the CAD transaction. Throwing from the callback cancels the candidate. A standalone session records the Building with the CAD history. Materia owns project history and replays its authored snapshots instead.

A session can add, remove and update storeys, spaces, slabs, walls and openings. It retains elements with matching source IDs, kinds and parents. Removed openings retire before their hosts, and unused opening definitions leave the document with their last instance. Changing the building ID requires a new session. The current projection creates a single solid per wall, retains ordered material descriptions and uses shared definitions for doors and windows.

The exporter derives product and spatial GUIDs from building and element IDs. It retains the original IFC namespace and ArchKit property set names for compatibility. Hosted openings and their void and fill relationships follow the instance GUID. New spans get new identities. Type definitions, property sets and other relationships may still change IDs across imports.

## Verification

Run from the Materia root with a prebuilt [CadKit OCCT prefix](../../../core/cadkit/scripts/build-occt-prefix.sh). Set CADKIT_OCCT_DIR to the prefix before building when it is outside the default cache.

```sh
haxeon/scripts/haxeon test --project aec/bimkit/geometry/tests
haxeon/scripts/haxeon test --project aec/archkit/ifc/tests
haxeon/scripts/haxeon run --project aec/archkit/ifc -- "$PWD/aec/archkit/examples/house.hxon" "$PWD/house.ifc"
```

The [ArchKit integration tests](../../archkit/ifc/tests/src) cover 1,000 wall signatures, recompute and projection failure, stable IFC identities across imports and byte-exact undo and redo. The export command writes atomically after model creation and verification.

Initial construction and live edits stage related writes in one CAD transaction. CadKit propagates invalidations once at the end of the batch, before recompute. LiveModel checks a solid's volume again whenever the immutable local CAD shape or expected volume changes. Rigid placement preserves volume, so wall positions are checked separately on every update. Only a successful commit publishes the new checks. CAD history replay clears them.
