# ArchKit semantic model

## Ownership and editing

The source owns design intent. HXON parses and validates it, binds typed fields, and maintains references and evaluation snapshots. ArchKit validates physical quantities, resolves storeys and produces spatial topology. The headless package has no GUI, CAD, OCCT or IFC dependency.

A plan retains its binding so the host can relate an ID to its source block. An edit creates a candidate binding. ArchKit accepts the candidate only after all levels and boundaries resolve. Keep the previous plan to undo or to handle a rejected edit. Expression results carry forward through HXON. The editor reuses meshes with unchanged geometry inputs. Treat the exposed arrays and records as read-only snapshots.

## Plan drawings

[PlanDrawing](src/PlanDrawing.hx) resolves opening symbols and picks elements in building millimetres. An opening takes priority over its host wall, then the nearest wall takes priority over a room slab. The editor can still select a space that has no slab. Materia owns the [drawing camera and surface](../app/src/drawing), including the transform, grid, text and dimension rendering. Navigation state stays outside the building snapshot.

## Usable floor measurements

`Plan.roomMeasure(level, room)` and `Plan.enclosureMeasure(level, face)` cache [FloorMeasure](src/FloorMeasure.hx) results for objects from the same plan snapshot. `Plan.usableAreaM2()` sums authored spaces across storeys. `Plan.areaM2()` continues to sum their baseline footprints.

The calculation sweeps horizontal bands through the footprint and intersecting joined wall rectangles. It joins touching floor intervals, subtracts the union of occupied intervals and cancels internal seams when summing perimeter. Half-millimetre face coordinates survive the calculation. All modelled assembly layers count and opening cuts leave the host footprint continuous. A room with no walls retains its full footprint.

`parts` contains disjoint strips in millimetres. `spansAt(x, y)` measures horizontal and vertical clearance through an interior point. The default `clear` spans pass through the centre of the largest strip and stop at the first wall face or footprint edge. Empty usable footprints have zero area and perimeter and no spans. These are geometric measurements. No occupancy or jurisdiction-specific floor area rules are applied.

## Editing clear dimensions

`ClearDimension.bind(plan, index, roomId, horizontal)` associates the displayed clear section with the selected room in an immutable snapshot. A null room ID selects the only enclosure on an otherwise room-free storey. Independent wall faces resolve to their wall IDs. Explicit rectangular spaces use the room edges, including shared open boundaries.

`setLength(mm, side)` converts an absolute clear distance to a signed baseline displacement. The optional side defaults to a shared divider when possible. The command delegates to `WallEdit` or `RoomResize`, then measures the candidate again. It verifies the requested distance, the stationary end and independent wall identities. If the chosen side cannot move, the caller gets an error and can explicitly choose the other side. The desktop discards previews on cancellation or snapshot changes and commits only the confirmed candidate. Setting a length alone leaves it unlocked.

### Persistent clear dimensions

`DimensionLock.set(dimension, enabled)` inserts or deletes a level-owned lock by room ID and axis. Storey duplication remaps room references and allocates new lock IDs. `Plan.resolve` validates each lock on the final measured geometry. Source loading and property changes cannot silently change its length or leave dangling references.

For direct geometry commands, ArchKit builds a provisional plan, compares each locked span with the original and drives the opposite shared face when one endpoint moves. Every correction uses the existing wall or room editing code, including opening, formula and room point checks. A lock may drive once per transaction. Revisiting an unsatisfied lock rejects the candidate, bounding propagation even for cycles.

The final pass compares the proposed and corrected outlines using signed corners of room and enclosure rectangles. Internal seams cancel, so the user can explicitly move an exterior wall while automatic compensation cannot move another exposed segment. Only the fully validated plan reaches the editor. This supports chains with a single moving endpoint per lock. Ambiguous changes and conflicting constraints return errors.

## Moving shared boundaries

`RoomResize.moveBoundary(plan, id, face, target)` moves the connected shared spans to an absolute millimetre coordinate. The initial move holds far edges fixed. A locked room can then move its opposite interior divider to preserve its clear span. The same coordinated HXON edit is proposed from either side. An exposed portion on the moving line blocks the operation.

ArchKit compares the oriented exterior of every storey after resolution. For each outward face it counts the signed starts and ends of exposed segments. A split along a straight run cancels at the join. A displaced recess, opening in the footprint or changed dependent level leaves unmatched endpoints and rejects the candidate.

## Resizing rooms

