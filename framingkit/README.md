# Residential steel framing

See the [FreeCAD port audit and roadmap](FREECAD-PORT.md) for source coverage, missing workflows and reference captures.

FramingKit resolves the `lgs-90` wall contribution in an HXD assembly to
straight-wall components and CSV cut lengths. The architecture editor displays
selectable lipped channels from the same resolver. A door interrupts the bottom
track. Hosted openings generate jambs, headers and short studs, and windows
receive sills.

## Edit walls in Materia

Open [wall-workbench.hxd](examples/wall-workbench.hxd) and use **LGS** in the
BIM inspector or **Open LGS** on the plan ribbon’s **LGS** tab.

1. Choose wall `a2` in the inspector. For a batch, **Mark** each target.
   When there are marked walls, only those walls receive the edit.
2. Pick a stud profile and spacing, then use **Frame wall** or the numbered
   batch button. Conversion assigns a new bare steel core sized to the profile
   web. Existing finishes are not transferred. Other walls keep their original
   assembly. An already framed wall keeps its assembly.
3. Switch between **Architecture**, **Steel**, **Combined** and **Isolate**
   in the 3D viewport. Choose a wall from the list to reach a hidden host.
4. Edit **Spacing (mm)** in the selected wall’s properties. Select an
   intermediate stud and drag the dimension handle at its centre in the 3D
   view. The number gives the stud start from the wall start in millimetres.
   Travel follows the wall and snaps to a 25 mm grid. Orbit away from an
   end-on view if the handle is hidden.

   The steel updates during the drag. Release to commit one edit or press
   **Escape** to cancel. A red handle marks a rejected position. Releasing
   there restores the original layout. For an exact value, edit **Stud start
   (mm)** in the inspector. **Reset stud** returns it to automatic layout.
5. Follow a member’s connections to a fastener, inspect its diameter and grip,
   then use **Connected members** to select a part it joins.

Model edits support undo and redo. Save the HXD project to retain the layout.
Closing LGS restores the previous view and selection where available.

The built-in [LGS workbench](../app/src/plugins/LgsWorkbench.hx) implements
[ArchitectureWorkbench](../app/src/ArchitectureWorkbench.hx) per document.
Its ribbon, controls, properties and viewport filters run inside the editor.
External project UI workers keep their existing protocol.

## Wall systems and templates

Open [wall-systems.hxd](examples/wall-systems.hxd) and enable **LGS**.
Both walls share the interior system. Select **Standard** and change
**System spacing (mm)** to 450. The second wall retains its explicit
400 mm spacing. **Wall spacing (mm)** edits just the selected wall.
**Reset wall** clears its local system settings and restores inheritance.

- In a project without systems, **Add interior and exterior systems** adds
  gypsum and EPS examples. The command leaves the existing walls unchanged.
- Choose a system and use **Apply system** for one wall. **Mark** multiple
  walls and use **Apply to** for a single undoable batch. This replaces the
  target assemblies and clears local system settings. An edit that would
  overwrite a formula is rejected.
- To reuse a configured wall, enter a unique name and choose **Save system**.
  This creates a separate project assembly using the current values. Select
  **Apply system** to link walls, including the original if desired.
- Stud and track sections determine the gauge. The system also contains
  spacing, layers or a catalog sheathing assembly, rivet and connection
  settings, straps, bridging and blocking. Openings, individual stud moves,
  panel breaks, anchorage, bearing, exterior orientation and roof fitting
  stay with the wall.

A system is an HXD assembly with a `steelPreset`. The usual assembly ID
links each wall to its defaults. Edit the assembly in HXD to change shared
settings. Explicit wall values take precedence, even if they equal a schema
default. For example, the following assembly uses the 153 mm track with a
150 mm stud. The ID must be unique within the project.

```hxd
assembly "Exterior 153 / EPS" #c2 {
  steelAssembly = "ExteriorWithEPS60" steelCore = 153mm
  steelPreset = "C150S41" steelTrack = "U153S41" studSpacing = 450mm
}
```

## Run the examples

From the Materia root, generate a cut list or load the sample building:

```sh
haxeon/scripts/haxeon run --project framingkit/examples --quiet -- > wall-cut-list.csv
haxeon/scripts/haxeon run --project app --define archkit_editor -- --project="$PWD/framingkit/examples/wall.hxd"
haxeon/scripts/haxeon test --project framingkit
```

The sample uses FreeCAD's C+C system with C90S41 studs and tracks at 400 mm
centres. The parity fixture captures the generated member roles, profile IDs,
positions, orientations and cut lengths from FreeCAD-LightSteelFraming
`48e841d`, before and after a 200 mm window move. The cut list matches those
straight-wall records. The viewport shows the machined sections at resolved fixings.

The corner and tee fixture checks square-cut runs and a T branch that extends
through the lining to the connected steel core. The through frame stays
continuous. Connection hardware is outside these fixtures.

To recapture the FreeCAD data, use the FreeCAD-Distro checkout and its
`FreeCADCmd`. Run from the Materia root with `FREECAD_DISTRO` set to the
checkout path:

```sh
FRAMINGKIT_FIXTURE_OUTPUT="$PWD/framingkit/tests/fixtures/freecad-wall.json" \
QT_QPA_PLATFORM=offscreen "$FREECAD_DISTRO/FreeCAD/build/bin/FreeCADCmd" \
  -P "$FREECAD_DISTRO/Modules" \
  -c "import runpy; runpy.run_path('$PWD/framingkit/tests/fixtures/capture_freecad_wall.py', run_name='__main__')"
```

To exercise the editor transaction with the same fixture:

```sh
out=$(mktemp -d)
ARCHKIT_FRAMING_TEST_OUTPUT="$out/moved.hxd" REFERENCE_EDITOR_WORKSPACE="$out/workspace.json" \
  haxeon/scripts/haxeon run --project app/tests/archkit -- \
  --snapshot --project="$PWD/framingkit/examples/wall.hxd"
```

The junction capture gives FreeCAD square-cut corner runs and a T branch that
starts at a 140 mm finished host face. FreeCAD extends the branch 25 mm to
meet the 90 mm steel core. The through run stays continuous. The parity test
checks all member records in the starting and moved-branch models. To regenerate
the reference, use the capture command above with `capture_freecad_junctions.py`
and `freecad-junctions.json`.

To exercise the T-junction move through the editor, use the same smoke command
with `ARCHKIT_JUNCTION_TEST_OUTPUT` in place of
`ARCHKIT_FRAMING_TEST_OUTPUT` and open
`framingkit/tests/fixtures/junctions.hxd`.

## Machining schedule

```sh
haxeon/scripts/haxeon run --project framingkit/examples --quiet -- --machining > wall-machining.csv
```

The optional HXD path can be supplied alongside `--machining`. The CSV links
operations to the same member IDs as the cut list and includes member placement,
flip, and the applicable tool dimensions. Stations are in millimetres measured
along the profile from its local origin before orientation. The schedule keeps
FreeCAD's signed stations and includes a blank operation row for unmachined
members. The step and lead columns carry the FreeCAD profile measures for the
applicable lip notch or swage.

The straight-wall fixture compares the saved FreeCAD features for every member
at both window positions, including web and lip notches, flange dimples and
swages. This fixture generates no chamfers or service holes. The CSV describes the source model's operations and
does not generate controller commands.

In the architecture inspector, select a framed wall or one of its members
and choose **Show machining** to show machined window jambs, headers,
sills and members with authored service holes or chamfers. **Nominal framing** keeps the holes at installed fasteners and hides optional machining detail. Selecting a member
shows its cut length, orientation and operation stations. **Export machining
CSV** saves the same schedule generated by the CLI.

