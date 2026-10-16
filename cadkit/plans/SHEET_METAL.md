# Sheet metal and robotic press brake plan

**Goal.** Design sheet metal parts in CadKit and bend them unattended in a simulated robotic press
brake cell that would drive real hardware with the same signals.

1. A part is designed as sheet metal: base wall, edge flanges, hems, cuts, reliefs. Folded solid
   and flat pattern always agree, because both come from one model.
2. The flat pattern is exported as DXF with bend lines, checked for manufacturability, and becomes
   a blank requirement for `manufacturingkit`.
3. A bend process model turns material, thickness, tooling and target angle into ram depth, real
   inner radius, springback, tonnage and bend allowance. It is calibrated from measured angles.
4. A planner chooses the bend order, tool stations, part orientation, backgauge settings and
   robot grips, with every intermediate part shape collision-checked against the tooling.
5. In simulation, a cobot takes a blank from a stack, registers it against the backgauge, holds it
   while the press bends it (following the rising flange from the measured ram position),
   regrips or flips it when needed, and stacks finished parts.

The reference real machine is a low-cost hydraulic press brake (WC67Y class, torsion-bar
synchronised, mechanical depth stop) whose stock NC controller (E21 class) is replaced by this
stack for the backgauge and depth stop. The ram's hydraulic and safety logic stays in the
machine (SM-D14).

The work spans kits:
- `cadkit/haxe/src/cadkit/sheetmetal/`: the sheet model, features, flat pattern, convert,
  bend process model (phase A);
- `cadkit/haxe/src/cadkit/drawing/`: the 2D DXF/SVG writers;
- `machinekit/haxe/src/machinekit/pressbrake/`: tooling, press brake assembly (phase B);
- `machinekit/examples/press-brake/`: the press alone and the bending cell (phases B and C);
- planner code under `machinekit/haxe/src/machinekit/pressbrake/planning/` (pure, no app);
- ProcessKit skills/devices and app players for the cell (phase C); RobotKit remains generic.

## What exists

Surveyed 2026-10-03, updated 2026-10-04 on local main 38601ac61, plus the
`machine-tending` and `collision` branches. Since 1048bf768, main gained transmissions X7–X10 and
the robot welder (W0–W4); see "On main since the first survey" below.

