# ToolpathKit

ToolpathKit is the dependency-free machining path format shared by CNC, CAM,
3D printing, motion execution, and stock simulation. `ToolpathProgram` carries
ordered `ToolpathOp` values, a `ToolLibrary`, and at least one `Setup`. The
first setup is active at the start; `SetSetup(id)` selects another setup in that
program. Unknown and duplicate setup IDs are rejected.

Paths are authored in work coordinates, in metres. Every `Setup` has an ID
and a work origin that places those coordinates in machine space. Optional
`SetupStock` holds stock bounds, safe Z, and fixtures for CAM validation.
`Setup.validate` requires that stock data. `TravelEnvelope` holds machine
lower and upper points and `check(program)` reports violations with source
`Provenance`, including extrema within arcs and helices. It applies each
program setup to work-coordinate moves and leaves machine-coordinate moves
in machine space.

## Layout

- `haxe/toolpathkit` is the format, with no dependencies:
  - `path` holds the program and its operations (`ToolpathProgram`, `ToolpathOp`, `Provenance`,
    `ToolpathFrame`, `MoveKind`), `ArcFitting`, and the printing helpers (`PrinterOps`, `PrintFeature`,
    `BeadSection`).
  - `geometry` holds path geometry (`PathGeometry`, `ArcPlane`, `GeometryTools`,
    `GeometryOffset`) over `materia.spatial.Vec3`; it depends on nothing else in the format.
  - `setup` holds `Setup`, `SetupStock`, `Fixture` and `TravelEnvelope`.
  - `tool` holds cutter shapes (`CutterProfile`), `Tool` and `ToolLibrary`.
  - `router` holds the router planning helpers (`RouterBit`, `RouterCut`).
- `motion/` is the separate `materia-toolpath-motion` package that lowers a program onto MotionKit; see
  [motion/README.md](motion/README.md).
- `tests/` is the standalone suite; `docs/` holds the decision record and plans.

## Operations

`ToolpathOp` covers milling and turning (moves, spindle, coolant, tool changes and length offsets),
auxiliary axes and electronic gearing for lathes (`PositionJoint`, `FeedPerRevolution`,
`ElectronicGear`, `WaitSignal`), and 3D printing (`Deposit`, `FilamentMove`, `Heat`, `Fan`, and
layer, feature and object markers). Printing stores the bead laid per distance, which is machine
independent; the filament diameter belongs to the material and extruder.

`GeometryTools` provides lengths, points, and unit tangents for lines, arcs,
and circular moves in XY, XZ, and YZ. `GeometryOffset.profile` produces
inside or outside paths for a planar closed contour; `translate` places a
geometry by an XYZ offset. Cutter shapes and tool lookup live in
`materia.toolpath.tool`.

`PathGeometry.Ruled(a, b)` pairs two exact local XY lines or arcs, each at
its own Z station in `Setup.wireFrame`. `WireFrame` supplies orthonormal
axes and ordered stations in the part frame. The common distance measures
the longer side; both sides advance by the same fraction. `RuledGeometry`
queries both points, their derivatives and speeds normal to the wire.
`ToolpathFrame.wirePoints` applies the frame and work origin; machine moves
omit the work origin. Single-point geometry queries refuse paired paths.
Programs reject invalid stations, feeds and discontinuities at either face;
`wireFindings` records stationary-side pivots with source provenance.

`Heat(name, setpoint, wait, provenance)` uses an explicit physical quantity:
`HeatSetpoint.Temperature(celsius)` for a temperature controller or
`HeatSetpoint.Power(wattsPerWire)` for a wire supply. Both accept zero as off.

Run the standalone core suite with:

```sh
./haxeon/scripts/haxeon run --project=toolpath/tests/haxeon.toml
```

The execution adapter is described in [motion/README.md](motion/README.md).
The format decision is in [docs/ADR-001-toolpath-ir.md](docs/ADR-001-toolpath-ir.md), the record of the
T0–T7 migration in [docs/HISTORY.md](docs/HISTORY.md), and the planned native program format in
[docs/NATIVE_PROGRAM_PLAN.md](docs/NATIVE_PROGRAM_PLAN.md).