The geometry tests use FreeCAD's feature-enabled Part Design path to capture
machined solids. They compare bounds, volume, profile orientation and local
cross-section volumes before and after the window move. A separate authored
profile fixture tests a web service hole and two end chamfers. The separate specimen exercises those tools in isolation.

```sh
haxeon/scripts/haxeon test --project framingkit/geometry
```

To regenerate the detailed references, use the FreeCAD capture command above
with `FRAMINGKIT_DETAIL_OUTPUT` in place of `FRAMINGKIT_FIXTURE_OUTPUT`,
`capture_freecad_details.py`, and `freecad-details.json`.

### Reinforced steel openings

Select a door or window on a steel wall and enable **steelReinforced**
under **Steel framing**. In HXD set `steelReinforced = true` on the placed
opening. The option defaults to false. The [example](examples/reinforced.hxd)
has a door and a window on the same anchored wall.

Each jamb uses a full-height king stud (KL or KR) and a shorter jack
(JL or JR). Their webs touch. The jack bears against the lower header
channel (HS). The upper header (H) faces the other way and receives the
studs above the opening. The two channels meet web to web, 41 mm above
the rough opening. A raised sill uses a lower channel (SI) and a cap
(SC) with 4 mm clearance at each end. The lower channel passes the jack
studs at its notched ends. A floor-level opening has no sill.

The wall rivet, pitch, end and edge distances and installation side govern
the web rows. Look for `/fastener/opening/<id>/left`, `right`, `head`
and `sill` in the machining schedule. Row heads start on the positive
local X or Z sheet. The mate setting reverses them. Existing flange
fixings join the bearing channel to the jacks and the upper channel to
the studs above. The resolver rejects insufficient jamb or track clearance
and rows that cannot fit around machining features.

This is a proposed fabrication detail. Confirm bearing, fastener capacity,
tooling and required reinforcement with the engineer and fabricator.

### Rigid wall blocking

In **Steel bracing**, set `steelBlockHeight` to the underside of the first
channel web above the storey datum. Zero disables blocking. Set
`steelBlockSpacing` to zero for a single row or at least 100 mm to repeat
upwards. Rows stop 100 mm below the clear ceiling. The first row must
clear the floor by at least 100 mm. Both settings use whole millimetres.

The [blocking example](examples/wall-blocking.hxd) has rows at 1000 and
2500 mm. The lower row stops at the window jambs. The upper row fits the
cripple studs above the header. Each panel gets independent channels.
The perpendicular wall combines an external strap and internal blocking.

The proposed C60S30 channel has a 60 mm web, 30 mm flanges, 6 mm lips
and 1.5 mm gauge. It ends 5 mm short of each facing stud web. A 40 mm
wide L46×46×1.5 angle joins each end with two rivets of the selected
wall type. In local elevation the left angle sits above the channel web
and the right angle sits below. This staggers neighbouring fixings on
shared studs. At a panel seam the stud fixing passes through both webs
and must be installed after the panels meet. A terminating wall web
already attached to another host needs a separate detail.

In the cut list, `B1` identifies the first row and the following stud
mark identifies the bay. `CL` and `CR` suffixes identify its clips.
In `machining.csv`, `FOLD_CLIP` specifies the 90° sharp fold and nominal
90.5 mm blank. Clip stations run across the 40 mm width and bore X/Z
offsets are relative to the angle bounding box centre. The two
`CONNECTION_HOLE` operations share their IDs with the mating members.
The takeoff uses gross stock and IFC uses drilled solids. Check actual
bend allowances, rivet access, connection capacity and restraint demands
with the fabricator and engineer before manufacture.

### Wall straps and bridging

Open **Steel bracing** on a steel wall or partition. The
[bracing example](examples/wall-bracing.hxd) includes a cross on one wall
and a falling strap with horizontal bridging on a perpendicular wall.

| HXD setting | Default | Use |
| --- | --- | --- |
| `steelBrace` | `"none"` | Select `"rising"`, `"falling"` or `"cross"` from left to right in local elevation. |
| `steelBraceWidth` | `30mm` | Whole millimetres from 20 to 40. Allow at least twice the rivet edge distance. |
| `steelBraceGauge` | `1mm` | Strip thickness from 0.8 to 2 mm. |
| `steelBridgeHeight` | `0mm` | Horizontal strap centre above the storey datum. Zero disables it. |

The primary strap follows `steelFlangeSide`. A cross puts the falling strap
on the other face. Horizontal bridging can run alone or opposite a single
diagonal. A cross occupies both faces. The example uses one rivet through
each intersected stud flange, with the head outside the strap. Stud locations
set the spacing. The wall rivet choice and edge distance apply. Diagonal
end fixings are 150 mm from the floor and clear ceiling. The strip continues
one edge distance past each end fixing.

Use exposed faces on level, single-panel walls. The resolver rejects covered
faces, cut conflicts, missing end studs and strips crossing openings. Split
a wall into separate runs to brace independent panels. The bridging strip
is a flat tension detail. Use rigid blocking for the separate internal channel detail. Confirm force transfer, anchorage, access and hardware with
the engineer and fabricator.

The elevation marks each strip with its face and profile. In `machining.csv`,
`CUT_STRIP` gives the developed length, centreline start, signed rise and
run. The first end is the zero station. The paired `CONNECTION_HOLE` rows
share their fastener tag. Strip takeoffs use gross stock and IFC uses the
drilled solid volume.

### Steel wall fastening settings

Select a steel wall or partition in the editor and open **Steel fastening**.
The [four-way example](examples/fastening.hxd) shows all six HXD fields.

| Field | Default | Effect |
| --- | --- | --- |
| `steelRivet` | `"R48"` | Select R48 or R40 for resolved flange pairs and field rows. |
| `steelPitch` | `600mm` | Maximum centre spacing in a field row, at least twice the edge distance. |
| `steelEndDistance` | `100mm` | Inset of the first and last row holes from the common web ends, at least the edge distance. |
| `steelEdgeDistance` | `8mm` | Flange end, swage and chamfer margin from 8 to 20 mm. Field rows keep at least 12 mm clearance from obstructions. |
| `steelFlangeSide` | `"negative"` | Flush head on the negative or positive local Y face of the wall. |
| `steelRowSide` | `"owner"` | Put the row head on the owner or mate. Reversing the head swaps the front and back grip lengths. |

The terminating wall controls corner, tee and crossing rows. For an inline
splice the segment starting at the joint controls the row. For a panel
break the right end stud of the joint (the new panel) takes the head by
default. Each row uses one hardware selection for both members, including
when their gauges differ. Splits copy the settings. Joins require matching
values. Floor, roof and base connections retain their own specifications.

R48 models a 4.8 mm shank, 5.1 mm bore and 9 mm head with a 1.5 mm
projection. R40 models a 4 mm shank, 4.3 mm bore and 8 mm head with a
1.2 mm projection. Flush heads use the track recess described below.
These are proposed dimensions for coordination. Confirm hardware, tooling,
access and structural capacity before fabrication.

### Flange fixings

[FlangeConnections](src/FlangeConnections.hx) resolves an aligned pair of
`FLANGE_DIMPLE` operations on a level or inclined track and a stud, a lattice chord
and post, or a rim and joist. This includes horizontal opening headers and
sills. The two existing punches share a fastener ID derived from the host
and member IDs. Moving a pair without changing those IDs preserves its tag.
A cross marks the fixing on the elevation or plan.

