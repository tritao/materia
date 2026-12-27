# ArchKit language · prototype 0.2

The [building schema](schemas/building.schema.hxon) is the authoritative vocabulary for this HXON 0.1 profile. A document contains one Building with one or more levels. Each level contains spaces with orthogonal footprints. All three kinds require one nonblank display label and a persistent HXON ID. Names can repeat. IDs are unique across the document.

```hcl
Building "Studio" #1 {
  level "Ground" #2 {
    elevation = 0m
    height = 3m
    space "Living" #a { use = "living" width = 4m depth = 3m }
    space "Study" #b {
      use = "office"
      x = space.id_a.x + space.id_a.width
      width = 250cm
      depth = space.id_a.depth
    }
  }
}
```

The example puts Study along the east side of Living. Increasing the living room width moves the study. Paths use the block kind followed by `id_` and the literal ID, so a label edit leaves references stable. The prefix also makes IDs starting with digits addressable. Attribute references are HXON expressions. Cycles, unknown paths and inconsistent units fail validation.

## References and choices

A field that names another block takes its ID, as `#id` or in quotes: `assembly = #e0` and `assembly = "e0"` mean the same. The schema gives the kind of block it expects, and an ID that no block has, or that belongs to a block of another kind, is an error. A label is never a reference. Write `null` in an optional reference to clear one that a `defaults` block or a variant's base supplies.

Some fields that look alike are text on purpose. A layer's `material` names a `material` block or a MaterialKit record, a `lock` target can be a wall that the building derives from its rooms, and names such as a roof's `scupperEdge` or a wall's `span` are not IDs.

A field with a closed set of choices, such as a wall's `face` or a roof's `gutter`, lists them in the schema. Any other text is an error that names the choices.

In the editor's Code panel, point at a field to see its value, the file or default it comes from and the choices it has. At the caret the panel offers the fields, blocks, choices and references that fit there.

## Coordinates and quantities

* A building uses one Cartesian frame. Positive X is east, positive Y north, positive Z up. A space starts at its southwest corner. Width extends east and depth north. Omitted x and y default to zero.
* Write lengths in mm, cm or m. Positions and elevations may be negative. Widths, depths and level heights must be positive. Evaluation converts to millimetres. Coordinates and extents must land on the whole-millimetre grid within 0.000001 mm of rounding error. Endpoints must fit signed 32-bit millimetres.
* Elevation is absolute. Height is the vertical extent of the level. Levels may meet and may have gaps. Their vertical interiors must be disjoint. They may be declared out of order.
* A level may start empty, as in the [empty building](examples/empty.hxon). Space interiors cannot overlap on a level. A corner contact has zero length and creates no adjacency. Gaps are allowed. The use string is an open, nonblank classification.

## Furniture in plan

Add rectangular footprints inside a `space`. Coordinates are relative to the
southwest corner of its primary rectangle and follow the room when it moves.

```hxon
space "Bedroom" #a2 {
  use = "bedroom" x = 4m width = 3600mm depth = 4200mm
  furniture "Bed" #f101 { x = 250mm y = 1600mm width = 2000mm depth = 1600mm }
}
```

Give fixtures and kitchen units a `role`, such as `role = "shower"`. Fitout and
purchase quantities count items by role. Loose furniture has none.

Widths and depths must be positive. Items can touch but cannot overlap
or extend outside the primary rectangle. The editor plan, SVG preview and
plan sheets draw these objects. They do not change floor areas or add 3D
solids, IFC products or framing. Check wall finishes, door swings and
circulation separately.

## Service routes

Declare points and runs at building scope. Coordinates use the plan grid and
the level elevation. With a fixture ID, x and y become offsets from the centre
of that furniture footprint. Z remains relative to the level. Moving the fixture
updates attached points and leaves independent waypoints fixed.

```hxon
servicePoint "Sink" #ad1 { level = #10 fixture = #f103 z = 480mm }
servicePoint "Below raft" #ad2 { level = #10 fixture = #f103 z = -580mm }
serviceRun "Sink waste" #ae1 { system = "waste" diameter = 50mm path = [#ad1, #ad2] }
```

A point can also follow the building. Give it one anchor instead of a fixture:

| Anchor | Position | Height |
| --- | --- | --- |
| `wall = #b1` | `along` from the start of the wall or `fromEnd` back from its end, `offset` out of its face (negative goes into the wall) | `height` above the level, or `drop` |
| `space = #a1` | `x` and `y` from the south-west corner of the room, or of the box around a polygon room | `height` or `drop` |
| `from = #ad1` | `dx` and `dy` from another point | `dz` from that point, or `height` or `drop` |

`drop` measures down from the lowest thing overhead: the storey height, the room or framed ceiling, or a beam over the
point. A negative `drop` is above the ceiling. Inside a wall it is the ceiling of the room in front that counts. A point with only a `level` also takes `drop` instead of `z`. The wall face
is the one of the room that owns the wall. Name the other room with `space` to use its face. The level comes from the anchor.

```hxon
servicePoint "Kitchen riser" #ad3 { wall = #b1 along = 900mm offset = 30mm height = 300mm }
servicePoint "Under ceiling" #ad4 { wall = #b1 along = 900mm offset = 30mm drop = 60mm }
servicePoint "Over the sink" #ad5 { from = #ad4 dx = 1200mm }
serviceRun "Kitchen cold" #ae2 { system = "cold" diameter = 20mm path = [#ad3, #ad4, #ad5] }
```

For a socket, put the device on the wall and let its conduit follow it with `from`. Then the whole drop moves with the
socket, and the conduit still ends above the ceiling. Use `fromEnd` for a point that belongs to the far corner.

```hxon
servicePoint "Desk" #ec2 { device = "socket" circuit = "03" wall = #b1 along = 900mm offset = -49mm height = 450mm }
servicePoint "Over the desk" #ec3 { from = #ec2 drop = -100mm }
```

Moving the wall, resizing the room or changing the ceiling height moves these points and the runs through them. Polygon
walls work by their corner ID.

In a polygon room, `x` and `y` start at the lowest x and the lowest y of its corners. Only moving the corners that set those
two values moves the point. A point must be inside the room or its walls, so an edit that would leave it outside is refused.

Use cold, hot, waste, extract, refrigerant, condensate, electrical, telecom or rain. Diameter defines a circular coordination
envelope. Share point IDs at junctions within a system. Runs stay on one
level, each edge must be unique, and waste, rain and condensate descend in path order. Start a rain run with a
vertical drop at a downpipe foot. The FramingKit example checks gutters,
downpipes and buried drains with `--rainwater`.
A floor viewport accepts `services = "water"` for both supplies,
`"waste-extract"`, `"waste"`, `"extract"`, `"air-conditioning"` for refrigerant and condensate, `"electrical"`, `"telecom"`, `"rain"` or `"all"`. Omit the field for a
normal plan. A square marks a vertical segment. The FramingKit example
exports world coordinates and centreline lengths in mm with `--services`, and
lists runs that hit steel, a raft anchor, a beam, a column, a door or window, the
roof covering or another run with `--service-clashes`. Runs may meet at a shared point.
These runs never generate steel operations.

The 3D view of the editor shows every run as a tube of its diameter in the colour of the sheets, with a node at each point
and a cube at each device. **Pipes and cables** in the **View** menu hides them.

### Electrical routes

Use one `servicePoint` with `device = "board"` per building. Order each
electrical path away from the board. Reuse an intermediate point to branch.
Every leaf needs a device (socket, appliance, light or switch) and a circuit
code. The validator rejects disconnected points, cycles and multiple feeds.
Device labels identify locations. Drawing tags combine the type and circuit.
Use the point ID to distinguish devices with the same tag.

```hxon
servicePoint "Entry" #ec1 { level = #10 device = "board" x = 2700mm y = 230mm z = 1550mm }
servicePoint "Desk" #ec2 { level = #10 device = "socket" circuit = "03" x = 3300mm y = 230mm z = 450mm }
serviceRun "Desk feed" #ed1 { system = "electrical" diameter = 20mm path = [#ec1, #ec2] }
```

Export device positions with `--electrical`. Supply this file alongside the
matching `--services` export to coordinate_services.py. The IFC groups devices
by circuit and represents the shared routes as conduit envelopes.

A cable runs unbroken from its device to the board. Set `joint` to the ID of another device on the same circuit when the
cable is wired in that device's box instead, as with a chain of sockets or a switch at its light. Low runs inside a
skirting at least as deep as their diameter count as skirting, not conduit.

```hxon
servicePoint "Shelf" #ec3 { level = "10" device = "socket" circuit = "03" joint = "ec2" x = 4500mm y = 40mm z = 450mm }
```

A `serviceBox` keeps the space for the board or cabinet in a wall. `wall` and `along` place its
near edge along the wall and `z` its underside. The front is flush with the wall face, on the side of the owner unless
`space` names the other room. The device point must lie inside. A board also counts its module `spaces`. Use the board's box ID as the `view` of a
viewport at scale 1 to draw its schedule.

Each `circuit` names a code used by the devices and a `type`: lighting, sockets, appliance, air-conditioning, oven or
hob. The type sets a starting breaker and cable size. Circuits with the same `group` share a residual current switch
and take one space each. Without a group, a circuit takes two for its own combined breaker. The board must keep a tenth
of its used spaces free. A building with circuit blocks needs one for every code.

`load` is the current the devices draw together, in whole amperes. It sets the voltage drop, and defaults to the
breaker. The [Portuguese rules package](../codes-pt/README.md) compares circuits, outlets and rooms with the law.

```hxon
serviceBox "Board" #ef1 { wall = "b1" along = 2320mm z = 1230mm width = 360mm depth = 100mm height = 640mm spaces = 36 }
circuit "Living sockets" #ef2 { code = "03" type = "sockets" group = "A" }
circuit "Hob" #ef3 { code = "08" type = "hob" }
```