[RoomResize.move](src/RoomResize.hx) takes a plan, persistent space ID, face and absolute target coordinate in millimetres. It returns a validated candidate or an error. For example, moving the Kitchen west edge to 6500 mm keeps its east edge fixed.

The operation follows connected shared spans on the same line, including T-junctions. It adjusts literal origins and dimensions together and follows direct aliases to the same property. A neighbour positioned by a formula can move with the edge. If no writable dimension drives the edge from the west or south, the operation tries resizing the opposite neighbours against their far edges. HXON evaluates all expressions. The operation verifies the resulting shared coordinates and the selected room's opposite edge before returning.

Omitted origins are zero. The editor materializes them only in a private candidate using HXON field byte offsets. The host publishes the final plan as one undoable edit. Arithmetic expressions are never replaced with literals or inverted by a general equation solver.

## Spaces, boundaries and construction

A building owns levels, a level owns spaces, and a space references its level through containment. Each level defines a horizontal datum and a vertical extent. Each space defines a footprint from one or more connected rectangles. The two together define the occupied volume. Boundaries partition the footprint edges into non-overlapping segments wherever their neighbors change. Each segment carries endpoint coordinates, its level, the owner ID and face, and an optional opposite space ID. Shared segments belong to the space west or south of the line. An exposed segment carries the face of its only owner.

For each level, reject overlapping interiors before comparing collinear edges. Split at actual contacts, ignoring point touches. Sorting contact intervals on each face produces the gaps and shared spans. Emit each shared span from the east or north face only. Remove same-room contacts and coalesce collinear spans with the same owner, face and neighbour. This algorithm compares rectangle pairs and is intended for small models. Verify the perimeter invariant in tests. The sum of room perimeters equals exposed length plus twice shared length.

Persistent IDs belong to authored objects. Derived segments can split and merge, so array indexes and endpoint coordinates are unsuitable as permanent CAD identities. Shared wall IDs use owner, face and neighboring space. Repeated faces use the IDs of the parts at the beginning of the run to distinguish them. Exposed spans use the owner, face and IDs of contacts at the ends, with markers at free corners. Moving a contact preserves its identity. A split or merge that changes these keys retires the old wall and adds new walls.

[WallIdentity](src/WallIdentity.hx) derives physical wall IDs before applying overrides. The editor records a span selector on the first opening added to a generated wall. The wall keeps its physical ID and the HXON block receives its own ID for references. `Plan.wallBlock` resolves that mapping. A duplicated storey remaps the selector to the copied rooms. Wall blocks without selectors keep the original convention of using the block ID as their physical ID.

## Storey walls

`Authoring.wall` inserts one level-owned `partition` block. The endpoint fields retain the direction of the stroke and support scalar HXON expressions. Construction normalizes the physical wall from west to east or south to north and uses the block ID directly. Storey walls use the same wall network, junction rules, openings and geometry as boundary walls. They do not contribute room boundaries. Only authored spaces contribute to building floor area. The plan camera and SVG use `PlanDrawing.bounds` to fit standalone walls and rooms together.

### Detected enclosures

`Plan.enclosures(levelIndex)` caches measurements per immutable snapshot. `Enclosure.detect(storey)` considers only independent wall centrelines. It sweeps horizontal bands between endpoint Y coordinates, partitions each band at vertical walls and connects adjacent strips through positive-width gaps. Unbounded strips share one exterior component. Corner contact alone cannot connect two interiors.

Each remaining component supplies rectangular parts in millimetres, a label anchor, area in square metres and perimeter in metres. Shared edges of the same component cancel, including dangling walls. A nested loop contributes its perimeter to both adjacent faces. Components overlapping authored room interiors are suppressed. Ordering starts in the south and proceeds west to east within a band. The indices are presentation order only. Detection creates no HXON blocks, spatial identities or solids.

### Named enclosures

`Authoring.promote` inserts one level-owned `room` block with an ID, label, use and point. Construction first resolves the explicit `space` layout and joins its walls with independent walls. It then resolves room points against the available enclosures before building slabs. This order keeps room footprints out of wall generation. A missing or multiply claimed enclosure invalidates the candidate snapshot.

Adjacent strips with identical horizontal extents merge vertically into floor panels. The resulting BIM spaces participate in storey area and floor picking. Derived panel subdivisions can change with topology. Only the room ID persists in HXON. Wall insertion, removal and baseline edits use `RoomEdit.reconcile`. A temporary construction pass defers point assignment on the edited storey. Old rooms match candidate faces by positive shared floor area outside the strips swept by translated walls. This keeps identities on their respective sides even when a divider passes a point.