The default uses one 4.8 mm rivet per clear pair on the low
transverse face (negative local Y for wall and truss elevations, underside
for solid-web floors). The opposite flange keeps its original punch.
The swage displaces the inner flange by three gauges. The modeled rivet
assembly includes a two-gauge spacer between sheets and a flush head
recessed half a gauge into the track. Grip includes both gauges and the
spacer. The design needs tooling and engineering review, especially for
thin steel, installation access, pull-through and required fastening on
the opposite flange.

In `machining.csv` filter by `fastener` to find both operations. Do not drill
a second hole at a flange dimple. The track row carries `seat_diameter_mm`
and `seat_depth_mm`. The bore axis points towards the outer face. The fixing
datum is on the inner surface of the track. For vertical studs the station
runs up from the stud base. The takeoff groups flush assemblies by grip
and spacer, separately from ordinary rivets. Each assembly is one
`IfcMechanicalFastener` under its framing host.

The resolver checks matching members, centre alignment, swage coverage,
end and chamfer margins (8 mm by default), and 12 mm between neighbouring dimple
centres. Pairs without clearance appear as
`UNRESOLVED_FLANGE` in the audit. An invalid or missing scheduled rivet
cannot contribute a hardware path. Use the
[roof-to-foundation fixture](examples/roof-to-foundation.hxd) to check a
building with explicit hardware from roof cassettes through walls and
floor joists to concrete.

## Authored service runs and end chamfers

Add a `steelMachining` block inside a framed `partition` or `wall`:

```hxd
steelMachining "Service and end cuts" #e2 {
  studServiceRun "Horizontal service route" #e21 {
    from = 3450mm to = 5100mm elevation = 1400mm
  }
  trackServiceRun "Header service crossing" #e22 {
    along = 4300mm from = 2105mm to = 2120mm
  }
  endChamfer "Top track ends" #e23 {
    member = "top-track" end = "both"
  }
}
```

Measure along the normalized west-to-east or south-to-north wall baseline.
Elevations are relative to the storey base. A stud run crosses a range of
studs at one elevation. A track run crosses a range of elevations at one
horizontal station. The C90S41 preset uses FreeCAD's 120 mm service hole and
45° chamfer tool. `end` accepts `start`, `end` or `both`, measured in the
profile's local station direction. Use the member ID shown in the cut list.
The far-end station follows the member's current cut length.

```sh
haxeon/scripts/haxeon run --project framingkit/examples --quiet -- \
  --machining "$PWD/framingkit/examples/authored-machining.hxd" > authored-machining.csv
```

The authored-wall reference captures the original wall, the moved window and
the extended wall. Its feature-enabled FreeCAD capture uses individual Part
Design feature pockets for members whose machining outlines overlap in a
shared sketch. To recapture, use the FreeCAD command above with
`FRAMINGKIT_AUTHORED_OUTPUT`, `capture_freecad_authored.py` and
`freecad-authored.json`.

For the editor smoke check, set `ARCHKIT_AUTHORED_FRAMING_TEST_OUTPUT` to a
temporary output HXD file and open `framingkit/examples/authored-machining.hxd`
with the same editor test command.

## Wall-system presets

Choose **Stud profile** and **Track profile** on an authored steel wall.
The [section example](examples/sections.hxd) shows the additional profiles.
The `lgs-90` provider accepts these `steelPreset` values on a partition or wall.

| Stud | Web × flange × lip (mm) | Thickness (mm) |
| --- | --- | --- |
| C90S41 | 90 × 41 × 8 | 1.5 |
| C90S41-0.838 | 90 × 41 × 8 | 0.8382 |
| C150S41 | 150 × 41 × 8 | 0.8382 |
| C200S70-2.0 | 200 × 70 × 20 | 2 |
| C250S75-2.5 | 250 × 75 × 20 | 2.5 |
| C250S75-3.0 | 250 × 75 × 20 | 3 |

Matching C tracks and 400 mm stud spacing are the defaults. Legacy walls
default to C90S41. An explicit steel core selects the first matching depth.
For a 153 mm core, Materia pairs C150S41 with unlipped U153S41 tracks
(153 × 41 × 0.8382 mm). On a legacy assembly at least 153 mm thick, set
`steelPreset = "C150S41"` and `steelTrack = "U153S41"` to select this pairing.
At these joints the stud fits inside the track with 0.6618 mm clearance per
side. Flange holes remain paired and the lip notch and stud swage are omitted.
This pairing extends the FreeCAD C+C layout. Machine tooling and structural
capacity require separate validation. [SteelKit](../steelkit/README.md)
documents section properties and stock mass.

See
[`wide-machining.hxd`](examples/wide-machining.hxd) for the 150 mm variant of
the authored machining example. To regenerate its FreeCAD reference, use the
authored capture command with `FRAMINGKIT_PROFILE=C150S41` and set
`FRAMINGKIT_AUTHORED_OUTPUT` to `freecad-authored-c150.json`.

## Layered steel walls

Choose the assembly in the inspector on a wall that uses a steel catalog
assembly, or set `steelAssembly` in HXD. Layers below run from the steel out.
All dimensions are in mm.

| Assembly | Interior | Cavity | Exterior |
| --- | --- | --- | --- |
| `InteriorGypsumBothSides` | 12.5 gypsum | — | 12.5 gypsum |
| `InteriorGypsumBothSidesWithRockWool80` | 12.5 gypsum | 80 rock wool | 12.5 gypsum |
| `InteriorDoubleGypsumBothSides` | 2 × 12.5 gypsum | — | 2 × 12.5 gypsum |
| `ExteriorWithEPS60` | 12.5 gypsum | — | 12 MGO, 60 EPS, 12 MGO |
| `ExteriorWithEPS60AndVaporBarrier` | 0.2 polyethylene, 12.5 gypsum | — | 12 MGO, 60 EPS, 12 MGO |
| `ExteriorWithCavityRockWool80` | 12.5 gypsum | 80 rock wool | 12 MGO |
| `ExteriorWithCavityRockWool80AndVaporBarrier` | 0.2 polyethylene, 12.5 gypsum | 80 rock wool | 12 MGO |

The [catalog example](examples/wall-catalog.hxd) shows the five additional
assemblies with identical windows. Rock wool is centred in the stud depth.
It adds no wall thickness. Installed batts use the clear rectangular spaces
between member envelopes, including blocking and its clips. Maximum cut size
is 600 × 2400 mm. This conservative estimate excludes space inside the
channels. Polyethylene follows interior face cuts and contributes 0.2 mm
to the finish. Its area excludes openings and makes no allowance for laps,
tape or waste. Double gypsum uses two separate boards at each opening reveal.

The catalog supplies the framing contribution and the layers. Its core defaults
to 90 mm. Set `steelCore = 150mm` for C150S41. The finished faces are measured
from the core baseline. A room-boundary wall uses the side away from its owner
as the exterior. On standalone walls, `steelExterior` defaults to `"positive"`
and can be set to `"negative"`. Positive is the left of the normalized wall
baseline.

The editor shows the face panels and the door and window liners. **Show
machining** hides the sheathing on the selected wall to expose its steel. The
finished opening dimensions stay as authored while the rough opening grows
by the thickness of the liner. Check the connection audit for
`UNRESOLVED_FLANGE` at lined door headers. For example, with 12.5 mm gypsum
and a 0.8382 mm C150 stud, the upper cripple punch lies only 6.32 mm from
the end. The default 8 mm edge rule leaves the fixing unverified on both
C150 and U153 headers.

Use **Export material takeoff** or run the FramingKit example with
`--takeoff` to get installed piece counts, steel cut lengths, and net board
and insulation area and volume by wall. The takeoff excludes stock waste,
fasteners, and machining deductions. See the [wall assemblies example](examples/wall-assemblies.hxd).