Telecom uses a separate tree with `system = "telecom"`. Start it at one
`device = "cabinet"` and end every branch at an `outlet`, a `main-outlet`, a
`street-entry` or a `roof-entry`. Main outlets stand together at the main TV
position. None takes a circuit. A cabinet box can also hold one mains socket. `--electrical` lists both trees and the
outdoor units.

An air conditioner is an `appliance` on its circuit, a `refrigerant` run that ends at a point with
`device = "outdoor-unit"`, and a `condensate` run to its outlet.

Use `device = "spare"` for an empty box on a power route, without a circuit. The conduit may go on from there and end
without a device.

### Water frames and ceiling hatches

A `serviceFrame` is a low steel frame made in the workshop, with its pipes behind it. It stands
against `wall`, starting at `along`, in the room of the owner unless `space` names the other one. The posts and rails
stand in one layer on the room side. `spacing` limits the
distance between post centres and `rails` lists the undersides of any rails between the bottom and the top one.

```hxon
serviceFrame "Bathroom" #fd1 {
  wall = "b7" along = 159mm width = 1882mm depth = 150mm height = 1450mm rails = [1100mm]
}
ceilingHatch "H1" #fd2 { space = "a1" x = 1350mm y = 2700mm }
```

Use the frame ID as the `view` of a viewport to draw it with its pipes, fittings and joints. Hot and cold runs that pass
through the frame belong to it. A run that leaves it needs a site joint. Cleats, feet and fixings are not modelled.

A `ceilingHatch` is a flush panel in a finished ceiling, 600 × 600 mm by default. `x` and `y` start at the south-west
corner of the space. Power and telecom drawings show the hatches. `--service-clashes` also reports runs that hit
the 200 mm kept clear above a hatch, and boxes that hit wall steel.

## Extending a room

A space starts with a primary rectangle. Each nested `part` adds a rectangle with a unique ID, a label, absolute coordinates and positive dimensions. Parts can appear in any order. They must connect through shared edges and their interiors must be disjoint. A corner touch alone leaves the room disconnected. The room has one use, area and spatial identity.

The [garden studio](examples/studio.hxon) combines a 6 m × 3 m studio with a 2 m × 2 m reading nook. An expression places the nook against the north edge of the primary rectangle. Changing the primary depth moves it. Paths such as `space.id_a1.depth` refer to the authored rectangle. The plan reports a total area of 22 m² and an overall extent of 6 m × 5 m.

Adjacent parts of the same room share no wall. Contiguous outer edges combine into one wall when the faces and neighbours agree. Where a face occurs more than once, the editor can target a specific run with a selector like `span = "part-a2-start-end"`. Duplicating the storey remaps the part IDs.

## Boundary semantics

A boundary belongs to a level. A shared segment has two adjacent spaces. An exposed segment has one. Exposure can face a courtyard or an unmodelled area. It does not assert an exterior wall. Each shared length is counted once. Areas are the geometric footprints of the declared spaces before any construction thickness. No doors, accessibility, protection or code compliance are inferred.

The [house](examples/house.hxon) exercises relative placement, repeated labels and aligned circulation spaces. The stair spaces reserve floor area. They do not model treads, openings or vertical connections.

## Independent walls

Inside a level, a `partition` block defines one physical wall by its endpoints and assembly. A level can contain both partitions and rooms. The level block owns each independent wall. The building attribute `partition` still chooses the default assembly for room-generated shared walls.

```hcl
partition "South wall" #a1 {
  startX = 0m startY = 0m
  endX = 6m endY = 0m
  assembly = #e0
  door "Entry" #a7 { along = 1100mm width = 900mm height = 2100mm }
}
partition "East wall" #a2 {
  startX = partition.id_a1.endX startY = partition.id_a1.endY
  endX = partition.id_a1.endX endY = 3m
  assembly = #e0
}
```

All four endpoint fields are lengths. Horizontal and vertical runs can be drawn in either direction. Offsets and hinges always use the physical baseline from west to east or south to north. For standalone walls an inward door swings north on a horizontal run and west on a vertical run. Wall endpoints meeting a continuous run form a T. An opening on that run must clear the full width of the branch. Zero-length walls, diagonal walls and unresolved overlaps fail validation.

The [six-wall example](examples/enclosure.hxon) encloses an L shape. The enclosing walls do not create a space or slab automatically. A standalone wall through an explicit `space` leaves its area and identity intact. For a rectangular `space` split, use the Partition drawing tool.

### Rooms defined by walls

Inside the [example](examples/enclosure.hxon) level, add a named room using an interior point in storey coordinates.

```hxon
room "Workshop" #a10 { use = "studio" x = 1m y = 4m }
```

The room claims the closed face of independent wall centrelines containing the point. Coordinates must resolve to whole millimetres. The point must stay off wall baselines, inside a closed face and outside any other room. Each face can have only one room. The optional `use` defaults to `"room"`. A positive level slab thickness generates floor panels. The room has no authored dimensions or wall overrides. Moving the point in HXON can reassign it to another available face.

Plan editing commands maintain room blocks when walls divide or reunite a room. Automatic siblings inherit the original use. Removing a divider retains the first room in source order. When editing raw HXON, supply the final points and room blocks explicitly.

### Driving dimensions

[Driving dimensions](examples/driving-dimensions.hxon) contains two rules on
Ground. The first keeps the window 1600 mm beyond the door's far jamb. The
second keeps 1700 mm clear between two parallel walls.

```hxon
openingAlign "start" #b1 { target = #a8 driver = #a7 driverSide = "end" offset = 1600mm }
wallDistance "low" #b2 { target = #a4 driver = #a6 offset = 1700mm }
```

On one wall, a gap runs from the driver's end jamb to the target's start
jamb, west to east or south to north. For parallel independent walls on
one storey, the target's `low` face is west or south and its `high` face
is east or north. The driver uses the opposite face. These gaps are
non-negative and include no wall thickness.

Cross-storey `align` and `openingAlign` accept a signed `offset` that defaults
to zero. Positive values shift the follower east or north. The opening
driver defaults to the same feature as the target. An explicit `driverSide`
selects another jamb or the centre. The final baseline or jamb must land
on a whole millimetre.

Object IDs identify references across edits. A position has one driver.
A chain resolves from driver to follower. Loading HXON checks the recorded
geometry without moving it. Editing through the plan updates literal
positions in one transaction. Releasing a rule keeps the last positions.

### Door and window quantities

Use `groupBy = "summary"` for quantity rows on sheets and in CSV. For example, inside a building with [typed openings](examples/opening-types.hxon),

```hxon
schedule "Window totals" #f9a { type = "windows" groupBy = "summary" }
schedule "Ground floor doors" #f9b { type = "doors" level = #10 groupBy = "summary" }
```

The schedule groups by type ID, resolved width, height, sill, operation, hinge and swing. Untyped openings share the Individual group when these values match. Material, trim and frame differences within a type do not split rows. Use the supplier CSV for individual specifications. The default table includes marks and the combined area. A custom column list gets `"quantity"` first unless already present. The same key is optional on detailed schedules.

### One window type in different walls

In [Studio window host studies](examples/window-hosts.hxon), three windows reference
`windowType "Studio" #e3`. The walls are 150, 250 and 400 mm thick. The
window schedule groups all three under Studio. Each opening cuts through its
own wall, and the 50 mm sill projection produces boards 200, 300 and 450 mm deep.

Change the type width from 1600 to 1800 mm. The light and heavy walls receive
wider windows. The middle window keeps its explicit `width = 1600mm`, even
though that value originally matched the type. Reset the width override to
resume inheritance.

The 90 mm frame starts 40 mm from the outside face, so it needs at least
130 mm of wall depth. A shared frame change must fit every affected wall.
Increasing the frame depth to 120 mm fails until the light wall is at least
160 mm thick.

### Panel thickness and exterior shades

Set `panelThickness` on a window or door type, or override it on one
occurrence. A positive value reserves that depth for each glazed panel or
door leaf. Zero uses the default. The depth must fit the frame and any
moving sash or sliding track. A single solid represents each glass unit.

Set `shadeProjection = 600mm` for a horizontal hood at the head of an
exterior opening. It follows the opening width, projects from the outside
face and reserves 40 mm vertically. Set zero to remove it. Exterior casing
and the hood compete for the same space. The hood is a study envelope.
Design its supports, falls and flashing separately.

See [Casa Pátio](../framingkit/examples/housing-t2.hxon). Its living window
overrides the standard type with a hood. The remaining standard windows
inherit zero projection. [Sheet A501](../framingkit/examples/housing-t2.pdf)
shows both opening lists and sections through the two glazed shade hoods.

### Opening alignment

Declare a link inside the follower’s level. In [Studio types](examples/opening-types.hxon), add this block to Upper and set the east window’s `along` to `5.75m`.

```hxon
openingAlign "centre" #a3 { target = #d6 driver = #d4 }
```

For cross-storey alignment, choose parallel walls on different storeys. The label selects the same feature on both openings. `start` is the west or south jamb, `end` is the east or north jamb, and `centre` is the midpoint. The comparison uses the building’s X or Y coordinate, including each wall’s origin. Heights and sills are independent.

Each follower accepts one driver. Links can form a chain in either storey direction. Cycles, incompatible position locks, missing members, collisions and fractional jamb offsets reject the transaction. Raw HXON must already satisfy the relationship. Editing a driver in the app updates literal follower offsets without replacing expressions. Removing the link keeps the current offset.

### Opening arrays

A level can group two or more openings on the same wall. List their IDs in order from west to east or south to north.

