# BimKit Core

`materia.bim.core` defines the shared building snapshot in pure Haxeon. Its only dependency is [MaterialKit](../../material). A linked layer exposes the shared `materia.material.MaterialDef` through `definition`. An HXON document, an importer and a programmatic author can all produce a [Building](src/Building.hx).

```haxe
import materia.bim.core.Building;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Slab;

final room = new Space("office", "Office", "work", 0, 0, 6000, 4000);
final slab = new Slab("floor", room, 200);
final ground = new Storey("ground", "Ground", 0, 3000, 3000, [room], [], [slab], []);
final building = Building.create("campus-a", "Office", [ground]).unwrap();
```

Use the Result error branch for external input. Building.create checks IDs, local references, storey clearance, assembly thickness, panel footprints and hosted opening bounds and overlap. Supply a single shared Assembly instance for walls of the same type. Each occurrence has a unique ID within the building. Colons and vertical bars are reserved. Keep building IDs globally distinct for IFC federation. Treat arrays as read-only after construction.

The current subset supports orthogonal spaces, spatial boundaries, slab panels associated with spaces, layered straight walls and rectangular door and window openings. Dimensions use millimetres. Joined wall ends may fall on a half-millimetre grid. The model stores resolved geometry and relationships. Authoring systems own the rules that create them, including spatial layout, derivation of partitions and junctions.

A Space constructor accepts an optional array of additional [footprint parts](src/FootprintPart.hx). The primary rectangle uses the space ID. Other parts require unique IDs. `space.parts` includes the primary rectangle at index zero. The space dimensions bound the whole room. Query individual parts for hit testing and use `areaM2()` for floor area. A Slab defaults to the primary part. Pass the corresponding part when constructing each additional panel. Use the same Space instance for a panel and its storey.

A standalone wall belongs directly to a storey and has empty owner, face and neighbor fields. Use `wall.independent()` to identify it. A wall with a room assignment must reference spaces on that storey. Both kinds use a positive length from the west or south endpoint to `endX()`, `endY()`.

Call `storey.wallNetwork()` once per snapshot to inspect wall connectivity. `along(wallId)` lists junctions in baseline order, `at(x, y)` looks up a junction in millimetres and `neighbors(wallId)` returns adjacent wall IDs. A continuous wall contributes two directions at an interior contact. Junctions distinguish free ends, straight continuations, corners, tees and crosses. Their IDs use incident wall IDs and contact roles, so moving a junction with the same connections preserves its ID. Physical trims and openings leave the baseline network intact. The network describes intersections even when an authoring system would reject the corresponding solids.

The [geometry package](../geometry) projects the snapshot into a native document. [ArchKit](../../arch) generates it from HXON. Neither package is needed to run the core tests.

```sh
haxeon/scripts/haxeon test --project bim/core -W error
haxeon/scripts/haxeon test --project bim/core --target wasm32 -W error
```

## Vertical sections

`new materia.bim.core.Section(building, true, 500)` cuts an X–Z section at Y = 500 mm. Pass `false` for a Y–Z section at a fixed X. Distances are absolute building coordinates. Each face has an element ID, kind, horizontal limits and bottom and top elevations. `pick(at, z)` returns the frontmost cut element ID at that location or null.

The cut includes physical slabs, trimmed wall bodies, beams and continuous columns. Wall openings are empty, including stacked windows. The plane includes lower coordinates and excludes upper coordinates so a shared edge belongs to one side. A section is a read-only projection of one snapshot. Recreate it when the building or cutting plane changes.
