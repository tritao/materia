# Editing HXON buildings in Materia

The Linux editor build uses Materia's pinned Haxeon compiler, the regular SceneKit viewport and the [BimKit geometry package](../aec/bimkit/geometry/README.md). It requires a working Materia development checkout and a prebuilt CadKit OCCT installation. Set CADKIT_OCCT_DIR before the first build if CadKit cannot discover your installation.

Run from the Materia root. Replace the sample path to open a different building.

```sh
haxeon/scripts/haxeon run --project app -- --project="$PWD/aec/archkit/examples/house.hxon"
```

The headless editor integration test uses temporary save and workspace paths.

```sh
haxeon/scripts/haxeon run --project app/tests -- --only DesignHostTests
```

## Start a building

Open **Start → New Building** and choose **Empty**, **House** or **Apartment**. Templates create untitled copies. New buildings start with a shorter set of tools. Choose **All tools** in the ribbon to show the rest, including **Polygon** and **Terrain**, or **Simple** to go back. Use **Save** to choose an HXON path. For a blank drawing from the command line, open a copy of [empty.hxon](../aec/archkit/examples/empty.hxon).

* **Room** draws a rectangle between opposite corners. The view stays in place while you draw adjacent rooms. Snap aligns to existing room edges within six pixels and otherwise rounds to 100 mm. Enter a width or depth in millimetres or metres, such as 2500 or 2.5m, to constrain either axis. The fields clear once the room is placed. With both set, click the southwest corner or drag to choose the quadrant. The **Living**, **Bedroom**, **Kitchen**, **Bath** and **Hall** presets set the name and use. Click to place the preset size, or drag any size. **Custom** sets neither.
* **Extend** adds a rectangle to an existing room. Drag from an exposed edge into unoccupied space. The starting point must identify one room. Try extending the leftmost 2 m of a 6 m × 3 m room north by 2 m. The resulting [L-shaped studio](../aec/archkit/examples/studio.hxon) has 22 m². Select either floor panel to edit all parts in the inspector.
* **Partition** starts inside a rectangular space or a promoted room. Drag along the new wall to choose its orientation. The partition crosses the entire room at the starting coordinate. **Merge** joins two rooms across a shared wall. A partial shared side can produce a stepped room. Remove hosted openings on that partition first.
* With **Door** or **Window**, choose a [shared type](#shared-opening-types) or **Individual**. Hover near the intended centre to preview the opening width and distances to both wall ends. With **Snap** on, align to the wall centre, usable ends or other openings. A red preview explains why placement is blocked. Click to place, then click another wall to repeat. Use **Select** to adjust an opening.
* The **Add level** button (plus icon) adds an empty storey above the building. **Duplicate level** (copy icon) copies the current storey there with independent dimensions and new IDs. In Select mode, click empty space to rename the level and inspect its heights, elevations and slabs.
* **Remove** deletes a room or opening. **Remove level** deletes the displayed storey when another exists. Deleting a room also removes its associated wall overrides and openings. Undo restores them together.

Return to **Select** with the ribbon (**Model → Select**) or Escape in the drawing. Resolve an outstanding HXON draft before using a drawing tool.

## Edit walls

Choose **Walls** in the plan tools and select an operation. The first click
marks a wall in blue. Check the green preview before clicking again.

- **Offset** creates a parallel wall with the source assembly. Enter the
  centreline distance (for example `1200` or `1.2m`), pick the wall, then
  click the side to build on. Openings stay on the original.
- **Trim** removes the part of a standalone wall you click first. Click the
  perpendicular wall at the junction to set the new end.
- **Extend** lengthens a standalone wall. Pick it, then click a perpendicular
  boundary beyond the free end. The boundary must reach the wall line.
- **Join** connects two standalone walls at a corner. Click the portion of
  each wall to keep. For collinear walls with a shared endpoint, Join merges
  matching walls into one.

Use **Reset** to pick again, or **Done** to return to Select. Edits that
would move an attached endpoint or cut through an opening are rejected.
One Undo reverses the entire operation.

## Move, copy, rotate and mirror a selection

Open [Courtyard studios](../aec/archkit/examples/rooms.hxon) and choose **Modify →
Transform**. Click Workshop and Store to select them together. Click a selected
room again to remove it. In Select mode, Ctrl-click a second room to start a
group. You can also select polygon rooms and standalone walls on the active
storey. For a room defined by independent walls, select the walls themselves.

With focus in the plan, press **Ctrl+C** on a selected object or group and
**Ctrl+V** to preview a copy 500 mm beyond the right edge of the storey.
The view fits the original and the copy. Drag from the originals or
edit the offsets, then press Enter to apply or Escape to cancel. The plan
clipboard works on the source storey and clears after other model edits.
Use Command on macOS. Text fields and Code keep their usual clipboard.

### Precision drafting

Drag a selected object in Move or Copy, then type a distance such as
`2500`, `2500mm` or `2.5m` and press Enter. You can also type after releasing
the drag. The pointer sets the direction. Hold Shift to lock the first
dominant axis. For diagonal moves each coordinate rounds to the nearest mm.
Backspace edits the distance and Escape cancels the transform.

For a relative offset, select objects in Transform and type `3000,-1500` or
`3m,-1.5m` directly in the plan. Press Enter to move or copy 3 m right and
1.5 m down. A comma separates X and Y. Use a period for decimals. An explicit
pair overrides the pointer direction. Walls accept one nonzero axis, for
example `0,-2m` after aiming a segment.

With Wall, click a start point and aim the segment, or drag from its start.
Hold Shift to keep the current axis as you aim. Type the length and press
Enter to place the wall and continue from its endpoint. The typed length
overrides the toolbar length for that segment.

### Construction guides

Choose **Modify → Guides** and select **Vertical** for a fixed X coordinate
or **Horizontal** for a fixed Y coordinate. Hover to preview the dashed
line and its coordinate, then click to place it. With **Snap** on, the
reference point follows nearby wall geometry, existing guides or the grid.

Leave **Offset** blank to place the guide at the reference. For example,
to mark a line 1.2 m west of a wall, choose **Vertical**, enter `-1.2m`
and click the wall centreline. Positive offsets go east or north.
The offset stays active for repeated placements.

Choose **Done** to keep drawing. With **Snap** enabled, guides help position
walls, rooms, polygon corners, columns, opening centres and jambs, and
transformed selections. Switching Snap off keeps the guides visible.
Choose **Remove** inside Guides and click a line to erase it, or use
**Clear floor** to remove all guides on the current storey. Guides belong
to the current document session. They disappear when the document closes
and are excluded from HXON and exports.

### Selection and snapping

With **Snap** on, hover near a wall baseline while drawing a wall or room
or placing a column. A square marks an endpoint, a triangle marks a midpoint
and an X marks an intersection. The caption names the target. These point
snaps use a six-pixel radius at any zoom. Transform also marks junctions
between stationary independent walls.

After choosing a wall start or a polygon vertex, move near the foot of a
perpendicular on an existing segment. A right-angle marker appears when
the foot falls on the segment at whole millimetres. Typed lengths and
axis locks take precedence. Turn **Snap** off for free placement.

In Transform, drag from empty space or hold Shift to start a box inside an
unselected room. Drag left to right (blue) to select objects entirely inside the box.
Drag right to left (green) to include anything the box touches. Hold Ctrl
to add the results to the current selection. The count previews the selection
you will have when you release the mouse.

With snapping enabled, drag the group to align its corners and midpoints
with walls, corners or midpoints. Green guides show the alignment. Copy also
snaps to the originals. Unaligned axes use the 100 mm grid. Hold Alt through
release for a free offset in whole millimetres.

Select two or more objects and use **Align** to line up their left, right,
top or bottom edges. **Centre X** aligns horizontal centres on a vertical
line and **Centre Y** aligns vertical centres on a horizontal line. The
reference is the bounding box of the oriented selection. Centre offsets round
to whole millimetres. Check the green preview and press Enter to apply in
one undo step. Changing the selection clears alignment.

With three or more objects, choose **Align → Equal gaps X** or **Equal gaps Y**.
The outer objects stay put. The others move along the chosen axis to equalise
the gaps between their bounding boxes. Rounding can leave a 1 mm difference.
If the objects cannot fit, move the outer ones farther apart first.

Choose **Array** in the Move/Copy menu for a linear repeat. **Total** includes
the original (2–100). Drag the source or enter a signed ΔX and ΔY step in mm.
For example, Total 4 with `2000,0` adds three copies at 2, 4 and 6 m east.
You can repeat a group of rooms and standalone walls, or pick a single column,
door or window in Array mode. Openings repeat along their straight host wall.
The green outlines show every copy. Apply validates the complete set in one
undo step. The new objects are independent after placement.

Choose **Rotate** or press **R** for a 90° counterclockwise turn in Transform.
**Shift+R** turns clockwise. Rotation uses the selection centre, after mirroring
and before the offset. The preview and snapping use the same whole-millimetre
placement. All selected objects turn together.

Choose **Move** or **Copy** and optionally **Mirror left/right** or **Mirror
up/down**. Reflection uses the centre of the selection bounds before applying
the offset. Drag from a selected object to set the offset, or enter signed
**ΔX** and **ΔY** in millimetres. Positive Y points up the plan. To try a copy
of Workshop and Store, use ΔX 7000 and ΔY 0. Blue outlines show the selection
and green outlines show the proposed footprint. **Apply** or Enter validates
the result and records one undo step. **Cancel** or Escape leaves HXON unchanged.

A copy receives fresh IDs and independent room coordinates and sizes. Hosted
openings travel with their wall. Include both rooms when copying an explicit
shared wall. Storey-level constraints stay with the originals. Moves preserve
room position formulas and are rejected if those formulas prevent the requested
placement. Mirroring partial wall overrides and detailed fabrication layouts
is unsupported.

## Draw independent walls

1. Start an empty building and choose **Wall** in the plan toolbar. Choose an assembly, such as **Envelope**.
2. Click the first point, then move the pointer and click each endpoint. You can also drag the first segment. The dominant direction selects the horizontal or vertical axis. Snap aligns to wall endpoints and room edges with a 100 mm grid fallback.
3. For an exact segment, enter a positive whole number in **Length mm** and point in the desired direction. The field clears after a successful placement. A rejected segment leaves the previous endpoint active.
4. Press **Escape** or **Done** to finish. Each segment has its own undo step. Snapping places endpoints together. The plan editor preserves those connections during drags. You can also define coordinate relationships with [HXON expressions](../aec/archkit/LANGUAGE.md#independent-walls).
5. Place doors and windows as usual. **Remove** on a standalone wall also removes its hosted openings. Select a wall to inspect its endpoints, assembly and connections.

**Wall** draws independent walls. Inside a named enclosure, completing a divider also splits the room and its floor. A closed chain such as the [L-shaped example](../aec/archkit/examples/enclosure.hxon) remains a set of walls. Through-crossings that would leave overlapping solids are rejected.

### Temporary wall dimensions

While drawing, point in the direction of the wall and type its length,
for example `2500` or `2.5m`. The dimension follows the preview. Press
**Enter** to place the segment.

In **Select**, drag an independent wall. The plan shows centreline distances
to the nearest parallel wall on each side where the wall spans overlap.
Press **Tab** while dragging to highlight a distance, then type the desired
spacing. Drag an endpoint and press **Tab** to enter the wall’s total length
from the opposite end. Without Tab, typing still sets a signed offset in mm.

**Tab** clears the current entry and cycles back to offset mode after the
last dimension. Press **Enter** or release the pointer to commit a valid
preview, or press **Escape** to cancel. These dimensions last for one edit.

## Detect enclosed spaces

Close a loop of independent walls to see a tinted footprint, area and perimeter in **2D Plan**. Zoom in for labels or click empty space to see the active level’s measurements in the inspector. Enclosure numbers follow plan order and can change after edits.

By default measurements follow wall centrelines. The [L-shaped example](../aec/archkit/examples/enclosure.hxon) measures 22 m² and 22 m around. Drag its front wall 500 mm north to preview 19 m² and 21 m. A door or window leaves the loop closed. Even a 1 mm gap between baselines opens it. A wall spanning the loop divides it into two enclosures.

Detection leaves the source, authored floor areas and 3D geometry unchanged. Only independent walls contribute. Enclosures overlapping an authored room are hidden. Use **Promote** to give a detected enclosure a persistent name and floor.

## Promote an enclosure to a room

1. Choose **Promote**, type a room name and click a point inside the tinted footprint. Pick a point clear of walls that you expect to move.
2. Select the floor to see the room point and edit its coordinates or use in the inspector. The floor uses the level’s slab thickness. A level with zero thickness has no floor solid.
3. Drag independent walls to reshape the room. The name and ID stay with the enclosure containing the point. In the L-shaped example, naming the room Workshop and moving the front wall 500 mm north reduces the floor area from 22 m² to 19 m².
4. To release the footprint, use **Remove** inside it. The walls and openings remain.

Promotion is one undo step. Edit the label of the [room block](../aec/archkit/LANGUAGE.md#rooms-defined-by-walls) in HXON to rename it.

## Divide and reunite named rooms

Choose **Partition** and drag inside a promoted room to choose the divider direction. The preview reaches the nearest perpendicular walls. This tool uses the building’s partition assembly. **Wall** also works and lets you choose the assembly. A partial wall leaves the room intact until it closes a second enclosure.

* The side containing the room point keeps its name and ID. A cut through the point gives the larger side priority, with plan order breaking ties. Each new room gets its own ID, a default name and the original use.
* Drag the divider across a room point to see the point relocate automatically. Both floors update. An expression that prevents relocation can block the edit.
* Choose **Merge** and click a divider to reunite the rooms. Remove hosted openings first. **Remove** deletes the selected wall together with its openings and also reunites the rooms. The first room in HXON order keeps its identity, name and use. Other room blocks disappear. Undo restores them along with the wall.
* Removing an exterior wall that would leave a named room open is rejected. Release the room first.

## Move, trim and join independent walls

In **Select**, drag the solid part of a wall sideways to move it. Select the wall and drag either square end handle along its length to trim or extend it. While dragging, type a signed displacement in millimetres. Positive moves east or north. Press **Enter** or release to confirm, or press **Escape** to cancel.

Connected walls follow the drag. For example, extending the front wall of the [enclosure](../aec/archkit/examples/enclosure.hxon) 500 mm west moves the west wall with it. The front door and window stay at their original distances from the east corner. The editor rejects changes that would break a connection, move a room-owned boundary, conflict with a formula or cut through an opening.

* Choose **Split** and click a point along the wall between openings. The west or south segment keeps the original wall ID. The other segment gets a new ID. Doors and windows keep their IDs.
* Choose **Join** and click the outlined circle where two matching segments meet. They must lie on the same line and use the same assembly. The west or south segment keeps its ID.

Each confirmed edit is one undo step. Splitting a wall leaves the room layout unchanged.

## Measure inside wall faces

Click **Centrelines** to switch the plan to **Clear faces**. Select a room to see its usable area and clear width and depth in millimetres. Four blue ticks mark the ends of two perpendicular spans through the centre of the largest clear strip. In an irregular room these measurements describe that section. The area includes the entire usable footprint. A single unclaimed enclosure on an otherwise empty storey also shows these spans.

Select a floor panel to compare usable and centreline areas, clear spans and inside perimeter in the inspector. Click empty space for storey and building totals. Unclaimed enclosures are listed separately. The plan rounds areas to two decimals and the inspector to three.

Measurements use the outside surfaces of the modelled wall layers. Thresholds and window recesses stay excluded. At an open boundary the measurement stops at the room edge. The [L-shaped example](../aec/archkit/examples/enclosure.hxon) has 22 m² to centrelines and 18.79 m² usable inside the 300 mm walls. Moving its front wall 500 mm north leaves 15.94 m² usable.

Switch back with **Clear faces**. The display setting leaves source, undo history, slab geometry and the coordinates used for snapping and typed edits unchanged.

## Set a clear width or depth

1. Switch to **Clear faces** in **Select** mode and select a room. A single enclosure on a room-free storey also works. Zoom in if the dimension labels are hidden.
2. Click the width above the plan or the depth to its left. Type the desired total in millimetres. The plan previews the wall and adjacent rooms. The inspector and 3D view update on confirmation.
3. The caption identifies the moving side. A shared divider takes priority. Otherwise the east or north end moves by default. Press **Space** to move the opposite side instead. This can change the exterior footprint.
4. **Backspace** corrects the entry. **Enter** commits one undo step. **Escape** cancels.

For example, increasing a clear width from 2790 to 3000 mm moves a shared divider 210 mm into the adjacent room. The opposite face stays fixed. Half-millimetre clear dimensions accept a decimal point or comma. The wall baseline still moves in whole millimetres.

Openings, formulas, compound footprints or a change in the measured section can prevent an exact edit. A rejected preview leaves the document intact. The dimension follows the geometry after confirmation unless you lock it.

## Lock a clear dimension

In **Clear faces**, select a room and click its width or depth. Press **L** and **Enter** to keep the current size. To set and lock a new size in one undo step, type the value before pressing **L**. A trailing **L** marks each locked dimension. The floor inspector lists the locked axes. Promote an unclaimed enclosure first so the lock has a persistent room ID.

To release a lock, click its label, press **L** and confirm with **Enter**. **Escape** discards the preview. Unlock a dimension before changing its value, removing its room or merging away that room.

For example, lock the middle room of a row at 3000 mm wide. Move its west divider 400 mm east. The east divider follows by 400 mm, reducing the next room’s width. The middle room stays 3000 mm wide. The whole change is one undo step.

Wall drags, room edge moves and edits to adjacent clear dimensions can move a chain of interior dividers. If the opposite face is exterior, a formula or opening blocks the move, or the locks conflict, the edit is rejected. Property edits and direct HXON edits must satisfy all locks as submitted. See [clear dimension locks](../aec/archkit/LANGUAGE.md#clear-dimension-locks) for the source format.

## Place a column

Open the [Gallery frame](../aec/archkit/examples/frame.hxon) to see six columns extending from Ground through Gallery. Select either level to inspect a column. The columns stop at the underside of the Terrace slab. Terrace shows no column footprints.

1. Choose the starting storey in **2D Plan** and choose **Structure → Column** in the ribbon.
2. Choose the last storey in **To**. The two millimetre fields are width and depth, in that order. Both default to 300.
3. Click the centre in plan. With snapping enabled, the centre aligns to room boundaries, wall ends and the reference floor, with a 100 mm grid fallback.
4. Switch to **Select** and click the column on any floor it crosses. Edit its centre, section or storey IDs in the Inspector. Changing an anchor elevation or the top storey height recalculates the solid.
5. Use **Remove** on its footprint to delete the entire member. Undo restores it across all floors.

See the [column model and limitations](../aec/archkit/LANGUAGE.md#rectangular-columns).

## Connect columns with beams

Open [Gallery](../aec/archkit/examples/frame.hxon), choose Ground and switch to **Beam**. Enter the width across the beam and depth below the clear ceiling in millimetres. The defaults are 250 and 450.

1. Click the footprint of A1, then A2. A blue outline marks the first support. Click it again to clear it or press Escape to exit.
2. Click another pair to add a beam. Each pair must line up along X or Y. After a rejected second pick, the first support stays active.
3. Choose **Done** and select a beam in plan or 3D. The Inspector shows the storey, supports, section, clear span and underside elevation. Use **Remove** on the beam between its columns to delete it.

For a connected example, open [Pavilion](../aec/archkit/examples/framing.hxon). Select column A2 and change X from 5000 to 5500 mm. B2 follows its HXON reference, the centre beam shifts, and the spans on either side become 4600 and 3600 mm. Undo restores the entire frame in one step. See [beam rules](../aec/archkit/LANGUAGE.md#beams-between-columns).

## Door and window frames

Open the [garden studio](../aec/archkit/examples/openings.hxon) and select the front window. In the Inspector, set **mullions** to 2 and **transoms** to 1 for three columns and two rows of equal panes. Each count accepts 0 through 6. The plan shows the upright bars. Check horizontal bars in 3D.

**frameWidth** sets the width of jambs, head, window sill and dividers. Zero chooses an automatic width up to 55 mm for doors or 80 mm for windows. The frame sits inside the specified opening. The swing arc and clearance checks use the remaining leaf width. In 3D the closed door leaf is 40 mm thick and fixed glazing is 8 mm thick, each limited to the wall depth.

Select **operation** in the Inspector to choose a single, double or sliding door, or a fixed, sliding, casement or tilt-and-turn window. Double doors have two equal leaves. The plan shows their swings and the 3D view shows them closed. Sliding units have two tracks. Set **openPercent** from 0 to 100 to move the first panel behind the second. At 100 the two panels line up and half the clear span is open. Sliding window divisions apply to each sash. Select the glass or the frame to edit the same window.

The courtyard wall in the garden studio has both hinged types. Set **hinge** to the start or end of the opening. The sash opens toward the room that owns the wall. **openPercent** runs from closed to 90° for a casement or a tilt-and-turn in **turn** mode. In **tilt** mode the bottom edge stays put and the top tips inward up to 12°. The plan shows the top and bottom positions. The percentage is a pose control and does not check for collisions with furniture or other windows.

Choose **frameFinish** from aluminium, white, black and timber. Door hardware follows the frame finish. **handle** defaults to **auto**, which gives hinged doors levers and sliding doors a pull on the moving panel. Pick **lever**, **pull** or **none** to override it.

### Frame placement and reveals

Select the picture window in [Garden Studio](../aec/archkit/examples/openings.hxon) and open the **Picture window** section. Its 300 mm wall has three layers. The 80 mm frame starts 75 mm in from the exterior face, leaving a 145 mm interior reveal.

- **frameDepth** sets the distance through the frame. Zero automatically uses 90 mm or the wall thickness if thinner. **frameWidth** still controls the visible width of each jamb.
- **framePosition** accepts **centre**, **interior**, **exterior** or **custom**. Choose **custom** to edit **setback** measured from the exterior face. The frame must fit entirely inside the wall.
- **sillThickness** places a board below the window. **sillProjection** extends it beyond the exterior face. The existing **sill** field still locates the bottom of the window frame.
- **lintelHeight** places a full-depth lintel above a window or door. **lintelBearing** extends each end into the adjoining wall. The opening, sill and lintel must fit between wall ends and the next level without overlapping another opening.

Zero sill thickness or lintel height omits that component. These are geometric details. The editor does not size lintels for structural loads. The plan and 3D view show the opening pose. Sections show the frame and a schematic infill for moving windows.

### Door casings and thresholds

Select a door in the Inspector or edit its HXON fields. Both casings and the threshold default to `none`. The [garden studio example](../aec/archkit/examples/openings.hxon) includes a **Front door** section through a flush threshold.

- Set `interiorCasing` and `exteriorCasing` independently to `none`, `flat` or `stepped`. Both sides share `casingWidth` (70 mm), `casingDepth` (16 mm) and `casingFinish` (white). The lining follows the frame setback. The boards extend onto the wall without narrowing the clear opening.
- Choose `raised`, `flush` or `recessed` for `threshold`. The strip spans the opening and wall depth. A raised strip lifts the leaf and jambs by `thresholdThickness` (16 mm). A flush strip sits level with the floor. A recessed strip sits below it by `thresholdRecess` (8 mm). Flush and recessed strips cut pockets into intersecting floor layers. The pocket must leave some slab beneath it.
- Set `thresholdFinish` (aluminium) separately from the casing and frame. Available finishes are `aluminium`, `white`, `black` and `timber`.

## Connect floors with stairs

See the [stair follow-up list](../aec/archkit/ROADMAP.md) for planned improvements.

Open the [straight](../aec/archkit/examples/stair.hxon), [L-shaped](../aec/archkit/examples/stair-l.hxon) or [U-shaped](../aec/archkit/examples/stair-u.hxon) example. Choose Ground and **Stair**. Choose the turn as you face uphill. Enter the width, optional riser count and headroom in millimetres. Leave the count blank to calculate it from the storey elevations.

Drag from the centre of the bottom riser to the near edge of the first landing. The drag sets the first run. For a turn the preview adds the platform and second flight. Allow one stair width of clear floor at both ends. Release to create a single HXON stair and cut the upper slab.

Switch floors to see the downward arrow and exposed steps. Select either flight or the landing to inspect the tread counts, landing size and opening area. **Remove** on either floor restores the slab. Undo and redo apply to the entire stair.

In **Select** on the lower floor, click a stair to reveal its handles. Drag the blue handle at the end of the first flight to change its run. Drag the side handle to change width symmetrically around the centreline. A flat landing has a third blue handle on its far edge for depth. Drag the green handle across the first flight’s centreline to reverse the turn. The footer shows dimensions on hover and errors during the drag. Release to commit, press Escape to cancel or undo the whole drag in one step. Formula-driven dimensions remain editable in Source.

On open stairs the landing deck and winders use the same thickness as the flight treads. Set the stringer width to zero to restore the solid base.

For a detailed stair, try the [balanced example](../aec/archkit/examples/stair-balanced.hxon). New winders use balanced divisions. Clear `balanced` in the inspector to restore the radial layout. After choosing the layout, use the construction menu to select **Solid**, **Rails** or **Open + rails**. Turning layouts also offer **Winders** for solid radial steps and **Winders + rails** for three winders per quarter turn with open flights and handrails. Select the stair and edit the [stair parameters](../aec/archkit/LANGUAGE.md#winders-stringers-and-railings) in the inspector to adjust counts, tread thickness, stringer width, rail height and post spacing.

For a [guarded stair](../aec/archkit/examples/stair-guard.hxon), choose a preset with rails. The next row controls the uphill sides, infill, finish and upper-floor guard. New railed stairs start with both sides, timber balusters, steel rails and the guard enabled. Select an existing railed stair to change those options. The inspector lets you set the [dimensions](../aec/archkit/LANGUAGE.md#railing-sides-infill-and-opening-guards) individually. Outside handrails stay level across a flat landing until the final approach to the next flight. Winder rails meet at a level cap on each outside corner. The guard leaves the final landing open. Beside the guard, the stair glass ends at the underside of the slab and the sloping handrail meets the guard posts. The live inset appears in larger plan windows when there is a free corner. **Hide 3D** and **Show 3D** toggle it without changing the model or selection.

## Inspect a vertical section

Open [Pavilion](../aec/archkit/examples/framing.hxon) and choose **Section** from the **Document view** list at the start of the plan toolbar, or **Views → Section** in the ribbon. Move the pointer across the plan to preview the cutting line, then click to open the section. With snapping on, the cut rounds to a 100 mm grid. For millimetre precision, turn it off with the magnet button in the plan toolbar before choosing **Section**, or type the offset.

* **X–Z** cuts at a fixed Y. Enter **500** and click **Show** to cut the south row of supports and beams. The horizontal axis runs west to east.
* Click the axis button to change to **Y–Z**. Enter **5000** and click **Show** to cut the centre beam from south to north. Offsets are signed building coordinates in millimetres.
* **Pick** returns to the plan to reposition the plane. **−100** and **+100** step the cut by 100 mm. **Fit**, the wheel and middle-button drag control the section camera independently.
* Select a cut face to inspect the corresponding model element. Inspector edits and undo update the drawing. Choose **Plan** in the **Document view** list, or press Escape, to return to plan editing.

The left labels show storey elevations. The right dimensions show clear heights and the bottom dimension gives the horizontal extent of the cut solids. Dimensions are millimetres. Only intersected solids appear. Doors and windows leave voids in cut walls. The view omits objects beyond the cut plane. Previewing a cut leaves the document unchanged.

### Save and reopen sections

In **Select** or **Section**, click the blue name at the end of a dashed line to open the saved view. The dashed line itself leaves the building selectable. The **Section** tool also lists saved views, including those outside the visible plan.

* To save a cut, choose **New section**, position the plane, enter a unique name and click **Save**. Save the project to write the HXON file.
* To rename or reposition a view, open it, change the name or plane, and click **Update**. The steps and **Pick** preview changes. Choose **New section** to save a separate copy of the current plane.
* **Delete** removes the named view from every floor. Undo restores the definition. Opening a marker, zooming and panning do not change the document.
* The [Pavilion example](../aec/archkit/examples/framing.hxon) contains **South row** and **Centre**. Their offsets follow columns. Renaming preserves those expressions. To move one independently, save a new section or edit the [HXON definition](../aec/archkit/LANGUAGE.md#named-vertical-sections).

## Exterior elevations

Open [Riverside](../aec/archkit/examples/house.hxon), choose **Elevation** from the **Document view** list, and choose **South** to see the entry door and living room window. The side names indicate where you stand looking toward the building. Try **East** for the kitchen window.

* Click a visible face to select the same element in the inspector and 3D view. **Plan** in the **Document view** list or Escape returns to the floor plan. The wheel, middle drag, **Fit** and the grid button control the drawing.
* The drawing shows storey elevations, clear heights and overall width. Opaque faces hide geometry behind them. Door and window symbols sit on the wall face and can be selected independently.
* Choose **New elevation**, enter a name and click **Save**. **Update** commits a new name or side, and **Delete** removes the saved view. Save the project to persist these [HXON definitions](../aec/archkit/LANGUAGE.md#named-elevations). Switching direction alone previews the result.

## Drawing sheets

Open [Riverside](../aec/archkit/examples/house.hxon), choose **Sheet** from the **Document view** list, and switch between **A101** and **A201**. **New** creates a blank A3 sheet with a unique number. The inspector lets you edit the title, number, paper size and orientation. Click **Apply** to commit these fields together. **Duplicate** copies the saved layout with fresh IDs. **Delete sheet** leaves the building and named views intact.

**Create drawing set**, in the sheet Inspector and on a blank sheet, lays out every floor plan, the four elevations and the sections that no sheet shows yet. It adds missing elevations, and a section if there is none. Existing sheets with views stay as they are, and one Undo removes the set.

* Choose a plan, section or elevation under **Place a view**. Enter the denominator (50 for 1:50), then click **Place**. If the drawing does not fit, choose a larger denominator or larger paper.
* Select a viewport on the page or from the inspector, enter the denominator and click **Set scale**. **Remove view** removes just that placement.
* Drag a viewport in paper millimetres. Matching edges and centres snap within six screen pixels. Hold Alt to bypass snapping or toggle **Snap**. Release commits one history step. Escape cancels a drag. Middle drag, scroll and **Fit** navigate without changing printed scale.
* To add a saved schedule, choose **Schedule / …** under **Place a view** and click **Place schedule**. Drag it like a drawing. The table uses fixed paper units and follows the saved schedule, including its column order. **Remove schedule** clears only the placement. Remove all placements before deleting the schedule itself. See A102 in `aec/archkit/examples/materials.hxon`.

* **Sheet PDF** exports the current sheet. **Set PDF** exports all sheets in document order. Choose a filename ending in `.pdf`. The desktop uses [uv](https://docs.astral.sh/uv/) on PATH and may download ReportLab and svglib on first use. Resolve layout warnings before exporting. A failed export keeps the previous file intact.

Use project Save to persist [sheet definitions](../aec/archkit/LANGUAGE.md#scaled-sheets) in HXON. The title block, room tags, areas and overall widths follow the document. [Command-line export](../core/drawingkit/README.md#export-the-riverside-example) supports SVG and PDF.

## Edit a floor plan

HXON buildings open in Design with **2D Plan** and **Code** sharing a tab group beside **3D**. Select **Code** to edit the HXON file while watching the model. Drag the tab to a dock edge to see all three views together. To reopen a closed view, use the **BIM** panel: choose a level under **Floor Plans** for 2D Plan, or the file name marked **(Code)** under **Source**.

In **2D Plan**, north is up. The toolbar starts with the **Document view** list, which switches between Plan, Section, Elevation, Sheet and Quantities. Choose the active storey by name and elevation in the list beside it, or under **Floor Plans** in the **BIM** panel. The drawing tools are in the ribbon below, under **Model**, **Structure** and **Modify**. A tool that cannot work on the current level says why above the plan. Selecting a different building element in 3D or Hierarchy follows it to its storey.

To trace an existing floor, add an empty level, then open **Display** in the plan toolbar and choose the original level under **Underlay**. The blue lines show reference wall centrelines. With snapping enabled, their axes and ends provide alignment guides when drawing or dragging. The reference stays visible across tools. It cannot be picked and creates no HXON links. Existing cross-storey expressions still apply. Switching to the referenced storey or removing it clears the underlay. The choice lasts only for this session.

To keep edges aligned after tracing, open [Stack](../aec/archkit/examples/stack.hxon), choose **Upper**, and set the reference to **Ground**. In **Select**, click Study and Ctrl-click its east handle. A green handle marks the linked edge. The reference room edge must coincide with the handle at its midpoint. For a shared divider the matching side takes priority. Choose **Ground** and move the divider between Living and Kitchen. Upper now follows in the same undo step. Return to Study and Ctrl-click the green handle to unlink, even with the underlay off.

The link persists in HXON. It works on explicit rectangular spaces. Move the driver to adjust a linked divider. Conflicts reject the whole edit. See [alignment rules](../aec/archkit/LANGUAGE.md#cross-storey-edge-alignment).

Scroll to zoom around the pointer. Drag with the middle button or drag empty space to pan. **Fit** frames the active storey and any reference together. The grid button toggles the adaptive metric grid. These controls leave project history unchanged.

The magnet button turns all snapping on or off: the 100 mm grid, points, walls and guides. While you drag an edge, it uses the nearest geometric target within eight screen pixels, with a 100 mm grid as fallback. The green guide identifies the chosen endpoint, midpoint, centreline, wall face or alignment. Faces on half millimetres are skipped because building coordinates require whole millimetres. A red guide marks an invalid proposal. Turning snapping off gives millimetre precision. Typed distances bypass snapping.

Dimensions show millimetres for the whole plan or the selected room. Room labels include floor area in square metres where space permits. Click a wall, a window or a door opening along a wall to inspect it.

When the building has warnings, the plan toolbar shows their count. Click it to open **Building checks**, which covers rooms and openings on every level, site drainage and steel framing. Click a warning to go to its element. Some room and door warnings also offer **Add door** or **Flip swing**.

Select a wall to see **Wall connections** in the inspector. It shows the physical wall ID, junction types and coordinates in millimetres, and connected wall IDs. Adding the first door or window to a generated wall preserves that physical ID.

In Riverside select **Living**. Drag its right handle 500 mm east. Living grows to 6500 mm, Kitchen shrinks to 3500 mm and the house stays 10000 mm wide. Dragging Kitchen's left handle gives the same result. This works even for an open connection. You can also drag a solid internal wall directly. The plan previews both sides with temporary dimensions. The inspector, 3D view and source update together on confirmation.

* Drag a shared handle to keep the far edges and every storey's footprint fixed. A partially exposed edge can prevent a move.
* Hold Shift when pressing a room handle for parametric resizing. Neighbours positioned by formulas can move with the edge. For example, Shift-dragging Living east can expand the building. Exposed room handles always resize. West and south drags can create an explicit x or y coordinate.
* While holding the pointer down, type a signed displacement in millimetres. Positive means east or north. Minus toggles direction. Backspace edits the distance. Enter or release confirms once. Escape cancels. Undo restores the previous building.
* Apply or revert pending source edits before dragging. Try moving the service wall between Hall and Bathroom by 100 mm. Bathroom narrows to 1900 mm and the hall width formula recalculates.

A direct reference can change its driving field, including on another storey. Arithmetic formulas remain intact. If the requested edge conflicts with a formula, overlaps a room or invalidates a hosted opening, the plan shows a red guide and the reason. Releasing an invalid drag leaves the building and undo history unchanged.

## Doors and windows

### Lock distances between objects

Open [Driving dimensions](../aec/archkit/examples/driving-dimensions.hxon).
Select the window on the south wall. Under **Constraints**, change **Gap
(mm)** to 1200. Move the door and the window follows its far jamb. Clear
the relationship to leave both openings in place.

* To start a new gap, select the east or north opening and choose the
  earlier opening under **Constraints → Lock gap to**.
* To maintain a clear wall spacing, select an independent wall, choose
  a parallel wall under **Lock gap to**, then edit **Clear gap (mm)**.
  The selected wall follows the wall you chose.
* On a cross-storey room or opening link, edit **Offset (mm)**.
  Positive values move the follower east or north. Negative values
  move it west or south. Zero restores exact alignment.

Select a wall to edit the gap between adjacent openings directly on the plan. Click the gap, type the distance, press **L** to toggle its lock and **Enter** to apply. **Escape** cancels the preview.

### Inspect and release constraints

In **Select** mode, choose **Display → Constraints → Shown**. The badges
show locks, equal spacing, and which objects drive or follow another object.
If a badge would cover an opening tag or another badge on both sides, the
plan omits it. The inspector still lists the relationship.

Select a room, wall, door or window and expand **Inspector → Constraints**.
Clear a check box to release just that rule. Either end can release a link.
Clearing **Equal spacing** releases the whole row. The objects keep their
current geometry. Undo restores the rule and its relationships.

To change an opening's driver or reference edge, use **Storey alignment →
Follow**. To change a locked jamb or centre distance, edit its plan dimension.
Width locks, position locks and links are separate rules.

### Align openings across storeys

Open [Studio types](../aec/archkit/examples/opening-types.hxon), choose **Upper**, then choose **Display → Underlay → Ground**. Select the east window **W04**. Under **Inspector → Storey alignment → Follow**, choose **Ground · W02 · Centre**. The upper window moves 250 mm west to share the ground window’s centreline. A green guide marks the reference on the underlay.

Choose **West** or **East** to align a jamb instead. For a vertical wall the choices are **South** and **North**. Without an underlay the list includes openings on parallel walls on every other storey. Changing or hiding the underlay leaves saved links in place.

Move the driver to move both openings in one transaction. Choose **Unlinked** on the follower to keep its current position and move it independently. Release a position lock or an array before making one of its members a follower. Array members can drive other openings. See [opening alignment in HXON](../aec/archkit/LANGUAGE.md#opening-alignment).

### Equally spaced openings

Choose **Door** or **Window**, select the type and set **Qty** to two or more. Hover anywhere on the host wall to see the entire row and the gaps. Click once to create all the openings and their spacing constraint in a single undo step. Set **Qty** to one for individual placement. Changing tools resets the quantity.

The array spans the wall baseline. It includes a gap at each end. For example, three 1500 mm windows on a 6000 mm wall have four 375 mm gaps. The editor distributes any remaining millimetres across the gaps and checks each opening against wall ends, junctions and existing openings. A collision prevents the whole placement.

Changing the wall length or a member width redistributes the row. Each member keeps its own ID, type, tag and schedule entry. Select a member and clear **Inspector → Constraints → Equal spacing** to release all members at their current positions. You can then move, lock or delete them individually. Undo restores the array.

### Exact offsets

For precise placement, hover over a wall with **Door** or **Window**, then move to either offset label and click it. For an existing opening, select it and click either offset. Zoom in if a short segment has no label.

Type a distance in millimetres. **C** switches between the near jamb and the centreline. **Space** switches between west and east or south and north, keeping any number you typed. The preview measures from the wall baseline endpoint. For example, on a 6000 mm wall, a 1500 mm window centred 1800 mm from the east starts 3450 mm from the west. Odd widths require a centre distance ending in .5 mm.

**Enter** applies a valid preview as one undo step. **Escape** discards the preview. Use these controls while an offset is open.

- **L** keeps the displayed distance as the wall or opening changes size. Use **C** to choose the jamb or centreline and **Space** to choose the wall end. Press **L** again to release the lock.
- **M** moves the opening to the midpoint and keeps it there. Press **M** again to release it.
- Press **Enter** to save placement and its lock together. To change a fixed distance, click the locked dimension, type the new distance and press **Enter**.

Green offsets indicate a lock. Where space permits, **L** marks a jamb lock, **C** a fixed centre distance and **M** a midpoint lock. If a change would cause a collision, place a jamb between whole millimetres or require rewriting an expression, the editor rejects the change. See [wall and opening locks](../aec/archkit/LANGUAGE.md#wall-and-opening-locks).

Drag the opening along its host wall. Movement perpendicular to the wall has no effect. Select an opening and drag the square on its east or north jamb to change width while the other jamb stays fixed. Signed distance entry, Escape and Undo also work here. The inspector edits height and window sill. A computed opening field must be edited through its driving values.

The plan checks host length, junction trims, clear height and interference with other openings. Touching is allowed. These geometric checks do not certify building-code clearances or door-leaf travel.

For a door, author `hinge = "end" swing = "out"` in HXON to reverse the default hinge and swing. Omitted values default to `"start"` and `"in"`. The [language guide](../aec/archkit/LANGUAGE.md) describes the wall coordinate system. The desktop plan and SVG show the swing. The closed 3D insert represents the opening dimensions.

## Inspect properties

Select a wall, slab, door or window in the 3D view or Hierarchy. The Inspector shows the corresponding HXON fields, including related spaces, levels and layers. Lengths display in millimetres. Literal edits retain their original units and surrounding comments. Computed fields labelled **fx** and omitted defaults are read-only. Edit their driving values or change the source directly.

Try selecting **Ground / Entry** and setting **Living → width** to 6500. The entry wall lengthens, the kitchen moves east and a short partition appears. Undo and redo use the same editor history for source and property edits.

In **Code**, click an object declaration to select its geometry. Select an object in **3D** or **Hierarchy** to reveal its declaration. Generated parts such as stair glass share the source block of their parent stair. Hover over a reference to see its target in the toolbar. Ctrl-click (Command-click on macOS) to jump to the definition. In the [guarded stair example](../aec/archkit/examples/stair-guard.hxon), try the `"10"` in `base = "10"` to find the Ground level.

The source editor applies a draft after 400 ms without typing. **Apply** checks immediately and **Revert** restores the last accepted text. Invalid drafts keep the previous model visible. Save then offers to save the last valid version instead, and the text stays in Code. Otherwise Save writes the accepted HXON atomically. Save As requires a file ending in `.hxon`. The built-in example is a real file, so use Save As for experiments.

## Editing and geometry

[ArchitectureSession](src/ArchitectureSession.hx) sends source and inspector edits through one project history. Undo and redo replay validated plans. Scene publication runs inside the candidate CAD transaction so a rejected scene preserves the accepted plan and the redo branch. The editor clears the private CAD history after a successful operation.

[ArchitectureGeometry](src/ArchitectureGeometry.hx) retains meshes for unchanged geometry inputs. A moved opening invalidates its instance and host. Renaming a building invalidates no meshes. The session still traverses the model, verifies solids and reconciles scene records on each accepted edit.

## Current limits

* Rooms and partitions are axis-aligned. For explicit spaces with multiple parts use the inspector or HXON for dimensions. Only single rectangular spaces have edge handles. Promoted rooms use wall drags and support partitions across irregular footprints. A split or merge can be rejected when it would invalidate a wall selector, opening, reference or expression. Replacing the building ID requires opening another document.
* Spaces have no separate solid. A floor panel selects its space. Properties on layers affect all walls using that assembly. Viewport visibility and camera settings are presentation state outside the HXON file.

## Floor plan implementation

FloorPlanView owns input, gesture lifetime and preview selection. It passes a PlanPresentation to FloorPlanRenderer for each paint pass. The drag keeps its original coordinate frame while the preview supplies updated geometry. PlanHandles defines both the drawn room grips and the matching hit tests. RoomLabel computes marker clearance in model coordinates before projecting to pixels.

PlanSnaps projects model geometry onto each editing axis. Creation uses alignment guides from footprint parts and wall ends. Dragging excludes the original coordinate and adds point, midpoint, centreline, wall face and opening targets. DrawingSnap ranks eligible targets in screen pixels. The [headless benchmark](../aec/archkit/benchmarks) measures the cost of constructing the plan preview before any drawing.

PlanPreview keeps the most recent pointer position for a drag. The UI frame clock evaluates it once per tick. Release and keyboard confirmation flush the latest position synchronously. Escape, blur, pointer cancellation and disposal discard it. Exact input still takes precedence over pointer movement. The [edit benchmark](../aec/archkit/benchmarks) excludes desktop paint and event scheduling.

The 3D adapter shares centered geometry between identical slab panels and between uncut walls with the same orientation, span, thickness and clear height. Each scene node keeps its own ID, placement, material and selection. GeometryIndex separates local shape equivalence from whole-element equality. A size change detaches that instance from the shared mesh. Walls with openings and the opening inserts retain individual meshes. Unique meshes still consume separate native graphics resources.

The floor plan batches consecutive boundary and wall rectangles into clockwise paths. It flushes before a highlighted wall or an opening symbol to preserve paint order. Offscreen room tests leave clearance for labels and markers. Walls with openings remain eligible because door swings can enter the viewport from outside the clip.

## Roof editing

Open `aec/archkit/examples/roof.hxon` to see the Garden Studio. Choose the active level, then **Roof** in the plan toolbar. Pick **Flat**, **Mono**, **Gable** or **Hip** to create or change the panel. For a mono or gable roof, **Ridge X** or **Ridge Y** turns the slope. A hip roof follows the longer dimension and becomes a pyramid on a square footprint. **Edit** selects the roof for pitch (percent), vertical thickness and overhang. Change the form in the toolbar to adjust pitch and form together in one undo step. **Delete** removes the active level's roof.

Open `aec/archkit/examples/valley.hxon` to see an L-shaped hip roof. Select the Library floor and change its width from 4000 to 3000 mm. The valley and attached walls move while the outer dimensions stay fixed. Section A cuts across the narrow wing and stops at its eave.

With **Roof** active on a hip roof, click **H** on a straight outer end to make it a gable. Click **G** to restore the slope. Try the east end of Studio and the north end of Library in Garden wings. The plan shows the ridges and valley, and the 3D view shows the walls extending into the gables. Each click is one undo step. Ends next to inside corners have no handle.

Select a roof in 3D or the hierarchy. Drag a **↔ mm** handle right to extend that edge or left to shorten it. Each pixel changes the overhang by 10 mm. For an exact value, enter whole millimetres under **Edge overhangs** in the inspector. Zero makes the edge flush. Type `auto` to inherit the roof default. These controls work on straight outer edges between two convex corners, including gable ends.

On a hip roof, drag a percentage handle up to steepen that side or down to flatten it. Each two pixels change the pitch by one percentage point, down to a minimum of 1%. The 3D roof and attached walls preview together. Release to commit one edit or press Escape to cancel. A click without movement leaves the HXON unchanged. Gables and formula-driven pitches have no pitch handle. Apply or revert any pending source edits first.

For an asymmetric hip roof, click **Edit** and expand **Edge pitches** in the inspector. Enter a positive whole percentage for a sloping end, then press Enter. Type `auto` to follow the roof pitch again. Each field identifies its end by compass face and room ID. Changing an end to a gable hides its pitch and restores it when you switch back. Formula-driven values are edited in HXON.

Open `aec/archkit/examples/layered-roof.hxon` and select **Studio roof**. Edit the timber deck, insulation or weathering thickness in the inspector. Each layer shows its volume in cubic metres. The roof measurements show the total thickness and highest point. Use **Section** and cut along Y–Z to see the individual layers across the ridge. Changing the insulation from 140 to 220 mm raises the top by 80 mm while keeping the wall tops fixed. Undo restores the original assembly.

### Fascias and soffits

Open [Roof edge details](../aec/archkit/examples/roof-trim.hxon), select **Studio roof** and expand **Roof edges** in the Inspector. Section A cuts across the two eaves. Both details are optional and default to off.

- Enable `fascia` to fit boards around the outer edge, including the sloping ends. `fasciaThickness` (20 mm) projects beyond the roof. The top follows the roof finish. Total height is the roof thickness plus `fasciaDrop` (40 mm) below the deck.
- Set `soffit` to `horizontal` for level eave returns or `sloped` to follow the underside of the deck. Use `none` to remove it. `soffitThickness` (16 mm) is measured vertically. Only the overhang outside the wall faces receives lining. On rectangular gable and mono roofs, triangular end boards close horizontal returns and the lining follows the sloping ends. A roof with zero overhang has no lining.
- Choose `fasciaMaterial` and `soffitMaterial` separately. Project and catalog references supply the colours and densities. Unlinked boards have a volume and no calculated mass.

**Quantities → Roof** includes these board volumes under the host roof. They contribute to net material area and leave the projected roof area and weathering surface unchanged.

### Chimneys, vents and pipes

Open [Roof penetrations](../aec/archkit/examples/roof-penetrations.hxon). Section A cuts through the chimney. The **Terminals** section passes through all three shafts. In **Roof** mode choose **+ Opening → Chimney**, **Vent** or **Pipe**, then click the centre on a roof face. Choose **Cancel** in the menu to leave placement mode.

Select the footprint or a 3D part to edit position, height, profile, wall thickness and materials. **Remove opening** restores the roof layers. Each profile is either rectangular (outside width along X and depth along Y) or circular (outside diameter stored in `width`). The clear bore is the outside dimension minus two wall thicknesses.

- The shaft stays vertical. Height runs from the highest finished roof contact to the shaft top, excluding the cap or hood. The lower end extends 100 mm below the lowest contact with the roof underside.
- A chimney has a 60 mm thick projecting cap with an open flue. A vent has a raised hood on two supports. Pipes terminate with an open end.
- The flashing follows the roof pitch with a 100 mm apron and a 100 mm collar. Keep its footprint on one face and clear of other openings. Circular cuts use exact diameters in CAD, sections and quantities. A conservative 64-sided outline checks apron clearance.
- **Body** sets the shaft and chimney cap material. **Flashing** sets the apron, collar and vent hood material. Roof quantities remove the opening from every layer and include the remaining hollow shaft and trim.

These are roof-level components. They do not route ducts through other storeys, cut independent ceilings or check fire clearances. LGS cassettes support rectangular penetrations. The placement menu offers a chimney for this profile. Circular vents and pipes require an unframed roof.

### Dormers

Open [Dormers](../aec/archkit/examples/dormers.hxon). Section A shows the window and open connection to the main roof. In **Roof** mode choose **+ Opening → Dormer**, then click a sloping face. Select the outline in plan or any dormer part in 3D to edit it in the Inspector. **Remove dormer** restores the roof layers.

The window faces downhill. The reference point (`x`, `y`) stays in plan coordinates. Width runs across the slope. The front sits half the nominal `depth` downhill from the reference point. Height is measured vertically from the parent finish to the front eave underside. Pitch is rise per 100 horizontal units.

Choose the connection with **junction**. The Inspector reports the resulting connection and actual depth.

- **intersect** extends the roof to the intersection of the finished surfaces. A gable ends in two valleys. Flat and shed roofs meet the parent along a straight line. The shed pitch must be lower than the host pitch. Moving the intersection beyond a ridge or roof edge rejects the edit. Lower the dormer, move it downhill or reduce its pitch to make it fit.
- **auto** is the default. It tries the intersection first. If the slope or available space rules it out, it tries a box with a rear wall. A change to either pitch can change the resulting connection.
- **box** preserves the nominal rectangular depth and rear wall. Leave at least 25 mm between the rear roof underside and the host finish.

Joined dormers use a 150 mm front and side overhang. Use zero for flush edges or at least 30 mm for a projection with fascia. The fascia follows the frame material. Two-millimetre flashing strips follow the junction, sides and front apron. These represent geometry and material volumes only. The model omits fabrication details such as laps and fasteners.

The walls are 120 mm thick. The roof is 120 mm thick and limited to the host thickness at a joined opening. The window scales with the front wall and uses a 60 mm frame and a 24 mm pane. Assign wall, roof, frame and glass materials separately for colour and mass.

The cut passes through every host layer. Quantities deduct the actual cut polygon per layer and include the projecting roof, tapered walls, trim and window. Keep the entire junction and trim on one face, clear of other openings. Roofs with framing cassettes and separate ceiling cutouts are unsupported.

### Skylights

Open [Skylights](../aec/archkit/examples/skylights.hxon). Section A crosses the glazing and the three layers of the studio roof. In **Roof** mode choose **+ Opening → Skylight**, then click the centre of a roof face in plan. New openings start at 900 × 1200 mm with a 60 mm frame. With snapping enabled, centres follow the 100 mm grid.

Select the crossed rectangle in Roof mode or the frame or glass in 3D. In the Inspector, edit the centre (`x`, `y`), outside plan dimensions (`width` along X and `depth` along Y), `frameWidth`, `frameMaterial` and `glassMaterial`. Choose **Remove light** in Roof mode to close the opening. Edits can be undone.

The opening cuts every layer of the roof assembly vertically. The frame rises 60 mm above the roof finish. The 24 mm pane sits 10 mm below the rim. Thicknesses are measured vertically. Changing pitch keeps the same plan footprint and fits the frame and glass to the new slope. Quantities subtract the opening from each roof layer and include the frame and glass as separate materials.

Keep the rectangle entirely within a single slope and clear of other skylights. Rectangular gable and mono-pitch LGS cassettes automatically frame the skylight. Leave room for doubled rows, headers and the eave and ridge connections. See [cassette openings](../aec/framingkit/README.md#rectangular-roof-openings). Independent ceilings and floors are unaffected.

### Gutters and downpipes

Open [Roof drainage](../aec/archkit/examples/roof-drainage.hxon) and select **Studio roof → Roof drainage** in the Inspector. Section A cuts across the channel. The Outlet section cuts through the hollow pipe. In Roof mode, squares mark outlet centres.

- Set `gutter` to `rectangular` or `half-round` to add a separate capped channel to each level edge at the lowest roof height. The default is `none`. The rim sits 15 mm below the roof finish, just outside the fascia or roof edge. The default width is 140 mm. Rectangular channels use `gutterDepth` (90 mm). Half-round channels use half the width as their radius and 24 straight segments.
- Each run takes one square downpipe. `downpipeSize` sets the outside dimension (80 mm). Both pipe and gutter use 2 mm sheet. The pipe steps back towards the wall and stops 100 mm above the lowest level elevation.
- `downpipeInset` measures to the pipe centre from a wall end (250 mm by default). Choose `start` for the lower X or Y coordinate, `end` for the higher one or `none` to keep the gutter uncut. These settings apply to all runs. The default `auto` tries both ends, the midpoint and clear positions beside openings. It checks aligned exterior walls on the roof level and below. Explicit placements that conflict with an opening are rejected.
- Choose `gutterMaterial` and `downpipeMaterial` for colour and mass. **Quantities → Roof** includes both sheet volumes, excluding the hollow interiors and outlet holes.

Runs are level and independently capped. Corner connections, drainage falls and hydraulic sizing are outside this model.

### Shared materials

Open `aec/archkit/examples/materials.hxon` and choose **Assemblies → Material library**. Select a material to see its color, density and linked layers. **Edit material** updates every linked layer in one undoable change. Only unused materials can be deleted.

To assign a material, choose **Material** beside an assembly layer. **Shared catalog** lets you search by name, ID or specification and link a read-only MaterialKit entry, such as `plywood-birch`. **Project** lists editable definitions stored in the HXON file. Select a material or create one with **New material**, then choose **Link material**. New links include the source, for example `project:f7` or `catalog:plywood-birch`. Bare IDs in existing files resolve locally first. **Unlink** restores the original layer label and default appearance. To change a formula-driven value, edit its HXON expression.

The 3D view uses one tint per host, from the first wall layer or the top roof or slab layer. Sections show the color of each linked layer. Selection highlighting takes precedence. **Properties** shows material density and calculated mass for each linked layer of the selected object. Quantities for floor panels refer to the selected footprint.

### Shared opening types

Choose **Door** or **Window**, then select a shared type in the toolbar. Sizes and window sills are in millimetres. Click a wall for each instance and choose **Done** to finish. Each tool remembers its last choice for this session. A missing type blocks placement until you choose another. **Individual** places a 900 × 2100 door or a 1200 × 1200 window with a 900 sill, independently of the library.

Open **Inspector → Types** to browse the building’s door and window types. Switch between a schematic elevation and an axonometric view with **3D** and **2D**. The preview uses a representative wall because a type can be used in several walls. Select an assigned opening to inspect its local overrides on its storey.

Use **New door type** or **New window type** to define a specification before assigning it. In **Edit**, choose a property group and enter dimensions in whole millimetres. Expression-driven fields are read-only here. Edit their source in HXON.

The preview follows valid edits. The impact list compares resolved properties of assigned openings, so an opening with a local override only appears if another value changes. An invalid edit keeps the last valid preview and disables **Apply**. Applying the whole draft validates the building and creates one undo step. **Cancel** discards it.

**Duplicate** creates a new ID and copies the property expressions. Existing instances keep their assignments. To delete a type, reassign or detach all its openings first. References from other HXON expressions also prevent deletion. Save the building to persist the library.

Open [Frame studies](../aec/archkit/examples/frame-types.hxon), select the west window and choose **Types → Edit**. Change **Frame finish** to timber under **Frame**. Two windows change because the middle window keeps its white finish. Now set **Mullions** to 3 under **Operation**. All three windows appear in the impact list. The east window keeps its single mullion but inherits the new finish.

**Create from opening** saves the current shared properties as a type. Assigning a type for the first time replaces literal shared properties. Local formulas remain in place. Switching types keeps existing overrides.

Both door and window types share dimensions, operation, frame width, depth, finish, position, setback and lintel details. Door types also share handle style, casings and threshold settings. Window types also share sill height, thickness and projection, mullions and transoms. Placement, handing, swing direction, tilt/turn mode and open percentage stay local.

**Materials** links the frame, panel or glazing, and trim (lintel and sill) to project or catalog materials. Doors also support casing and threshold materials. A link takes precedence over the finish colour. Choose **Default** to restore the preset. The type can reference materials even before the first opening is placed.

To change one opening, enable the corresponding **Override** in the appropriate **Overrides** group, then edit the property in the opening’s section. Clear the override to resume inheritance. **Individual** detaches the opening at its current values. If an edit would invalidate any opening, the entire edit is rejected.

```hxon
doorType "Standard" #e4 { width = 900mm height = 2100mm }
windowType "Studio" #e5 { width = 1500mm height = 1200mm sill = 900mm }
```

Declare types directly under the building. A hosted opening references a type by its literal ID. Omitted shared properties follow the type, including in expressions that reference the instance.

```hxon
door "Entrance" #d1 { along = 500mm type = "e4" width = 1m swing = "out" }
window "Lobby" #d2 { along = 2m type = "e5" }
```

See [Studio types](../aec/archkit/examples/opening-types.hxon) for both types and a schedule grouped by type on A105.

### Door and window schedules

In **2D Plan → Select**, click a door tag (`D01`, `D02`, …) or window tag (`W01`, `W02`, …) to inspect the opening. Use **Tags off** to hide tags in the editor without changing exported plans. Zoom in if an automatic tag is hidden.

- Enter a custom **Mark** in the Inspector, for example `D-101`. Clear it to resume automatic numbering. Marks must be unique across the building, ignoring case, and fit in 16 characters.
- Drag a tag to add a leader. The tag moves with its opening. Select the opening and choose **Tags on → Reset tag** to restore automatic placement.
- Choose **Tags on → Renumber floor** to assign the lowest available numbers in model order on the active storey. Doors and windows have separate sequences. Custom marks and numbers on other floors stay reserved. Undo reverses the batch.

The plan, SVG preview, sheets and schedules use the same marks, including after filtering or regrouping. Add `"tag"` to an existing custom column list to include marks in its table and CSV. HXON IDs remain the permanent references.

Existing files can omit annotation fields. When openings are added or removed through the editor, Materia saves automatic numbers as `tagNumber` so surviving openings keep their marks. A custom `mark` overrides that number. The optional `tagX` and `tagY` lengths measure from the opening centre, positive east and north. Both zero means automatic placement.

In **2D Plan → Quantities**, choose **Custom doors** or **Custom windows**. Filter by storey, then choose **By storey**, **By type**, **By size** or **Ungrouped**. Select a row to highlight its opening in 3D. **Show in plan** switches to its storey and selects it for inspection.

Each opening on a boundary wall or partition contributes once, including doors between two rooms. Size groups use width and height in millimetres. Area is the full opening width times height in square metres, including the frame. Sills are measured above the floor. A single hinged door reports its hinge relative to the wall direction and its swing. Sliding doors omit both values.

Name and create the schedule to place it on sheets. **Export CSV** includes stable opening IDs, subtotals and the grand total. See [Garden studios](../aec/archkit/examples/opening-schedules.hxon) for both tables on A104.

```hxon
schedule "Door list" #f1 {
  type = "doors"
  groupBy = "storey"
  columns = ["tag", "name", "type", "storey", "wall", "width", "height", "operation", "hinge", "swing", "area"]
}
schedule "Window sizes" #f2 {
  type = "windows"
  groupBy = "size"
  columns = ["tag", "name", "type", "storey", "wall", "width", "height", "operation", "sill", "area"]
}
```

The example shows the default columns. Include `name` when choosing a subset. The optional `level` filter takes a storey ID. Grouping accepts `storey` (default), `type`, `size` and `none`.

### Room schedules

Open **2D Plan → Quantities** and choose **Custom rooms** or a saved room schedule. Filter by storey or use. Choose **By storey**, **By use** or **Ungrouped**. Select a row to see its storey plan and highlight its slab in 3D. Select it again to clear the highlight. Upper floors and roofs can obscure the slab.

Choose **Check rooms** to review the flagged rooms in the current filters. The count includes each room once. Select a warning row to locate the room and edit it. Duplicate numbers are checked across the building, ignoring surrounding whitespace and case. A blank use, `room` or `unclassified` needs review.

**Apply proposed numbers** fills only missing numbers shown in the preview, in one undo step. The first storey at or above zero elevation starts at G01, the next starts at 101, and the basement immediately below starts at B1-01. Numbering follows room order within each storey and skips numbers already used anywhere in the building. Resolve duplicates manually. Expression-driven numbers stay intact. If a number depends on one of the proposed changes, the editor rejects the batch when that would change the dependent number.

Select a room and choose **Edit room** to change its number, name and use. **Apply** updates the building in one undo step. Changing use can move the row to another group or outside the current filter. An authored number appears before the room name on plans and sheets. Clear the number to restore the name-only tag and the schedule’s ID fallback.

Enter a unique name and choose **Create** or **Update** to save the definition in the building. Save the document to persist it on disk. **Export CSV** includes room IDs, the displayed groups and a grand total. A sheet uses the saved filters and column order. See [the two-storey example](../aec/archkit/examples/rooms.hxon) for both groupings on sheet A103.

```hxon
schedule "Room areas" #c1 {
  type = "rooms"
  groupBy = "storey"
  columns = ["number", "name", "storey", "use", "gross", "usable", "perimeter", "height", "volume"]
}
```

The example shows the default columns. Include `name` when choosing a subset. Optional filters are `level` (storey ID) and `use`. Grouping accepts `storey` (default), `use` or `none`. Set `number = "G01"` on a `room` or `space` to supply a display number. Otherwise the schedule shows its HXON ID.

Gross area is the room footprint. Usable area and inside perimeter follow the plan measurements. Clear height comes from the storey. Nominal volume multiplies usable area by clear height and excludes extra headroom under a pitched roof. Totals sum individual room values before rounding, so shared boundaries contribute to both inside perimeters.

### Material quantities

In **2D Plan**, choose **Quantities** from the **Document view** list. Filter by storey, element type, assembly or material. Click a material to highlight contributing walls, slabs and roofs in 3D. Click again to restore the normal selection. The inspector remains editable and the schedule follows accepted edits, undo and redo.

To save a schedule, select **Custom materials**, set the filters, enter a schedule name and choose **Create**. Save the document to keep it on disk. Select a saved schedule to reuse it. **Update** saves the name and filters, **Revert** restores the saved version and **Duplicate** creates an independent copy. **Reset** clears only the working filters. **Delete** requires a second click. These document changes participate in undo and redo.

In the Code tab you can also set the displayed measurements and CSV column order. For example, inside a Building block you can write

```hxon
schedule "Roof materials" #f2a {
  type = "materials"
  category = "roof"
  groupBy = "material"
  columns = ["name", "projected", "surface", "volume", "mass"]
}
```

Use a unique ID and name. The optional filters are `level` and `assembly` by ID, `category` (`wall`, `slab`, `roof`) and `material` by key, such as `project:f7` or `catalog:plywood-birch`. Use `:plain` for panels without an assembly. Unlinked material keys use `layer:<id>`, `plain:Slab` or `plain:Roof`. The available columns are `name` (required), `elements`, `area`, `projected`, `surface`, `volume` and `mass`. CSV always includes the key, material ID and status. Quantities are computed when the schedule is opened or the model changes.

Counts refer to distinct elements. Area sums each layer separately, so a 40 m² slab with two layers contributes 80 m². For each layer the schedule divides net volume by nominal thickness. This gives mean face area for tapered walls and projected area for roofs with vertical thickness. Volumes include opening deductions and roof overhangs.

**Export CSV** writes the filtered rows with unrounded quantities. The source and material ID group shared definitions across assemblies. Two roof columns compare the plan projection with the actual sloping surface, counting each matching layer once. Both measurements exclude vertical edges. Unlinked layers retain separate keys and plain panels group by type. Missing links or unknown densities leave mass blank in CSV and make the displayed mass total partial. Filters and highlights are local to the editor session. If a filtered item is deleted, the filter stays visible as missing. Undo restores matching results. Reset clears all filters.


### Editing shared assemblies

Select a wall, roof or floor and open **Assemblies** in Properties. Choose an existing assembly or use **New assembly** to name one and enter its first material and thickness in millimetres. Choose **Assign to selection** to apply it. On a single-thickness roof this replaces the literal thickness. On a generated wall this creates an override for the selected span.

For a wall, return to **Properties** to see net material volumes in cubic metres. The quantities include trimmed ends and sloped wall tops and deduct hosted door and window openings. Open a section across a wall to see its layers. With room boundaries, put the outer finish first and the finish facing the owning room last. For standalone walls, the assembly editor shows the direction.

For a floor, choose **Assign to entire level**. This changes every floor panel on the selected level. Each level counts as one use regardless of the number of panels. In section, layers run bottom to top. The finished floor elevation stays fixed when thickness changes. Check the clear height below after thickening a floor. Return to **Properties** to see each layer’s volume in cubic metres for the selected panel. For a room made of multiple panels, these volumes cover only the selected footprint.

Check the use count before changing a shared assembly. **Add layer**, **Edit**, **Up** and **Down** affect every wall, roof and floor using it. Roof layers run bottom to top and thickness is measured vertically. **Edit** also offers **Remove layer** when another layer remains. Each change can be undone separately. Edit driving expressions directly in HXON.

The roof extends exterior walls to its underside. Change the pitch or ridge direction and check the end elevation to see the walls follow. Removing the roof restores the original wall heights. Shared partitions and independent walls keep their original heights.

Check a cut perpendicular to the ridge for the full profile. A parallel cut shows the panel at that offset. The example's A101 sheet includes the plan, section and two elevations.

### Strip foundations

Open [Strip foundations](../aec/archkit/examples/strip-foundations.hxon) and select section A to see the exterior strips and the internal support below the floor. Select **Strip foundation** in the hierarchy or clear the selection to edit the lowest level in the Inspector. Open its **Foundations** section, which starts collapsed.

* Set **Strip width** in millimetres to enable the strips. Zero turns them off. **Strip depth** sets concrete thickness, defaulting to 300 mm. The example uses 600 × 300 mm. These are modelling inputs, not structural sizing guidance.
* **Load-bearing** defaults to **auto**, which includes exterior walls. Set **yes** on a shared wall or standalone partition to support it, or **no** to exclude a wall. HXON uses the level fields `stripWidth` and `stripDepth` and the wall field `bearing`.
* Strips follow the wall axes, including below doorways, with half-width square ends. The top follows the underside of the floor. Plan shading shows the footprint. The **Foundation** quantity filter counts concrete once at all intersections. The example yields 18.24 m² and 5.472 m³.
* Strip foundations cannot be combined with the steel floor’s concrete base. The model does not check soil capacity, reinforcement or structural adequacy.

#### Polygon strip foundations

Open [Studios with strip foundations](../aec/archkit/examples/polygon-strips.hxon).
Select **Strip foundation** to inspect the footprint and concrete volume.
In **Section A**, the middle strip sits beneath the angled partition. Change
**Strip width** or drag a corner to see how the foundation follows the walls.

The strips follow every polygon wall, including shared partitions and runs
below doors. Mitres meet at the corners. The example uses a 600 mm width
and a 300 mm depth. Its 20.152 m² footprint gives 6.046 m³ of concrete.
The top follows the underside of the slab, including any floor layers.

For an excavation example, open [Angled strip excavation](../aec/archkit/examples/polygon-excavation.hxon).
Select **Site** in **Structure → Terrain**. The ground is 300 mm below
the floor and the footings extend another 200 mm into the soil. With
300 mm of working clearance on each side, the open dig measures 7.914 m³.
Only 4.030 m³ of the concrete lies below ground. The remaining 3.883 m³
of space takes backfill. Totals are rounded independently.

Open **Section A** and switch **Terrain stage** between excavation and
finished terrain. Try zero clearance with vertical trench sides. The
concrete fills the entire cut, so backfill drops to zero. Increasing
clearance widens the trench around the angled partition and both exterior
corners. Reduce it if the widened strips would close a narrow gap.

#### Edit one shared span

Choose **Bearing** in the plan tools (**Structure → Bearing** in the ribbon).
Solid teal lines mark walls included for strip support. Amber dashes mark
excluded walls. White dots divide the wall into editable spans. These lines
show bearing assignments even when strip width is zero or a raft is active.

Open [Courtyard studios](../aec/archkit/examples/polygon-network.hxon), set
**Strip width** to 600 mm and choose **Exclude**. Click the lower half of
the Gallery spine, beside the Studio. The upper half beside the Workshop
keeps its strip. **Include** forces support and **Reset** returns the span
to its wall setting. The tool edits the lowest storey only. Use **Done**
to return to selection.

Open [Perimeter strips](../aec/archkit/examples/polygon-bearing.hxon) and select
**Shared partition** in the Studio. Change **Load-bearing** from **no** to
**yes**. Section A shows the strip under the angled wall. The perimeter
stays continuous in both cases. With **no**, the footprint is 15.6 m²
and the stepped strips use 15.6 m³ of concrete.

**Auto** includes polygon partitions by default. An explicit setting on
either side controls the shared length. If the two sides disagree, change
one to **auto** first. An isolated end projects half the strip width past
the wall centreline. These settings affect support geometry and quantities.
They do not determine whether a wall is structurally safe to omit.

Open [Polygon strips and a column pad](../aec/archkit/examples/polygon-pad.hxon)
and choose **Section A**. The centre of the 1.2 m square pad sits on the step
in the angled partition. The strip owns the shared concrete. The pad extends
below both runs to −1600 mm and contributes 1.282 m³. Change **Working
clearance** to zero to check that the combined excavation needs no backfill.

#### Stepped strips on sloping ground

Open [Stepped strips](../aec/archkit/examples/stepped-strips.hxon), select **Strip foundation** in the hierarchy and open **Section A**. The strip stays level under the slab and gets deeper on the downhill side. This example has four 2.15 m runs. Their bases rise from −1300 mm to −700 mm in three 200 mm steps. The footprint remains 18.24 m² and concrete volume is 14.592 m³.

For an angled shared wall, open [Stepped studio foundations](../aec/archkit/examples/stepped-polygon.hxon).
Select **Strip foundation** and open **Section A**. The four runs have
base elevations of −1500, −1300, −1100 and −900 mm. The three transitions
cross seven strips in plan, including the shared partition. Move Section A
to 2500 mm to see the middle step through that partition. The footprint is
18.292 m² and the concrete volume is 18.292 m³.

On the lowest level, set **Step axis** to **x** or **y**. Choose **off** for a constant depth. The survey must cover the entire footprint, including the edges beyond wall ends.

* **Minimum run** sets the spacing of the bands along the selected axis. Materia divides the overall span into as many evenly spaced bands as fit, up to 256. A shorter span uses one band. A wall may end within a band.
* **Strip depth** sets the minimum concrete thickness. **Embedment** sets the minimum distance below the lowest finished ground under the strips in each band. Without grading, this uses the survey.
* **Step rise** sets the vertical increment. Materia rounds each base down and deepens neighbouring runs where needed to limit each transition to one increment. All strips in a band share the same elevation. Consecutive bands at the same elevation merge.
* Changing the survey or proposed grade recalculates the bases, concrete, excavation and backfill. Changing **Terrain stage** only changes the surface on display.

```hxon
stripWidth = 600mm stripDepth = 300mm
stripStepAxis = "x" stripStepRun = 2m
stripStepRise = 200mm stripEmbedment = 300mm
```

These settings describe geometry for estimating quantities. The example dimensions are illustrative and require independent engineering review before construction.

### Pad footings

Open [Pad footings](../aec/archkit/examples/pad-footings.hxon) and choose section A. The two outside columns have square pads and the centre column has a rectangular pad with a pedestal. The concrete schedule totals 2.141 m³.

On the lowest level, enable **Foundations → Automatic pads** (`padFootings = true`). Select a column or its footing to edit **Footing** (`pad`). The **auto** setting follows the level, **yes** adds an individual footing and **no** excludes one. Columns starting above this level have no pads.

* Set `padWidth` or `padDepth` to zero to follow the corresponding column dimension plus 450 mm on each side. Positive dimensions stay fixed. The default `padThickness` is 400 mm.
* Set `pedestalHeight` above zero to lower the pad and fill the gap up to the underside of the floor with a concrete pedestal extending 75 mm beyond each column face. A zero height omits the pedestal.
* The Foundation schedule counts overlapping volumes once. Strips take precedence, then columns in document order. Fully covered pads contribute no additional solid. The steel floor concrete base cannot be combined with pads.

These dimensions are modelling defaults. Soil bearing, structural sizing and reinforcement require separate design.

### Raft foundations

Open [Raft foundation](../aec/archkit/examples/raft-foundation.hxon). Section A shows the thicker perimeter below the floor. Sheet S101 pairs the plan and section. The 8 × 5 m building has a 45.36 m² raft. The main slab uses 11.34 m³ of concrete and the edge adds 4.536 m³, for a total of 15.876 m³.

Clear the selection, open **Foundations** in the Inspector and set **Raft thickness** on the lowest level. Zero turns the raft off. Select the raft in the hierarchy or 3D view to edit it again.

| Inspector setting | HXON field | Effect |
| --- | --- | --- |
| Thickness | `raftThickness` | Thickness below the floor underside. Zero disables the raft. |
| Projection | `raftProjection` | Extends the footprint beyond the room boundaries. Defaults to 200 mm. |
| Edge width | `raftEdgeWidth` | Width measured inward from the projected perimeter. Defaults to 600 mm. |
| Edge drop | `raftEdgeDrop` | Additional depth below the main slab. Defaults to 300 mm. Zero gives a flat raft. |

Open [Studio raft](../aec/archkit/examples/polygon-raft.hxon) and inspect
Section A. The projected trapezoid covers 42.681 m². Its 250 mm slab and
300 mm downstand use 15.043 m³ of concrete. The angled shared partition
has no downstand. The excavation follows the deeper perimeter and the
shallower central slab. Reduce the projection, edge width or working
clearance if an offset would collapse a corner or cross another edge.

For rectangular rooms, the footprint follows the union of the lowest level's space parts. Projection can close narrow gaps. Exposed outside edges and courtyard edges receive thickening. Shared walls do not. Overlapping edge bands count once. The Foundation schedule uses the projected footprint for area and includes the edge drop in volume.

The raft is an alternative to strip footings, column pads and the steel floor concrete base. It requires a room footprint. Standalone walls and columns do not extend it. The model does not size reinforcement or verify soil capacity.

### Surveyed terrain

Open [Hillside](../aec/archkit/examples/hillside.hxon). Choose **Structure → Terrain** to fit the survey. The nine points come from [hillside.csv](../aec/archkit/examples/hillside.csv). The example uses a building datum 600 mm above the centre point. Open section A to compare the green existing-ground line with the raft.

* Start with **New flat site** or **Import survey**. Review the mapping and units before pressing **Import**. By default the first import aligns the centre of the survey bounds with the building bounds and puts the lowest level at the midpoint of the elevation range. Check the origin and datum against known control points before using the model.
* Click a point or select its name in the toolbar. Edit its easting, northing or elevation in the Inspector. Click elsewhere to add a point at the interpolated elevation. Outside the triangulated area it starts at the building datum. **Remove point** deletes the selected point. Select **Site** for site controls.
* **Origin east**, **Origin north** and **Building datum** are the survey coordinates of local (0, 0, 0). Raising the datum raises the building relative to the survey. **Contour interval** controls spacing in elevation. Inspector lengths are in millimetres. Plan labels use metres.
* **Replace survey** treats the file as the complete point list. It keeps the origin, datum and interval, updates points matched by name, removes absent names and adds new names. Use stable IDs to preserve identity across reordered rows. The edit can be undone. Save the HXON to retain the embedded points.

#### Review and place a survey

Open [Raft foundation](../aec/archkit/examples/raft-foundation.hxon), choose **Structure → Terrain → Import survey** and select [control.csv](../aec/archkit/examples/control.csv). These are synthetic points in metres. Check that the northing column maps to Northing and the easting column to Easting. Set **Local zero** to **Origin** and **Local X** to **Axis**. The second point should land 10 m along X and 400 mm above the origin. The local X direction is 36.87° counterclockwise from grid east. Both controls keep their surveyed coordinates. The frame stays fixed on replacement, even if a control moves.

Choose **Local grid** or **Portugal TM06 · 3763** for coordinates already in that grid. The choice records the grid in HXON. It does not convert latitude and longitude, change the vertical reference or calculate true north.

Review point counts, sampled coordinates and datum. Duplicate IDs or horizontal positions block import by default. **Keep first** discards later conflicts in file order for point lists. Check the skipped and removed counts before replacing a site. Cancel leaves the document intact.

* Tables accept unquoted comma, semicolon or whitespace separated values. Use decimal metres, centimetres or millimetres to millimetre precision. International feet round to the nearest millimetre. Blank lines and lines beginning with # are ignored. Use a header such as ID,Northing,Easting,Elevation,Code or X,Y,Z. Without a header, map the columns manually. Point codes appear in the Inspector.
* ASCII DXF reads model-space POINT entities with explicit X, Y and Z. Handles identify points and layers supply codes. Confirm drawing units manually. Straight 3D POLYLINE entities on BOUNDARY (closed) or BREAKLINE (open) also supply survey lines. Other layers, inserts and 2D polylines do not supply linework.
* LandXML reads a single surface definition or standalone CgPoints. Surface points take precedence over CgPoints. The reader converts north/east/elevation order and retains supplied triangle connectivity. SourceData outer boundaries and breaklines can use PntList3D coordinates. With supplied faces, these paths must follow existing triangle edges and measured vertices. Hidden faces, unused vertices and multiple surfaces require preprocessing. Edit elevations directly. To change connectivity replace the mesh or edit the faces field in Code. A replacement point list without faces generates a new triangulation.


```csv
ID,Easting,Northing,Elevation
SW,500000,4500000,98
SE,500014,4500000,99.5
NW,500000,4500012,100.5
NE,500014,4500012,102
```

The current surface supports 3–2,000 distinct points and up to 30,000 contour segments. Use a single projected coordinate system. Without supplied faces or a site boundary the triangle network spans the convex hull, including gaps between measurements.

#### Site boundary and breaklines

Open [Ridge plot](../aec/archkit/examples/ridge-plot.hxon). The teal outline limits the surface to a concave 157 m² plot. The purple line follows a bank. A breakline makes the mesh follow the measurements along the bank, so triangles cannot interpolate through it from one side to the other. The off-site NE measurement remains available for editing.

1. Choose **Structure → Terrain**. Add any missing measurements first. Set their surveyed elevations in the Inspector.
2. Open **Survey lines → Set boundary** and click at least three measured points in order. Click the first point again or press **Apply** to close the polygon.
3. Choose **Add breakline**, pick at least two points and press **Apply**. Use **Back** to undo a pick, **Restart** to redraw, or **Cancel** to discard the preview. An applied path is one undoable edit.
4. Choose an existing line to edit or remove it. Inspector area, contours, sections, 3D terrain and earthworks use the same clipped triangles.

Paths use survey point IDs without the # prefix. Spaces separate points and semicolons separate open breaklines. The boundary closes automatically. The editor supports one outer ring without holes. Place a measurement at intersections so the paths share a vertex. Measurements directly on a segment contribute their elevations. Keep breaklines inside the plot. A survey replacement preserves existing paths when the corresponding linework is absent. Removing a referenced point requires updating its paths first.

```hxon
siteBoundary = "a70 a71 a72 a75 a79 a7a a77 a7b a76 a73"
breaklines = "a73 a7c a7d a75"
```

### Grading and excavation

Open [Earthworks](../aec/archkit/examples/earthworks.hxon) and choose **Structure → Terrain**. The Inspector shows excavation, placed soil and the balance. Section A compares surveyed ground in green with the selected stage in orange. The plan retains the survey contours and marks grade breaks in orange. The stage also controls the 3D terrain and sheet sections.

* **Excavate foundations** lowers the surface to strip and pad bases, the underside of the raft and its deeper edge beams. **Working clearance** expands each footprint horizontally on all sides. Overlaps take the deepest level once. With excavation alone, soil below the base stays undisturbed.
* **Grade site** sets a horizontal plane over the measured triangles unless **Limit to platform** is enabled. **Local grade Z** is relative to the project origin. With both controls enabled the lower of the grade and foundation base determines the excavation surface.
* Turn both controls off to see existing ground again. Neither operation moves the original points. The settings persist on the HXON terrain block.

```hxon
excavate = true clearance = 450mm
gradeSite = true gradeLevel = -200mm
```

#### Excavation and finished terrain

In **Structure → Terrain**, select **Site** and enable **Excavate foundations** on a building with strips, pads or a raft. Use **Terrain stage** to compare the open dig with the surface after backfilling. The setting is saved as `earthworkStage = "excavation"` or `earthworkStage = "finished"`. Existing files open at excavation. The finished surface follows the proposed grade, or the original survey where no grading applies. Switching stages changes the terrain surface and keeps the foundation objects visible.

The Inspector and Quantities use the same whole-project totals in both views.

* **Total excavation** combines grading cut and additional digging for foundations, including working clearance and pit slopes.
* **Formation fill** brings low ground up to the open formation. **Backfill** restores the space above that formation to finished grade after subtracting the buried portions of strips, pad bases, pedestals, raft and downstands. Only concrete below the finished surface inside the survey counts.
* **Total placed soil** adds formation fill and backfill. A surplus means excavation exceeds placed soil. A deficit means more soil is needed.

For example, the [raft](../aec/archkit/examples/raft-foundation.hxon) on a new flat site with 300 mm clearance and grading off requires 17.172 m³ of excavation. Buried concrete takes 11.340 m³, leaving 5.832 m³ for backfill. In [Hillside terraces](../aec/archkit/examples/hillside-terraces.hxon), enable excavation to compare the stages without changing the driveway or garden grades.

Volumes are geometric. They exclude bulking, compaction, material suitability, drainage layers and retaining wall bases. The survey boundary clips the calculation. The excluded excavation area is measured at the pit base. The site summary is separate from filtered material totals and the material CSV.

#### Polygonal platforms and exclusions

Open [Garden terrace](../aec/archkit/examples/garden-terrace.hxon) in **Structure → Terrain**. Its angled terrace leaves a planting bed at the surveyed elevation. The Inspector reports the graded area within the survey after subtracting the bed.

1. For a new platform, select **Site**, enable **Grade site** and **Limit to platform**, and choose an **Edge treatment**.
2. Choose **Survey lines → Draw platform**. Click plan locations in order. With snapping enabled, corners use a 100 mm grid. Click the first corner again or press **Apply**.
3. Choose **Survey lines → Add exclusion** to keep part of the site off the grade plane. Each exclusion must fit entirely inside, clear of the other rings. Foundation excavation and pit batters still apply.
4. Use **Edit platform** or **Edit exclusion** to change corners with **Back** or **Restart**. Remove the exclusions before choosing **Rectangle** to restore the saved rectangular bounds.

In HXON, `platformRings` stores space-separated local `x,y` pairs in millimetres. Separate the outline and each exclusion with a semicolon. Omit the repeated closing point. The limit is 256 corners across all rings. **Southwest Z** sets the grade plane at the minimum X and minimum Y of the outline. The X and Y slopes use percentages.

```hxon
gradeSite = true boundedGrade = true gradeLevel = -250mm
platformRings = "0,0 6000,0 6000,2000 2000,2000 2000,6000 0,6000; 500,500 1500,500 1500,1500 500,1500"
```

#### Sloped platforms, batters and retaining walls

Open [Terrace](../aec/archkit/examples/terrace.hxon) and choose **Structure → Terrain**. Enable **Grade site** and **Limit to platform** to grade a rectangle. Its southwest corner is at **West X**, **South Y** and **Southwest Z**, all local millimetres. Width runs along project X and depth along Y. Positive slopes rise along the positive axis. The example falls 1.5% over 7.4 m, so its north edge is 111 mm below its south edge.

Choose an **Edge treatment** in **Grading platform**. For a polygon this sets the default for all edges without an override. Try changing the [Garden terrace](../aec/archkit/examples/garden-terrace.hxon) from **vertical** to **retained**, then **batter**. Watch the planting bed and compare cut and fill in the Inspector.

* **vertical** leaves the existing ground outside the graded footprint and makes a vertical step along the boundary.
* **batter** extends a slope outward until it meets existing ground or reaches the survey limit. An **Edge batter** of 2 gives a horizontal run of 2 m for a vertical change of 1 m. On polygons the batter must be steeper than the combined X and Y platform slope. Slopes extend into exclusions and may meet across a narrow bed. Choose vertical or retained edges to keep the original ground across the bed.
* **retained** places a constant-thickness wall stem centred on the boundary where the two levels differ. Wall height follows the local difference, including where the high side changes. Polygon corners use mitred joins. Reduce thickness if the wall faces would cross or close an exclusion. Quantities show the measured run, one exposed face and the stem volume. The stem is a geometric estimate without foundations, embedment, reinforcement, drainage or stability checks.

#### Multiple platforms on one site

Open [Hillside terraces](../aec/archkit/examples/hillside-terraces.hxon) and choose **Structure → Terrain**. The house pad is 57.04 m² at −250 mm. Select **Driveway** from the **Site** list to see its 14.70 m² footprint, −1350 mm southwest elevation and 8% rise along X. **Garden** is a 7.68 m² terrace at +350 mm. The three platforms cover 79.42 m². Elevations use the project datum.

1. With **Grade site** and **Limit to platform** enabled, choose **Survey lines → Add platform**. Enter a name and a whole-millimetre southwest Z. Click at least three corners and press **Apply**.
2. Select a named platform in the **Site** list. Its outline turns blue. Use the Inspector for elevation, slopes, wall thickness and edge treatment. **Survey lines** edits that platform’s outline, exclusions and individual edges.
3. **Remove platform** deletes the selected additional platform. Select **Site** to return to the main platform and site settings. Turning grading off hides the proposed grading and preserves the platform definitions.

Keep a gap between footprints, including retaining walls. The model splits the survey along the platform edges, then combines compatible batters before measuring the surface. Where two fill slopes overlap the higher surface wins. Where two cut slopes overlap the lower one wins. If the required fill would exceed the allowed cut surface, increase the spacing, steepen the slopes or use a retaining wall. Foundation cuts apply last. Cut and fill are totals for the whole site.

Each additional platform is a named child of the HXON terrain block. The main platform can be rectangular or polygonal. Additional platforms use polygon outlines, including four corners for a rectangle.

```hxon
platform "Driveway" #a80 {
  gradeLevel = -1350mm slopeX = 8
  platformRings = "-2200,-3200 5400,-3200 4900,-1200 -2200,-1200"
  platformEdge = "batter" platformBatter = 1.5
}
```

#### Mixing edge treatments

Open [Mixed terrace](../aec/archkit/examples/mixed-terrace.hxon) and choose **Structure → Terrain → Survey lines → Edge treatments**. The orange edges are vertical steps, green edges are batters, and purple edges are retaining walls. The front wall runs 11 m and the planting bed adds 7.6 m of retaining wall.

1. Click an edge in the plan. Blue marks the selection.
2. Keep **This edge** to change one segment. Choose **Whole ring** to change the entire outer boundary or a single exclusion.
3. Pick **Vertical**, **Batter** or **Retained**. Choose **Default** to follow the Inspector again. **Done** or **Esc** exits edge editing. Each change can be undone.
4. Adjust **Edge batter** and **Wall thickness** in the Inspector. These values apply to all edges of the corresponding type. Adjacent walls meet at a mitre. An isolated wall ends square. A slope inside an exclusion stays inside that exclusion.

In `platformRings`, a suffix on a corner controls the segment from that corner to the next, including the closing segment. For example, `"0,0:retained 6000,0:batter 6000,4000 0,4000"` retains the south side, slopes the east side and leaves the other sides at the default. Redrawing a ring preserves overrides on unchanged segments in either direction. New segments inherit the default.

**Pit batter** independently slopes foundation excavations beyond their working clearance. Zero keeps vertical sides. Overlapping cuts take the lowest surface. The excavation and its slopes may extend beyond the platform. Volumes stop at the survey boundary. Excluded areas refer to the grading footprint and excavation base, not any unmeasured extent of the batters.

```hxon
gradeSite = true gradeLevel = -200mm boundedGrade = true
platformX = -1200mm platformY = -1200mm
platformWidth = 10400mm platformDepth = 7400mm
slopeX = 0 slopeY = -1.5
platformEdge = "retained" wallThickness = 250mm
excavate = true clearance = 450mm pitBatter = 0.5
```

## Site drainage

Open [Site drainage](../aec/archkit/examples/site-drainage.hxon), choose **Terrain**
and select the site. Enable **Show runoff** in the Inspector. Blue arrows show
the route across the finished grade, even when the 3D view shows excavation.
Thick blue lines mark channels. Blue rings mark outlets and orange rings mark
closed depressions. Each label gives the horizontal area draining there.

With **Show runoff** on, **Site drainage** in the Inspector lists outlets and
channels by survey point name. The example starts with **Outlet 1** at SW and
**Channel 1** as SE → SW.

- **Add outlet** lists the points that can become an outlet. Choose **C** to
  drain the central depression.
- To remove one, open its **Outlet N** or **Channel N** list and choose
  **Remove outlet** or **Remove channel**.
- Draw and edit channels on the plan with **Survey lines → Draw channel** and
  **Edit channel**. **Pick outlets** there toggles outlets by clicking points.

Each change is one undo step. HXON stores survey point IDs instead of names.
Separate IDs with spaces, list each channel downhill and separate channels with
semicolons. With C added as an outlet, the terrain block contains:

```hxon
showRunoff = true
drainOutlets = "a70 a74"
drainChannels = "a72 a71 a70"
```

Each triangle contributes one third of its plan area to each corner. Flow follows
the steepest descending mesh edge unless an outlet or channel overrides it.
Channels must follow consecutive edges of the finished mesh. Grading can split
an edge, so check the path after grading. A channel can end at a point where
natural flow resumes. Boundary minima discharge off site. Flat areas route to
available exits by fewest edges, with one marker per closed flat.

This is a catchment estimate sensitive to survey spacing and triangulation.
It excludes vertical faces, treats buildings as bare ground and does not model
pipe capacity, rainfall, infiltration or flood depth. Routing uses the grade
before any [channel cuts](../aec/archkit/LANGUAGE.md#cutting-channels-into-the-terrain).

## Polygon rooms

On an empty level with a plain or layered slab, choose **Model → Polygon**. Click each
corner in order, then click the first point or press Enter. Backspace removes
the last point. Escape cancels the draft. Move the pointer to preview the
next segment. With **Snap** on, the pen checks within eight screen pixels for
corners, exact wall midpoints and points along wall centrelines, including
diagonals. Only targets on whole millimetres are eligible. Dashed guides
show horizontal or vertical alignment to existing corners and the current
draft. Each remaining axis falls back to the 100 mm grid. Start with the
[corner studio](../aec/archkit/examples/polygon-room.hxon)
to try editing an existing room.

The ordered `corner` blocks define the wall centrelines in local XY. The last
wall closes back to the first point. Either winding works. Each corner ID
identifies the wall that starts there. Select a wall to edit its start and
end coordinates in the Inspector. Select the floor to edit wall thickness.
The default is 200 mm, centred on the outline. The slab extends to the outside
faces. The plan label shows usable area inside the wall faces.

Avoid repeated or collinear corners, crossing edges and tight returns where the
wall offsets would overlap. The room schedule groups polygon rooms under
Unspecified. Polygon rooms support [strip foundations](#polygon-strip-foundations). Floor framing remains unsupported.

### Layered polygon floors

Open [Corner studio with a layered floor](../aec/archkit/examples/polygon-floor.hxon).
Select the floor to see its thickness and the volume of each layer in the
Inspector. Open **Assemblies** to change the layers or assign a different
assembly to every floor on the level.

Cut a section through the studio to see the 180 mm deck below the 20 mm
boards. The top of the boards stays at the level elevation. Dragging a
corner updates the solids and quantities. At a shared wall the two slabs
meet on its centreline, so their volumes do not overlap.

### Openings and shared walls

Open [Studios](../aec/archkit/examples/shared-angled-wall.hxon) to see two rooms with
one shared angled wall. Choose **Door** or **Window**, then click a wall where
the opening centre should go. Place one opening at a time. Select it to adjust
the dimensions and offset in the Inspector. The offset runs from the starting
corner to the first jamb along the wall. It stays fixed as the wall rotates.
Keep the full opening, casing and lintel clear of mitres and adjacent openings.
Polygon floors do not support recessed thresholds.

Open [Courtyard studios](../aec/archkit/examples/polygon-network.hxon) to see four
rooms. The studio and workshop share different stretches of the gallery wall.
Their angled divider meets that wall at a T. The office shares only the middle
of the rear wall.

To add a room, choose **Polygon** again. Snap two corners onto the wall you
want to share, then complete the outline on its free side. You can draw in
either direction. Leave the long wall intact. A corner on its centreline
creates a junction automatically. Rooms that meet only at a point, crossing
walls and openings through junctions are rejected.

All polygon rooms on a level use one wall thickness. Editing coincident corners
in the Inspector moves them together. When an endpoint moves, junctions along
that wall keep their relative positions. A branch halfway along the wall stays
halfway along it, even when the wall rotates. Door and window offsets stay
fixed in millimetres from their starting corners.

In Courtyard studios, select the gallery wall between doors D02 and D03.
Change **Spine** X from 5000 to 5600 mm. The angled divider follows from
X 5000 to 5300 mm. Undo once to restore the wall and both rooms.

To slide a junction, select its branch and edit the junction coordinate along
the host wall. On a slope, the other coordinate follows automatically. Keep
the junction between the endpoints and clear of openings. Changes that need
fractional millimetres or overwrite a formula are rejected together. Use
**Code** to change the connections themselves.

In Code, the first room along each shared stretch owns that stretch and its
openings. Nest each opening under the starting corner of its wall. Measure
`along` from that corner even if another room owns part of the wall.

```hxon
corner "Shared partition" #b2 {
  x = 5m y = 0m
  door "Connecting" #d2 { along = 1700mm width = 900mm height = 2100mm }
}
```

### Editing dimensions in the plan

Choose **Select** and click a polygon wall. Click the length beside the wall
or the angle beside its starting arc. Zoom in if the wall is too short to show
both labels. Enter a whole number of millimetres for a length or degrees for
an angle. A decimal point or comma works for angles.

* **L** toggles the lock. A green label with a padlock marks a locked value.
  Press **L** to release it before typing a new value.
* **Enter** applies the preview and its lock setting together. **Esc** cancels.
  A red input means the plan cannot accept the current value. Backspace
  corrects it.
* To set and lock a new dimension in one step, type the value, press **L**,
  then **Enter**. Undo once to restore both the geometry and the lock.

For example, select **Spine** in [Courtyard studios](../aec/archkit/examples/polygon-network.hxon),
click **7000 mm**, type **7500**, press **L**, then **Enter**. The gallery wall
extends and its label shows the locked length. The Inspector shows the same
value and lock setting.

### Editing the angle between polygon walls

Select a polygon wall in **2D Plan**. The arc marks its starting corner and
shows the interior angle between the preceding wall and the selected wall.
For example, select **Spine** in [Courtyard studios](../aec/archkit/examples/polygon-network.hxon)
and change **Start angle** from 90° to 85° in the Inspector. The far end
rotates around the marked corner. The studio divider follows the gallery wall
and both door offsets stay fixed. Undo restores all affected corners together.

Enter the interior angle in degrees, including values above 180° for reentrant
corners. A free end stays within 5 mm of the endpoint calculated using the
original length. If the end lands on another wall, it slides along that wall
and the selected wall changes length. The editor requires a whole-millimetre
solution within 0.05° and rejects invalid joins or opening conflicts.

### Keeping an angle fixed

Select **Spine** in a fresh copy of Courtyard studios and enable **Lock angle**.
Change the starting X coordinate from 5000 to 5500 mm. The far end follows
to keep the 90° corner. The studio divider follows as well. **Start angle**
stays read-only until you clear **Lock angle**.

The lock belongs to the starting corner. The editor tries to keep the outgoing
wall length when the preceding wall or the pivot moves. An endpoint attached
to another wall slides along that wall. Editing a free endpoint directly can
change the length along the locked direction. If a formula, another lock,
an opening or the millimetre grid prevents the edit, the plan stays unchanged.

Saving records the corner coordinates and the lock in degrees. Duplicating
a storey copies its locks. In **Code**, change the coordinates and the lock
together. Applying source validates them as written.

### Editing polygon wall length

Select a wall in **2D Plan**. **Length (mm)** in the Inspector measures the
centreline between the two authored corners. It includes openings and any
shared stretches. The same length appears in plan when the wall is selected
and there is enough space.

In [Courtyard studios](../aec/archkit/examples/polygon-network.hxon), select
**Spine**, enable **Lock angle** and change **Length** from 7000 to 7500.
The starting corner stays fixed. The far end moves north by 500 mm, the
studio divider moves north by 250 mm and both door offsets stay unchanged.

Enter a positive whole number of millimetres. A free end follows the current
direction. A branch ending on another wall slides to the nearest intersection
of that wall with the requested length, which can change the branch angle.
A locked angle can prevent this move. Undo restores all affected corners.

The editor rounds measured lengths to the nearest millimetre. It rejects a
change if the corner grid, a connected wall, a formula or an opening prevents
the requested result. HXON stores the new coordinates.

### Keeping a wall length fixed

Select a polygon wall and enable **Lock length**. The Inspector keeps the
displayed centreline length to the nearest millimetre. Clear the lock before
typing a different length. **Lock angle** works independently.

Try selecting **Spine** in [Courtyard studios](../aec/archkit/examples/polygon-network.hxon).
Enable **Lock length** and leave **Lock angle** off. Change the starting Y
coordinate from 0 to 500 mm. The rear Y coordinate moves to 7500 mm and
the studio divider follows to 4000 mm. The wall still measures 7000 mm.

A length lock allows rotation. When you edit one coordinate of a free end,
the other coordinate can move to keep the length. An end on a host wall can
slide along it. Enabling both locks also fixes the interior angle relative to
the preceding wall. If the editor cannot satisfy the locks, junctions and
opening clearances together, it leaves the model unchanged.

### Dragging polygon corners

In **2D Plan**, choose **Select** and click a room floor to show all its
corners. Select a wall to show just its two endpoints. Drag a round handle
to preview the shape. Release to apply the whole change in one undo step,
or press **Esc** to cancel. With snapping on, the handle uses the same
geometry and alignment guides as the polygon pen, skipping the moving
corner and its incident edges. Each free axis moves in 100 mm steps from
the starting point. Switch snapping off for millimetre steps.

In [Courtyard studios](../aec/archkit/examples/polygon-network.hxon), drag the
bottom of **Spine**. The adjoining room follows and the divider stays
halfway along Spine. To slide the junction instead, select **Divider** and
drag its left handle. The junction stays on Spine. A red marker and a
message show when a door or another constraint prevents the move.

A free endpoint follows a circle when its wall length is locked, or a ray
when the start angle is locked. With both locks on, move the starting
corner to reposition the wall.