```hxon
openingArray "Equal gaps" #a6 { members = [#a3, #a4, #a5] }
```

For a wall of length *L* with *n* members, the gap is (*L* minus the sum of opening widths) divided by (*n* + 1). The two end gaps use the same rule as the interior gaps. ArchKit rounds cumulative distances to whole millimetres, so gaps differ by at most 1 mm. The array stores membership. Dimensions, type references and offsets stay on the individual openings.

Authored offsets must match the layout when loading HXON. Model edits update literal offsets together. Each opening may belong to one array and cannot have a separate position lock while grouped. Remove the array block to retain the openings and release equal spacing.

### Wall and opening locks

Select a wall to show its length and a chain of opening widths and gaps. Select an opening to measure from both wall ends. Click a value, enter millimetres and press Enter. Space changes the moving end of a length or width. Escape cancels. Use L before Enter to lock or unlock a length, opening width or offset. To change a locked offset, edit the driving distance. Unlock a fixed width or wall length before changing it. For a gap between openings, editing moves the later opening. To lock its position, select that opening and lock its offset.

In a level, use the wall or opening ID as the target. For example, these locks apply to Ground in the [enclosure example](examples/enclosure.hxon).

```hxon
lock "length" #b1 { target = "a1" length = 6000mm }
lock "offset" #b2 { target = "a7" length = 1100mm }
lock "centreEnd" #b3 { target = "a8" length = 1800mm }
lock "centred" #b4 { target = "a9" length = 0mm }
```

Wall length follows the baseline. Opening offsets run from west or south (`offset`) or from east or north (`end`) to the nearest jamb. Use `opening` for the opening width. Each literal must match the model. Remove a lock before deleting its target.

`centreOffset` and `centreEnd` measure to the centreline from the same two ends. A `centred` lock specifies zero deviation from the wall midpoint, so its length must be `0mm`. A fixed centre distance can end in half a millimetre when the opening width is odd. The resulting `along` must always be a whole millimetre.

When an editor operation changes the wall length or opening width, ArchKit updates literal `along` fields in the same transaction. The proposal must satisfy all locks, expressions, junction clearances and other openings. Raw HXON is validated as written. Include the corrected offsets when changing dimensions in source.

### Plan orientation

On `Building`, `northAngle = 30` points north 30 degrees clockwise from
the top of the plan. The default is zero. Values from -360 to 360 are
valid. This annotation leaves geometry and elevation names unchanged.
If terrain is present, survey grid north takes precedence. The floor plan
uses `gridAngle + buildingAngle` and the site placement view uses `gridAngle`.

Floor plan viewports include a four-part metric scale bar in the caption.
Its length is calculated from the viewport scale denominator. The label
gives the full distance, independent of dimension precision and units.

### Plan notes

Place a `note` inside a `level`. Its single-line label is centred at
`x` and `y` in plan coordinates. Positions resolve to whole millimetres.

```hxon
note "Keep clear" #f81 { x = 2000mm y = 1100mm }
note "Glazing" #f82 { x = 4200mm y = 1100mm target = "a8" }
note "Drain" #f83 { x = 500mm y = 700mm leader = true tipX = 0mm tipY = 250mm }
```

A `target` identifies a straight wall, door or window on this floor.
For a wall, `along` measures from the start and defaults to zero. The tip
stops at the end if the wall gets shorter. For an opening, the tip follows
its centre. If the target disappears, the label remains without a leader.
Without a target, `leader = true` draws a fixed tip at `tipX` and `tipY`.
Set `elbow = true` for a horizontal landing that follows the label at
screen and print scale. Moving the label leaves either kind of tip in place. Plan sheets use 3 mm
text at every scale.

### Dimension units and precision

Set `dimensionUnit = "m"` and `dimensionPrecision = 2` inside the root `Building` block to display 2405 mm as `2.41 m` on plans and drawing sheets. Valid units are `"mm"` (default), `"cm"` and `"m"`. Precision accepts 0 to 3 decimal places or `-1` for Auto (default). Auto preserves the millimetre display and uses one decimal place for centimetres or three for metres. Set `dimensionMarker` to `"tick"` (default), `"arrow"` or `"dot"` and `dimensionTextHeight` to `2.5mm` (default), `3mm` or `3.5mm`. Model quantities, drawing scales, areas and angles retain their original units.

### Wall dimension annotations

Inside a level, use the resolved wall ID to display a dimension chain in the 2D plan.

```hxon
dimension "wall" #d5 { target = "w1" }
```

An optional signed `offset` places the first dimension line relative to the wall centreline. For example, `offset = 1200mm` places it north of a horizontal wall or east of a vertical wall. Negative lengths switch sides. Zero or an omitted offset selects automatic placement. The plan keeps space for labels, tags and the edge of the view.

The plan measures wall length, opening widths and gaps from the current geometry. The annotation imposes no constraint. A target that no longer resolves on that level draws nothing.

### Clear dimension locks

A level can contain one lock per room and axis. The label is `"width"` or `"depth"`. The room ID can refer to an explicit `space` or a wall-defined `room` on that level. In the [enclosure example](examples/enclosure.hxon), add both blocks to Ground to lock the main clear width.

```hxon
room "Workshop" #a10 { use = "studio" x = 1m y = 4m }
lock "width" #a11 { room = #a10 length = 5700mm }
```

The positive literal length must match the measured clear span exactly, including any half millimetres. Width runs west to east and depth runs south to north through the centre of the largest clear strip. Both axes can be locked independently. A lock belongs to the room, so splitting or removing geometry must leave that room and its locked measurement valid. Remove the lock block to release the constraint. Direct source loading validates the stated geometry without moving walls.

### Cross-storey edge alignment

In [Stack](examples/stack.hxon), add this block inside Upper to keep Study’s east edge aligned with Living’s east edge.

```hxon
align "east" #d1 { room = #a1 driver = #a0 side = "east" }
```

The label names the follower edge. The driver is a space on a different level. The two sides must be parallel and have the same building coordinate. Supported sides are `west`, `east`, `south` and `north`. Both spaces must be explicit rectangles. Links identify edges by space ID independently of generated wall segments.

Move the driver through a plan edit to propagate the coordinate. Both sides of a shared divider count as one edge. The follower's shared divider preserves its floor outline. An exposed follower edge can change the outline. Chains run in driver order. Competing drivers, cycles, incompatible formulas or violated dimension locks reject the transaction. Raw HXON is validated as written, so update both sides together when editing source. Delete the alignment block to release the constraint without changing dimensions.

## Rectangular columns

A building-level `column` represents one vertical member across one or more storeys. The [Gallery frame](examples/frame.hxon) has six columns and three floor plates.

```hxon
column "A1" #c1 {
  base = #10
  top = #20
  x = 500mm
  y = 500mm
  width = 400mm
  depth = 400mm
}
```

`base` and `top` are persistent storey IDs. Both are inclusive. The column begins at the base elevation and ends at the top storey’s elevation plus its clear height. As with walls, this stops at the underside of an adjacent slab above. Set both IDs to the same level for one storey. The top cannot be below the base. Reassign or remove a column before deleting either anchor.

The centre is at `x`, `y`. Width runs east–west and depth north–south. All four fields accept whole-millimetre lengths and HXON expressions. Section dimensions must be positive. Odd dimensions place faces on half millimetres. Columns remain continuous through intermediate slabs. Their footprints do not change room area, wall layout or slab geometry. No structural capacity or clash checks are performed.

## Beams between columns

A building-level `beam` references the occupied storey and two column IDs. The [Pavilion example](examples/framing.hxon) uses seven beams and six columns. This member joins A1 and A2 above Ground.

```hxon
beam "South west" #b1 {
  level = #10
  start = #c1
  end = #c2
  width = 300mm
  depth = 450mm
}
```

The two column centres must share X or Y. The beam spans the clear distance between their facing surfaces, regardless of the order of the references. Its width is centred across the span. Its depth runs down from the storey’s clear ceiling. Both dimensions must be positive whole millimetres. Column faces may be on half millimetres.

Moving a column, changing its section or adjusting a floor elevation recomputes the dependent geometry. A missing support, a column that ends below this storey, a nonpositive span, an intervening column, a duplicate pair on the same storey or a depth exceeding the clear height rejects the edit. Reassign or remove dependent beams before deleting a support. The model does not check loads, design connections, or resolve clashes with other beams and walls.

## Straight and turning stairs

The [two-storey studio](examples/stair.hxon) connects adjacent storeys with one building-level flight. In the lower plan choose **Stair**, select a layout and drag from the centre of the first riser towards the first landing. The drag sets the horizontal run of the first flight along the dominant axis. The three fields set width, riser count (blank for automatic), and required headroom.

```hxon
stair "Main stair" #c1 {
  base = #10 top = #20
  x = 1800mm y = 3800mm direction = "east"
  run = 4480mm width = 1000mm risers = 0 headroom = 2000mm
}
```

Directions are `east`, `west`, `north`, or `south`. Storey elevations determine rise. With `risers = 0` the count rounds rise divided by 180 mm up to a whole number. A 3 m rise gives 17 risers and 16 equal treads of 280 mm over this run. The upper floor forms the final landing.

Omit `layout` for a straight stair. For a turn, choose the direction as seen while ascending.

| Layout | Intermediate landing | Second flight |
| --- | --- | --- |
| [`l-right`](examples/stair-l.hxon) or `l-left` | One stair width square | Turns 90° |
| [`u-right`](examples/stair-u.hxon) or `u-left` | Two stair widths across, one deep | Returns alongside the first flight |

A turning stair needs at least four risers. The first flight gets the extra riser when the count is odd. The intermediate landing replaces one tread. The second run matches the first flight’s going, rounded to the nearest millimetre over the full run. For example, 17 risers and a 2240 mm first run give eight 280 mm treads, a landing at the ninth rise, then seven 280 mm treads and the upper floor.