Catalog walls receive end caps at free ends. At a convex corner between two
EPS walls, the horizontal wall owns the exterior wrap in ArchKit's square-cut
junction layout. Its inner MGO, EPS, and outer MGO each produce a return and
a face strip. Those strips replace the corresponding field panels. Interior
gypsum and the terminating wall keep their butt joints. At tees and crossings, each steel branch cuts a
full-height slot the width of its core in the host lining on its side.
Moving the branch relocates that slot and recalculates the takeoff.

See the [end and junction example](examples/wall-returns.hxd). Automatic wraps
cover the two EPS walls at convex orthogonal corners.

The parity fixture captures FreeCAD's rectangular panel layout and opening
liners for all seven assemblies. It includes window and wall edits for the
original two. The comparison checks steel members, board and membrane bounds,
and liner geometry. FreeCAD spans the gross cavity minus openings, so rock
wool is tested separately against the clear framing bays in Materia.
To regenerate the fixture, use the FreeCAD capture
command above with `capture_freecad_assemblies.py`,
`FRAMINGKIT_ASSEMBLY_OUTPUT`, and `freecad-assemblies.json`.

The junction fixture uses FreeCAD's generated cap, wrap, and field panel solids
for both exterior orientations, and its exterior tee cutout before and after a
branch move. Its capture uses `capture_freecad_returns.py`,
`FRAMINGKIT_RETURNS_OUTPUT`, and `freecad-returns.json`.

## IFC export

Run the ArchKit IFC command from the Materia root with a catalog-wall HXD
building and an output path:

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- \
  framingkit/examples/wall-assemblies.hxd wall-assemblies.ifc
```

Steel walls export as `IfcWall` parents with individually placed
`IfcMember` and `IfcBuildingElementPart` children. The parent hosts the
existing IFC door and window openings. Sheathing, insulation, liners, caps,
and corner returns have their own solids and material associations. Tee
notches are reflected in the exterior panel layout. The part tag identifies
its Materia wall and component, and retained components keep the same IFC
GlobalId across edits.

Steel members carry their profile, gauge, cut length and net CAD volume. A
member with scheduled operations exports as a closed IFC tessellation of the
same solid used by the editor. The tessellation uses a 0.01 mm linear
deflection, and the net volume comes from the CAD solid. Members without
cuts use swept channels. Equivalent machined members share their geometric
representation. The machining CSV provides the operation records for
fabrication. Boards and insulation carry thickness, net installed area and
volume. Ordinary walls use one wall solid.

Expand the wall's decomposition in FreeCAD NativeIFC to inspect the individual
parts. The [FreeCAD verifier](../archkit/ifc/tests/fixtures/verify_layered_ifc_freecad.py)
checks the assembly and junction examples before and after a window or tee
move. Point `LAYERED_IFC_DIR` at the four exports named
`lgs-wall-assemblies.ifc`, `lgs-wall-assemblies-moved.ifc`,
`lgs-wall-returns.ifc`, and `lgs-wall-returns-moved.ifc`. If needed, set
`IFC_PYTHON_PATH` to an IfcOpenShell installation compatible with FreeCAD's
Python. The moved cases put both windows at 3800 mm and the tee branch at
2400 mm, respectively.

The [machined IFC verifier](../archkit/ifc/tests/fixtures/verify_machined_ifc_freecad.py)
compares the imported jamb, header and top track against the FreeCAD profile
captures. Export the authored machining example as
`machined-ifc-original.ifc`, move the window to 3800 mm for
`machined-ifc-moved.ifc`, then extend the wall to 6400 mm for
`machined-ifc-resized.ifc`. Put the three exports in `MACHINED_IFC_DIR`.

## Fabrication issue

Run the ArchKit exporter with `--fabrication` to issue all the steel walls
in one HXD building. Use Haxeon and uv, as with DrawingKit's PDF export.

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication \
  "$PWD/framingkit/examples/authored-machining.hxd" "$PWD/window-wall.zip"
```

The ZIP includes A3 landscape elevations, the cut list, the machining
schedule, the material takeoff, and machined IFC. Every file comes from the
same loaded building. Each elevation shows the member marks, finished opening
dimensions, overall steel dimensions, and operation locations. For exact cut
stations, sizes, and reversal, use the machining schedule.

Marks are scoped to a wall. Pair the wall ID with the mark when reading across
drawings. The two steel CSVs both include the `mark` column, and IFC writes
the same mark in `Pset_MateriaPart.Mark`. Retained member IDs keep their
marks through edits. The existing member IDs remain available on the CSVs
and in the IFC part tags. A through wall's elevation also identifies its tee
branch and station.

The [issue verifier](../archkit/ifc/tests/fixtures/verify_fabrication_issue.py)
uses IfcOpenShell to compare the packaged schedules with IFC and optionally
check stable marks between two issues.

## Steel at corners and tees

Steel and finished faces use separate junction extents. At a square-cut corner
the continuing and terminating steel runs meet the adjoining steel core face,
including when the connected run uses a layer-based LGS assembly. A terminating
tee branch extends through the host's finish to the face of the host profile,
using the selected core depth. The same runs drive the cut list, connection
machining and IFC.

The [junction framing example](examples/junction-framing.hxd) pairs a catalog
EPS wall with a lined C90 corner return and shows C90 tee branches approaching
a C150 wall from both sides. The FreeCAD fixture checks every member position,
length, profile, flip and machining station before and after the return and
branch move. Its corner is authored as two square cuts at the core faces.
FreeCAD resolves the tee extensions from the finished faces. To regenerate it,
use the FreeCAD capture command with `capture_freecad_steel_junctions.py`,
`FRAMINGKIT_FIXTURE_OUTPUT`, and `freecad-steel-junctions.json`.

## Corner, tee and crossing rivets

[WallConnections](src/WallConnections.hx) connects two perpendicular steel
walls wherever a branch meets a host at a corner, tee or crossing. The end web of
the terminating wall meets a flange on a full-height stud in the host.
At a tee, the resolved assembly reuses a suitable host stud or adds
`tee/<branch>` with its own top and bottom track fixings. A single panel
generated outside the assembly retains its original framing layout.