**CadKit native core** (`cadkit/core/include/cadkit.h`, Haxe binding generated into
`cadkit/haxe/abi/CadKit.hxi` from the header's `CADKIT_HXI_*` annotations):
- primitives, `cad_shape_extrude`, `cad_shape_revolve`, `cad_fuse`/`cad_cut` (all with
  `*_operation` history variants), fillet/chamfer, loft, sweep, `cad_shell`, planar faces from
  wires, STEP import/export, `cad_shape_valid`;
- queries: `cad_shape_subshape_count/at`, `cad_shape_is_same`, `cad_face_surface_kind`,
  `cad_face_center`, `cad_face_area`, `cad_face_normal` (one normal at the middle of the
  parameter range), **`cad_face_axis`** (plane location and normal, cylinder axis and radius),
  **`cad_edge_axis`** (circle centre, normal, radius), edge tangent and position at a parameter;
- topological names: `cad_shape_copy_element_names_bytes`, **`cad_shape_seed_names`** (name a
  shape's faces/edges from identifiers), `cad_shape_stamp_names`, name matching.
- Missing: edge → face ancestry (which two faces share an edge), face parameter range and edge
  curves in face parameters, a normal at a chosen point.

**CadKit parametric layer** (`cadkit/haxe/src/cadkit/parametric/`):
- `Feature` (`evaluate`, `commitEvaluation`/`discardEvaluation`, `registerParameter`,
  `dependencies`, `serializationType`), `Document` (staged atomic recompute, transactions,
  undo/redo), `DocumentCodec` (format `cadkit.document`, one supported `VERSION`, dispatches on
  `featureType` strings in its decode and encode paths), `recording/DocumentBuilder`.
- Features: box, cylinder, extrude, revolve, sweep, loft, shell, offset, fillet, chamfer,
  boolean, mirror, patterns, hole, pocket, transform, sketch, constrained sketch, datum sketch,
  imported STEP, tool collection, definition output.
- Persistent references: `TopologyReference`, `TopologyFingerprint`, `TopologyResolver`,
  `SelectionRecipe` (history first, then fingerprint, ambiguity reported, never guessed).
- Sketcher (`cadkit/haxe/src/cadkit/sketch/`): constrained lines, arcs, circles, numeric solver
  with diagnostics, `SketchProfile`, `FaceWorkplane`.
- Immediate modelling API (`cadkit/haxe/src/cadkit/modeling/`): `BuildPart`, `BuildSketch`,
  `Plane`, `Location`, `Axis`, assemblies.

**Elsewhere**
- `projectkit` `MaterialDef`: visual properties plus `physical {density, spec}`. No strength
  or elastic data.
- `manufacturingkit` `materia.sheet`: rectangular sheet stock, `SheetPartRequirement`
  (thickness ± tolerance, blank size, rotations, grain `directionConstraint`), guillotine cut
  plans, `SheetPlanExporter` (CSV + SVG). No nesting, no free-form outlines.
- No DXF anywhere. No sheet metal, press brake, bend tooling or bending code anywhere.
- MachineKit has the component/connector/port/capability model, `ParallelGripper` (envelope
  only), suction tools, `LinearRailSystem`, lead screws, `ServoMotor`, `Gearbox`, encoders,
  `LinearScale`, `PortKind.Signal`.

**On main since the first survey (X7–X10, welder)**
- `MachineAssembly.addTransmission(id, leader, follower, source:Transmission, ...)` with typed
  sources resolved by `TransmissionResolver` into one `TransmissionRelation` (allowances,
  efficiency, stiffness, provenance of assumed values); `supportScrew`, `addBeltPath`, belt
  elasticity and shared belt spans (X10).
- `addMotor(id, joint, motor, driver, margin, ?gearbox)`: motor, driver (`MotorDriver`), supply
  (`PowerSupply`, voltage from the power service graph) and gearbox members are separate parts;
  drivers own microsteps and pulse ceilings (X8). Effective joint limits are compiled from the
  physical assembly (X9a). `addEncoder`.
- Robot welder merged: `ArmTool`, `RobotArm(withCell, ?armTool)`, `robotkit.manipulation.ArmClearance`
  and `robotkit.tool.ConvexSolid` (swept clearance of arm and tool hulls), `ProgramPlanner.shutdown()`,
  weld mission steps, ProcessKit `WeldingPlanRunner`/`WelderProcessDevice`.
- `machinekit/TRANSMISSION_PLAN.md` records the conventions; read it before SM8a.
- **No backward compatibility** (X9b, and the rule in `robotkit/RESTRUCTURE_PLAN.md`): one
  schema version per saved format, older versions rejected with one generic message; bump versions
  when a format changes, regenerate fixtures, delete old paths. No migrations, shims or aliases.
- RobotKit restructuring R0–R6 is done on main (`robotkit/RESTRUCTURE_PLAN.md`; R7 review fixes
  planned, they may still touch skill and endpoint APIs):
  - process-specific skills and simulated process tools live in ProcessKit (`processkit.skill`:
    `WeldSeam`, `WeldRunner`, `Paint`, ...; `processkit.tool`: `WeldArcModel`, `WeldBead`, ...);
    RobotKit keeps generic skills (`GoTo`, `HandlePart`, ...);
  - a robot kind is a `RobotProfile` (`robotkit.profile`) held beside the `RobotModel` in a
    `RobotDefinition`, never a `RobotModel` field;
  - `TrajectoryChunk` is gone: execution plans only; streamed servoing is MotionKit's
    `ServoSession`/`ManipulatorServo` (`motionkit/robot`);
  - package boundaries are checked by `tools/check-robotkit-packages.py`; the maintained gate is
    `tools/robotkit-restructure-suite.sh` (its workspace stage is
    `haxeon workspace test --workspace materia.workspace.json`).
- Welder W5 (woven and multi-pass welds) is on main too.

**On the `machine-tending` branch (not on main yet) and needed here**
- Done there: `BallScrew`/`BallNut`/BK–BF supports and HGR rails (MT1), `BenchMill` (MT2),
  `CobotArm` size classes `Reach500/850/900/1300` (MT3; tending chose Reach850 on a 550 mm riser),
  enclosure and reach study (MT4).
- Also done there (2026-10-04): pneumatic actuators as process-driven joints, `addSwitch`
  (`joint_switch` sensors), `addPresence` (MT5). Planned there: two controllers per cell +
  `CellSignals` (MT6);
  the machine-side `RobotInterface` state machine pattern (MT7); a real parallel gripper and the
  `gripper` robot-tool kind (MT8); mission steps `signal`/`waitFor`/`moveVia` (MT10).
- Collision: `kinematicskit` `CollisionWorld` on coal exists only on branch `collision` (CL1,
  335ef1b98, unmerged). No collision-aware planner (CL6).
- SimKit: `hold_object`/`release_object`, kinematic actors, MuJoCo weld equalities (used for
  closures in `mujoco_backend.cpp`). No deformable bodies.
- RobotKit: no regrasp, no force control. Streamed Cartesian servoing exists (MotionKit Lane D5,
  now `ServoSession`).
- Real hardware path: `robotd` + RKD6 serial protocol to a Nucleo STM32G474 (Rust no_std);
  output channels with safe values and timed events; no pins driven yet (board layer, encoder
  inputs and servo modes are follow-on work in MotionKit Lane A).

**External reference.** github.com/shaise/FreeCAD_SheetMetal is **LGPL-2.1: ideas and formulas
only, never port or translate code.** Useful ideas: the tangent-face-graph unfolder
(`SheetMetalNewUnfolder.py`), the edge flange parameter vocabulary, K-factor conventions
(ANSI vs DIN), "engineering mode" (no default K-factor), the backgauge distance rules and K-factor
table in `tools/README.md`.

## Decisions

**SM-D1. The sheet is the model; the solid and the flat pattern are derived.**
- A `Sheet` is a graph: `Wall`s (planar regions: an outer loop and holes of lines and arcs, in
  the wall's own 2D frame) joined by `Bend`s (a straight edge segment of one wall to a straight
  edge segment of another, with signed angle, inner radius and a bend-allowance rule). `Rip`s
  are cuts with zero gap that break connectivity. `Form`s (louvres, embosses) are later and
  not developable; they carry a flat-pattern marker.
- Thickness `T` is one value per sheet. Each wall has side A (its frame's +Z face at z = 0) and
  side B (z = −T, or +T, fixed by one sheet-wide convention: **side A is the reference side, the
  material grows toward −Z**). A bend's angle is positive when it folds toward side A
  ("up", side A concave) and negative toward side B ("down").
- A wall's 2D outline is exact on both sides (walls are prisms), so it is valid in the flat and
  the folded state. Only bend zones differ: a flat rectangle `BA × width` flat, a cylindrical
  shell of inner radius `R` and outer `R + T` folded.
- SM3k separates each bend's nominal straight attachment datum from the material contour.
  A cut can interrupt a seam without moving its fold axis. Authored developed-region tools
  derive bend patches from the current allowance on every rebuild; exact line/arc subtraction
  permits multiple patches joined through the walls. Analytic seam intervals must agree on
  both domains; missing attachment material and mismatched intervals are diagnosed. Every
  retained patch attaches to a wall, and each active bend retains a material bridge; detached
  islands and completely severed bend strips have distinct diagnoses.
  Cuts are developed blank profiles in the selected wall frame, then folded with the graph.
  This defines cross-bend cut semantics consistently with the manufactured flat pattern.
- Features edit the graph; nothing edits the solid. This is the Onshape-style design, not the
  FreeCAD one (features build B-rep, a separate tool recognises it). Reasons: exact flat pattern,
  permanent bend identity, and every partly folded state is cheap (SM-D2), which bend planning,
  following and simulation all need.
- **Rejected:** unfolding the folded B-rep on every regeneration. That path is kept only for
  converting imported or plain solids into a `Sheet` once (SM-D7).

**SM-D2. Folding is forward kinematics.**
- `SheetState` assigns each bend an angle between 0 and its target. `flat()` is all zeros,
  `folded()` all targets.
- Evaluation walks a spanning tree from a root wall. Across a bend, the child wall's frame is the
  parent's frame composed with: move to the bend edge, rotate by the angle about an axis parallel
  to the edge on the concave side at distance `R` from the concave surface (z = +R for up bends,
  z = −T − R for down bends), and carry the child's start edge along the arc so that the bend
  zone's neutral length equals `BA` in every state (flat: the child starts `BA` beyond the edge).
- Cycles (closed boxes, walls joined on two sides) are allowed only as closure constraints: the
  non-tree bend must close within tolerance in the evaluated state, or the sheet reports
  `sheet.closure-gap` with the measured gap. Rips are how designs break loops. Never guess.
- Wall and bend frames are `cadkit.modeling.Location`s. No dependency on KinematicsKit.
- SM1 clarification: at intermediate angle `a`, the neutral radius is `BA / |a|`,
  and the inner radius is `BA / |a| - n`, where `n = BA / |target| - R`.
  The side-A radius is that inner radius for up bends and inner radius + T for down bends.
  At the target this recovers R; at zero the strip is a rectangle of length BA.
  This replaces a fixed intermediate radius, which cannot conserve neutral length while
  changing angle. `BendZone` supplies both the strip geometry and child attachment frame.
- A rip cuts the child-side seam of its bend strip. It removes the spanning-tree/closure
  connection, while retaining the strip attached to wall A: a zero-gap cut must not delete
  the bend allowance's material. Rips that disconnect a wall from the root are diagnosed.

**SM-D3. Bend allowance comes from the stock's K table; there is no silent default.**
- Stock carries a `KFactorTable` (the neutral axis, for every bend) and optionally a
  `ProcessBendRule` (SM-D8), which supplies only the inner radius of air bends; hems and other
  bends of a half turn or more keep authored radii. (R1, 2026-10-14: the earlier
  `BendRule = KFactor | Process` choice developed process bends at `T/2` and ignored the
  table.) `KFactorTable` maps
  `R/T` to K (ANSI convention internally, piecewise linear, clamped at the ends); DIN values
  are accepted and halved on input.
- `BA = θ·(R + K·T)` with θ in radians and `R` always the inner (concave-side) radius, so the
  formula is the same for up and down bends. (FreeCAD measures from a fixed side and writes
  `K − 1` for down bends; measuring from the concave side avoids that sign rule.)
- `OSSB = (R + T)·tan(θ/2)`, `BD = 2·OSSB − BA`.
- A sheet without a K table fails with `sheet.no-k-table` (FreeCAD's "engineering mode",
  always on). Material library entries carry a default table, so picking a material is enough.
- Development never runs the process prediction. An authored radius that differs from the
  tooling's (`sheet.process-radius-mismatch`) and machine refusals such as the tool included
  angle (`sheet.process-limit`, carrying the process diagnosis) are `SheetChecks` findings, so
  the flat pattern and solid always build.
- SM1a validation: input R/T rows must be nonnegative and strictly increasing, and ANSI K
  must be in [0, 0.5] (DIN [0, 1]); malformed tables are refused rather than reordered or
  repaired. Table inputs are copied. Sheet lengths use mm, angles radians and mechanical
  strengths/modulus MPa, so SM6 will not carry implicit unit conversions.

**SM-D4. Solids are generated from the graph and named by it.**
- Each wall is its outline extruded by `T` along −Z of its frame. Each bend is the rectangle
  `T × width` revolved by θ about the bend axis. Everything is fused.
- Faces are named with `cad_shape_seed_names` from graph identity:
  `wall:<id>:a`, `wall:<id>:b`, `wall:<id>:edge:<loop>:<segment>`, `bend:<id>:inner`,
  `bend:<id>:outer`, `bend:<id>:end:0|1`. Wall and bend ids are permanent (created once, never
  renumbered), so names survive parameter edits by construction.
- SM3c distinguishes a segment's authored identity from its current loop/index. Pure graph
  outlines default to the numeric loop/index roles above; sketch-backed bases use
  `wall:<id>:edge:sketch:<entity-id>`. Contour rotation and insertion therefore cannot reuse a
  surviving edge's name for another face. Exact line/arc records and their identities reverse
  together when normalising winding. Native names stay opaque.
- R2 (2026-10-14): flanges, hems and corners store one kind of edge reference,
  `SheetEdgeReference(wall id, segment identity)`, saved as `SheetEdgeRecord` (document v18).
  A picked native face becomes a reference once, at pick time (`SheetEdgeReference.fromFace`):
  its plane must be one straight wall side's plane and its centre must lie inside that side's
  segment-by-thickness rectangle in the folded graph, with exactly one match. Rebuilds resolve
  the identity on the graph; there is no `TopologyResolver` round trip or fingerprint scoring.
  A moved sketch entity carries its flange; a removed or re-created entity is
  `sheet.edge-selection`, never a geometric guess.
- Fusing many touching solids is acceptable to start. If it is slow or fragile, a native
  builder that assembles faces with known topology (planar and cylindrical faces sharing exact
  edges, then sewing) replaces it later, with the same names.
- SM2 seeds the logical identifiers above; the core's existing naming grammar percent-escapes
  colons in seed identifiers. They remain opaque in Haxe. Joining strip caps have logical roles
  `bend:<id>:join:a|b` (normally consumed by the fuse). Extrusion side faces are matched by
  native history and exact input-edge identity: history accessors return bare topology without
  names, so `IsSame` on the still-owned named profile recovers the authored segment.
- SM3n handles a trimmed closed hem's collapsed inner axis without inventing a radius or
  gap. Hole-free Y-monotone radial cut sectors derive analytically from authored tools and
  current strip dimensions. The builder unites wall prisms and the complete closed-hem strip
  before subtracting those sectors: the axis contact is interior to that union, whereas a
  standalone trimmed strip can be non-manifold there. This is solid generation from the graph,
  not editing a predecessor feature's solid. Partition boundaries use authored vertices and
  arc extrema; side surfaces reach the axis with valid degenerate edges. Grid partitioning
  does not approximate any profile curve.
- A rule that gives zero bend allowance for a nonzero bend cannot create a flat strip and
  is refused by the solid builder with `sheet.zero-bend-allowance`; no artificial gap is added.

**SM-D5. Sheet features form their own chain inside the document.**
- `SheetFeature extends Feature` and exposes `sheet():Sheet` alongside the folded `shape`.
- SM3a publication: graph and solid are staged in the same recompute; graph publication is an
  assignment-only `commitEvaluation`, and any failed recompute discards the pending graph.
  `sheet()` returns an isolated editable copy, sharing immutable records only. Downstream
  features use `sheetForEvaluation(context)` to consume the graph corresponding to the staged
  solid, rather than the previous committed graph. The context must belong to the same document.
- SM3b bases consume the constrained sketch's staged exact `ProfileGeometry`, shared with
  its native face builder: validation, nesting and unit conversion have one implementation.
  A base requires one connected region; holes and exact arcs are retained. Its root placement
  comes from the sketch workplane. For a side-B profile, the side-A frame is shifted +T along
  that same normal, preserving the sheet-wide material-toward-minus-Z convention.
  The thickness parameter owns T; a material snapshot owns its identity, explicit rule and
  optional mechanical data and explicit default/minimum radius ratios. Project material-library
  integration remains SM6. SM3e changes the base record to a typed wire payload and bumps the
  document format to version 12. SM3g adds typed relief sizing and dimensions, advancing the
  single supported format to version 13; no older sheet reader remains.
- SM3d fixes flange-position semantics explicitly: `MaterialInside` keeps the virtual outside
  sharp corner at the picked boundary (parent tangent shifts inward by OSSB), `MaterialOutside`
  keeps the virtual inside sharp corner there (shift inward by R·tan(|angle|/2)), `BendOutside`
  keeps the parent tangent itself there, and `Offset` moves that tangent by an explicit signed
  distance, positive outward. Sharp alignments are refused above 179 degrees. These are derived
  from the two intersecting sheet surfaces, for either bend direction, rather than copied code;
  see the [published flange-alignment vocabulary](https://cad.onshape.com/help/Content/PartStudio/sheet_metal_flange.htm).
  `WallOutlineEditor` intersects neighbouring lines/circles analytically and retains segment
  identities; parallel neighbours, absent circle intersections and tied branches are diagnosed.
  `SheetFlange` edits an isolated graph. Wall edits remap existing bend attachments by authored
  identity and restore wall and bend records together if validation fails.
- SM3e records sheet payloads with typed `@:wire` records and numbered enums. Geometry
  accesses nullable arc centres and bend radii through guarded typed functions; sheet code
  contains no unchecked casts. The generic document lookup boundary uses checked class narrowing.
- Authored output wall/bend ids belong to each feature; a root-owned monotonic identity ledger
  reserves them independently of rebuilt topology counts and saves its counters with the base.
  A restored feature claims its saved ids, diagnosing duplicate ownership or invalid counters.
  Upstream topology growth cannot renumber downstream walls, bends or native face names.
- R3 (2026-10-14): the ledger is the only allocator. `Sheet.addWall(id, ...)`/`addBend(id, ...)`
  take explicit ids and the graph keeps no counters. The base feature reserves its root wall like
  any other output and saves it (document v19); `SheetFlange`/`SheetHem` take the new wall and bend
  ids as required arguments. Chained features share their source's ledger through the `SheetFeature`
  constructor, and every concrete feature implements `SheetGraphEvaluator.buildSheet`. Parts
  authored in code (`SheetDemoParts`, tests, examples) use `SheetBuilder`, which wraps a ledger.
- Material-default radius is an explicit ratio multiplied by current thickness; a missing
  default diagnoses `sheet.no-default-radius`. Minimum radius is a separate optional property,
  never substituted for the preferred radius. Gaps trim the attachment width; extensions add
  child-wall material beyond it without widening the bend. Exact segment identities persist
  through attachment subdivision.
- SM3f subtracts exact planar regions by analytic line/circle intersections, split intervals,
  material-side classification and directed boundary assembly. It retains line and arc curves,
  handles existing holes and coincident boundaries, and diagnoses empty or disconnected walls.
  Untouched segment identities survive; multiple surviving fragments use authored intersection
  roles and infinite-curve branches, never contour indices or coordinates. This is shared
  geometry for reliefs and wall cuts; cuts through bend zones still require exact mapped trims.
- SM3g specifies bend-end relief placement: each slot occupies `width` along the attachment
  after the explicit end gap and cuts `depth` inward into the parent. The bend attachment is
  shortened by that width at each end; the child extends by the same width to preserve the
  requested flange width. Rectangular slots have square ends; obround slots have semicircular
  inward caps of radius width/2 and require depth >= width/2. Dimensions are either explicit
  millimetres or explicit thickness ratios, derived on every rebuild. Existing bend attachments
  still validate after parent edits; a relief cannot silently remove another bend's edge.
- SM3h specifies hem dimensions as a straight return length and fold side. Closed hems
  derive R = 0 and a half turn; open hems derive R = gap/2 and a half turn. Teardrops
  use an explicit bulb radius or the material default, and solve
  `R*(1-cos(theta)) + length*sin(theta) = gap` for the return above 180 degrees.
  The gap is measured between the concave sheet surfaces at the return tip; a return tip
  whose other surface penetrates the parent is diagnosed. No clearance gap or minimum
  radius is invented. Bend validation now accepts finite magnitudes below one full turn;
  the 179-degree sharp-dimension limit remains. Native closed contact can consume faces
  where layers touch, so only surviving faces retain their names across that contact event.
  `SheetEdgeFeature` owns shared persistent picks, graph attachment matching and output-id
  reservations for both flanges and hems. `HemSpec` saves only each kind's authored values:
  closed has no gap/radius parameter, open owns a gap, and teardrop owns a gap and optional
  explicit radius. The new hem feature record is additive to document version 13.
- SM3i rip selection is an authored permanent bend id, independent of contour order or native
  face names. The feature consumes the staged source graph, cuts that bend's child-side seam,
  retains its allowance strip and delegates identity ownership to the same sheet root. Missing,
  already-ripped and disconnected selections retain the core's precise diagnoses. The new
  typed rip record is additive to document version 13. A zero-gap seam changes graph
  connectivity; a coincident folded seam need not create a positive-width void in the native
  volumetric union. Flattening uses the cut graph rather than that union's face adjacency.
- SM3j wall cuts name a permanent wall id and sheet side and consume a staged constrained
  sketch on that side. The sketch may use its existing persistent support-face reference; its
  resolved plane must be parallel and at the selected side's exact offset. `SheetProfile` maps
  solved lines/circles into the wall frame and normalises winding with authored identities,
  shared with sheet bases. Subtraction edits the graph, never the native solid. A cut reaching
  an attached bend's developed allowance rectangle reports `sheet.cut-bend-zone` until the
  exact bend-region mapping sub-step lands; refusing the cut prevents an uncut strip or dangling
  attachment from being published. This is a partial SM3 sub-step, not completion of bend cuts.
  The new typed cut record is additive to document version 13.
- Sheet features consume only the previous sheet feature's `Sheet`. A general solid feature
  (boolean, fillet...) after a sheet feature produces a plain solid: downstream code that needs
  a flat pattern must point at a sheet feature or convert (SM-D7). This keeps one owner per fact.
- Edge references (which wall edge a flange starts from) are persistent references to the
  generated `wall:<id>:edge:...` faces, resolved through the existing `TopologyResolver`, so
  the editor picks faces as for any other feature.

**SM-D6. Flat pattern is data first, files second.**
- `FlatPattern`: outer and inner loops (lines and arcs, splines refused), bend lines with id,
  direction, angle, inner radius and allowance, form markers, grain direction, part bounding
  box.
- SM4a derives exact unions of mapped wall/bend material domains with `OutlineBoolean`
  (the renamed generalisation of `OutlineDifference`, without an alias). Boundary subdivisions
  retain authored identities; acceptance compares material geometry with an independent outline,
  rather than counting collinear subdivisions. Domain owners remain typed graph identities.
  Fold lines mark only material-covered intervals; effective bend length is their total length,
  while nominal attachment width is separately available. Bend records are sorted by permanent id.
- Grain is an authored undirected angle in the root wall frame, normalised modulo pi. It is
  introduced on `SheetMaterial` in SM4a because flat checks need it before SM6's library work.
  The exported plane's X axis follows grain, so an arbitrary rolling angle can map exactly to
  ManufacturingKit's width-aligned rectangular-stock constraint. Ungrained parts retain the
  root plane. Document version 14 saves the typed grain snapshot; version 13 is rejected,
  runtime fixtures use current code, and the named-thickness builder preserves grain.
- DXF writer: ASCII R12 (AC1009) with `LINE`, `ARC`, `CIRCLE` and `TEXT` entities only
  (`LWPOLYLINE` is not R12), layers `OUTLINE`, `BEND_UP`, `BEND_DOWN`, `ETCH`, `TEXT`. SVG writer
  with the same layers. Both pure Haxe in `cadkit.drawing`.
- SM4e evaluates the union of all material domains together, rather than constructing
  temporary wall-only contours that can branch at point contacts before bend strips are added.
  The same exact line/arc membership assembly retains authored boundary identities and origins.
- `SheetChecks.of(sheet, ?tooling)` returns a `SheetCheckReport` with one flat snapshot and typed findings,
  measured units and exact offending geometry. Positive domain intersections above 1e-8 mm²
  diagnose flat overlap. The assumed `0.7V` minimum is a straight leg from the tangent attachment,
  measured as the minimum first outer-profile exit over material-bearing seam intervals; holes
  are covered by their separate clearance rule. Vertex/cardinal events split the exact contour
  into monotone branches, including tapered legs and circular notches. A ripped strip has no
  straight return: its detached wall cannot supply one. An unmeasurable seam is diagnosed,
  never treated as infinite depth. SM6 replaces the former 4T placeholder with V=8T for stock
  up to 3 mm, the Process rule's selected tooling, or an explicit tooling argument; thicker
  stock without tooling is diagnosed.
  Hole and surviving cut-feature boundaries use exact minimum distance to the full developed
  fold line and the assumed `2.5T + R` threshold; explicit relief origins are exempt. A fold-line
  endpoint strictly inside the united blank, more than 1e-8 mm from its boundary, needs an opening.
  Material radius minima are explicit; grain warnings include the 15-degree boundary. These
  findings are separate from fatal graph validation and retain their measured geometry.
- SM4d carries typed `BoundaryOrigin` values alongside segment identities: authored,
  cut(owner), or relief(owner). Booleans retain surviving source purposes and give newly
  introduced boundaries the operation's explicit purpose. Relief cuts supply `Relief`, and
  ordinary through cuts supply `Cut`; no purpose is inferred by parsing an opaque identity.
  Mapping/reversal, supporting-edge edits, gap splitting, radial partitioning and flat union
  preserve origins. Origins are derived anew from the feature chain on recompute and decode,
  so they add no saved payload or schema version. Design checks can inspect actual surviving
  flat boundaries and exempt reliefs without guessing from shape or edge-name text.
- SM4c supplies one typed `Drawing2D` entity model to both writers: exact curves, explicit
  manufacturing layers and upright annotations. Grain arrows lie on exported X. R12 uses
  negative-Z OCS for clockwise arcs/circles, preserving hole winding rather than reversing
  the contour. Its reflected OCS X and unchanged Y follow Autodesk's
  [arbitrary-axis rule](https://help.autodesk.com/cloudhelp/2015/ENU/AutoCAD-DXF/files/GUID-E19E5B42-0CC7-4EBA-B29F-5E1D595149EE.htm);
  centre, radius, angle and extrusion groups follow the
  [ARC reference](https://help.autodesk.com/cloudhelp/2018/ENU/AutoCAD-DXF/files/GUID-0B14D8F1-0EBA-44BF-9108-57D8CE614BC8.htm).
  R12 text accepts printable ASCII only so authored newlines cannot corrupt group records.
  SVG reflects Y and changes arc sweep flags accordingly; circles remain circles, and XML
  annotation text is escaped. Annotations have explicit dimensions for drawing bounds.
- `manufacturingkit` gets a `SheetPartRequirement` from a flat pattern: blank = bounding box
  (rectangular stock only, until nesting exists), grain constraint from the authored rolling
  direction with export X aligned to grain, thickness and material identity from the sheet.
  Bend lines check the authored grain; they cannot determine a stock's rolling direction.
  Caller-owned order identities, revisions, quantity and explicit dimensional tolerances enter
  through `SheetBlankOrder`; neither the geometry nor the material invents production context.

**SM-D7. Converting a solid is a one-time import into a `Sheet`.**
- Algorithm (ideas from FreeCAD's new unfolder, our own code): faces that share an edge and meet
  tangentially form a graph; the component containing a chosen root face is one skin; planar
  faces become walls, cylindrical faces become bends (axis, radius, angle from `cad_face_axis`
  and the face's boundary); thickness is the most common radius difference of coaxial cylinder
  pairs, cross-checked by the distance between parallel planar pairs.
- Limits, reported not guessed: only planar and cylindrical faces, straight bend edges, constant
  thickness. Anything else fails with a named diagnosis listing the offending faces.
- Needs one native query: edge → face ancestry (`cad_shape_ancestors` over
  `TopExp::MapShapesAndAncestors`). Concave/convex comes from comparing `cad_face_normal` with
  the radial direction from `cad_face_axis`; add `cad_face_normal_at(u, v)` only if the
  mid-parameter normal proves unreliable.

**SM-D8. A bend process model, air bending first.**
- One interface, `BendProcess`, answers for (material, thickness, punch, die, target angle,
  length): inner radius, bend allowance, ram depth below die top, springback and overbend
  angle, tonnage, minimum flange, and which tooling is valid.
- `AirBending` implements it first. `Bottoming` and `Coining` are later implementations of the
  same interface, not branches in callers.
- Starting rules, each marked assumed in code and calibratable:
  - natural inner radius `r ≈ 0.16·V·(UTS / 410 MPa)`; if the punch radius is larger, the punch
    radius governs and the result is flagged "radius bend";
  - tonnage `F[kN] ≈ 650·T²·L / V · (UTS / 450 MPa)` with `T`, `V` in mm and `L` in m;
  - minimum flange `≈ 0.7·V` for 90° bends;
  - recommended `V` between 6·T and 12·T, default 8·T for `T ≤ 3 mm`;
  - springback from the elastic–plastic bend formula
    `Ri/Rf = 4·(Ri·Y/(E·T))³ − 3·(Ri·Y/(E·T)) + 1`, with neutral length conserved
    `(Ri + K·T)·αi = (Rf + K·T)·αf`, `K = K(Rf/T)` from the stock's table, solved for the
    loaded angle `αi` that unloads to target;
  - ram depth from the three-circle construction: punch tip circle (radius `rp`) tangent to the
    inner surface, die shoulder circles (radius `rd`, centres `±V/2` apart) tangent to the outer
    surface, flanges straight and tangent to both. Derive the closed form; test it against a
    numeric construction.
- SM6a distinguishes final inner radius `Rf` from loaded radius `Ri`. The assumed natural
  radius is `Rf`; invert the physical springback branch to obtain `Ri`. If that would lie below
  the punch tip, the punch governs `Ri` and its released radius is derived from the same relation.
  R1 (2026-10-14) replaced the process's own `T/2` neutral axis with the stock's K table, in
  development and in the springback angle relation alike: one neutral fibre, so a loaded
  stroke conserves exactly the developed length (`Sheet.evaluateStroke` checks it). `T` stays in
  the radius relation, which is about stress through the thickness. `AirBending.radii` gives
  the released and loaded radii alone (what development and default radii use); `predict`
  adds depth, overbend, force and the tool limits. Signed angles retain their bend direction.
- With `beta = abs(loaded angle)/2`, `a = V/2`, shoulder centre height `-rd`, and loaded
  inner radius `Ri`, the common tangent gives `h*cos(beta) + a*sin(beta) = Ri + T + rd`.
  Punch-bottom depth below the die top is `rd + Ri - h`. For a tip smaller than `Ri`, internal
  tangency at the bottom shifts the punch centre by `Ri-rp`; its bottom position is unchanged.
  Tests independently recover the tangent angle from the centre distance and numerically solve
  depth at every degree from 20 to 150 for nine thickness/radius combinations (1 micrometre
  tolerance). Unsupported tool contact and included-angle limits have named diagnoses.
- A `CalibrationTable` keyed by (material lot, thickness, punch, die, angle band) stores
  measured corrections (depth offset, final inner radius) that override the analytic values.
  SM6b uses exact thickness and tool identities and half-open magnitude bands `[first, last)`;
  overlapping bands for one key are rejected. A prediction applies calibration only with an
  explicit lot. Its measured final radius derives a fresh loaded radius and analytic depth,
  then the measured depth offset is added. A measured radius incompatible with the punch is
  diagnosed rather than clamped. Tables and entries are immutable; no nearest-key fallback.
- With a process, the flat pattern is computed for the radius the chosen tooling produces,
  on the stock's K-table neutral axis.

**SM-D9. The press brake is an ordinary MachineKit assembly.**
- Ram on prismatic joints driven by two hydraulic cylinders. The torsion bar of the reference
  machine is a coupling Y2 = Y1 (X5 coupling). A closed-loop Y1/Y2 machine is a variant without
  the coupling and with a linear scale per side.
- Hydraulic cylinders are actuators on the same process-driven-joint mechanism as MT5's
  pneumatic ones (one mechanism, a second actuator kind; never a parallel implementation): force
  `p·A`, speed limited per phase (approach, working, return) by pump flow, the phase change at the
  speed-change point.
- SM12 hydraulic verification: a flow-limited drive compensates measured contact load up to
  the pressure-derived force ceiling. Its nonzero-command response retains the existing 50/s
  rate; zero command closes the fluid path and requests stopping within one physics substep,
  bounded by that same force ceiling. Joint limits, brakes and transmission equalities are
  never compensated. Ordinary velocity drives keep their existing behaviour. Native checks
  cover unloaded equivalence, loaded flow, pressure overload, joint stops and valve closure.
- The mechanical depth stop is its own axis (motor + screw) on stop-controlled machines.
- Backgauge X (and optional R) are axes with servo drives and X7 transmissions; fingers are parts
  with contact switches (MT5 `addSwitch`).
- The reference gravity-return finger has a passive hinge and an explicit critically damped
  mechanical stop. Its assumed 1 mrad compression stores the full nominal gravity-drop energy:
  `k = 2 m g Δz / δ²`, `τ = sqrt(Ihinge/k)`, using the box inertia about its hinge and
  standard gravity 9.80665 m/s². Stock contact uses the same assumed elastic response. These
  are reference simulation assumptions, not manufacturer measurements. Shape contacts and
  joint stops derive physics substeps so each positive time constant spans at least two physics
  steps. A stock-contact test advances to the contact datum, and verifies fault-free runtime
  observations throughout gravity opening, contact closure and release.
- Tools are catalogue parts (Promecam-style punches and dies in segments, SM7). A
  `ToolClamp` capability is manual or powered (lock/unlock output + state sensor, shaped like
  `ChangerLock`).
- Machine profile: `StopControlled` (WC67Y + E21-class mechanics) or `ClosedLoopY1Y2`. The
  profile declares what the controller can know and do; the planner and players read it.

**SM-D10. Bend order is a search over sheet states.**
- State: completed bends, part orientation relative to the press (which side up, which end
  toward the backgauge), current grip, current station.
- Action: bend `b` at station `s` with orientation `o` and gauge edge `g`, or regrip (at a regrip
  station, or in the press while the ram holds the part at the clamping point), or flip.
- Feasibility per action:
  - tooling valid for the bend (SM-D8), flange at least the minimum;
  - a gauge edge exists: a part point that touches a finger at reachable X (and R, if the machine
    has R) in the state before the stroke. X and R come from the evaluated `SheetState` in the
    press frame, not from a formula; the "first bend = mould-line distance, later = b + flange
    difference" rule is a test oracle;
  - no collision between the part and punch, die, ram, frame and backgauge, sampled through the
    whole stroke (angle 0 → loaded angle);
  - the grip stays valid: the gripped wall is not in the bend zone, the gripper clears the tooling
    through the swing, the robot can reach the grip path (IK with margin);
  - station segments leave gaps where earlier flanges must pass (box bending).
- Cost: a time model (handling, flips, regrips, station moves, backgauge moves, bend time).
- Phase-B search combines the required flip/regrip preparation and a checked bend into one
  transition. It charges the preparation and retains its markers in `BendProgram`; handling
  between setups is assumed free of motion constraints at this stage. Phase C must validate
  the actual handling paths and regrip support through its robot/process adapters.
- A grip's in-plane rotation belongs to its stock attachment, about the outward stock normal.
  Rotate both the supported footprint and its frame; candidate bounds follow the rotated
  footprint. A different attachment rotation requires regripping and participates in the time
  comparison. Never hide an offset tool's roll in a robot target or infer it from a collision.
- The finite setup domain uses installed segment/material-seam endpoint and horn-relief events, finger datums
  and the midpoints between adjacent events. Search exhaustion proves no sequence in that
  explicit domain, not infeasibility over continuous placements. Node/setup budget exhaustion
  is a separate result and never a physical collision diagnosis.
- Search: best-first with an admissible heuristic: sum each remaining bend's minimum hydraulic
  cycle, mandatory handling and checked withdrawal across installed stations, plus the minimum
  required stock-face flip. Registration, station moves and regrips are omitted from this bound.
  If no
  sequence exists, return the deepest failing states with named reasons ("flange B3 shorter than
  minimum 8.4 mm at V12", "flange W2 hits punch at 62°").
- Collision goes through a narrow interface `SheetCollisionQuery`. Every piece involved is a
  convex prism: walls decomposed into convex pieces of their outline, bend zones into a few
  segments, tool segments (gooseneck profiles split into convex parts), and the machine as a few
  boxes. The first implementation was an interim separating-axis test. CL2–CL4 are now on
  local main `0650f8ee4`; `CoalPrismQuery` uses CollisionKit's native signed convex distance
  for press-frame mm, with explicit per-query ownership and a common translation removed.
  Native coordinates are micrometres so EPA's absolute tolerance stays below the default
  mm penetration tolerance. Coal's finite normalized returned direction supplies a positive
  support-gap clearance certificate, not its estimated witness-point distance. The interim
  implementation is deleted; uncertainty and exact material refinement remain unchanged.
- Curved approximations retain their geometric error. Prism overlap alone cannot diagnose a
  physical collision at intended rounded contact. Refine those pairs against the exact authored
  line/arc tool sections and evaluated bend sectors where their extrusion axes admit an exact
  section query. Clip to the real bed interval and preserve developed cuts. Unsupported axes or
  curved wall approximations request the general error-aware query; never exempt a whole active
  bend, wall or tool body. This refinement remains when the interim prism SAT is replaced.
- MachineKit must not depend on RobotKit, so the planner does not use `robotkit.tool.ConvexSolid`.
- An uncut bend also admits an exact query against any convex prism: transform into its own
  extrusion frame, clip the obstacle to the finite bend width, then intersect its projection
  with the exact flat/annular material section. This works for arbitrary bend-axis directions.
  Do not use that projection for a cut bend whose material varies along the axis, or treat an
  approximate tool prism as exact material.
- Exact directional support intervals can also certify bend/tool separation for arbitrary
  extrusion axes. The bend's radial and along-axis endpoint coordinates and stationary angular
  events give its exact support; the original line/arc tool section gives the tool support.
  Partition the tool cap into exact regions before checking separating directions, preserving
  their union. A cut bend uses the uncut strip as a containing bound. A successful separating
  direction proves clearance; failure to separate still requests the material query and is
  never a collision verdict. This removes isotropic chord-error ambiguity at planar contact
  without exempting any rounded material or tool body.
- General curved-body clearance uses unit-axis support gaps: a gap larger than the sum of
  the boundary errors proves separation. Collision requires overlap of physical material,
  proved by exact section refinement or face-inset prisms. The error contract includes a
  boundary correspondence preserving material interior, not just a Hausdorff distance.
  Insetting every piece face by its error keeps material inside the authored body; artificial
  decomposition faces only shrink that certificate. Cases between the two certificates
  remain an explicit unresolved result requiring refinement, never an assumed collision or
  clearance. Named stroke failures retain typed owners, sample index and active bend angle.
- Backgauge withdrawal is an explicit `BackgaugeStroke`: register at the setup X/R, hold the
  flat stock at first punch contact, sample withdrawal of X, then bend at the withdrawn X.
  Check fingers and carriers through both phases, within axis travel. The caller supplies
  withdrawal distance; no universal retract distance or finger-contact exemption is inferred.
- Exact wall/prism refinement transforms the obstacle into the wall's extrusion frame, clips
  it to the finite stock thickness, and intersects its projection with the unchanged exact
  line/arc outline, including holes. This supports arbitrary wall orientations and surface
  tangency without exempting the gripped wall. Phase-B `GripCheck` uses an explicit rectangular
  suction patch and outward gripper box; the complete patch must lie on wall material. Its
  wall-local grip frame follows FK and points out of the selected stock face. Check every
  tool, machine volume and sheet body through withdrawal and the sampled stroke. Phase C
  adds robot reach/IK through the same function-only interface.

**SM-D11. In simulation the sheet is welded wall bodies whose relative poses are the sheet's FK.**
- Saved cells carry the authored sheet graph as native-free, typed ProjectKit records, in
  millimetres. `SheetDefinition` version 1 stores nominal seam attachments, cut and relief
  origins, stock rules, placement and rips (v3 since R3: identity counters belong to the authoring
  ledger, not the graph snapshot). CadKit restores and validates
  the graph; allowances, folded poses and solids are rebuilt. Feature documents share the
  same stock conversion. Tessellation never supplies authored sheet semantics.
- Each wall (and each bend zone, as a few segments) is a MuJoCo body with convex geoms. Neighbours
  are joined by weld equalities whose relative pose is the evaluated sheet geometry.
  `SheetState` retains the design limits; `ManufacturedSheetState` records actual loaded
  and released angles, including prior manufacturing errors, with the same developed blank.
- Outside the press the sheet is free (falls, rests, is gripped by contact). During a stroke the
  bend angle is process-driven: angle from ram depth through `BendProcess`, and the weld relative
  poses are updated each tick. On release, springback sets the final angle.
- In the press frame, the part's bend line stays at the punch tip and both sides rotate up by half
  the current bend angle; the back flange slides along the fingers (which retract, as the real
  retract function does).
- SM12 API verification: `nksim_closure_create` returns no removable handle or relative-pose
  setter. MuJoCo builds weld `eq_data` only during model construction; the generic joint API
  exposes targets and brakes, not weld rest-pose changes. Use the fallback: animate the bend
  kinematically and rebuild its physical bodies once per completed bend. The welder bead
  swaps display geometry only, so it cannot supply the physical geometry replacement.
  Outside the press, removable fixed tree joints provide rigid wall connections.
- The fallback uses `SimulatedSheet` in MachineKit's process overlay. During a stroke it
  resolves current carrier targets before driving all patches; release measures native wall
  normals, applies recovery, and rebuilds children while preserving the root body and clock.
  Suction resolves current wall bodies through a function-only payload interface while carrying
  the stable sheet root. Bend patches are not sealable walls; released child bodies are queried
  anew. RobotKit owns this generic root/contact protocol, and MachineKit supplies the sheet adapter.
  Developed patches retain exact stock mass and centroidal inertia. Density is an explicit
  kg/m³ input; collision subdivision bounds surface error to 0.05 mm by default, rather than
  fixing an arbitrary segment count. The fully elastic limit of the recovery relation releases
  to zero angle; an optional actual material lot affects recovery without changing the blank.
  Source scenes bind each authored graph to one free occurrence through typed `SceneArtifactSheet`
  records (scene version 33), with actual starting angles and an explicit patch-resolution setting.
  Physical density comes from the occurrence's existing material record. Joint members, duplicate
  stock identities, invalid actual angle identities and invalid resolution are rejected. The app
  restores graph semantics through CadKit, uses current native patches for display and clearance,
  and rebuilds children at the original creation frames after a native reset while keeping the root.
- **Rejected:** FEM or flexible bodies. Accuracy comes from the process model and calibration,
  not from simulating the metal.

**SM-D12. The robot follows the measured ram, through compliance it does not need to control.**
- Registration: approach the fingers, creep until both finger switches make, then hold. Position
  control plus contact sensing; no robot force control.
- Registration entry and direction belong to the bound press process frame. Resolve them through
  the installed press and robot root poses; the reach-study arm origin is not an installed cell
  root. Lower at an explicit gap before horizontal registration and observe settled translation
  and rotation before creeping. The 0.05 mm distance limit also governs physical registration
  before transferring ownership; a displaced sheet fails instead of snapping to the press.
- Observe the material-grip-to-mounted-tool transform from the held stock's wall and tool poses.
  Preparation, loaded following and unloaded following use that same transform. The physical
  sheet and predicted grip target share manufactured motion from the actual starting angles.
- Follow: the gripped wall's press-frame pose is a function of the measured ram position
  (manufactured angles from the fixed blank and process model). The robot runs it as a streamed servo task (`ServoSession`)
  keyed to the ram position input, never to time. The same code drives a real press whose speeds
  drift with oil temperature.
- The bounded velocity task compares linear and angular errors through an explicit angular
  length in metres/radian. Bend follow derives it from its declared linear/angular speed caps;
  do not minimize unscaled metres and radians as if they had the same physical meaning.
  Feedback uses the measured TCP and measured ram target; queue-extrapolation trials were not
  retained. The SM13 cell declares 0.5 mm/s metered working flow under its assumed 2 rad/s²
  arm cap; its planner and exported drive derive from that same phase-speed configuration.
- The gripper deviation from the gripped wall during the follow is measured in simulation and
  reported. The acceptance limit stands for what a real gripper's passive compliance must absorb.
- Ownership during a stroke: from the clamping point until the ram opens, the press owns the
  sheet (SM-D11). In simulation the native motion carrier transfers to the press at clamping;
  the suction seal and vacuum remain on. The tool resumes carrying the same root from its
  measured pose when the press releases it. Valve-off clears the seal and only releases motion
  owned by that tool, so it cannot release a press-owned sheet.
  The robot follows the gripped wall's predicted pose and the deviation is measured between the
  TCP and the wall's grip frame.
- After measured decompression and ram top, the bend skill retains stock ownership through
  an explicit tooling-clear withdrawal in the bound press frame. It observes TCP arrival and
  brakes before succeeding. Ordinary transfer then checks the held stock at full clearance;
  process contact is never a permanent die/stock exemption.
- Grippers: a vacuum gripper (the existing suction capability and `holdObjectOnLink`, unless a
  contact-based vacuum model exists by then) for loading, following and unloading; MT8's parallel
  gripper later for small parts and edge grips. Tool choice per part is the planner's.

**SM-D13. Two controllers, signals as wires (reuse MT-D1..D3).**
- The press controller owns ram, depth stop, backgauge and tool clamps; the robot controller owns
  the arm and gripper.
- SM13 uses a distinct `PressBrakeController` cabinet kind. Passive finger coordinates have
  explicit joint-switch source records naming their actual component output terminals; input
  wires derive the owning cabinet. No actuator is invented for an observed hinge, and neither
  a guessed member name nor an unwired sensor supplies controller ownership. The authored
  machine description is schema 19 and the scene artifact is version 33; runtime assembly
  schema 10 already expresses joint/sensor ownership and does not change. Older descriptions
  and scenes are rejected; no migration or compatibility alias is provided.
- The two-controller assembly derives the nineteen protocol wires from the canonical request
  and feedback declarations. General field-output channels belong to the cabinet physically
  wired to the tool terminal. Explicit process and tool declarations establish their stop
  policies before remaining cabinet outputs receive generic digital defaults; suction therefore
  retains vacuum through a commanded stop and clears it on emergency stop.
- `processkit.pressbrake.PressBrakeInterface` is a pure state machine on the press controller, the press brake's
  counterpart of MT7's `RobotInterface`:
  - inputs: `robot.request_stroke`, `robot.request_clamp_only`, `robot.request_open`,
    `robot.program_step(n)`, `robot.clear`, `robot.fault_reset`, finger switches;
  - outputs: `press.ready`, `press.backgauge_in_position`, `press.at_top`, `press.clamping`
    (pinch point reached), `press.at_bottom`, `press.decompressed`, `press.alarm(code)`, and the
    ram position as an analogue input to the robot controller;
  - interlocks: a stroke starts only with backgauge in position, part registered (fingers made)
    and the robot holding; open only after bottom or on request at clamping; every request times
    out into an alarm.
- SM11 control images are immutable typed records. Closing requests are rising-edge triggered;
  maintained requests cannot repeat a stroke. The selected program step must match the positioned
  step and remain fixed until top. Finger registration and robot holding remain required through
  approach; after the pinch point the press owns the sheet, so gauge withdrawal may release those
  inputs. A full stroke pauses at clamp until measured backgauge withdrawal, then closes to depth.
  Clamp-only and bottom are acknowledged dwell states; open requires a held/clear robot and measured
  decompression before return. Each pending physical phase has a named timeout; safety loss or
  inconsistent feedback latches a hold alarm. Reset requires a fresh request, safe/decompressed top,
  robot clear and no motion request. The simulation adapter supplies the hydraulic command feedback;
  hardware requests stay behind the certified machine controller.
- The SM11 simulation adapter positions X/R and the depth stop through MotionKit and samples
  real joint-switch frames and ram travel. Its flow-limited hydraulic model has no chamber-pressure
  transient state: simulated decompression requires measured lift from the opening request's
  ram position plus net closing actuator effort below explicit saved limits. These limits are
  simulation assumptions, not certified hydraulic pressure measurements. The rigid registration
  fixture stays behind the tool line; deforming stock under the tools belongs to SM12.
- Tooling collision geometry reuses `ToolSegment.collisionPrisms(0.01)` through the existing
  component collision-hull facet. The 0.01 mm conservative section approximation preserves die
  grooves, punch necks and horn relief in physics; CAD geometry still supplies mass and inertia.
- SM11 timing acceptance includes the backend's finite velocity-mode response, exposed by
  `MujocoSimWorld.velocityResponseRate()` from the same native constant used by the solver.
  A fixed-tick unloaded reference integrates the configured approach/working/return speeds
  and that response; measured flow-phase durations must agree within 5%. Home valve neutralisation
  uses measured zero travel, then the interface waits for the physical top switch to acknowledge.
  Report that compliant-stop settling latency separately (90 ms in the initial measured fixture);
  it is not hydraulic flow travel and retains the opening request's deadline. The instantaneous-switch
  ideal underpredicted speed-change overshoot and overpredicted approach time by about 9%.
  Planner ideal timing and native velocity response remain unchanged; no gain is tuned to a test.
- Simulated safety (e-stop chain, fence, mode selector, light curtain muted in automatic) is
  modelled as signals for behaviour tests only. On hardware, safety is hardwired and certified
  (SM-D14).

**SM-D14. Hardware: replace the positioning controller, never the ram's safety.**
- Level 1 (bring-up): keep the machine untouched; add a start relay wired through the machine's
  safety circuit, a ram linear scale and the top-of-stroke switch.
- Level 2 (target): replace the E21-class controller: our controller drives backgauge X (+R) and
  the depth stop with servo drives in step/dir mode, reads the ram scale, the top / speed-change /
  bottom switches and finger switches, and starts strokes through the same relay.
- Level 3 (our software switching ram valves) is **rejected**. EN 12622 requires the closing
  stroke's safety functions at the highest reliability class; a certified safety controller
  keeps final authority over valves, e-stops, curtain and guards, and our controller only
  requests.

## Reference numbers (fixed in SM7, SM8a, SM13; assumed until checked against a spec sheet)

| Item | Value |
|---|---|
| Press class | WC67Y-style, 40 t, 1600 mm bed, torsion bar, mechanical depth stop |
| Stroke / open height / throat | 100 / 320 / 230 mm |
| Speeds | approach 80 mm/s, working 8 mm/s, return 70 mm/s; speed change 10 mm above sheet |
| Backgauge | X 500 mm servo + ball screw, ±0.05 mm; R 120 mm optional; 2 fingers with contact switches |
| Tooling | Promecam style; punches straight 88° R0.6, gooseneck 88° R0.6, acute 30°; dies V8/V12/V16/V22 (single) and a 4V block; segments 10, 15, 20, 40, 50, 100, 200, 300 mm plus horns |
| Material A | 1.5 mm mild steel, UTS 400 MPa, yield 250 MPa, E 205 GPa, density 7850 kg/m³ |
| Material B | 1.0 mm 5052-H32 aluminium, UTS 228 MPa, yield 193 MPa, E 70 GPa (springback contrast) |
| Cell | cobot class picked by the SM13 reach study (start `Reach1300`), provisional 18 × 18 mm contact footprint with four 8 mm cups and 200 mm flange offset, blank stack table, centring (squaring) table, regrip table, outfeed table, fence; tool dimensions assumed, holding capacity not inferred |

Demo parts (all in material A unless noted):
- **P1** L-bracket 100 × 60 × 40, one 90° bend.
- **P2** U-channel 120 long, flanges 40 / 60 / 40, two bends the same way.
- **P3** Z-bracket, two bends in opposite directions (needs a flip).
- **P4** Hat section with short lips, four bends (the last needs the gooseneck).
- **P5** Tray 150 × 100 × 25, four flanges with corner reliefs (segmented punch with gaps; box
  bending).
- **P6** P2 in material B (springback and calibration contrast).

SM1 fixes the unspecified demo details in `SheetDemoParts`: reference R = 1 mm and ANSI
K = 0.38 are assumed until process-selected tooling in SM6. P3 is 120 long with a 60 outside
web and opposed 40 outside legs (78.5 overall height). P4 is 120 long with a 60 outside crown,
40 height and 20 outside lips (97 overall width, accounting for shared thickness). P5 has
2 mm square corner reliefs. All straight leg lengths derive from the drawing dimensions and
setbacks; these define new fixtures, with no existing baseline-number changes.

## Steps

### Phase A: sheet metal design (CadKit; can start now)

**SM0. Base and setup.**
- Worktree `/home/joao/dev/materia-worktrees/sheet-metal`, branch `sheet-metal`, rebased on local
  main 38601ac61 on 2026-10-04. Commit on this branch; do not create other branches.
- Populated at the pins: `haxeon` 8521d494 (with `.tools/` and `out/haxeon_runtime.hdll` copied
  from the `machine-tending` worktree, same pin) and `nativekit` 88cb8f88. The other submodules are
  empty; `/home/joao/dev/materia-cache/claude-scratch/sm-populate.sh` fills them from local checkouts
  that have the pinned commits (needed for the full gate). After merging a newer `main`, re-check
  `git submodule status` and move any changed pin the same way (fetch the sha from a checkout that
  has it, never `--shared`). Write guarded paths in destructive commands (`"${WT:?}"/...`).
- CadKit native: `cadkit/core` is unchanged between origin/main 3fd620e4 and 38601ac61, so use
  `CADKIT_BUILD_ROOT=/home/joao/dev/materia-worktrees/topological-naming/cadkit/build/debug`
  until native work is needed. SM3k prepares the local prebuilt-OCCT build for trimmed bend
  regions before SM5; the shared checkout's build lacks `cad_shape_stamp_names`.
- When native work needs a build (SM3 mapped bend regions, then SM5): configure CadKit in the worktree with
  `CADKIT_OCCT_DIR=/home/joao/dev/materia-cache/occt-f1dc4efb-release` set **before** the first
  configure (`-DCADKIT_BUILD_OCCT=OFF`). Never build OCCT.
- Tests: `cadkit/scripts/test-haxeon` with `CADKIT_SMOKE_ENTRY=<entry>`. Add a
  `SheetMetalSmoke.hx` entry in `cadkit/haxe/tests/` and keep `HaxeonSmoke` passing.
- Gates: `/home/joao/dev/materia-cache/claude-scratch/sm-suite.sh <tag>` (quick: cadkit,
  SheetMetalSmoke, projectkit, manufacturingkit, machinekit) and `sm-suite.sh <tag> full` (adds
  `haxeon workspace test` over `materia.workspace.json`, the app build and the project-source
  tests). Phase C steps that touch RobotKit or ProcessKit also run
  `tools/robotkit-restructure-suite.sh <build-root>` (all stages) at their final commit.
- Disk: check `df -h /` first (12 GB free on 2026-10-04). Populate other submodules only when a
  later step needs them.
- Read `cadkit/ARCHITECTURE.md`, `cadkit/haxe/MODELING.md`, `cadkit/plans/TOPOLOGICAL_NAMING.md`
  before writing code; match their conventions.

**SM1. The sheet core (pure Haxe).**
- `cadkit.sheetmetal`: `Sheet`, `Wall`, `WallOutline` (loops of `Segment` = line or arc, 2D),
  `Bend`, `Rip`, `SheetSide`, `BendRule`, `KFactorTable` (ANSI/DIN input), `SheetMaterial`
  (thickness, bend rule, optional mechanical data for SM6), `SheetState`, `SheetEvaluation`
  (wall and bend-zone frames), `SheetDiagnosis` with codes (`sheet.no-bend-rule`,
  `sheet.closure-gap`, `sheet.bend-edge-mismatch` (bend edges of unequal length or not straight),
  `sheet.self-overlap`, `sheet.radius-too-small`, ...).
- Ids are permanent: they are allocated monotonically and never reused (by `SheetIdentityLedger` since R3).
- Operations: `addWall`, `addBend(wallA, edgeA, wallB, edgeB, angle, radius)`, `rip`, `cutHole`,
  `evaluate(state)`, `flat()`, `folded()`, `bendAllowance(bend)`.
- Length-spec helpers for features: `Leg` (straight length), `OuterSharp` (offset `(R+T)·tan(θ/2)`),
  `InnerSharp` (`R·tan(θ/2)`), `Tangential` (differs from `OuterSharp` above 90°: offset `R + T`).
  Refuse `OuterSharp`/`InnerSharp` above 179°.
- Tests (pure, no native):
  - FreeCAD's known answer: T 2, K 0.38, r 1.64, 90°, leg 48.12 → flange 51.76, mould-line
    distance 50 (±0.01);
  - BA, OSSB, BD against hand-computed values for 30°, 90°, 135°;
  - FK invariants: `evaluate(flat)` puts every wall in one plane; a wall's frame after folding and
    unfolding returns to the start within 1e-9; the neutral-line length across each bend equals
    `BA` in every state;
  - P1–P5 sheets built by code: folded bounding boxes match the drawn dimensions;
  - a closed box without rips reports `sheet.closure-gap` when a flange length is changed;
  - DIN K input equals twice the ANSI value.

**SM2. Solid generation and naming.**
- `SheetSolid.build(sheet, state):Shape` per SM-D4, using `cad_shape_extrude`, `cad_shape_revolve`,
  `cad_fuse`, then `cad_shape_seed_names` for faces (and edges where faces cannot name them).
- Any state can be built, not just folded and flat (planning previews and debugging use it).
- Tests:
  - `cad_shape_valid` for P1–P5 folded and flat;
  - folded volume equals `Σ wall area·T + Σ θ·L·T·(R + T/2)` within 1e-6 relative; flat volume
    equals `Σ wall area·T + Σ BA·L·T` (they differ unless K = 0.5; assert both);
  - every face name is present and unique; names are identical after changing a flange length,
    an angle or a radius;
  - planar/cylindrical face kinds where expected (`cad_face_surface_kind`), bend axes from
    `cad_face_axis` match the evaluation's bend frames within 1e-6.

**SM3. Sheet features in the document.**
- `SheetFeature extends Feature` (SM-D5) with `sheet()` and the folded shape as `shape`.
- Features (each with `serializationType`, parameters through `registerParameter`, codec branches
  in `DocumentCodec`, builder helpers in `DocumentBuilder`). Saved feature additions extend the format: bump `DocumentCodec.VERSION` and regenerate
  fixtures and examples with the current serializers, with no reader for the old version:
  - `sheet-base`: from a closed constrained-sketch profile, thickness, material reference, side
    (profile is side A or side B);
  - `sheet-edge-flange`: on one or more wall edges (persistent references to
    `wall:<id>:edge:...` faces); parameters `angle`, `length`, `lengthSpec` (Leg, OuterSharp,
    InnerSharp, Tangential), `position` (MaterialInside, MaterialOutside, BendOutside, Offset +
    value), `radius` (defaults to the material's), `gap1`, `gap2`, `extend1`, `extend2`, relief
    `type` (None, Rectangular, Obround) with `width`/`depth` or a factor of T;
  - `sheet-hem`: closed, open (gap) or teardrop, length;
  - `sheet-cut`: a sketch on a wall face (side A or B), through the wall; holes may cross a bend
    only if the bend zone is cut too (the cut is mapped to the flat pattern and back exactly);
  - `sheet-rip`: along an edge between two walls that would otherwise form a loop;
  - `sheet-corner` (closing two adjacent flanges: gap, overlap, corner relief round/square) can
    land after the rest; record it as a sub-step. Gap is the perpendicular stand-off of a
    non-overlapping flange end from its mate's full thickness slab. An overlap names the flange
    whose end extends beyond its mate's far face by the stated perpendicular overlap; the mate
    retains the stand-off. Oblique corners account for both thickness slabs rather than intersecting
    zero-thickness surfaces. SM3o is scheduled after SM6 and before phase B,
    so the required feature chain can proceed to flat patterns while corner closure remains explicit.
- Edits must keep wall and bend ids stable (a flange edit updates its wall and bend in place).
- Tests (`SheetMetalSmoke`): build P1–P5 through the document API; codec round trip
  (encode → decode → identical sheets and names); undo/redo of a flange edit; a flange on a
  renamed-but-surviving edge still resolves; a flange whose edge disappeared reports an
  unresolved reference, not a guess.

**SM4. Flat pattern, DXF/SVG, design checks, blank.**
- `FlatPattern.of(sheet)` per SM-D6, `cadkit.drawing.Dxf` (R12 ASCII) and `cadkit.drawing.Svg`.
- Bend table: id, direction, angle, inner radius, allowance, length, sorted by id.
- Design checks (`SheetChecks`), each a named finding with the geometry involved:
  - flat pattern self-overlap (two walls overlapping when unfolded);
  - flange shorter than the minimum for the default tooling (from SM6 when available, else
    `4·T` placeholder marked assumed);
  - hole or cut closer to a bend than `2.5·T + R` (assumed rule);
  - a bend ending inside an outline without relief;
  - inner radius below the material minimum;
  - bend line within 15° of the grain direction, when the material has grain.
- `SheetBlank.requirement(flat, order)` → `manufacturingkit` `SheetPartRequirement`.
  Material and thickness come only from the flat snapshot; typed `SheetBlankOrder` supplies
  caller-owned requirement/part identities, revisions, quantity and explicit dimensional tolerances.
  This completes the original signature, which omitted the production context required by the DTO.
  Grain-aligned export permits rotation 0; ungrained stock permits 0/90 degrees. The pure DTO
  dependency from CadKit to ManufacturingKit is acyclic and introduces no inventory state.
- Tests: DXF parses back (write a minimal reader in the test) to the same loops and bend lines;
  P5 flat pattern matches a hand-computed outline; each check fires on a crafted bad sheet and
  stays silent on P1–P5.

**SM4b. Editor integration.**
- Follow how `ExtrudeFeature`/`FilletFeature` are exposed in `app/src/EditorScene.hx` and
  `app/src/editor/ScenePropertyProvider.hx`.
- Create sheet features from the editor (base from a sketch, flange from a picked edge face),
  edit their parameters, toggle the viewport between folded and flat, show bend lines and the
  bend table, export the flat pattern as DXF/SVG.
- Before SM6 supplies the material library, the inspector requires an explicit material identity
  and ANSI K factor for a custom stock. No silent rule is created. Stock/flange form input is
  transient; the typed feature snapshot remains the saved source of truth. Flat view is session
  state and derives a fresh solid on publication, without modifying the document or its history.
  Export-plane fold intervals are mapped back to the sheet plane for the viewport overlay.
  Inspector/table/overlay share an immutable flat snapshot per publication and selected feature;
  publication invalidates it. P2 outside dimensions are verified against analytic graph bounds: the
  existing native bounds query includes triangulation deflection after viewport tessellation.
- Tests: an app test in the style of `app/tests/src/tests/CadPlateWorkflowTests.hx` builds P2
  through the editor commands and exports a DXF.

**SM5. Convert a solid into a sheet.**

Deferred by user direction on 2026-10-05: prioritize authored sheets, the process model and
the press brake. SM5a remains available; recognition and STEP conversion remain incomplete.
This changes the implementation order, not the required correctness of a future conversion.
- Native: `cad_shape_ancestors(shape, sub, kind, ...)` (edge → faces) with an indexed
  Haxe-friendly variant, a C smoke test in `cadkit/tests/core_smoke.cpp`, regenerate
  `CadKit.hxi` with `cadkit/scripts/generate-haxeon-hxi`.
- `SheetConvert.fromShape(shape, rootFace):Sheet` per SM-D7, plus a `sheet-convert` feature
  that takes any solid feature or imported STEP.
- Tests: round trip P1–P5 (`Sheet → SheetSolid → STEP export → import → convert`) gives equal
  graphs (walls, bends, angles, radii, T within 1e-6); a filleted box (non-constant thickness)
  and a part with a conical face fail with the named diagnosis.

**SM6. Bend process model.**
- `BendProcess`, `AirBending`, `CalibrationTable` per SM-D8, in `cadkit.sheetmetal.process`
  (pure; tooling geometry enters as plain numbers so CadKit does not depend on MachineKit).
- `MaterialDef` gains `mechanical {uts, yield, youngs}` (optional: not every material is
  structural) and `sheet {kFactorTable, defaultRadiusRatio, minRadiusRatio, grain}`
  (optional: only sheet materials)
  in `projectkit`. Extend the current schema, bump its version if the codec requires it, and
  regenerate fixtures and example projects; no compatibility path (repo rule).
- `BendRule.Process(tooling)`: flat pattern for a chosen punch/die.
- Tests:
  - natural radius, tonnage and minimum flange against the formulas for material A at V8/V12/V16;
  - springback: material B overbends more than material A for the same radius ratio; the solved
    loaded angle unloads to target within 0.01°;
  - depth: closed form equals the numeric three-circle construction within 1 µm over 20°–150°;
  - a calibration entry overrides the analytic depth and radius.

### Phase B: the press brake and bend planning (MachineKit; required dependencies are on main)

**SM7. Tooling catalogue.**
- No prerequisite: tooling is plain parts, with no transmissions or drives.
- `machinekit.pressbrake`: `PunchProfile` (straight, gooseneck, acute; tip radius, included angle,
  height, relief shape as a 2D polygon), `DieProfile` (V width, angle, shoulder radius, height;
  single V and multi-V blocks), `ToolSegment` (length from the standard set, horns), `ToolStation`
  (segments along the bed with gaps, x offset), `ToolLayout` (stations on a bed),
  `ToolClamp` capability (manual or powered).
- Geometry: segments are extrusions of the profile, one part each (honest convex hulls; concave
  gooseneck profiles split into convex parts like MT-D10).
- Tests: catalogue rows; a station's length equals the sum of segments; a layout rejects overlapping
  stations and stations past the bed.

**SM8a. The press brake assembly (unblocked: X7–X10 are on main).**
- `machinekit/examples/press-brake/PressBrake extends MachineAssembly`, in the cnc-router idiom:
  side frames, bed, ram on prismatic joints, torsion-bar coupling Y2 = Y1 (profile
  `StopControlled`), depth-stop axis (motor + screw), backgauge X (+R), fingers, front sheet
  supports, light curtain part with a `Signal` port, tool clamps, a `ToolLayout`.
- Drives through main's APIs: `addTransmission` with typed `Transmission` sources, `supportScrew`,
  `addMotor(id, joint, motor, driver, margin, ?gearbox)` with `ServoMotor` + `MotorDriver` for the
  backgauge and depth stop, `addEncoder`, `LinearScale` on the ram. Backgauge X is a ball screw if
  MT1's `BallScrew` is on main by then; otherwise a timing belt from main. Record which, and
  switch to the ball screw when it lands.
- The hydraulic cylinders are parts (bore, rod, stroke) mated to the ram; their actuation is SM8b.
- `PressGeometry.of(pressBrake)` derives SM9's plain-number geometry from the assembly, and a
  check asserts it equals the reference `PressGeometry`.
- `PressBrakeChecks` in the MachineKit smoke suite: tonnage capacity vs the SM6 formula for the
  bed length; the structural mount opening accepts the tallest tooling throughout the nominal stroke;
  conservative P1–P5 swing envelopes clear the ram beam and rear throat throughout that stroke;
  backgauge reach covers the demo envelopes; BOM. Installed tool contact/collision feasibility
  belongs to SM9/SM10, since nominal mechanical travel includes positions beyond a safe tool stroke.
- `press-brake/materia.project.json` and a Start-page entry showing the machine alone (joints
  moved by the editor, no actuation yet).

**SM8b. Hydraulic actuation.**
- Prerequisite: MT5's pneumatic actuators and process-driven joints are on local `main`
  (`git log --oneline main | grep 'machine tending MT5'` shows the MT5 completion commit, and the
  `Pneumatic` actuator kind exists in projectkit). Until then this step is blocked.
- Add the `Hydraulic` actuator kind beside `Pneumatic` on the same mechanism (bore, rod, stroke,
  supply pressure, phase speeds, speed-change point), `addCylinder` for the ram cylinders with a
  valve block part, and the switches (top, speed change, bottom, finger contacts) through
  `addSwitch`. Bump the projectkit format and regenerate fixtures.
- `PressBrakeChecks` in the MachineKit smoke suite: tonnage capacity vs the SM6 formula for the
  bed length; the structural mount opening accepts the tallest tooling throughout the nominal stroke;
  conservative P1–P5 swing envelopes clear the ram beam and rear throat throughout that stroke;
  backgauge reach covers the demo envelopes; BOM. Installed tool contact/collision feasibility
  belongs to SM9/SM10, since nominal mechanical travel includes positions beyond a safe tool stroke.
- `press-brake/materia.project.json` and a Start-page entry showing the machine alone with a
  scripted stroke.

**SM9. Single-bend setup.**
- It takes a `PressGeometry` (bed, die-top height, punch line, ram envelope, backgauge travel and
  finger shape/contact datums, as plain numbers in `machinekit.pressbrake.planning`) rebuilt
  from the installed SM8 assembly. An independent reference fixture checks those dimensions.
- Manufacturing acceptance parts take explicit stock and derive each signed bend radius and
  setback from it, retaining the default reference parts. Manual lateral finger spacing is an
  authored assembly setup; planning contact datums come from the physical connectors.
- Loaded stroke evaluation uses `Sheet.evaluateStroke`: only the active bend may exceed its
  design angle, bounded by a compatible typed process result. The authored target, radius and
  neutral length remain unchanged; incompatible process radii or allowances are diagnosed.
- `BendSetup.plan(sheet, state, bend, station, orientation, gaugeEdge, process)`: backgauge X and
  R from the evaluated state in the press frame (SM-D10), depth and overbend from SM6, tonnage
  check, minimum flange check, finger contact points and press-frame stroke poses/bounds.
  The sampled bounds serve broad-phase rejection; SM10 checks actual convex geometry through
  those stroke poses before declaring a collision-free setup.
- Tests: first-bend X equals the mould-line distance and later bends equal `b + flange difference`
  (FreeCAD's rule) on P2; tonnage refusal on an over-long bend; a short flange refused with the
  named reason.

**SM10. Bend sequence search.**
- `BendSequencer` per SM-D10: states, actions, feasibility, cost, best-first search, diagnostics.
  `SheetCollisionQuery` with the Coal convex-distance backend (SM-D10); do not merge the
  `collision` branch.
- Output `BendProgram`: ordered steps (station, orientation, gauge edge, X, R, depth, overbend,
  checked backgauge withdrawal, grip, regrip/flip markers, expected time).
- Robot grip feasibility is a pluggable check (`GripCheck`): Phase B uses a geometric stand-in
  (gripper box on the chosen wall, clearance against tooling through the swing); Phase C plugs
  in IK.
- Tests: P1–P4 find sequences; P3 contains a flip; P4 uses the gooseneck for its last bend;
  P5 uses gapped punch/die rows without end-relief horns; a crafted part with a flange that hits
  the punch in every order returns the collision diagnosis; the search is deterministic.

### Phase C: simulated press and bending cell (after machine-tending MT3, MT5–MT8 and MT10 are on main)

**SM11. Simulated press and its interface.**
- Prerequisites on local `main`: SM8b done, and machine-tending MT6 (controllers, `CellSignals`)
  and MT7 (`RobotInterface` pattern) merged. Otherwise blocked.
- Hydraulic ram as a process-driven joint (MT5 style) with phase speeds and the speed-change point;
  depth stop and backgauge on the press controller; finger switches; retract of the fingers as
  the ram passes the clamping point.
- `PressBrakeInterface` (SM-D13) as a pure state machine with pure tests for every interlock and
  timeout.
- Scripted test without a robot: a rigid plate placed against the fingers by script, stroke to
  the clamping point and to depth. Verify the interface's signal sequence; measured hydraulic
  flow-phase durations match the phase speeds with the backend's declared finite velocity response
  within 5 %. Report the physical top-switch settling delay separately (SM-D13).

- Bottom acknowledgement requires measured ram travel to reach programmed loaded depth.
  Backgauge/depth-axis positioning tolerance must not end the working stroke early: its
  0.1 mm window caused a 0.746-degree under-bend in the slow SM13 cell.

**SM12. The sheet in simulation.**
- First verify weld equality relative-pose updates at runtime in SimKit/MuJoCo (SM-D11); record
  the result here and choose the main path or the fallback.
- `SimulatedSheet`: bodies per wall and bend segment, welds from manufactured bend angles, free outside the
  press, process-driven bend angle from ram depth during a stroke, springback on release.
- Tests: angle-vs-depth matches `BendProcess` within 0.1°; the clamped wall does not slip on the
  die (< 0.05 mm); a free bent part rests stably on a table; material B ends further from the
  loaded angle than material A.

**SM13. The bending cell, one bend.**
- `machinekit/examples/press-brake/BendingCell`: press, cobot (`CobotArm` class from the reach
  study), vacuum gripper `ArmTool`, blank stack table, centring table, regrip table, outfeed table,
  fence, controller cabinets and wiring.
- Prerequisites on local `main`: SM11, SM12, and machine-tending MT3 (`CobotArm`), MT8 (gripper
  kind) and MT10 (mission steps) merged.
- Reach study (`BendingReach`, like MT4's `TendingReach`): grip poses on P1–P4 at the press through
  their whole swing, the stack, the centring and regrip tables, with 10 % joint margin; start with
  `Reach1300` (the bed and the tables spread wider than the tending cell), try `Reach850` on a
  riser, record the class and riser here.
- Mission steps: reuse MT10's `signal`, `waitFor`, `moveVia`, oriented `pick`/`place`; add `bend`
  (register to fingers by creeping until both switches make → `request_stroke` → follow streamed
  from the ram position → release or keep → retract) and `regrip`. The `BendFollow` skill and the
  press-handshake device live in ProcessKit (`processkit.skill`, `processkit.tool`, beside the
  welder's), per the restructured layout; RobotKit only gains generic pieces, and only if the
  package checker allows them. Follow streams through MotionKit's `ServoSession` on execution plans.
  App `MissionPlayer` mapping and scene validation as for the weld step.
- Registration uses the two measured `press.finger_left` and `press.finger_right` cabinet
  outputs. `press.ready` reports machine readiness and does not imply contact with either finger.
- `BendingMission.generate(cell, part, program)` from the SM10 program.
- Acceptance (`ProjectSourceTests.checkPressBrakeCell`, MuJoCo): P1 from the stack to the outfeed;
  angle within ±0.5° after one calibration pass; follow deviation below 1 mm; 0 collisions;
  0 interlock alarms; cycle time reported.

**SM13R. Design review fixes (R0 before the next SM13 commit; remaining items after SM13 implementation and before SM14).**
A read-only review on 2026-10-12 (three reviewers: CadKit sheet model, press and planner, simulation
and cell) found the core decisions sound but these departures from the long-term clean design. Fix
them in this order; each item is its own commit with its gate. Where an item changes a decision,
update the decision text in the same commit.

User-directed order on 2026-10-12: clean the pending diff with R0 first, finish the SM13
one-bend implementation, then R1, R2, R3, R4, R5, R12, R6, R7, R8, R9, R10 and R11.
Each review item has its own commit and gate; SM14 waits for the complete review series.

- **R0. Clean the uncommitted SM13 diff first** (it must not be committed as it stands):
  - remove the debug `trace` of every planned path in MotionKit `ProgramCompiler.hx` (~line 710);
  - `ProjectSourceTests.checkBendingHandling`: no diagnostic traces, no `@:privateAccess` into the
    simulation, no `PROJECT_SOURCE_ONLY` environment switch; test through public surfaces;
  - `BendingCellMotion.tune`: critical damping is a generic derivation, not press-example code, and it
    must not write derived damping back into authored actuators or rely on `prefix + "j"` names and a
    joint count of 6. Derive it where actuators are compiled (or drop it), from the model's joints;
  - `ARM_ACCELERATION` 2.0 → 0.2: find and record the root cause, or revert.
- **R1. Neutral axis from the K table under the process rule** (`process/AirBending.hx`,
  `process/ProcessBendRule.hx`, `BendRule.hx`). The process supplies the real inner radius `Rf` (and
  calibration); the material's K table supplies the neutral axis: `BA = θ·(Rf + K(Rf/T)·T)`. `T/2`
  stays only inside the springback relation. Flat/solid generation must not run `predict()`:
  machine feasibility (tonnage, contact, tool angle) is a separate check, so a feasibility failure
  never blocks the flat pattern and hems stay possible. Amend SM-D3/SM-D8 accordingly.
- **R2. One edge-selection mechanism.** Flange and hem store graph identities `(wall id, segment
  identity)` like `SheetCornerEdge`; the native face is used only at pick time to find that identity.
  Remove the per-rebuild `TopologyResolver` round trip and fingerprint scoring in
  `SheetEdgeSelection`, and `SheetFaceRecord` plus its duplicated fingerprint encoding in
  `DocumentCodec`. Amend SM-D5 (edge references are graph identities, not resolved native faces).
  Bump the document version and regenerate fixtures (no compat).
- **R3. One id allocator.** The `Sheet` graph never allocates: remove `nextWall`/`nextBend`,
  `addWall`/`addBend` auto-ids, `reserveIdentities` and the `wallId == 0` sentinel in `SheetFlange`.
  All ids come from `SheetIdentityLedger` explicitly (no hard-coded root id 1); tests use a small
  builder that wraps a ledger. Remove the throwaway-ledger-plus-override pattern in Rip/Cut/Corner
  features; make `SheetFeature.buildSheet` a real abstract (interface) contract.
- **R4. One sheet evaluation entry point.** Replace the flag-driven `evaluateAngles(…, activeBend,
  loadedAngle, manufactured)` and the `ManufacturedSheetState` wrapper with one `evaluate(angles)`
  that checks physical limits only; range-against-target checks belong to callers. Split
  `sheet.stroke-process-mismatch` into one named diagnosis per condition. The follow target
  (`PressBendFollowTarget`) and the physical sheet then use the same as-manufactured stroke model, so
  follow respects the measured angles of earlier bends.
  Done: `Sheet.evaluate(SheetState)` refuses only a full turn (`sheet.angle-full-turn`) and a negative
  inner radius for the fixed neutral length (`sheet.negative-inner-radius`); `ManufacturedSheetState`,
  `SheetAngles`, `evaluateStroke`, `evaluateManufactured` and `LoadedSheetMotion` are deleted.
  `Sheet.checkStroke(bend, process)` names each refusal (`sheet.stroke-nonfinite`, `-target`,
  `-loaded-angle`, `-inner-radius`, `-loaded-radius`, `-neutral-length`, `sheet.ripped-stroke`), and
  `PressSheetPose.at` keeps the active bend between flat and loaded (`press.stroke-state`). The follow
  target and the simulated stock both use `ManufacturedSheetMotion` from measured initial angles; a
  process's calibrated depth correction stays on the commanded depth (`PressSheetPose.at`), not on
  the measured-ram model.
- **R5. Springback in one place.** `SimulatedSheet.release()` uses one `AirBending` function that
  returns the released angle (no inline neutral offset or `< 0.5` check); deduplicate the child
  rebuild loop shared by `release()`/`reset()`; replace the raw `nksim_body` in `beginStroke` with a
  typed handle.
  Done: `AirBending.releasedAngle(loaded, neutralLength, neutralOffset, thickness, mechanical)` owns
  the elastic boundary (flat recovery) shared with `unloadRadius`; `SimulatedSheet.rebuildChildren`
  serves release and reset; `PressCarrier` (session-bound, from a link body or `ofObject`) replaces
  the raw carrier in `beginStroke` and `SimulatedSheetStroke`, and refuses a foreign session.
- **R6. Press machine facts derived from the assembly.**
  - Member motion groups and axes come from the mate tree and joint axes (or FK at ram, X, R) in
    `PressGeometry.of`; delete the hard-coded −Z / +Y / +Z axes in `PressMachineMember` and
    `PressCollisionGeometry` and the string-ID member lists in `PressBrake`. Members opt out of
    collision explicitly; nothing is silently omitted (depth stop, cylinders, curtains, gauge
    screws and motors must be checked).
  - `PressSideFrame` collision boxes derive from its geometry (or both from one profile).
  - Ram travel (`openTipHeight − dieTopHeight + depth`) is one `PressStationGeometry` method; the
    80 mm open tool gap is one named constant. `PressGeometry.reference()` moves to the checks.
- **R7. Press hosting through the generic controller program interface.** The cabinet kind selects
  one hosted controller program behind an interface shared with CNC and axis programs; no
  `REQUEST_STROKE` channel sniffing or press-vs-CNC exclusion branches in `ApplicationSimulation`.
  Press roles (ram cylinders, depth stop, gauges, switches) come from the `PressBrake` component and
  its wiring, not hand-listed joint names in `BendingControllers` or coupling scans. The press
  adapter (`PressBrakeControllerPlayer` logic, decompression model) moves out of `app/` into
  MachineKit's process layer; test input goes through the signal bus, not a second
  `setRobotInput` path. The cabinet kind becomes a typed enum. Alarm codes match the CNC interface's
  encoding.
  Done: the press cabinet hosts `machinekit.pressbrake.PressBrakeHost` (machinekit/process), which holds
  the whole controller program (step selection, axis positioning, backgauge withdrawal, the declared
  unloading model, alarms and the ram valve) and works the press through the `PressBrakeMachine`
  interface; the app's `AssemblyPressBrakeMachine` implements it over the simulated assembly, sampled
  once per tick. `CabinetKind` (robot, cnc, pressBrake) is typed and selects the one program a cabinet
  hosts in `ApplicationSimulation`; that program declares its process channels (press feedback, CNC
  job, or the robot mission's press handshake), so the `REQUEST_STROKE` sniffing and the
  press/CNC/axis-program exclusion throws are gone. Cabinets have digital and analog terminals; a cell
  signal is analog when it joins analog terminals (artifact v39: `analogChannels`, signal `analog`),
  and every other wired channel takes its type from its terminal. Press roles (ram, depth, gauges, top
  and finger switches) come from `PressGeometryDatums` through `PressBrakeControlRecord.of`. The press
  alarm code is five binary-coded discrete bits, least significant first, as on the CNC interface.
  The cabinet-less controlled press fixture is deleted: the press checks run the two-cabinet
  controllers cell and write requests on the robot cabinet's outputs through the signal bus.
  The cell bus's sample sequence keeps counting up through a reset (runtimes may reset before it).
  Changing the enclosed mill's cabinet record re-solved the stored tending reach layout (unchanged).
- **R8. Sheet carriers without null-field branches.** `SimulationAssemblyParts` uses a carrier
  interface (rigid object / articulated part / multi-body stock) instead of `if (stock != null)`
  branches; reuse the existing mesher instead of a second one in `SimulatedSheetStock`.
  `SimulatedSuctionTool` re-holds only with contact (cup within seal distance), never at an arbitrary
  offset after release.
  Done: `SimulationAssemblyPart` works through a `SimulationPartCarrier` (`ArticulatedPartCarrier`,
  `RigidObjectCarrier`, `SheetStockCarrier`); no carrier field is null-tested. Weld beads and sheet
  stock patches share one flat-shaded mesher, `FlatMesh`. `SimulatedSuctionTool` records where the
  sealed body sits in the cup's frame when it seals; after another carrier lets go it resumes only
  while that body (resolved afresh from the payload) is within seal reach (4 mm) and an assumed
  bellows tilt (5°) of that pose, otherwise the seal is lost and the vacuum sensor reads none. The
  simulation reports no contact across the held part's clearance gap, so a contact list cannot
  decide this.
- **R9. Collision and search efficiency.** One CollisionKit world per setup (sheet pieces, tools,
  members) with poses moved per stroke sample and batched pair queries; exact line/arc refinement
  only for pairs inside the error band (replace per-pair worlds in `CoalPrismQuery`). In
  `BendSequencer.actionsFor`, hoist per-(bend, station) and per-centre checks out of the inner loop,
  deduplicate setups on a registration key before stroke/collision work (not O(n²) float compares),
  count attempts after cheap rejection, and generate successors lazily. Acceptance: P4 plans within
  the SM13 trial budget or the budget is justified in the plan.
  - R9a, done ahead of order on 2026-10-14 so every later gate is faster: bounding-box
    distance first in `CoalPrismQuery.separation` (a lower bound, exact for aligned boxes, so
    the documented signed-distance contract and `PrismCollisionChecks` hold; Coal only when the
    boxes overlap), grips checked once per action when the search first takes one of its states
    (exact pruning: the state key includes the action and grip index, all the grip outcome
    depends on), and per-sample machine-body bounds in `GeometricGripCheck`. P1–P5 programs are
    identical and `BendSequenceFailureChecks` passes with lazy grip diagnostics. P1–P5 planning
    became separate test groups and the suite's shard weights are measured seconds, so the gate
    runs MachineKit as four parallel shards: 5610 s in one process down to 1818 s. The floor is
    now the machine-tending reach study, about 1,500 s in each of three groups (outside this plan).
    The rest of R9 (one world per setup, cached per-pose sheet pieces, stroke geometry reuse,
    setup deduplication) remains.
  Done (measured, 2026-10-15): a profile of P4 put 74 % of planning in grip checks rebuilding exact
  sheet geometry per grip and sample; CollisionKit world creation did not appear. Every sheet body
  now carries material bounds (its pieces grown by their error, which contain the material), tool
  contact prisms carry exact bounds, and a positive bounds gap certifies clearance before any exact
  wall, bend, tool-contact or machine query in grip checks and stroke collision. Exact uncut bend
  sections are computed once per stroke pose (`PressSheetPose.canonicalBendSections`). Setup
  deduplication compares exactly within buckets of bend, station, face and direction. P4 plans in
  21 s (was 131.7 s) and P5 in 27 s (was 120.1 s), with identical programs (P4 38.61 s, P5
  22.09 s). One world per setup, lazy successors and counting attempts after rejection are not
  done: the sequencer itself is about 2 % of planning time and the native queries do not appear in
  the profile, so they would add mechanism without measured benefit.
- **R10. Fluid components generic.** One fluid rod and manifold parametrised by port kind, replacing
  the near-identical `Hydraulic*`/`Pneumatic*` pairs; hydraulic parts move to `machinekit.hydraulic`;
  one cylinder record with a kind variant (no parallel `AssemblyPneumaticDrive`/
  `AssemblyHydraulicDrive` field sets, one codec shape in `RobotModelCodec`); fix the stale
  "already has a pneumatic drive" message. Schema bumps as needed, fixtures regenerated.
- **R11. Small duplicates and leftovers.** One `insideSetback` (`BendDimensions`/`SheetFlange`);
  `SheetChecks` reuses `FlatPattern`'s fold guides; one owner for K-table/mechanical validation
  (CadKit types; projectkit validates by constructing them, with named diagnoses); `SheetBaseFeature`
  keeps a `SheetMaterial` instead of 7 split fields; `ProcessBendRule` goes through the `BendProcess`
  interface; delete dead SAT leftovers (`ConvexPrism.edgeDirections`, fixture-only `faceNormals`),
  unused locals in `ToolProfiles`; merge `ToolClampMode`/`ToolClampControl`; one of
  `GripCheck.check`/`checkCandidates`; fold trivial single-type files where a type has one user.
- **R12. Physically supported press assembly (do before R6; R6 then derives motion groups from the
  real mate tree).** The press currently places members at world coordinates, and `meeting()` invents
  a connector on the parent wherever the child happens to be, so "fixed to the bed" holds for parts
  half a metre away. Seen in the app (2026-10-12): backgauge rails at y = 600 hanging behind the
  machine; backgauge carriage, screw and motor below the bed top and overlapping the bed at X = 0;
  depth stop, screw and motor floating behind the ram; hydraulic supply, valve and manifolds, power
  supply and drivers floating behind the bed; light-curtain posts standing in mid-air.
  - **The frame is one weldment**, as on real monoblock press brakes: two C-shaped side plates with
    the throat, a thick vertical **bed plate** running the full width and welded into both side
    plates (its top edge is the die seat, replacing today's 1600 × 180 × 200 solid bed block), a
    **top cross-member** tying the side plates at the rear top, and rear tie plates. Machined pads on
    the side plates carry the cylinder mounts and the ram guide ways. Seams come from
    `machinekit.welding.Weldment` (`join`, `findIn`) so they are real weld seams (if MK8 has moved
    `Weldment` to ProcessKit, use it from there). The frame provides the seats for everything else.
  - **The ram is a vertical plate** sliding in the guide ways on the side-plate pads (not a beam
    between floating guide blocks); the punch clamps seat on its lower edge.
  - Add the missing structure, each mounted on a frame seat: a backgauge frame (cross beam plus
    brackets on the bed plate's rear face or the side plates) carrying the X rails; a hydraulic power
    unit (tank, pump, motor) on a side plate with the valve block on it; an electrical cabinet holding
    the power supply and drivers; curtain brackets on the side plates; the depth-stop mount on the top
    cross-member (WC67Y style).
  - Mate every member through real connectors/seats declared by the parts that carry them (bed and
    frame faces, beam seats, cabinet mounting plate); delete `meeting()` and pose-derived connectors.
    This is the same rule the mobile base follows (plates own the layout as named seats).
  - Backgauge geometry: X = 0 means fingers at the punch line; the carriage, screw and rails stay
    clear of the bed and tooling over the whole X and R travel.
  - The support check is **generic**: `machinekit.assembly.AssemblyIntegrity`, usable on any
    `MachineAssembly` (built on `PosedParts`), not press code in `PressBrakeChecks`. It checks that
    every fixed mate's two members touch (CAD solids, small gap tolerance) and every member is
    reachable from the ground through touching mates; that no two members overlap at rest except
    declared interfaces; and that moving bodies stay clear through their travel. Allowed contacts are
    derived from the model (shaft-in-journal from continuous joints, meshes and nut-on-screw from
    transmissions, fastener seats from connectors), never listed by hand; `GantryClearanceChecks`'
    allowance logic is the starting point. R12 runs it over every press-brake example assembly
    (press alone, controller, cell); rolling it out to the other machines and deleting their
    per-machine clearance checks is MachineKit restructure MK10 (`machinekit/RESTRUCTURE_PLAN.md`).
  - Re-run SM8a/SM9/SM10 checks; changed numbers (gauge distances, collision outcomes) are recorded
    with a reason.
- Acceptance: every gate passes with unchanged engineering numbers except where R1 or R9 change them
  on purpose, or R12 moves parts (record each change with a one-line reason); no new parallel mechanism introduced.

**SM14. Multi-bend parts, regrip and flip.**
Rescoped 2026-10-16 after a review of the SM14 work so far. Real-time desktop preview is a separate,
cross-cutting plan (`app/plans/REALTIME_PREVIEW.md`): it is simulation and editor performance
shared with tending and welding, so it does not gate bending results. SM14 is accepted on certified
physical cycles of the actual cell.
- Regrip on the regrip table and in the press at the clamping point; flips through the wrist or
  the regrip table, as the program says.
- **Acceptance:** P2, P3 and P4 run unattended, in that order, in one cell simulation (SM14g), and
  each part also passes alone (SM14f). Real physics, wired controllers, suction ownership, measured
  press following and springback; no animation-only substitute. Every released bend within ±0.5°;
  maximum follow error below 1 mm; at least 10 % joint-range margin; supported outfeed within
  2 mm / 2°; predicted versus simulated cycle time within 15 %; zero unintended robot or sheet
  contacts. P5 waits for segmented-station simulation and is not implied by P2–P4.
- **Evidence is checked in.** Each acceptance number comes from a registered regression (MachineKit
  group or project-source case) that recomputes it; the plan records the result and the test name,
  never a log or JSON file outside the repository.

Design rules (settled during SM14 so far; keep them):
- The press owns any decompression hold during opening; the robot only acknowledges checked
  material clearance. Opening resumes on a fresh clearance edge after measured ram standstill;
  completion still needs the actual top-switch acknowledgement. Braking facts come from the
  installed assembly (`PressRamBraking`), not from settings.
- Intended material/tool/support contacts are recorded separately from unintended robot or sheet
  contacts; relabelling a contact never hides interference. The normal 5 mm robot clearance stays;
  only physically intended sheet/tool support contacts use the contact policy.
- Grip, transfer and exit checks use the complete carried sheet at its measured preceding bends,
  the actual press and backgauge state, and continuous motion between checked poses.
- A stale route is never executed and collision checks are never disabled to make a run pass.

State on 2026-10-16 (`f7aeb035e`, `0f785cc12`):
- P1 and the press-clamp handoff pass full physical replays (61.90 s, 90.017° released, 0.217 mm
  follow, 2.1 % time error). P3 passes its full cycle with a flip (128.07 s, +90.013° / −90.053°,
  0.299 mm follow, 0.6 % time error).
- P2 completes both bends but its arm touches the press rods while the press opens after the
  second release; a guarded regeneration finds no sequence yet.
- P4 completes three bends and three table regrips, then the route into the fourth bend exhausts
  its search (direct midpoint collides with the arm's own joints); its final grip also fails the
  opening checks.
- The two-cabinet extraction hold works in native fixtures (holds after about 0.51 mm of opening,
  rejects stale clearance, resumes on a fresh one). Handling-pose selection checks the complete
  carried sheet. Generated programs still use ordinary full opening.
- About 60 files of uncommitted SM14 work (transfers, support placement, regrip stand, gauge
  routing, opening checks, clamp regrip) are parked in the worktree; SM14a–c decide what of it
  survives, in which package.

Order (each its own commit and gate):

1. **SM14a — One model of sheet material during forming.** The physical sheet has been fixed one
   symptom at a time (contact while the punch unloads, patches at the measured placement, false
   interfaces between neighbouring patches, clipped prism material, patches over the tooling
   range). Write down and implement one explicit model in `SimulatedSheet` (MachineKit process
   overlay, SM-D11): the material's owner at each moment (free, carried, clamped, forming,
   released), when patches are created, split, merged or rebuilt, which body keeps the stable
   root, and which contacts each phase permits, derived from that state rather than from
   per-case exclusions. Test it on its own, through every phase of P1–P4, without full-cell
   replays; then the existing P1, clamp and P3 replays must give the same results.
2. **SM14b — Typed planning outcomes.** Planning code returns typed refusals (`SheetDiagnosis`,
   named stroke refusals, handling-certificate failures), as the planner already does. Remove
   `catch (failure:Dynamic)` used as a planning answer (for example in support placement and
   reach clearance); exceptions remain for programming errors, and catches only dispose and
   rethrow.
3. **SM14c — Cell logic in the libraries.** Decision logic that every cell needs moves out of
   `machinekit/examples/press-brake` into MachineKit `pressbrake` (planning) and ProcessKit (skills
   and runners, beside `Regrip` and `BendRunner`): transfer choice (table support or press-clamped
   regrip), support placement, carried-sheet clearance, cell time prediction and grip generation.
   The example keeps configuration, its fixtures (regrip stand, tables) and its checks. The
   package checker stays green.
4. **SM14d — Prove extraction.** Bound stopping travel from controller scan delay, cabinet
   transport, return speed, braking response and measurement uncertainty; reject a hold policy
   before opening if its safe release window cannot contain that bound. Certify the exit of the
   complete carried sheet against the actual press and backgauge state, prepared before the stroke
   where valid, with the extraction watchdog active. Only then may generated programs use holds.
5. **SM14e — Retain physical acceptance of P1 and P3.** Rerun P1, the clamp handoff and P3 on the
   SM14a–d code; they must still pass.
6. **SM14f — Finish P2 and P4.** Regenerate both with the extraction proof. P2: certify the final
   pickup and full approach/retreat against the stock and stand, choose an accessible supported
   placement, then regrip, second bend and outfeed. P4: test the final return and entry routes
   offline with the actual machine state and carried stock, then the fourth bend and outfeed.
7. **SM14g — Continuous batch.** P2, P3, P4 unattended in one simulation with common tooling,
   explicit next-blank supply, finished-part clearance and per-part mission and stock lifecycle.
   Separate fresh-scene replays do not count. Record per-part and whole-batch results.
8. **SM14h — Integrate.** Rebase onto local main, rerun ProjectKit, MachineKit, robot/suction,
   native collision/simulation and project-source checks with sources frozen, fix new failures,
   record pre-existing ones with their cause, and land on local main.

The existing desktop preview must keep working throughout (launch, Prepare/Play, Pause, Step,
Reset, Stop with the physical sheet visible); its speed is measured and improved under
`REALTIME_PREVIEW.md`, whose acceptance includes the P2→P3→P4 batch at 1×.

**SM15. Measurement and calibration loop.**
- A simulated angle sensor station (or a laser angle sensor on the press) measures each bend;
  results update the `CalibrationTable`; inject UTS variation ±10 % between blanks.
- Acceptance: with calibration, P6 (material B) converges to ±0.5° by the second part; without,
  report the error.

**SM16. Faults and recovery.**
- Double blank (thickness check at the centring table), registration timeout (fingers never
  make), sheet slip in the gripper, angle out of tolerance (part to a scrap position), press alarm,
  e-stop. Each ends in the safe state with a named mission failure; resume at the failed step after
  `robot.fault_reset`.

**SM19. Frame and ram deflection, crowning (later).**
- Under tonnage the bed and ram bow, so long parts come out more open in the middle; WC67Y-class
  machines compensate with manual crowning wedges. The bend process model (SM6) assumes rigid tooling.
- Add a beam-deflection model of bed plate and ram from the R12 weldment's section stiffness and the
  load distribution of the bend (no FEA), giving angle error along the bend; add a crowning device
  (manual wedge profile first, powered later) as a part with its setting; the planner and calibration
  (SM15) account for both, and measured angles along a bend can fit the stiffness.
- After SM15, since it needs angle measurements along the bend.

**SM20. Electric servo presses and controllers driven over a protocol (later).**
Added 2026-10-12 after comparing commercial classes (WC67Y NC, WC67K CNC with servo backgauge, WE67K
electro-hydraulic Y1/Y2, full electric servo). The reference stays the torsion-bar class (SM-D9,
SM-D14 Level 2); this keeps the electric route open without changing current work.
- **`ElectricServo` press profile:** the ram driven by servo motors through screws or belts
  (X7 transmissions, X6 drive kinds), Y1/Y2 closed-loop on their own scales with no torsion bar, no
  hydraulic phases; speeds and accuracy from the profile (reference: 0.5–150 mm/s approach, up to
  50 mm/s bending, Y ±0.01 mm, 390 mm open height, 150 mm stroke at 40 t / 1600 mm, assumed until a
  datasheet is in hand). `ClosedLoopY1Y2` (electro-hydraulic) shares everything but the actuator.
  Planner, process model and simulation read the profile; no profile-specific branches outside it.
- **Controller over protocol:** a press whose own certified controller keeps the ram and its safety,
  driven by our stack through its communication interface (Modbus TCP on ESA/Cybelec class
  controllers; Delem's sensor-bending/correction interface for angle feedback). The press side of
  `PressBrakeInterface` gets a second implementation behind the same interface: bend program
  download (steps from `BendProgram`: depth or angle, X/R/Z, dwell), step select, start, status and
  alarm mapping, measured angle when the controller provides it. The robot side and the planner do
  not change. This is the preferred integration for presses we do not retrofit: nothing
  safety-critical is replaced (complements SM-D14, which covers retrofitted presses).
- Acceptance: the SM13/SM14 cell runs unchanged on a simulated `ElectricServo` press behind a
  simulated protocol endpoint; the program download round-trips; cycle time is reported against
  the torsion-bar press.
- After SM14; independent of SM18.

**SM17. Robot tool changing (later).**
- Powered tool clamps, safety-tang segments that lift out vertically, a tool gripper on the robot
  tool changer, a tool rack, `changeTooling(layout)` mission step, layout verification, and batch
  grouping in the planner to minimise changes.

**SM18. Hardware, Level 2 (later).**
- RKD6 board I/O (step/dir, GPIO in/out), quadrature input for the ram scale, input-triggered
  events (retract and follow keyed to ram position), a press brake deployment profile, homing for
  X, R and the depth stop.
- A retrofit wiring document: start relay through the safety circuit, ram scale mounting, finger
  switches, signal list. Never ram valves (SM-D14).

## Order

```
SM0 ── SM1 ── SM2 ── SM3 ─┬─ SM4 ── SM4b
                          ├─ SM5
                          └─ SM6 ── SM7 ─┬─ SM9 ── SM10
                                         └─ SM8a (agrees with SM9's PressGeometry)
                              (MT5 on main) ── SM8b
   (SM8b + MT6, MT7 on main) ── SM11 ── SM12 ── SM13 (MT3, MT8, MT10 on main) ── SM13R ── SM14 ── SM15 ── SM16
                                                       SM17, SM18, SM19, SM20 later
```

- 2026-10-16: SM0–SM13R are done (SM5 recognition deferred). SM0–SM12 are on local main; SM13 and
  SM13R are not. Land them now, before SM14 finishes: rebase the branch up to `bfc8c4b25` (R6) onto
  local main in a separate worktree, run the full gate with sources frozen, record pre-existing
  failures with their cause (first check whether the ProjectKit fixture failure on missing
  `analogChannels`, seen on 2026-10-16, still reproduces), and fast-forward local main. Then
  SM14a–h (rescoped). Real-time preview runs in parallel under `app/plans/REALTIME_PREVIEW.md` and
  does not gate SM14. SM15/SM16 follow SM14; SM17/SM18 follow the cell foundation; SM19 follows
  SM15; SM20 follows SM14.

## Working rules

- **Dependencies count only when they are on local `main`.** To pick one up, merge local `main`
  into `sheet-metal` (`git merge main`), rerun the affected suites, and commit. Never merge another
  session's live branch (`machine-tending`, `collision`, ...).
- **Blocked steps.** Before each step, check its prerequisite exactly as written. If it is
  missing, do not work around it (no stand-in actuator mechanism or signal bus): mark the
  step `blocked: <what is missing>` in the Progress table, commit, and go on to the next unblocked
  step. When no unblocked step is left, re-check every blocked step once (a dependency may have
  landed meanwhile) and do any that are now unblocked. Then stop and end with a short report
  listing each blocked step and the commit or branch it waits for. When resumed, re-check blocked
  steps first.

- Commit after each step (or sub-step) with a message naming the step, e.g.
  `Sheet metal: fold sheets as forward kinematics (SM1)`, and update the Progress table below in
  the same commit.
- Keep every existing suite you touch passing; report pre-existing failures instead of fixing
  unrelated code. A new gate failure must be fixed in its causing step or marked blocked with
  its diagnosed cause. Never carry a new failure forward as merely recorded. An uncaught
  exception makes that gate fail and leaves every subsequent check unverified.
- Diagnose before working around: when the compiler or a native call behaves unexpectedly, read
  its source to find the cause first.
- Each fact lives in one place: geometry in the sheet, conventions derived, numbers from catalogues
  marked assumed where not from a datasheet.
- No code from FreeCAD_SheetMetal (LGPL); formulas and published tables are fine.
- **The plan holds decisions, steps, acceptance and a one-line status per step.** Evidence lives in
  checked-in regressions that recompute it; record the result and the test name, never a path to
  an uncommitted log. Do not add dated narrative notes.
- **Planning outcomes are typed.** Refusals and failed certificates are values (`SheetDiagnosis`,
  named refusals); exceptions are for programming errors, and catches only release resources and
  rethrow.
- **Reusable process logic lives in the libraries.** Examples configure a cell, supply its
  fixtures and check it; decision logic every cell needs belongs in MachineKit or ProcessKit.
- **Commit verified work promptly.** Do not leave large uncommitted working sets across tasks;
  shelve or drop what is not ready.

## Progress

Commit hashes before SM13R predate the 2026-10-15 rebase onto main; `git log --grep 'SMn'` finds
the current ones. Detailed notes up to 2026-10-16 are archived in `SHEET_METAL_NOTES.md`.

| Step | State | Commits |
|---|---|---|
| SM0 | done: branch, pins, prerequisite documents | 6b4da1739 |
| SM1 | done: exact sheet core, permanent graph ids, edits/cuts/rips, fold FK, P1–P5 bounds | d6fe9b90e; 6069a6e35 |
| SM2 | done: named solids for flat, folded and partial states | e5407eceb |
| SM3 | done: sheet feature chain (base, flanges, reliefs, hems, rips, wall and cross-bend cuts, closed-hem cuts) | c5e330178; 135fa9338; bb3405a64; e389a06cb; df430dbcc; b910de05c; fff009f67; 91ef9dd8b; 54cdccd21; e072da63f; 234f2237b; 6e9e1c0b8; 9b0f694c4; 5555b1b14; 3fb6184c8 |
| SM3o | done: corner gap/overlap closure and corner reliefs | ded995e8f; 85cf83c83 |
| SM4 | done: developed blank, DXF/SVG drawings, boundary provenance, manufacturability checks, blank requirement | 597df58d5; a736c6ab7; 51e4c1e0c; 94bff9496; cf88ef8e1 |
| SM4b | done: editor commands, inspector, bend table, fold-line overlay, exports | c8ab1540c |
| SM5 | deferred by user direction (2026-10-05): SM5a ancestry queries done; recognition and convert not started | 4d8fcd1a7 |
| SM6 | done: air-bending predictions, springback inversion, calibration, material grades | 6c58c8568; 8631382b3; 05b8e3099 |
| SM7 | done: punch/die catalogue, segments and horns, bed layouts, clamps | 378be6ba0; 28727fb72; d906fe49b; final tooling integration |
| SM8a | done: press brake assembly with physical datums and editable axes | 1d1517683; bc64109d8; final assembly integration |
| SM8b | done: shared fluid interfaces, hydraulic press service, cylinder runtime, passive joints, hull contacts | 6cef6c0e4; 3e60efc0d; 4d75583a3; c26992364; df79b2c75; cec8715d6; 47312cd36; 6bffdf03c |
| SM9 | done: loaded stroke, single-bend setup, press placement, backgauge registration | b1ad051ca; a47776fb1; 2bf6a43aa; 34b9d6102; 9715488e8 |
| SM10 | done: prism collision (Coal), sheet/bend decomposition, exact contact, grip checks, bend sequence search (P1–P5 planned) | eeda1886e; cc0545645; 720ca4b49; 8d7b48ea6; 67c493959; 5067f196a; 9b7bcea80; 71f1d7fec; 0fd9ea94e |
| SM11 | done: press interface, hydraulic adapter, controller player, scene schema | 8c06e5235; d4f28d1da; 44025b3c9; e32798dd8 |
| SM12 | done: physical sheet bodies, measured-depth forming, springback on release, free rest | b01f244b1; 116f5b9cc; final acceptance in this commit |
| SM13 | done: one-bend cell — P1 from stack to outfeed with registration, follow and outfeed (61.6 s, 0.61 mm follow, 90.02° released, no collisions); the full workspace gate keeps its pre-existing failures | c4460af2c…872c3802c |
| SM13R | done: review fixes R0–R12 and R6; next: land SM13 and SM13R on local main (see Order) | R0 3d2968587…f9e9daf4c; R1 2b77e1f2c; R2 5e1240db1; R3 c2a2b30a0; R4 0d0f7bc05; R5 483bcecee; R7 c4f7d1a0a; R8 31dc9ae07; R9a 3a90cd2ed; R9 ca88ad088; R10 e5c3a5f76; R11 c0e084828; R12 6c9f6aee0; R6 bfc8c4b25 |
| SM14 | in progress, rescoped 2026-10-16: P1, clamp handoff and P3 pass physically; P2 opening contact and P4 final entry route open; next SM14a | from 9a26d4ea6 to 0f785cc12 |
| SM15 | blocked: requires SM14 multi-bend simulation to supply measured bends for calibration | |
| SM16 | blocked: requires SM15 calibration and the preceding simulated bending cell (SM13–SM15) for safe-state fault and recovery scenarios | |
| SM17 | blocked: requires SM13–SM16 bending-cell and tool-change foundation; external tending dependencies are on local main `e6fc61d58` | |
| SM19 | later: deflection and crowning, after SM15 | |
| SM20 | later: ElectricServo profile and controller-over-protocol press interface, after SM14 | |
| SM18 | blocked: requires SM11–SM16 simulated press/cell foundation; external tending dependencies are on local main `e6fc61d58` | |