Reserve one stair width of unobstructed floor at each end. Both flights and the lower and intermediate landings must fit in one rectangular room part. The opening and upper landing must fit in one upper slab. The opening starts at the first tread with insufficient overhead clearance. The lower plan points up and the upper plan points down. Clear floor measurements exclude the flight below and the opening above. Removing the stair restores the slab.

The model checks walls, columns, beams, adjacent stairs and landing clearance. The defaults are design inputs. Check local requirements separately, including tread dimensions, handrails and guarding.

### Winders, stringers and railings

Compare the [balanced example](examples/stair-balanced.hxon) with the [radial example](examples/stair-winder.hxon). Both have open treads and rails. The fields below belong in the building-level `stair` block. Existing stairs keep their solid flights and flat landings when these fields are omitted.

| Field | Default | Effect |
| --- | --- | --- |
| `winders` | `0` | Use a flat landing or divide each 90° turn into 2, 3 or 4 steps. A U turn uses twice this count. |
| `balanced` | `false` | Space winder divisions equally along the walking line and spread the narrow ends along the inside edges. New winders drawn in the editor use `true`. |
| `landingDepth` | `0mm` | Depth of a flat landing along the first flight. Zero follows the stair width. Explicit depths must be at least that width. Leave at zero for straight flights or winders. |
| `stringerWidth` | `0mm` | A positive width carries the side stringers through the turn. Flat landings use a level frame. Winder supports follow the tread edges and meet at mitred corners. Zero retains the solid base. |
| `treadThickness` | `40mm` | Sets the thickness of open treads, winders and landing decks. It must be smaller than one rise. |
| `railHeight` | `0mm` | A positive value adds handrails and posts on both flight edges and a handrail around the outside of the turn. Measured vertically above the nosing line. |
| `postSpacing` | `900mm` | Maximum horizontal spacing of posts along a flight. Posts sit on tread centres. Flat landings use corner posts and evenly spaced intermediate supports. Winders use separate support positions. |

Balanced turns use short straight transitions on either side of each quarter circle. The transition length is the smaller of 15% of the width and 40% of the first going, rounded to millimetres. This adds space to the turn and leaves a notch in the slab at the inside corner. The walking radius targets the first flight’s going and is capped at 80% of stair width. The inspector reports the resulting going through the turn. For the balanced example the transition is 112 mm and the turn going is 280 mm. An omitted `balanced` field retains the original equal-angle geometry.

Winders share the total riser count with the flights. A 17-riser stair with three winders in an L turn has seven lower treads, three turning treads and six upper treads. The upper floor takes the last rise. The slab opens over the whole fan if any turning tread needs clearance. Posts and handrails default to a 40 mm square section. Radial treads taper to the inside corner. Walking-line dimensions, structural sizing and code compliance require separate checks.

### Railing sides, infill and opening guards

The [guarded stair example](examples/stair-guard.hxon) combines steel rails, glass infill and a guard on the upper floor. These fields are optional on the same `stair` block.

| Field | Default | Effect |
| --- | --- | --- |
| `railSides` | `"both"` | Choose `"left"`, `"right"`, `"both"` or `"none"` facing uphill. A positive `railHeight` enables the flight rails. |
| `railMaterial` | `"match"` | Match the stair finish or select `"timber"`, `"steel"` or `"aluminium"`. |
| `railThickness` | `40mm` | Square post and top rail section, from 20 to 80 mm. |
| `infill` | `"none"` | Use `"balusters"` for timber uprights, `"horizontal"` for rails parallel to the top rail or `"glass"` for panels between posts. |
| `infillSpacing` | `120mm` | Target centre spacing of uprights or horizontal bars. Each bay is divided independently. |
| `infillThickness` | `16mm` | Glass thickness or square infill section, no larger than the rail thickness. |
| `autoGuard` | `false` | Guard the slab side of the opening and leave the top landing clear. |
| `guardHeight` | `1100mm` | Height from the upper floor to the top of the guard. |

A change to headroom, floor elevation, turn or run can change the opening perimeter. The guard follows the new perimeter and excludes seams between touching openings of the same stair. The upper slab needs room for the guard. Flight rail sides do not change the guard perimeter. Where a flight runs beside the guard, its infill stops at the underside of the upper slab and the sloped handrail meets the guard posts. The flight retains full-height infill on edges facing an open well. The inset displays glass translucently and the main scene uses a blue tint. Dimensions and material finishes are design inputs. The editor does not certify guard loads, opening sizes or local code compliance.

## Named vertical sections

Each building can contain named, axis-aligned cutting planes. The section label is a unique, non-empty name and the ID is stable across renames. The plane and offset determine the section line on every storey. The editor and SVG floor plans derive the line and name marker from this definition.

```hxon
section "South row" #d1 { plane = "xz" offset = column.id_c1.y }
section "Cross cut" #d2 { plane = "yz" offset = 5m }
```

`xz` uses a fixed Y coordinate. `yz` uses a fixed X coordinate. The offset is a signed whole-millimetre length and may be an expression. In the first example, the cutting plane moves with column c1. A section outside the building is valid and produces an empty cut. Zoom, pan and the currently displayed section are local editor state.

## Named elevations

A building can store exterior views alongside sections. Each elevation has a stable ID, a unique non-empty name within the elevations, and a required observer side.

```hxon
elevation "Street" #f10 { from = "south" }
elevation "Garden" #f11 { from = "north" }
```

The observer looks inward. From `south` the screen runs west to east, from `north` east to west, from `east` south to north and from `west` north to south. Vertical coordinates use absolute Z in millimetres. The drawing is derived from the current building. Camera position and zoom stay local to the editor.

The plan marker follows the observer side automatically. To pin its centre
on all floors, set both coordinates in the building's plan coordinate system.

```hxon
elevation "Entry" #f12 { from = "south" markerX = 1200mm markerY = -800mm }
```

Positions resolve to whole millimetres. Remove both fields to restore
automatic placement. The marker belongs to the elevation ID and survives
renaming. An offset outside the building can enlarge a sheet viewport.

## Scaled sheets

A sheet can include `status`, `drawnBy` and `checkedBy` as single-line strings. The title block uses the building name, sheet label, number and paper size. When all optional details are empty the original footer layout is preserved.

Append a `revision` block inside a sheet for each issue. Use a unique code per sheet (case-insensitive), a calendar date in YYYY-MM-DD format and a short, single-line description. Dates must be in ascending order, with multiple entries allowed on the same day. The last entry appears on the sheet, in PDF and SVG. Revisions track issue details without storing a copy of the building.

A sheet references existing building views by stable ID. A level yields a floor plan. A section or elevation yields its current orthographic drawing.

```hxon
sheet "Floor plans" #f10 {
  number = "A101"
  status = "For review" drawnBy = "JS" checkedBy = "AM"
  paper = "A3"
  revision "P01" #fa01 { date = "2026-12-10" description = "Initial layout" }
  portrait = false
  viewport "Ground floor" #f11 { view = #10 scale = 50 x = 26mm y = 40mm }
  viewport "Upper floor" #f12 { view = #20 scale = 100 x = 274mm y = 25mm }
}
```

Sheet numbers must be unique. Paper defaults to A3 landscape and supports A0 through A4. Each viewport requires a title, an ID, a view ID, a positive integer scale denominator and whole-millimetre coordinates measured from the top left of the page. These coordinates locate the viewport including annotation space. Formula-driven positions are protected from dragging.

Use the built-in view `drawingRegister` inside a sheet to list all sheets in document order, including the sheet containing the register. The viewport title names the table. No schedule definition is needed.

```hxon
viewport "Drawing register" #f9a { view = "drawingRegister" scale = 1 x = 16mm y = 18mm }
```

The register reads each sheet’s number, title, status and last revision code and date when the page is composed. Missing values leave blank cells. The table uses paper millimetres, requires `scale = 1` and must fit on one page.

`discipline` names the project a sheet belongs to, such as `"electrical"`, `"water"`, `"rainwater"`, `"telecom"` or `"workshop"`. Leave it out for architecture. A permit export uses it to sort the sheets by author.