The field joint uses the [panel seam](#authored-panel-breaks) row spacing
and clearances below. The rivet grip uses the actual gauge of each wall.
The terminating wall owns the rivet, its IFC identity and its takeoff.
Match the `<branch>/fastener/tee/<host>/<index>` or
`<return>/fastener/corner/<host>/<index>` tag to two `CONNECTION_HOLE`
rows in different walls. On each stud, measure station upward from its
base. The end web uses local X along the branch, and the receiving flange
uses local Y across the host. Chevrons mark both sides on the elevations.

If the steel faces do not meet, backing cannot fit, or a full row is
obstructed, the audit reports `WALL_JOINT`. Only matched hardware links
the two walls. The connectivity audit does not establish structural capacity.
Review spacing, installation access and load transfer before fabrication.

See [anchored corner and tee](examples/junction-foundation.hxd) and
[mixed wall gauges](examples/junction-framing.hxd).

### Split hosts and four-way crossings

At a split tee the two collinear runs meet web to web. The segment starting
at the junction owns the splice rivets, with IDs of the form
`<owner>/fastener/splice/<peer>/<index>`. Both stud bores use local X.
The incoming branch connects to both host flanges in separate rows. When
a single wall has a `panelBreak` exactly at the branch, its panel seam
provides the splice and the branch rows identify the two panel end studs.

For a crossing, draw four walls ending at one point or two branches
ending on opposite sides of one continuous wall. The continuous wall
owns the centre. If all four walls end there, the horizontal pair owns
the centre. Two uninterrupted walls intersecting inside their spans
remain invalid. Split at least one of them at the intersection.

Each branch owns one `cross` row per host segment. A continuous host can
share one backing stud between opposite branches. The [four-way example](examples/four-way.hxd)
has four branch rows and one splice row, each with six rivets. The shop
schedule records two holes per rivet. Splitting a wall in the editor
copies its steel base, preset, exterior side and roof fitting expressions
to the new segment.

## Authored panel breaks

Add a `panelBreak` child to a steel partition or wall to split its framing
into two shop panels. Its `along` dimension is measured from the normalized
wall start, like an opening.

```hxd
panelBreak "Second panel" #c1 { along = 3900mm }
```

The left panel is identified by the wall ID plus `/start`. The right panel
uses the authored break ID. Top and bottom tracks split at
the break, and each panel gets its own end stud and connection machining.
A break needs room for the end studs and the framing around any opening.
The division applies to the steel frame. Sheathing follows the wall assembly.

Retained members use the same component IDs. The new end studs and right-hand
track segments use IDs derived from the break ID, so moving a break preserves
their marks and IFC IDs. Generated studs that disappear or are introduced as
spacing is recalculated follow the usual slot identities.

[PanelConnections](src/PanelConnections.hx) joins the touching end-stud
webs with one vertical row of rivets through paired holes.
The default row starts and ends 100 mm from the common web ends, using
the short point for inclined heads. Intermediate holes start at equal
spacing up to 600 mm. They can shift by up to 100 mm in 5 mm steps to
leave 12 mm from the edge of a service opening, swage or chamfer. If the
row cannot fit, no partial row is issued and the audit reports
`PANEL_JOINT`. Confirm the pitch, end distances, grip, access and joint
capacity with the fabricator and structural engineer before use.

Each rivet has a stable `<wall>/fastener/panel/<break>/<index>` ID, numbered
from the bottom. The two `CONNECTION_HOLE` rows share that ID. Measure
`station_mm` from each stud base and `bore_x_mm` from its centre to the
contact face. Local X runs along the wall, so the axis is (1, 0, 0) in
`axis_x`, `axis_y`, `axis_z`, including for a wall running along world Y.
Horizontal bars mark these joints on the elevation. The takeoff counts
each installed rivet once. See [the supported panel example](examples/roof-panels.hxd)
for two divided bearing walls on a steel floor anchored to concrete.

The drawing shows the break and both panel IDs. The steel CSVs have a
`panel` column, and IFC writes the same ID in `Pset_MateriaPart.Panel`.
One resolved framing result supplies the entire fabrication ZIP. Try the
[panel break example](examples/panel-break.hxd) with the fabrication export
command above.

## Authored backing studs

Add a `backingStud` child to a steel partition or wall to place a full-height
stud in a clear bay.

```hxd
backingStud "Window backing stud" #d1 { along = 2510mm facing = "start" }
```

`along` measures to the low-station edge of the stud from the normalized
wall start. `facing` sets the open side of the channel to `start` or `end`
and defaults to `end`. The stud belongs to the panel containing its section.
It needs clear space from openings, other studs, and the panel boundary.
Generated stud spacing stays as laid out.

The authored ID drives the member ID and mark (`backing/d1` and `BS-D1` here).
Moving the backing stud keeps that identity and updates the track machining
and the exported geometry. The [backing stud example](examples/backing-stud.hxd)
adds the stud beside a window in a two-panel wall.

## Generated stud overrides

Use `moveStud` or `suppressStud` on a full-height intermediate stud.
Copy the member ID and bay end from the framing inspector or the `member`
and `bay_end` columns in the steel schedules.

```hxd
moveStud "Stud shifted for a service route" #d1 {
  member = "end-start/stud/1"
  bayEnd = "b1/jamb-start"
  along = 500mm
}
suppressStud "Clear space in the bay" #d2 {
  member = "end-start/stud/2"
  bayEnd = "b1/jamb-start"
}
```

A moved stud retains its facing, mark, and IFC ID. It needs clearance from
openings and other studs and must stay in its panel. A suppressed stud and
its connection machining are omitted from the resolved wall. The other
generated stud stations are preserved.

The bay end guards against reusing a member ID in a different bay after an
opening or panel edit. A stale override needs a current member ID and bay
end before the layout can resolve again. Jambs, end studs and cripples follow
the automatic framing rules. See the [override example](examples/stud-overrides.hxd).

## Mono-pitch roof heads

Set `steelRoofHead = true` on an exterior steel `wall` where a planar
mono-pitch roof slopes along the wall. The top tracks follow the underside
and the stud heads are cut to fit below the track web. Window headers,
sills, and lower cripples stay level. Panel breaks split the inclined track,
and moved or backing studs use the roof height at their new station.

The machining CSV reports signed `track_angle_deg` and `head_angle_deg`.
Angles rise toward increasing wall stations. Track length is measured
along the top web between plumb end cuts. Stud length is measured to
the long point. The fabrication elevation shows the cuts, and the IFC
includes the fitted solids plus the angles in `Pset_MateriaPart`.

For an inclined track the station datum is the web at the left plumb cut.
The punch lies halfway down the flange at the stud centreline. Projecting
that point along the track accounts for the offset from the web. The lip
notch uses the full flange depth, so its start can be negative relative to
the web datum on a rising track. The stud swage extends from the lower
corner of the track lip to the long point of the stud. Check the signed
stations and angled end cuts against the machine setup before production.

See the [sloped wall example](examples/sloped-wall.hxd). For a catalog wall,
the face sheets follow the roof underside and the cavity pieces stop below
the top track. The [insulated gable](examples/gable-wool.hxd) shows a ridge,
a moved stud and a lined window. IFC and takeoff use the same clipped areas.

## Gable roof heads

The same `steelRoofHead` option fits an exterior steel wall that runs
across a regular gable. At the ridge, the top track splits into two
plumb-ended pieces and a stud supports each side. Where a window or
door spans the ridge, cripples above the header support the two tracks.
An authored panel break at the ridge shares the same track cut and uses
the panel end studs. Leave clearance between the ridge and nearby jambs
or offset panel breaks.

The [gable wall example](examples/gable-wall.hxd) combines a window
under the ridge with a separate panel break and a moved stud.

## Solid-web floor framing

Open [floor.hxd](examples/floor.hxd) in Materia. On a level without a solid
slab or slab assembly, choose `floorProfile` (`C90S41`, `C90S41-0.838` or `C150S41`) and
`joistSpacing` (default 600 mm). An empty profile disables framing.
Selecting a joist exposes its cut length, mark, connection operations and
the level settings. Editing these settings affects every space on the level.

Each rectangular space part gets its own frame below the level datum.
Set `joistAxis` to `"x"` or `"y"` (default). The profile sets the
depth. Joist swages start at the ends and dimple centres align with the
rim dimples. Stations are measured from the cut origin of each member.

Add openings and support lines to the level in absolute plan coordinates.
See [floor-opening.hxd](examples/floor-opening.hxd) and
[floor-support.hxd](examples/floor-support.hxd).

```hxd
floorVoid "Stair opening" #d1 { x = 1450mm y = 1700mm width = 1800mm depth = 1200mm }
floorSupport "Bearing" #e1 { x = 3800mm }
```

This example assumes X-span joists. Use a constant `y` for Y spans.
A support line splits every bay it crosses on the level. Each opening
must fit one existing bay before support lines are applied. The two sides
parallel to the span keep full-length trimmers. Shorter bays terminate at
opening headers. Stair cuts also retain the upper floor steel profile.
Lattice floors keep their own fixed orientation and layout.

The model pairs touching joist or rim webs across adjacent bays of the
same frame. Each joint has two drilled holes per rivet, with rivets at
most 600 mm apart. A line marks intended bearing. It does not create a
beam or a hanger. Check the attachment to the building, member capacity
and bearing independently.

The shop views use local coordinates with joists running up the page.
When a frame spans X or has an opening, cut and machining CSVs add
`joist_axis` and `frame_detail` for orientation and opening roles.
The `wall` column identifies the host, e.g. `slab-a1`. The plan appears in
`elevations.pdf`. The takeoff includes both joists and rims. IFC groups
the machined members under an IfcSlab without a second solid slab body.

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication framingkit/examples/floor.hxd floor.zip
ARCHKIT_FLOOR_TEST_OUTPUT=/tmp/floor-edited.hxd haxeon/scripts/haxeon run --project app/tests/archkit -- --snapshot --project="$PWD/framingkit/examples/floor.hxd"
```

## Floor bearings and ceiling suspension

Add a `frameFixing` to the level containing the supported bay. Use its
exact bay ID in `frame`. The start rim sits at the low end of the joist
span and the end rim at the high end. For example, on an X-span ceiling
the start rim is on the west side. Split lines alone create no attachments.

```hxd
frameFixing "West rods" #d1 {
  frame = "c1" rim = "start" mode = "hanger" target = "slab-a2"
}
```

| Mode | Supported edge | Target |
| --- | --- | --- |
| `wall` | Floor bottom flange | Parallel LGS wall top track at the same elevation, with paired holes and rivets |
| `concreteBeam` | Floor bottom flange | Beam ID. This explicitly specifies concrete for the drilled beam and embedded anchors |
| `dowelledBeam` | Floor bottom flange | Concrete beam ID. Both ends connect to concrete columns with direct pad footings |
| `hanger` | Ceiling top flange | Overhead solid-web floor bay ID. Rods run vertically to the lower joist flanges |

Use one fixing per rim. The resolver divides each edge into nominal 600 mm
zones with at least two positions per edge and searches inside each zone
for clear steel. An incompatible target or an obstructed zone rejects the
edit. The hanger layout needs aligned overhead joists. Moving the ceiling
changes the rod length. The model uses simplified cylindrical nuts and
washers. Hardware dimensions are modeling defaults pending engineering
review and manufacturer qualification.

Open [frame-bearings.hxd](examples/frame-bearings.hxd) for a ceiling
suspended from a deck on two anchored steel walls. The shop plans mark
the fixings. `anchors.csv` lists the target, contact coordinates, bore
and grip. `connection-audit.csv` follows each verified hardware path.
Removing the wall anchors breaks the path through the deck and ceiling.
[beam-bearings.hxd](examples/beam-bearings.hxd) demonstrates the other
bearing type. A drilled beam leaves `BEAM_SUPPORT` and foundation path
checks open because its column joints have no modeled fasteners.
A connected path establishes geometric connectivity only. Check loads,
capacity, deflection, stability and substrate suitability separately.

### Concrete beam ends and column bases

Open [beam-to-pad.hxd](examples/beam-to-pad.hxd) for the same deck with
explicit concrete joints. Enable `padFootings = true` on the ground level
or `pad = "yes"` on each participating column. Use this fixing on the
deck level and provide a second fixing for the opposite rim.

```hxd
frameFixing "West" #f1 {
  frame = "slab-a2" rim = "start" target = "b1" mode = "dowelledBeam"
}
```

The example has four horizontal dowels per beam end and four vertical
dowels per column base. Shared columns receive one base pattern. Each
modeled 16 × 200 mm dowel occupies two 20 mm sockets drilled 110 mm into
the adjacent solids. The two bodies must meet at the joint. A pedestal
can receive the dowels if its retained concrete is deep enough. A slab
between a column and pad, an insufficient edge margin or a conflicting
drill pattern prevents generation.

The fabrication package includes a joint section and coordinates in
`elevations.pdf`, both endpoints and the drill axis in `dowels.csv`,
hardware counts in `material-takeoff.csv` and individual IFC dowels.
The connection audit lists each beam end and pad separately. A member
route shows one path after both beam ends pass. The original
`concreteBeam` mode still reports the column and pad interfaces for review.

These dimensions illustrate geometry. The model omits grout, bond,
reinforcement and installation sequencing. An engineer must verify the
joint design and foundation capacity before construction.

## Flat ceiling framing

Open [ceiling.hxd](examples/ceiling.hxd) and select a joist or lining board
to edit the ceiling in the inspector. To create a ceiling, add a block to
its level in HXD. This example follows the footprint of space or room #a1.

```hxd
ceiling "Studio ceiling" #c1 {
  source = "a1" elevation = 2700mm
  profile = "C90S41" spacing = 600mm
  lining = "gypsum" direction = "y" insulation = 80mm
}
```

- `source` takes a room, space or slab ID on this level. Use `"slab-a1"` for
  the slab belonging to footprint part #a1. For an explicit rectangular zone,
  omit `source` and set `x`, `y`, `width` and `depth`.
- `elevation` measures from the storey datum to the steel underside. The
  lining hangs below it. The steel must fit below the clear height.
- `profile` uses the solid-web floor catalog. `joistAxis` selects X or Y independently of lining direction. `spacing`
  defaults to 600 mm. `direction` selects the long axis of 1200 × 2400 mm
  lining stock. Choose `gypsum` (12.5 mm), `mgo` (12 mm) or `none`.
  Positive `insulation` fits rock wool between members in pieces up to
  600 × 2400 mm, centred in the steel depth.
- Add a `ceilingVoid` with `x`, `y`, `width` and `depth` to clip an opening.
  A `ceilingSupport` uses `y` for Y spans or `x` for X spans. See
  [ceiling-opening.hxd](examples/ceiling-opening.hxd).
  Coordinates are absolute plan millimetres. See [ceiling-zones.hxd](examples/ceiling-zones.hxd).
  Each remaining rectangle gets a separate perimeter frame. A fragment
  too narrow for joists or machining clearance rejects the edit.

The connection audit checks joist-to-rim and inter-bay rivets. A support line describes
an intended bearing location. The audit reports `CEILING_SUPPORT` until
both rims have verified suspension hardware. Lining quantities are installed area and
volume, excluding offcut waste and attachment hardware.

The fabrication ZIP includes a plan for each bay, cuts, machining, audit,
takeoff and IFC. The first bay uses the source block ID. Additional bays
use `-bay-2` and subsequent suffixes in layout order. IFC exports each bay
as an IfcCovering of type CEILING with its members, fasteners, insulation
and lining underneath the storey.

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication framingkit/examples/ceiling.hxd ceiling.zip
ARCHKIT_CEILING_OUTPUT=/tmp/ceiling-edited.hxd haxeon/scripts/haxeon run --project app/tests/archkit -- --snapshot --project="$PWD/framingkit/examples/ceiling.hxd"
```