One room can match multiple faces after a split. Its point chooses the retained face, with largest area then plan order as fallback. Siblings inherit use and receive fresh IDs. Multiple rooms can match one face after divider deletion. The earliest room in HXON order survives. Unrelated unclaimed faces stay unclaimed. An open room or ambiguous move rejects the transaction.

Displaced literal points relocate inside a footprint strip. HXON formulas remain authoritative. The final binding is resolved again before the app publishes one history entry. Loading source directly always validates the supplied room blocks without adding or removing them.

### Editing independent walls

`WallEdit.move(plan, id, target)` takes an absolute coordinate perpendicular to the baseline. `resize(plan, id, finish, target)` takes an absolute coordinate along it. Both use millimetres. The finish flag selects the east or north endpoint when true, regardless of stroke direction.

The edit walks the storey wall network from the moving junctions. It translates connected runs, adjusts perpendicular endpoints and allows a junction to slide along a continuous wall while contact holds. It maps physical endpoints back to authored fields, edits literals and verifies calculated coordinates after evaluation. Moving the low endpoint rebases opening offsets to preserve their positions along the axis. Room boundaries remain under room editing.

`WallEdit.split(plan, id, at)` takes an absolute coordinate along the wall. `seams(level)` supplies candidate junctions for `join(plan, first, second)`. The lower segment retains its ID. Openings transfer with their IDs and adjusted offsets. Intermediate document revisions stay private so callers receive either one validated plan or an error.

## Construction snapshots

Plan.resolve runs the architectural construction rules and produces a single [BimKit Core](../bimkit/core) Building. Plan keeps the HXON binding alongside that building. Its levels property exposes the same storeys, including boundaries, spaces, slab panels and joined walls. Opening IDs come from their authored blocks. Preview and the optional [BimKit adapter](../bimkit/geometry) consume this same snapshot directly.

[Junctions](src/Junctions.hx) uses BimKit Core’s wall network to resolve signed start and end trims. The original boundary length and opening coordinates stay available for editing. A positive trim shortens the wall. A negative trim extends it. The adapter subtracts the start trim from an opening's authored distance to find its local position. The preview draws each wall from its start trim to its length minus the end trim.

LiveModel applies edits in one CadKit transaction. It retains existing elements by source ID and updates their level datums, placements, dimensions, properties and opening relationships. The standalone history restores a Building. The Materia editor retains the authored Plan in project history. Failure during staging, recompute or solid verification cancels the transaction. See the [adapter guide](../bimkit/geometry/README.md) for supported changes.

### Editing transactions

PlanTransaction dispatches room edges and wall axes against one immutable base. A user motion starts one lock propagation pass. Corrective motions reuse the proposal step and the outer conflict set. The result must preserve the proposed outline and satisfy every lock. ClearDimension checks the measured endpoints again after propagation. Structural changes reconcile affected rooms and validate strictly, as do source loads after binding. Only successful results enter editor history.

Wall seams use HXON subtree moves so references to surviving openings remain valid throughout a host change. ArchKit owns the geometric checks and HXON owns source ranges and reference rewriting.

### Incremental room previews

RoomResize starts from the gesture’s immutable plan. Binding.editProjected reparses and validates the whole candidate and passes its evaluator to SpaceProjection. The evaluator carries forward matching bindings and reports recomputed keys, including transitive dependencies. The projector handles x, y, width and depth on explicit spaces. Any other recomputed field selects the ordinary decoder and full construction path. Structural edits and free wall edits also use full construction.

For supported changes, unaffected storeys keep their geometry and cached measurements. Changed storeys retain spaces by ID and whole boundary and wall runs for owners whose bounds are disjoint from both the old and new changed footprints. Corner contact invalidates reuse because generated span names can depend on adjacent part ends. The prior snapshot already checked overlap between unchanged spaces. All changed spaces are checked against the other footprints.

Rectangular room boundaries split wherever the incident rooms change. Their endpoint groups supply the contacts for joint trims. Multipart rooms and independent walls use the general BimKit wall network for through contacts. Every rebuilt storey rechecks joint trims, opening clearances and wall intersections. WallBounds sorts physical wall extents by left edge and tracks the maximum right edge of each prefix. That index also narrows the walls examined for clear floor measurements. Building identity, footprint and dimension lock checks remain in force.

The [edit benchmark](benchmarks) compares each preview with a fresh source load. Tests also cover dependency changes across storeys, an assembly thickness formula that forces full decoding, exact wall trims, retained geometry and indexed area parity.