Floor plan viewports show [pinned wall dimensions](#wall-dimension-annotations) by default. Set `pinnedDimensions = false` on a viewport to hide them there. Authored offsets use model millimetres. Automatic placement and separation between the opening and overall rows use paper millimetres. Each viewport reserves the space for its annotations at the specified scale. When pins are visible they replace the single default width mark.

For a separate set of whole-floor measurements, set `dimensions = true` on its viewport to draw opening edges, wall centrelines and overall extents in millimetres. Horizontal and vertical chains project the whole floor onto the bottom and right sides. The overall measurement includes outside wall faces and excludes door swings and exterior decks. New floor plans placed in the sheet editor use chains by default. Existing viewports without the field keep their original layout. Select a plan viewport in the Sheet inspector to show or hide its chains.

A viewport of a named section can show one enlarged detail. Set `cropWidth` and `cropHeight` to the size of the window and `cropLeft` and `cropBottom` to its lower left corner, in section coordinates. The detail names each visible material once with its built thickness. Allow 66 mm of paper to the right of the window for these notes.

```hxon
viewport "Eave" #f6d { view = #f1 scale = 10 x = 14mm y = 14mm cropLeft = -650mm cropBottom = 2600mm cropWidth = 1100mm cropHeight = 850mm }
```

A viewport may also reference a named material schedule. Use `scale = 1` for paper content. The schedule supplies the current title, ordered columns, live values and totals. Positions and viewport IDs belong to the sheet. For example, with schedule `#f2a` in the same building, a sheet can include

```hxon
viewport "Roof materials" #f6c { view = #f2a scale = 1 x = 220mm y = 24mm }
```

A schedule occupies one unbroken viewport. If it grows beyond the available paper, reposition it, filter it or choose a larger sheet before exporting. A schedule with an incomplete mass total shows the known subtotal. Element totals count distinct hosts.

Referenced views must exist. Remove or redirect the viewport before deleting its target. Model changes recompute the drawing and its dimensions at the stated scale. Overlaps and page overflow are reported at layout and export time so they cannot block building edits.

## Construction

Construction is optional. Every added block requires a nonblank label and a unique ID. The complete [Riverside example](examples/house.hxon) shows the following building-level declarations in context.

```hcl
exterior = #e0
assembly "Envelope" #e0 {
  layer "Brick" #e01 { thickness = 100mm }
  layer "Insulation" #e02 { thickness = 80mm }
  layer "Blockwork" #e03 { thickness = 120mm }
}
wall "Entry" #c1 {
  owner = #a1 face = "south"
  door "Front" #d1 { along = 800mm width = 900mm height = 2100mm }
}
```

* Set exterior for exposed spans and partition for shared spans. Each value names an assembly ID without the # marker. An omitted default leaves that category unbuilt. A wall is centred on its boundary and its total thickness is the sum of its positive material layers in declaration order.
* Select a span by owner space ID and lowercase face. Include neighbor for shared spans using the west or south space as owner. Each selector must identify exactly one span. A second override of that span fails. Set assembly to replace the default or open to true to remove the wall and retain adjacency. An open span cannot host openings.
* By default a wall block supplies the physical wall ID. To edit a generated wall while keeping its existing physical ID, add a `span` selector. Use `span = "shared"` for a shared wall with a neighbor. For an exposed wall, give the room contacts at the low and high ends in baseline order. For example, `span = "b-end"` selects the gap after room #b through the end of the face. The full exposed face is `"start-end"`. A missing contact or stale selector fails validation.
* Doors and windows belong to the selected wall. Measure along from the west or south endpoint to the near jamb. Doors start at floor level. Windows require sill above or at floor level. Positive width and height must fit inside the wall. Openings may touch but their interiors cannot intersect.
* A door accepts `hinge = "start"` (default, west or south jamb) or `hinge = "end"` (east or north jamb). Use `swing = "in"` (default, toward the owning space) or `swing = "out"` (away from the owner). For a shared wall the owner is the room west or south of the line. The closed opening and its `along` coordinate stay the same when the swing changes.
* Set slab on a level to a positive thickness to place a rectangular panel under each footprint part, with its top at the level elevation. Zero disables slabs. The next level's slab limits clear wall height across the whole lower level, including setbacks. Slab panels also cover stair reservations.

### Wall junctions

Orthogonal walls use rectangular butt joints. At a corner the horizontal wall extends to the outside face and the vertical wall stops against it. At a T the continuous run takes priority. At a four-way junction the horizontal run takes priority. When the continuous run changes thickness at the junction, the crossing wall stops at the thicker face. This can leave a small recess. Layer descriptions remain properties on a single solid.

Wall faces can land on half millimetres. Measure opening offsets from the original west or south boundary endpoint even when the wall extends beyond that point. A joint that consumes a wall or clips an opening fails validation. ArchKit also rejects remaining positive-area overlaps between wall footprints on a storey. Space areas and boundary totals are unchanged by joins.

## Roofs

A building can have one roof per level. See [Garden studio](examples/roof.hxon).

```hxon
roof "Studio roof" #c1 {
  level = #10
  form = "gable"
  ridge = "x"
  pitch = 40
  thickness = 200mm
  overhang = 400mm
}
```

The overhang extends equally in both plan axes. The underside meets the wall-top elevation at the low eaves before overhang. Thickness is vertical. Rectangular levels keep the existing extent calculation including standalone walls and crossing columns.

Pitch is an integer percentage. A rise of 40 mm per 100 mm of run is 40. Use zero for `flat`, a positive pitch for `gable` or a signed nonzero pitch for `mono`. The ridge runs parallel to `x` or `y`. A positive mono pitch rises toward north or east respectively. Negative pitch reverses it. A gable peaks halfway across the span.

For a rectangular gable or mono roof without openings, `cassettePattern = "WARREN" cassetteSpacing = 600mm` uses the explicit roof thickness for steel framing. Set `cassetteCover` to a separate assembly ID to replace the default tapered insulation with layers above the steel. Only a covered cassette accepts `ventGap`, an optional clearance measured perpendicular to the face. See [Casa Pátio](../framingkit/examples/housing-t2.hxon).

A covered gable roof can use purlins along the ridge instead of cassettes. Leave `cassettePattern` empty, set `thickness` to the purlin depth and add one `purlins` block to the roof.

```hcl
purlins "Z purlins" #ff1 {
  profile = "Z150-2.0" lines = 3 walls = [#b14, #b16]
  carrierSpacing = 1200mm carrierRise = 115mm
  girder "West beam" #ff2 { profile = "IPE160" line = #b13 start = #b1 end = #b10 endOverhang = 100mm }
}
```

`lines` counts the lines on each slope, including the eave and ridge. The gable walls, the listed cross walls and any `girder` carry them, with posts filling the height in between. A beam continues the `line` of a wall across the ridge, from the wall `start` to the wall `end`, so it moves with them. `startOverhang` and `endOverhang` are how far it runs past the centre of each, 50 mm by default. Each beam must end on two steel walls. A bay or beam longer than its section allows is rejected. Ceiling carriers hang `carrierRise` above the wall head so that services can pass below. The model does not design connections, bracing or member strength. See the [Z purlin roof](../framingkit/docs/lgs-structure.md#z-purlin-roof-option).

On a rectangle, set `form = "hip"` with a positive pitch for four equally pitched faces. The ridge follows the longer dimension automatically. A square produces a pyramid with a single apex. The required `ridge` field is retained for switching back to a mono or gable roof and has no effect on a hip roof.

The exposed boundaries of a level form perimeter loops. Outer loops run counterclockwise, courtyard loops clockwise. Each loop retains the original room spans even where a straight side crosses a room seam. For stepped levels and multiple loops the roof follows the union of room parts and boundary wall footprints. Standalone walls and columns do not create extra wings. Overhang can bridge gaps or close a courtyard when opposing eaves meet.

[Garden wings](examples/valley.hxon) uses `form = "hip"`. Equal-pitch slopes rise inward from all edges, including courtyard edges. Inside corners generate valleys automatically. A mono roof uses one plane across the footprint, and a gable uses two planes meeting halfway across the overall span. Changing the form keeps the same plan outline. These rules apply to axis-aligned footprints.

A hip roof can have individual gable ends. For example, put this child inside the roof in [Garden wings](examples/valley.hxon) to make the north end of Library a gable.

```hxon
gable "Gable" #a3 { owner = #a2 face = "north" }
```

The room ID and compass face identify the entire straight eave between two convex corners. The gable follows the room when resized. The other edges still slope at the roof pitch. Each wing needs a sloping edge. Missing, duplicate and ambiguous end selections fail validation on hip roofs. Other forms retain these children and ignore them until the form returns to `hip`.

Use a `slope` child on the same eligible outer ends to override the hip pitch in percent. For example, on Garden wings this steepens the east end of Studio while the rest keep the roof pitch.

```hxon
slope "Slope" #a5 { owner = #a1 face = "east" pitch = 65 }
```

Pitch must be a positive integer. Delete the child to inherit the parent value. A gable on the same end suspends the override. The common eave drop is determined by the smallest pitch times overhang across the default and active slopes. This keeps the roof above the wall plate. A steeper slope has a shorter horizontal run for the same rise, so the ridge moves toward that edge.

For any roof form, use an `eave` child on a straight outer end between convex corners to override its overhang. This example extends the east end of Studio in Garden wings.

```hxon
eave "Eave" #a6 { owner = #a1 face = "east" overhang = 900mm }
```

The length must resolve to non-negative whole millimetres. Zero places the edge at the exterior wall face, or the bare room edge where there is no wall. Delete the child to restore the roof default. The override follows the room through resizing and remains active on gable ends. The roof rejects changes that remove an anchored end or change the number of perimeter spans.

### Flat roof parapets

The [studio example](examples/parapet.hxon) places a parapet just inside the
finished roof perimeter. In the Inspector, enable **Parapet** on a flat roof
and uncheck any runs you want to leave open under **Parapet edges**.

```hxon
roof "Studio roof" #c1 {
  level = #10 form = "flat" ridge = "x" pitch = 0
  thickness = 200mm overhang = 0mm
  parapet = true parapetHeight = 600mm parapetThickness = 150mm
  parapetMaterial = "f6" parapetOpen = "south east"
}
```

The example above needs material `#f6`. Omit `parapetMaterial` to leave it
unassigned. Height starts at the top of the roof assembly. The default
height is 600mm and thickness is 150mm. Both apply to every enabled run.
Corners count once in material volumes. Parapets add no roof covering area.

All straight runs, including courtyard edges, are enabled by default.
`parapetOpen` lists omitted runs by outward direction, separated by spaces.
Repeated directions use names such as `north`, `north2` and `north3`, ordered
west to east for horizontal runs and south to north for vertical runs.
Check these names after changing the footprint topology. Disable the
parapet before switching to a pitched roof. These settings describe
geometry only and do not determine guard compliance or roof drainage.

### Scuppers and downpipes

A scupper is an opening at roof level through a parapet. Select a flat roof,
enable **Parapet**, then choose **scupper** in the roof drainage settings.
The [studio with a scupper](examples/scuppers.hxon) uses these roof fields.

```hxon
gutter = "scupper" scupperEdge = "south"
gutterWidth = 140mm gutterDepth = 90mm
downpipe = "auto" downpipeSize = 80mm downpipeInset = 400mm
```

Choose one closed edge, `all` for one outlet on every closed run, or `auto`
for the first closed run in south, east, north, west order. The opening
starts at the finished roof surface. Width and depth specify its clear
width and height. The exterior collector is twice that width along the
wall and projects one width outward. Its depth matches the opening height.
`gutterMaterial` and `downpipeMaterial` control the two finishes.

The downpipe inset is measured along the wall from the lower coordinate
for `start` and the higher one for `end`. Automatic placement tries the
inset and alternatives clear of doors, windows and corners. A fixed
position that clashes is rejected.

`rimAssembly` closes the roof frame above the walls of a cassette roof with a
layered assembly, listed from the wall core outwards. `rimInset` is the distance
from the finished wall face to its outer layer. It needs a rectangular outline.
The FramingKit example checks the loft for condensation with `--roof-moisture`.

`downpipeGap` is the clear distance from the finished wall to the lower leg of
any downpipe. It defaults to 25 mm. Increase it to clear a raft or footing.

### Downpipes and finished ground

Each downpipe ends 100mm above the finished surface at the centre of its
lower leg. The [roof-to-site example](examples/roof-to-site.hxon) uses a
sloping survey, a channel and a named outlet. Grading updates the pipe length
and material volume. Switching the excavation display does not move it.
Where no survey covers the pipe, the lowest storey supplies the reference
elevation. The roof Inspector flags pipes outside a loaded survey.

Enable **Show runoff** on the terrain to trace surface discharge. The first
segment runs to a vertex on the same finished triangle, then follows
existing downhill links. Reachable channels and named outlets take priority
over boundary discharge. The trace skips routes through ground-storey rooms
and exterior walls. In the terrain plan, green traces reach an outlet.
Orange marks show trapped or unresolved discharge. Select the roof to read
the end elevation and destination for each pipe.

These connections represent surface flow. They do not create underground
pipework or size drains. Site catchment areas still count the horizontal
site area once.

### Drawing drainage in plan

In **Terrain**, enable **Show runoff** and open **Survey lines**.

- **Draw channel** starts a path at an existing survey point. Green squares
  mark adjacent survey points downhill on the finished surface. Click the
  next point to extend the path. An invalid click leaves the draft intact.
- **Edit channel** opens an existing path. **Back** removes its last point,
  **Restart** lets you redraw it and **Remove** deletes the channel.
- **Pick outlets** toggles assigned outlets at survey points. **Clear**
  removes all assignments from the draft. Natural boundary outlets can
  still carry water away.

Each valid change previews flow arrows and warnings in plan. The Inspector
shows the channel length, outlets and trapped catchment for the whole site.
**Apply** or Enter saves the draft as one undoable change to `drainChannels`
or `drainOutlets`. **Cancel** or Escape discards it.

**Site drainage** in the Inspector also lists **Outlet N** and **Channel N** by
survey point name, such as SE → SW. Open a list to remove its entry, or use
**Add outlet** to assign another point. In HXON,
`drainOutlets` holds survey point IDs separated by spaces. `drainChannels`
lists each path's IDs downhill, with semicolons between paths. Neither uses
the # prefix.

Try **Pick outlets** in [the drainage survey](examples/site-drainage.hxon).
Click the centre point C and check that the trapped catchment drops to zero.
Cancel to restore the low point.

### Cutting channels into the terrain

Turn on **Cut channels** under **Site drainage** to excavate the drawn
paths. The dimensions apply to all channels on the site. Existing projects
start with cuts disabled. **Show runoff** controls the arrows and editing
tools independently, so hiding the overlay keeps the physical cut.

The [channel section example](examples/channel-section.hxon) uses these
terrain fields.

```hxon
showRunoff = true
drainChannels = "a75 a74 a73"
drainOutlets = "a73"
cutChannels = true
channelWidth = 400mm
channelDepth = 300mm
channelBatter = 1
```

**Bed width** and **Channel depth** must be positive. Depth is vertical
below the finished grade at each path point. **Side slope** is the horizontal
run per unit rise on each side. Zero gives vertical sides. A value of 1
gives a 1:1 trapezoid with a 1 m nominal opening in this example.
The bed follows the fall between survey points. Bends use mitred joins.
If a tight turn folds a bank back on itself, narrow the profile or reroute it.

Open the Channel section to compare the original ground and the proposed
cut. Across 14 m of horizontal run the example removes 2.94 m³ with 1:1
sides, or 1.68 m³ with vertical sides. The displayed length follows the slope.
The cut is clipped to the survey and only lowers ground inside the nominal
opening. On uneven ground a high bank may end in a vertical step and a low
bank may meet the section early.

**Channel cut** measures the reduction from the finished grade, counting
overlapping cuts once. The site balance already includes it as extra cut or
less fill. The routing graph still uses the grade before channel excavation.
The geometry does not estimate flow capacity.

### Reviewing drainage warnings

Open **Terrain**, turn on **Show runoff**, then select a warning under
**Site drainage → Locate warning** or click a warning badge in the plan. The
plan centres on the problem. A highlighted line shows the affected flow
segment, and the box marks the crossing or discharge point. Select **All
warnings** to return to the site overview.

- With channel cuts off, a channel warning marks a path through a room
  or exterior wall on the lowest storey.
- With cuts on, amber marks the part of the actual excavation inside the
  lowest storey's footprint, including side banks. Red marks an overlap in
  both plan and depth with strip, pad, raft or retaining wall base concrete. Touching a face
  alone does not count. The check uses finished grade in both terrain stages.
- Select a physical conflict and choose **Show section** to inspect a
  transverse slice through the highlighted area. This opens a temporary
  section and leaves named sections unchanged.
- A foundation warning marks downhill runoff entering a strip, pad or raft
  footprint from outside it. It is a plan intersection, not a prediction
  of subsurface water movement.
- A trapped catchment ends at a low point without an outlet. Its area
  describes contributing ground, not water depth.
- A downpipe warning identifies a pipe outside the survey, one without
  a clear route or one draining to a trapped low point.

To try a bank conflict, open the [channel section example](examples/channel-section.hxon).
Set **Building datum** to 100400 mm and **Bed width** to 2400 mm. The path
stays outside the building, but its bank intersects the raft. Reduce the
bed width to 400 mm to clear the conflict.

For an example, open the [drainage survey](examples/site-drainage.hxon) in
**Code** and change `drainChannels` to `"a77 a74"`. The path crosses the north
wall, and the Inspector lists it as **Channel 1** (N → C). Restore
`"a72 a71 a70"` (SE → SW) to move it back along the southern site boundary.
Warnings update with the model and never block saving.

### Retaining wall bases

Open [Retaining base](examples/retaining-base.hxon) and choose section A.
Select **Terrain** and enable **Wall base** on a platform with retained edges.
The same settings work on the primary terrain block and on a named platform.

```hxon
platformEdge = "retained"
wallThickness = 250mm
wallBase = true
wallBaseThickness = 250mm
wallToe = 300mm
wallHeel = 500mm
```

The example is 1,050 mm wide. The toe extends 300 mm past the low face of
the stem and the heel extends 500 mm past the high face. The base follows
the lower grade and meets adjacent retained edges at mitred corners.
Where the higher side switches, the base centres on the stem at the crossing.
Bases default to off. The initial dimensions are editable examples for
architectural modelling. They carry no structural or geotechnical checks.

Switch **Terrain stage** to **excavation** to see the trench down to the
underside. Base excavation measures the volume removed from the proposed
grade after other excavations, including any planned fill in that space.
The site totals already include this adjustment. Stem and base concrete
are listed separately. A red drainage warning identifies a channel that
cuts through a base in both plan and depth.

### Project materials

A building can define materials by ID. Each linked layer keeps its own role, thickness and ID. Labels alone never link a layer. See [the materials studio](examples/materials.hxon).

```hxon
material "Softwood" #f7 { color = "#D2A977" density = 475 }
assembly "Lining" #e0 {
  layer "Boards" #e1 { thickness = 20mm material = "f7" }
}
```

`color` is a six-digit sRGB hex string. `density` is a finite positive number in kg/m³. The example values are illustrative. Layer mass in kg equals its net volume in m³ times the material density. Unlinked layers have no assumed density. Omit `material` or use `material = ""` to keep the layer label and default appearance. An unknown material ID is an error.

A layer can also reference a built-in [MaterialKit](../materialkit) ID directly, for example `layer "Deck" #e3 { thickness = 18mm material = "plywood-birch" }`. This resolves the same record used by manufacturing and project tools. The HXON document stores the ID alone, so future catalog changes apply when the document is reopened. Local definitions retain their authored color and density. Editing a local layer label never changes the catalog.

### Wall layers

A wall assembly lists layers from the opposite side toward the owning space. On an exterior boundary the first layer faces outdoors. For a standalone horizontal wall, layers run south to north. For a standalone vertical wall, they run east to west. See [Riverside](examples/house.hxon).

Each wall remains one selectable host. Layers share its trimmed ends at butt joints, including corners and T-junctions. They follow the roof underside and stop at hosted openings. No finish returns or mitres are generated. Net volumes use the joined wall span and the actual roof profile over each layer.

### Floor assemblies

On a level, use `slabAssembly = #e2` to reference a building assembly in place of `slab = 200mm`. Supplying both fields is an error. Omitting both leaves a rectangular level without panels. Polygon rooms require a positive slab thickness or a floor assembly. A level uses one assembly across all space footprints. Duplicating the level keeps the shared reference.

Layers run from the underside up to the finished floor at the level elevation. Increasing the total thickness lowers the underside and can reduce clear height below. Sections show individual layers. Each footprint panel remains one selectable slab. Its assembly layers are separate 3D solids with individual volumes based on the panel footprint.

For [polygon rooms](examples/polygon-floor.hxon), each course follows the resolved slab outline. Exterior edges extend to the outer wall face and shared edges meet at the wall centreline. The slab keeps the polygon room ID. Floor framing is unavailable on levels with polygon rooms.

A level can hold polygon rooms, rectangular rooms and standalone walls together. Rooms may not overlap, and a polygon room needs its own walls: leave a gap between its walls and those of a rectangular room. A standalone wall drawn to the centreline of a polygon wall stops at its face. A wall that crosses a polygon wall is an error.

Strips and rafts cover both kinds of room. The strips of polygon walls may not overlap those of other walls, and the raft outlines of separate rooms may not cross. Usable area, floor finishes and skirting of a polygon room do not subtract standalone walls inside it.

### Polygon strip foundations

On the lowest polygon level, set `stripWidth` to a positive length at least
as wide as the walls. Set `stripDepth` to the required model depth (default
300 mm). Zero width disables strips. The [angled partition example](examples/polygon-strips.hxon)
includes a section, a sheet and a concrete schedule.

By default strips follow all polygon centrelines, including partitions.
Set `bearing` on the corner that starts the outgoing wall. In the
[perimeter example](examples/polygon-bearing.hxon), `bearing = "no"` on
`#b2` removes the strip under the shared diagonal without changing its door.

- `"auto"` keeps the default unless the adjoining room specifies an override.
- `"yes"` explicitly includes the wall. `"no"` excludes it.
- Shared edges use the explicit setting from either room over the common
  span only. Opposite explicit settings on that span are an error.

An outgoing corner can override individual shared lengths with
`bearingSpans = "c4:no,e4:yes"`. Put the field on the first room's
owning corner. Each key identifies the outgoing corner in the adjoining
room. A span setting takes precedence over its inherited wall setting.
Remove the entry to reset it. Unknown or repeated keys are rejected.

The model resolves the mitres at strip width and counts each shared run once. Door openings leave the strips
continuous. The top elevation equals the underside of the slab. Choose a level
or stepped base. At a [column pad](examples/polygon-pad.hxon), the strip owns
the intersection down to the local strip base. The pad retains the concrete
beside and below each run. Overlapping pad pits and strip trenches use the
deeper excavation at each point.

The [stepped example](examples/stepped-polygon.hxon) uses `stripStepAxis = "x"`,
`stripStepRun = 2m`, `stripStepRise = 200mm` and `stripEmbedment = 300mm`.
Set the axis to `"y"` for bands along Y or `"off"` for constant depth.
The survey must cover the entire concrete footprint. The lowest finished
grade beneath the concrete in each band sets the base, rounded down in
increments of the rise. Adjacent runs differ by at most one rise.
At a step the deeper excavation extends across the transition by the
working clearance. Overlapping cuts use the lower elevation once.

The [polygon raft](examples/polygon-raft.hxon) uses `raftThickness`,
`raftProjection`, `raftEdgeWidth` and `raftEdgeDrop` on the lowest level.
The projection is measured outwards from exposed wall centrelines. The
edge band runs inwards from the projected perimeter, including courtyard
edges. Shared partitions never create internal downstands. A zero drop
gives a flat underside. Rafts replace strips and pads.

`raftEdgeAssembly` names a layered assembly applied to the outer raft face,
listed from the concrete outwards. Its courses run the full height of the edge
and appear in sections, quantities and IFC. `raftExposure` sets how far the raft
top stands above finished ground when no survey is present. Downpipes then end
100 mm above that ground.

The [excavation example](examples/polygon-excavation.hxon) sets `excavate = true`
and `clearance = 300mm` on the terrain. Each side of the strip gains the
specified clearance. In the terrain Inspector, enable `Excavate foundations`
and edit `Working clearance`. The Inspector and Quantities panel report
the excavation footprint inside the survey. This plan area includes working
clearance and excludes sloping sides. Overlapping bases count once at the
deeper elevation. Changing the display to finished terrain keeps this area.
The widened strips meet at mitres and share the same
base elevation as the concrete. A positive `pitBatter` slopes the trench
sides. If an offset crosses another wall or collapses a return, reduce the
clearance. The measured survey bounds limit the reported excavation and
buried volume. Set `earthworkStage = "finished"` to show the backfilled
ground without changing the quantities.

### Balconies and terraces

In the 2D plan, choose **Balcony** or **Terrace**.
Click a straight exterior room wall or its door. The click centres the deck
where possible. Select its footprint to edit the dimensions in the Inspector.

A `deck` belongs to a generated room boundary with an exterior `wall` definition.
For example, the upper wall in [Garden house](examples/balcony.hxon) contains

```hxon
deck "Balcony" #c2 {
  along = 1200mm width = 3600mm depth = 1600mm
  thickness = 180mm surface = #e1 drop = 0mm
  guard = "auto" guardHeight = 1100mm guardThickness = 100mm
}
```

Measure `along` from the west or south end of the wall, as for a door.
Depth projects outwards from the exterior wall face. The finished surface
aligns with the room's finished floor, less the optional step down (`drop`).
A layered surface assembly fits below this elevation and above the slab.
Omit `surface` for a bare slab.

With `guard = "auto"`, a balcony has a solid parapet along the three exposed
edges and a terrace is open. Both support explicit `solid`, `open`, `glass` and
`metal` guards. For example, set `guard = "glass" postSpacing = 900mm` on
the [sample balcony](examples/balcony.hxon).

Glass and metal railings divide each edge into equal bays. `postSpacing`
defaults to 1000mm and limits the centre distance between posts. The two
returns share their corner posts with the front. Both styles use 40mm square
posts and top rails. Glass panels are 12mm thick with 5mm clearance at the
sides and top. Metal guards use 16mm square bars above a bottom rail.
`guardHeight` includes the top rail. `guardThickness` applies to solid guards.

The deck schedule lists guard glass and metal separately. Metal volumes
assume solid sections. Glass area is the sum of the panel faces, counted once.

The guard length follows its centreline. Use `type = "materials" category = "deck"`
for deck quantities. Exterior areas are excluded from indoor room totals.

This models architectural geometry. The dimensions are editable design
defaults. Supports, drainage falls and guard compliance require separate design.

### Room floor finishes

Set `floorFinish = #e1` on a `space`, wall-defined `room` or `polygonRoom`
to reference a layered assembly by ID. Omit the field or use `""` for a bare floor.
In the Inspector, select a room and choose **Floor finish → Assembly**.

Layers stack from the storey elevation upwards in declaration order. Put
insulation first, then screed, then the visible surface. The finish follows the
inside faces of the walls. Rectilinear rooms also exclude floor voids. The structural slab keeps its original thickness and quantities.

Doors start at the finished floor. When two rooms meet, the higher surface
sets the door base so the leaf clears both floors. The Inspector shows the
base above the slab and flags any step between rooms. Exterior doors use
the interior finish. Door height is preserved, so raising the floor requires
enough space above the door for the frame, casing and lintel.

Raised thresholds sit on this base. Flush and recessed strips cut the wall
below it, with only the portion below the storey datum cut from the slab.
On polygon floors, the pocket must fit entirely above the slab.
Window sills remain relative to the storey datum.

Use `type = "materials" category = "finish"` to schedule the layers separately.
See [Garden studio](examples/room-finishes.hxon) for oak and porcelain floors
that reach the same height with different screed thicknesses.

### Wall finishes

Set `wallFinish` on a `space`, `room` or `polygonRoom` to an assembly ID. Omitting it or setting `null` leaves the room unlined. Layers run from the supporting wall towards the room. Both sides of a shared wall can use different assemblies. Open boundaries have no finish.

[Garden studio](examples/wall-finishes.hxon) shows plaster in the studio and plaster plus tile in the kitchen. Coverage starts above the finished floor and any skirting and stops at the underside of a suspended ceiling or the storey's clear height. The calculation deducts door and window cuts within that band, including sill recesses. It excludes jamb returns, waste and additional deductions for applied casings. Room dimensions and usable floor area continue to reference the underlying walls.

The `wallFinish` room column names the assembly. `wallArea` reports its net coverage in m² once, regardless of layer count. Use `type = "materials" category = "wallfinish"` for individual layers. Material volumes use net face area times each layer’s nominal thickness.

### Room finish schedules

A room schedule can show assembly names for each room. Add these columns in any order, alongside the required `name` column.

```hxon
schedule "Room finishes" #f3 {
  type = "rooms"
  columns = ["number", "name", "storey", "floorFinish", "wallFinish", "wallArea", "skirting", "ceiling", "usable"]
}
```

The columns `floorFinish`, `wallFinish`, `skirting` and `ceiling` read the room’s `floorFinish`, `wallFinish`, `skirtingAssembly` and `ceilingAssembly` assignments. Missing assignments display as **Unassigned**. Subtotal and total rows leave those cells blank. The `usable` column measures the area inside wall faces in m². Use material schedules for layer quantities.

### Room skirting

Choose a single-layer assembly under **Skirting → Assembly** in the room
Inspector. The layer sets the board thickness and material. Height defaults
to 100 mm. In [Garden studio](examples/room-finishes.hxon), the studio uses
`skirtingAssembly = #e4 skirtingHeight = 120mm` for 16 mm oak boards.

Boards start at the finished floor, follow the inside wall faces and meet at
mitred corners. Door openings, casing on the room side and low windows that
intersect the boards interrupt a run. Open boundaries have no skirting.
These settings work on `space`, wall-defined `room` and `polygonRoom`.

Use `type = "materials" category = "skirting"` for a material schedule.
The default `skirting` column measures the back of each board in metres.
In a mixed materials schedule, `raftEdge` counts the length of each raft
edge layer separately, and `length` adds both measures. Volume and mass
account for the mitres. Quantities exclude cutting waste.

### Suspended room ceilings

Select a room and choose **Suspended ceiling → Assembly**. **Clear height**
measures from the finished floor to the underside of the ceiling. The cavity
is the remaining space above the last layer, up to the underside of the next
slab or the top of the storey.

In [Reading room](examples/suspended-ceiling.hxon), the room has
`ceilingAssembly = #e2 ceilingHeight = 2500mm`. Its 90 mm floor and 75 mm
ceiling leave 335 mm of cavity in a 3 m storey. Layers stack upwards, starting
with the visible lining. A zero or omitted height chooses 2400 mm or the
highest height that fits if less space is available. An explicit height must
leave room for all layers. Selecting **No ceiling** retains the height for reuse.

The same fields work on `space`, `room` and `polygonRoom`. Ceilings follow
inside wall faces.
Use `type = "materials" category = "ceiling"` to schedule the ceiling layers.
For explicit steel members, supports or custom voids, use a storey-level
`ceiling` block. Its framing and lining must clear the room ceiling.

### Property lines and setbacks

Open [Ridge plot](examples/ridge-plot.hxon) and select **Terrain**. Under
**Survey lines**, choose **Draw property** or **Edit property**. Trace the
corners in order or select **Use survey outline** to copy an existing survey
limit. Click the first point to close the loop or choose **Apply**.
**Restart** clears the draft. The survey mesh and earthworks stay unchanged.

The brown outline shows the property. Its numbered edges match the Inspector
setback fields in millimetres. Green shading shows the remaining buildable
area. The example has a 135 m² parcel and 76.65 m² inside the setbacks.

On the terrain block, each entry in `parcel` gives local X, Y and an optional
setback for the edge to the next corner, all in whole millimetres. The last
edge returns to the first point. An omitted setback defaults to zero.

```hxon
parcel = "-2500,-3000,2000 10000,-3000,1000 10000,7800,1500 -2500,7800,1000"
```

Use one simple outline. Setbacks must leave one continuous polygon with
the same edge order. The envelope is a design aid. It does not check local
planning rules or whether the building fits.

### DXF survey layers and benchmarks

Open [Mapped survey](examples/mapped-survey.hxon) and choose **Terrain → Reimport survey**.
Select [mapped-survey.dxf](examples/mapped-survey.dxf). The preview should show seven
points and no changes. The example uses centimetres. Its two spot heights on
different layers share a position, so only MARKS is used.

```hxon
importDXF "mapped-survey.dxf" #d1 {
  units = "cm"
  dxfLayer "MARKS" { role = "points" }
  dxfLayer "NOTES" { role = "ignore" }
  dxfLayer "LIMIT" { role = "boundary" }
  dxfLayer "LEVELS" { role = "contours" }
}
```

A terrain can hold one `importDXF` block alongside its resolved survey points.
The label records the file name. Opening a project reads only embedded geometry.
Select a file explicitly to refresh it. The preview restores units, duplicate
handling and roles by case-insensitive layer name. New layers start ignored
on reimport. A missing mapped layer needs review before replacement.

| Role | Model-space entities in an ASCII DXF |
| --- | --- |
| `points` | POINT with X, Y and Z |
| `boundary` | One closed 3D POLYLINE for the surveyed area |
| `breaklines` | Open 3D POLYLINEs that constrain triangulation |
| `contours` | Open or closed 3D POLYLINEs, each at a constant elevation |
| `ignore` | Skip the layer |

For a first import, point layers and the conventional BOUNDARY and BREAKLINE
layers are selected automatically. Choose roles in the preview. The Inspector
also lets you edit saved roles for the next reimport. Applying the preview
updates the mapping and survey together. Generated `mappedBoundary` and
`mappedBreaklines` flags let replacement clear previously imported linework
when you disable those roles. Replacing with another format removes the DXF mapping.

Select a survey point and enable **Check on import** to store its coordinates
as a benchmark. The preview reports missing point names or signed differences
in easting, northing and elevation in millimetres. Accepting a replacement
keeps the original benchmark. Toggle the check off and on to reset it.
Use stable DXF handles for benchmarks. Generated point names can change when
entities are reordered.

### LandXML surface selection

Open [Surface selection](examples/land-surfaces.hxon), choose **Terrain → Reimport survey**
and select [surfaces.landxml](examples/surfaces.landxml). The preview restores
**Existing**, a 10 m square with two hidden triangles forming a 2 m square
gap. The surveyed area is 96 m². Switch to **Proposed** to preview a sloped
100 m² surface. Review the point changes and any benchmark warnings before
applying. Undo restores the previous survey and its source selection together.

```hxon
importLandXML "surfaces.landxml" #d1 {
  surface = "Existing"
  units = "m"
}
```

The block lives inside terrain. HXON stores one active survey source and the
resolved points, visible triangles and linework. Opening a project works
offline. Select a replacement file explicitly. On first import, choose from
the named surfaces using their source point counts and elevation ranges.
For multiple surfaces each name must be unique and nonempty. A missing
saved name requires a new selection. The file's declared units take priority,
with saved units as a fallback. The preview allows a manual override.

Only the selected surface contributes points and linework. Faces marked
`i="1"` or `i="true"` are hidden. Points used only by hidden faces are
omitted, and an entirely hidden mesh is rejected. A `hide` boundary uses a
closed `PntList3D` ring. HXON stores these rings in `surveyExclusions` as
space-separated point IDs with semicolons between rings. Boundaries and
breaklines must follow edges of a supplied mesh. Where the source provides
only points, Materia triangulates them and recovers the ring edges.
Excluded triangles contribute no ground elevations, contours or earthworks.

Choose **Terrain → Survey lines → Add survey hole**. Pick at least three
existing survey points in order, then click the first again or press Enter.
Use **Edit survey hole** to revise the path with **Back** or **Restart**,
or **Remove** to restore the underlying mesh. A platform exclusion leaves
the surveyed ground intact. A survey hole removes it from the surface.
LandXML reimport replaces the rings with the selected surface’s boundaries.
Triangles omitted during import cannot be restored by removing a ring.

### Place a building on a site

Choose **Terrain → Place building**. Click the new position of the blue
building origin or enter **Site X** and **Site Y** in millimetres. Rotate
about that origin in degrees counterclockwise from the local site X axis.
**Ground floor elevation** is the absolute survey elevation of the lowest
floor in millimetres. Changing it adjusts the building datum and preserves
the spacing between floors. Each placement edit supports Undo.
**Reset position** restores the original X, Y and rotation.

The terrain block stores the placement independently of the survey grid.
For example, to move the origin 1.2 m along X and 400 mm down Y and rotate
by 15 degrees, use the following fields.

```hxon
buildingX = 1200mm
buildingY = -400mm
buildingAngle = 15
```

All three default to zero. The placement plan holds the surveyed surface,
property and setbacks fixed. Other drawings and 3D use building axes.
Survey coordinates, boundary point IDs and triangle connectivity are
preserved. Designed grading platforms stay in building coordinates.
Excavation updates inside the surveyed area. A stepped foundation requires
survey coverage beneath all its runs.

### Roof assemblies

A roof can reference a building assembly in place of its `thickness` field. See [Layered studio](examples/layered-roof.hxon).

```hxon
assembly "Warm roof" #e2 {
  layer "Timber deck" #e3 { thickness = 50mm }
  layer "Insulation" #e4 { thickness = 140mm }
  layer "Weathering" #e5 { thickness = 10mm }
}
roof "Studio roof" #c1 {
  level = #10
  form = "gable"
  ridge = "x"
  pitch = 40
  assembly = #e2
  overhang = 400mm
}
```

Layers run from the underside upward. Each thickness is vertical, including on pitched faces. The example totals 200 mm. Changing a layer moves the layers above it and leaves the underside fixed. Each layer follows the same hips and valleys and has volume equal to the horizontal footprint area times its thickness. The roof remains one selectable object. Sections and sheet cuts draw the individual layers, while exterior elevations show the full envelope.

Each roof needs either a positive thickness or a known assembly. Supplying both is an error. Assemblies can be shared, so editing a layer affects every wall and roof referencing that assembly. The editor keeps assembly and layer IDs stable when renaming or reordering. Assigning an assembly to a generated wall creates a span override. Converting a roof replaces its literal thickness and preserves surrounding comments. Driving expressions require an explicit source edit.

### Wall attachment

Exterior walls on the roof's level extend automatically to the underside across their full thickness. This includes walls facing courtyards. Shared and independent walls stop at the storey clearance. Removing the roof restores that clearance on every wall. Opening heights remain limited to the rectangular part of their host.

### Polygon corner angle locks

A `corner` in a `polygonRoom` may specify `angleLock` in degrees. Omit the
field or use zero to leave the angle free. For example, a right angle can be
written as follows.

```hxon
corner "East" #b2 { x = 7m y = 0m angleLock = 90 }
```

The angle is measured inside the room between the ray to the preceding
corner and the ray to the next corner. Either winding works. Values above
180° describe reentrant corners. A lock must agree with the coordinates
within 0.05°. Straight, degenerate and invalid wall joins remain disallowed.
Use the Inspector to propagate a coordinate edit through connected corners.
Loading HXON validates the coordinates without moving them.

### Polygon wall length locks

Set `lengthLock` on a starting corner to preserve the centreline length to
the next corner. Use a whole-millimetre length. Omit the field or use
`0mm` to leave the length free. For example, the following corner starts a
3 m wall at a fixed right angle to the preceding wall.

```hxon
corner "East" #b2 { x = 7m y = 0m lengthLock = 3m angleLock = 90 }
```

HXON validates the complete authored span, including any shared stretches.
The distance between the coordinates must round to the locked length in
millimetres. A length lock alone leaves the angle free.