## Lattice floors

Open [lattice.hxd](examples/lattice.hxd). Select a brace and change the
level's `latticePattern` to `PRATT` (descending), `HOWE` (rising) or
`WARREN` (alternating, rising first). The empty value restores solid-web
joists. The pattern applies to each rectangular part of the level.

Lattice chords run along X. `joistSpacing` repeats the trusses across Y
with the final web flush to the far edge. `braceSpacing` controls the bays
along X. `latticeDepth` sets the outside chord depth below the level datum.
The example uses three rows, each with five posts, two chords and four
diagonals. Each row has its own member IDs and shop marks.

The plan labels row offsets from the low Y edge. The typical elevation
shows chord depth and clearance. As in the FreeCAD reference, the diagonal
flanges can extend below the lower chord by more than 14 mm. The level
depth uses the chord envelope. Check the additional clearance separately.
The FreeCAD comparison covers the original members and chamfers. Materia
adds a swage and a single 4.8 mm rivet through 5.1 mm holes at each clear
brace end in the resolved floor and roof schedules. The swage moves each
flange inward one gauge. Rivets pass through the low-Y flange and the
adjoining chord. Check `BRACE_END` findings for ends without a clear seat.

The brace station runs along its diagonal web. For a brace hole,
`bore_y_mm` is measured across the web from its centre and `bore_z_mm`
along the flange from mid-height, positive towards the lip. The hole
axis follows host Y. The matching chord uses the host axes. The elevation
marks the fixing centres and the takeoff counts each rivet once.

Each roof cassette seeks two 30 mm wide flat straps under the lower
chords. The position search excludes projecting brace tips, post dimples,
seats and uplift ties. Each strap spans the outer edges of the rows,
including overhang rows, with one rivet through each lower web. The
`CUT_STRIP` length is the dimension along X and `strip_width_mm` gives
the developed span along Y. Check `STRAP_COVERAGE` for omitted straps.
Floor trusses remain separate rows. No transverse floor straps are assumed.

These details describe a proposed joint layout. Verify the swage tooling,
fastener selection, access, edge distances, bearing and structural capacity
before fabrication.

When a lattice is present the machining CSV adds the web centre Y offset
and signed brace run and rise. X and Z are the web start for diagonals.
The takeoff adds the profile SKU and gross stock mass in kg. This uses the
developed strip width (web plus both flanges and lips), gauge, cut length
and steel density of 7850 kg/m³ before machining. IFC exports the machined
solids and their net volumes.

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication framingkit/examples/lattice.hxd lattice.zip
ARCHKIT_LATTICE_TEST_OUTPUT=/tmp/lattice-edited.hxd haxeon/scripts/haxeon run --project app/tests/archkit -- --snapshot --project="$PWD/framingkit/examples/lattice.hxd"
```

## Rectangular gable roof cassettes

Open [cassettes.hxd](examples/cassettes.hxd) and select the roof or one
of its derived parts. Set `cassettePattern` to `WARREN`, `PRATT` or `HOWE`
on a rectangular gable with an explicit thickness and no roof assembly.
An empty string restores the ordinary roof. Set `cassetteSpacing` for the
joist rows (default 600 mm). The ridge can run along X or Y. The pitch
is a percentage. Both faces use C90S41 profiles and a 600 mm brace pitch.

Each roof face has its own axes. X follows the eave, Y runs up the slope
and Z is the outward normal. The origin lies at the top of the nominal
roof at the start of the eave. As in the FreeCAD capture, the joists
extend one nominal thickness down the normal. This differs from the
vertical thickness used by the underlying roof envelope. Tapered EPS
starts at 20 mm, increases 15 mm per metre up the slope and stops at least
10 mm short of the ridge. Panel limits are 1200 mm across and 2400 mm up the slope.

The fabrication ZIP includes a developed plan and typical joist elevation
for each cassette. The `wall` field in the steel schedules identifies the
cassette, e.g. `c1/cassette/1`. Its machining coordinates are local to the
joist base plane. The additional `cassettes.csv` lists each face's origin,
axes, ridge neighbor and EPS cuts. The edge order is X min, X max, Y min,
Y max. The material takeoff includes steel stock and tapered EPS volumes.
IFC groups the machined members and insulation under the host roof.

### Ridge connection

The FreeCAD reference leaves the final joists flush with the peak.
Their bottom chords overlap. Materia keeps the eave and intermediate
pitch stations where they fit and moves the final joist down the slope.
For slope angle θ and depth D, the setback allows for a 19 mm projection
below the C90S41 chord and a 2 mm horizontal clearance on each side.
It uses (D + 19) tan θ + 2 / cos θ in millimetres, with a minimum to fit
the folded track and the centre plate. EPS keeps a separate 10 mm minimum
setback along the slope and at least 2 mm horizontal clearance per side.

Each face adds two pieces running parallel to the ridge. RT is a folded
steel track with a 41 mm leg against the upper chord. RC is a plumb
41 mm closure plate meeting the opposite plate on the centre plane.
Both use 1.5 mm steel. The uphill edge of RT folds down against RC at
an inside angle of 90° minus the roof angle. The opposite RT leg has a
90° fold. RC retains a bevel at its top edge. The ends stay square.
The cut list and machining CSV give nominal strip widths, bevels and the
pitch-dependent inside angle for FOLD_FLANGE operations.
The takeoff reports nominal stock mass and net modelled volume separately.

The IFC export checks placed OCCT solids across the two cassettes and
each ridge piece against the other components, including EPS. It rejects
positive-volume overlap above 0.000001 mm³. Touching faces are expected.
This check excludes contacts internal to one cassette's joists and EPS.

**Design review required.** The interface uses ideal sharp folds. Verify
bend radii and allowances, connections, fasteners, tolerances, load capacity
and bearing before fabrication. Roof openings, hips, valleys, sheathing and
support selection remain outside this example.

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication framingkit/examples/cassettes.hxd roof.zip
ARCHKIT_CASSETTE_TEST_OUTPUT=/tmp/cassettes-edited.hxd haxeon/scripts/haxeon run --project app/tests/archkit -- --snapshot --project="$PWD/framingkit/examples/cassettes.hxd"
```

### Eave bearings on steel walls

Open `framingkit/examples/eaves.hxd` for two C90 walls supporting a gable
cassette pair. Building-aware resolution finds exterior LGS walls parallel
to each eave on the roof storey. The outside face must line up with the
roof edge less the overhang. Freestanding, interior and rake walls do not
generate seats. A roof without a matching wall keeps its original datum.
Use `ResolvedFraming` or `RoofCassette.resolve(roof, building)` for the
installed geometry. Passing only the roof returns the uninstalled pair.

A match lifts both cassette faces by (depth + 25 mm) / cos(pitch angle)
minus depth, maintaining the ridge seam and leaving 25 mm normal clearance
at the support perimeter. The architectural roof reference remains unchanged.
The first bearing row follows the track centre where possible and stops at
the eave for short overhangs. Extra rows cover tails longer than one spacing.

ES seats have a 40 × 40 mm horizontal foot and a sloping upper leg against
the lower chord. The model uses sharp folds in 1.5 mm steel. The upper leg
has a 130 mm horizontal reach limit. Seat stations use the clear part of
each lattice bay within the trimmed wall run. Short bays can be skipped.
Resolution rejects a matched wall with no clear seat. The wall ID appears
in the seat mark, inspector and bay_end field. FOLD_SEAT refers to the
angles and dimensions on the eave section. The cassette report includes
lift and bearing row offset. IFC export checks each seat and the supporting
wall top tracks against the cassette solids.

These are proposed connection details. Automatic matching does not establish
a load path or validate wall capacity, seat spacing, uplift resistance,
fasteners, bend deductions or other structural requirements.

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication framingkit/examples/eaves.hxd eaves.zip
python3 archkit/ifc/tests/fixtures/verify_fabrication_issue.py eaves.zip
```

### Paired cassette holes and fasteners

`ResolvedFraming` attaches a connection pattern after resolving both roof
faces and the wall schedules. Use this building snapshot for installed
hardware and holes. The isolated roof and wall generators return the
unconnected components. The same snapshot feeds the drawing, machining
schedule, material takeoff and IFC export.

The proposed detail uses 4.8 mm rivets in 5.1 mm holes. Each seat
gets a foot rivet into the wall top web and an upper rivet into the lower
chord web. The foot centre may move 10 mm along the seat to clear a stud
web, a panel joint or a service hole. The ridge track return connects to
the upper chord flange in clear post bays. The plumb closure plates share
one row at mid-depth with at most 600 mm pitch and half-pitch end offsets.
The opposing cassette reverses the station. Each seam rivet passes through
both folded track flanges and the two plates for a 6 mm grip. Its ID occurs
on four hole operations and the fastener count includes it only once.

UT uplift ties link the lower chord web to the exterior flange of the
supporting top track. Each is a 30 mm wide strip folded through an inside
angle of 90° plus the roof angle. The outside leg drops 36 mm below the
wall head. The layout searches each bearing bay in 5 mm increments and
checks the limits of the bay. It tries a centred seat first. If needed,
the seat slides within the same bay to leave a 2 mm gap to the tie.
Both foot and tie fixings must still clear the wall framing. A blocked
foot at the original bearing datum still fails validation. If no pair
fits, the seat stays centred and the audit reports `TIE_COVERAGE`.
The roof-to-foundation example has five seats and five ties per eave.
A matched support with no clear tie location fails validation. See the
UT section and machining schedule for the resulting locations. Any wall
finishes, required spacing and the onward connection from top track to
studs and foundations still require design review.

In `machining.csv` each `CONNECTION_HOLE` has a shared fastener ID and a
station measured from that part's start. The bore centre lies at the mating
surface. For track and sheet fixings, read bore_y_mm and bore_z_mm relative to the member box centre
in the host frame. The axis components are direction cosines in the same
plane. For cassettes Y is uphill and Z is roof-normal. For the supporting
wall Z is vertical. The seat foot meets the web at the track centreline
and the UT leg meets the outer flange at mid-height. The takeoff
counts each installed rivet once by cassette and grip. Grip is the combined
sheet thickness. Stock mass excludes hole deductions, while net sheet
volumes include the cuts.

IFC uses IfcMechanicalFastener with type RIVET and a simplified installed
shape. Its nominal length records the grip. The two 9 mm diameter heads
are 1.5 mm high. No vendor selection, tool access, tolerance analysis,
connection capacity or structural approval is implied.

### Bottom-track anchorage

Select an authored LGS wall or a partition and set `steelBase` in the
inspector or HXD. The default `"none"` preserves unconnected framing.

* `"floor"` connects the bottom web to a rim or joist top flange, or the
  upper chord of a lattice panel on the same storey. See
  [wall-floor.hxd](examples/wall-floor.hxd). Each 4.8 mm rivet has two
  matching 5.1 mm holes. Grip uses both profile gauges.
* `"foundation"` explicitly treats the plain slab under the wall on the
  lowest storey as concrete. See [foundation.hxd](examples/foundation.hxd).
  The study uses a 10 mm shank with a washer and head, 80 mm embedment
  and a 12 mm diameter, 90 mm deep blind bore. The placement filter
  leaves 20 mm below the bore and 60 mm from its centre to panel edges.
  A layered assembly, an upper-storey slab or an unsupported perimeter
  wall fails validation. The tool does not infer a footing outside the
  slab footprint.

Each continuous track segment gets at least two search zones, each up to
600 mm long. Candidates move from the zone centre in 5 mm increments and
can move 20 mm either side of the wall centreline. The solver rejects a
zone without clear support. Actual fastener spacing can exceed the zone
length. Openings and authored panel breaks follow the steel cut schedule.

The issue includes a base sheet and `anchors.csv` with fastener IDs,
world coordinates at the bearing plane, target panel and part, hole
diameter, support drilling depth and grip. The same IDs identify cuts
in `machining.csv` and mechanical fasteners in IFC. Floor joist bore
offsets are transverse X relative to the joist centre. Other floor
members use transverse Y. Positive wall transverse direction is north
for X runs and west for Y runs. Foundation export replaces the gross
slab representation with its drilled concrete part under IfcSlab.

All dimensions and clearance filters above are modelling assumptions.
Review load paths, uplift, shear, concrete properties, reinforcement,
edge distances, spacing, installation access and product selection with
the responsible engineer before construction. Rafts spanning multiple
panels, strip footings and soil interaction are outside this model.

### Steel floor foundations

Select a framed floor or joist on the lowest storey and set
`floorFoundation` to the concrete thickness. The default `0mm` disables
the foundation. Each rectangular floor panel gets its own drilled concrete
part below the steel. The steel depth and level elevation stay unchanged.
The model requires at least 110 mm of concrete and rejects threshold pockets
on these panels. A new upper storey does not inherit this setting.

- [Roof to foundation](examples/roof-to-foundation.hxd) combines
  `floorFoundation = 180mm` with `steelBase = "floor"` on the walls.
  Solid-web joists bear directly on the concrete. The bolts pass through
  the bottom flanges of interior joists. Edge joists outside the 60 mm
  drill margin rely on the rim connections. A panel without an eligible
  interior joist fails validation.
- [Lattice foundation](examples/lattice-foundation.hxd) anchors each
  lower chord. The bolt assembly includes a 25 mm high, 30 mm diameter
  spacer to clear the projecting diagonal tips. Check bearing and the
  actual fixing detail before fabrication.

The placement search uses at least two zones per anchored member. The
10 mm bolt extends 80 mm into a 90 mm deep, 12 mm diameter concrete bore.
The floor plan marks the bolts. In `anchors.csv`, rows with mode
`floor-foundation` identify the floor in the wall and panel columns and
the pierced member in the track column. World Z is the underside of the
steel. Grip includes the steel gauge, any spacer and concrete embedment.
The takeoff reports concrete volume after drilling. IFC groups the concrete
part, steel and fasteners under the floor's IfcSlab.

## Connection audit

Select a framed wall, steel floor, roof cassette or member to see the building
summary and the first applicable finding. Use **Export connection audit** for
all findings. The fabrication ZIP includes the same `connection-audit.csv`.
To inspect an accepted plan without generating solids, run from the repository root

```sh
haxeon/scripts/haxeon run --project archkit/ifc -- --audit framingkit/examples/foundation.hxd foundation.csv
```

Each member has one path result. Combine `host` and `member` with a slash
to look up its IFC tag. Follow the next member in the detail column toward
the slab. The connection column gives the first fastener ID or paired dimples.

- `ANCHORED_PATH` reaches a foundation by matched hardware alone.
- `INFERRED_PATH` relies on at least one pair of stud and track dimples.
  Check the intended fixing at each such joint.
- `NO_FOUNDATION_PATH` has recorded connections but no route to a slab anchor.
  A wall attached to a steel floor still needs support below the floor.
- `ISOLATED_MEMBER` has no recognized attachment. Check bearing, bracing
  and connections absent from the model.

The audit checks scheduled fastener IDs, participating members, bore alignment,
diameters and steel grip. Errors exclude affected hardware from paths. Review
findings also identify separate groups within a host, missing bearings, gaps in
tie coverage and unanchored tracks. A deliberate panel break can create a
separate group. Paths follow links both ways within a host and across the ridge,
and downwards at support interfaces. Touching solids alone establish no link.

Reports are advisory and do not block export. Counts describe the accepted
snapshot. They cannot establish installed hardware, load capacity, stability,
code compliance or a continuous structural load path.
