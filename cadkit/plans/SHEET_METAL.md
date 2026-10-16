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
- Regrip on the regrip table and in the press at the clamping point; flips through the wrist or
  the regrip table, as the program says.
- Acceptance: P2, P3, P4 unattended, in sequence; each part's bent angles within ±0.5°; the
  program's predicted time within 15 % of the simulated time. P5 once segmented stations work in
  simulation.
- **Real-time preview is required for completion**, alongside physical acceptance. A generated
  bend sequence alone does not certify the live robot transfer routes or establish real-time
  execution. The 2026-10-16 P2 desktop run exposed a long wait on its first `moveVia`; a short
  profile found roughly 42–48 % of sampled CPU time in CollisionKit. This identifies substantial
  collision work, not yet its complete cause or a validated fix.

SM14 checkpoint (2026-10-16, updated through extraction-hold controller groundwork):

- SM13R R0–R12 is complete. The SM14 mission/transfer foundation remains a draft;
  supporting correctness and performance changes include `b4b55caaa` and the later
  verified checkpoints below.
- Current moved-patch/braking P1 passes its full physical cycle (verifier exit 0):
  61.90 simulated seconds, 90.01746° released angle, 0.21664 mm maximum follow error,
  zero unintended contacts, 23.59% minimum joint margin and 2.085% predicted-time error.
  The same saved artifact previously failed at 55.59 s; the corrected streamed brake
  now completes withdrawal and outfeed with the same released angle. The clamp-handoff
  replay also exits 0: 65.64 s, 90.07147°, 0.21233 mm follow, zero unintended contacts,
  23.59% margin and 2.311% time error. Evidence: `p1-servo-brake-run.json`,
  `p1-clamp-servo-brake-run.json`. These are physical-core regressions, not real-time
  playback; final frozen-source integration checks remain required.
- Current P3 completes its full physical cycle with verifier exit 0: 128.07 simulated
  seconds, released bends +90.01304° and -90.05265°, 0.29876 mm maximum follow error,
  zero unintended contacts, 22.10% minimum joint margin and 0.626% predicted-time error.
  The moved-stock patch correction removes the prior second-stroke motion impulse in this
  run. Evidence: `physical-p3-moved-patches.log`, `p3-moved-patches-run.json`.
- Current P2 completes both bends and every mission step in 120.93 simulated seconds,
  but fails acceptance on 554 unintended robot-contact samples. The first is arm/link6
  against press/rodLeft at 113.18 s, during Opening at 75.014 mm ram travel, just after
  second release. The named-pair diagnostic repeats the 554-contact failure and records
  the actual joint configuration. Separately, a focused opening preflight regression now
  rejects the old P2 grip trapped by returning tooling while retaining the passing P3
  release grip; the fixed-root release/follow regression also passes. These focused tests
  do not prove the observed rod contact is resolved. Regenerate P2 with the new guard and
  verify the complete opening/withdrawal path physically. Final outfeed/angle acceptance
  is not reached after the collision failure. Evidence: `p2-moved-patches-run.json`,
  `physical-p2-contact-pairs.log`, `opening-checks-after-tests.log`,
  `opening-root-stroke-tests.log`.
- The moved-patch P1 withdrawal failure (`physical-p1-final-patch.log`) is resolved
  by `82f160194`; both corrected P1 replay results above include the moved-patch model.
  The latest sheet-snapshot presentation change is checked separately through the normal
  background preview lifecycle. Complete P2/P3 programs use current configured-step wiring.
- Current-wiring P4 generation against stronger support checks finishes with exit 0,
  producing `p4-ack-winding.scene` (6,913,886 bytes). Its physical replay completes
  three bends and all three table regrips, then fails step 13 at 198.79 s: the final
  press-entry transfer exhausts 5,000 route-search iterations. Its direct midpoint
  intersects arm/joint2 and arm/joint4 (6.19 mm penetration, 5 mm required clearance).
  The fourth bend, outfeed and final acceptance are unverified. The artifact also
  predates the opening guard. Test the final return route offline, including its
  actual machine state and carried stock, before another complete physical replay.
  Evidence: `p4-ack-winding-generator-run.json`, `p4-current-physical-run.json`.
- Full carried-stock path certification remains open alongside robot/fixture certificates.
  No partial physical checkpoint establishes SM14 acceptance.
- Relative collision bounds reduced one observed transfer search from 23.06 to 3.89 wall
  seconds with the same route and timed trajectory; concurrent load was not controlled.
  The short playback baseline advanced 15.01 simulated seconds in 101.92 wall seconds and
  failed real-time acceptance. Physics/forming throughput and the normal desktop path remain open.
- Integration must use latest local main at reconciliation. Main currently resolves to
  `bc3658a91`; this branch was rebased onto `a61406111`. Preserve the shared main checkout's
  uncommitted work and reconcile only in the sheet-metal worktree.

Immediate execution order: establish the normal desktop P1 preview baseline and expose its
preparation/execution state and timing; use that baseline to finish background route preparation,
responsive controls and actual 1× physics throughput. Deliver and measure a complete P1 preview
before extending preview acceptance to the remaining parts. Alongside that work, wire and prove
the press-owned extraction hold, including measured hold-ready feedback and bounded stopping
travel; certify full carried-stock exits before regenerating P2/P4. Finish P4's final return route,
replay affected complete cycles and finish carried-stock certification. Preserve the passing P3
physical result and rerun affected paths after changes. Run the continuous batch in the same
real-time desktop preview, then reconcile latest main and run the frozen-source gate. Commit
coherent verified sub-steps throughout.
A generated program, a headless physical pass and a responsive renderer each cover only part of
SM14 acceptance. Preview launch instructions and measured results must accompany the milestone.

Preview delivery checkpoints (part of SM14, not a later optional demo):

- **P1 desktop preview:** provide a reproducible launch command and explicit Prepare/Play flow;
  show preparation progress, named execution/wait/failure state, simulated/wall elapsed time and
  playback ratio. Exercise Pause, Step, Reset and Stop with the physical sheet visible.
- **Measured P1 acceptance:** record a full uninterrupted normal desktop cycle at 1× within 5%
  of wall time, sustained 30 rendered FPS and UI response p95 below 100 ms, under recorded load.
  Preparation is measured separately; lifecycle tests or a headless replay do not meet this check.
- **Multi-bend preview:** apply the same acceptance to corrected P2/P3/P4, then to one continuous
  P2→P3→P4 cell batch. Keep real physics, controllers, material ownership and collision policy.

Delivery priority (2026-10-16): finish the measured extraction handshake and its
loaded-sheet/legacy compatibility checks, then establish a complete P1 desktop preview
meeting the contract above. Continue P2/P4 extraction and transfer certification and
extend the accepted preview to P2–P4 and the continuous batch. Keep calibration,
recovery, tooling, hardware, deflection, electric/protocol presses, deferred SM5
recognition and P5 segmented-tool execution in the remaining scope.

Current evidence: the native two-cabinet extraction fixture holds after approximately
0.517 mm of opening travel, rejects stale clearance and resumes on a fresh clearance
edge; return and fault/reset checks pass. The
fixture does not establish a safe carried-sheet exit or a bounded stop window.
The latest normal desktop sample renders about 30 FPS but advances only 50.96 simulated
seconds in 179.99 wall seconds (0.2831×). Real-time preview remains a delivery requirement,
with physics throughput, full-cycle performance and input latency still to prove.

SM14 remaining implementation and acceptance order (updated 2026-10-16):

1. **SM14a — Establish the preview baseline and finish diagnosis.** Instrument preparation,
   route planning/certification, physics, controller/follow updates, rendering and allocation/GC
   separately. Report per-step planning duration, wall time, simulated time, playback ratio,
   frame latency and peak memory. Distinguish active planning from physical movement, waiting
   for an input, a stopped mission and an invalidated scene. Check why the preview reports
   `rebuild pending` during the run; do not assume that label explains the planning delay.
   Capture P1/P2 baselines on the reference workstation, recording build/backend, monitor
   power/frame-clock state and concurrent load. The existing short profile is diagnostic evidence, not a performance acceptance run.
2. **SM14b — Prepare checked routes without blocking the editor.** Move expensive preparation
   and route search off the UI thread; reuse already checked routes where their validity permits.
   Include robot/tool and cell geometry revisions, tooling, payload geometry and attachment,
   measured bend state, start configuration and collision policy in validity checks. Invalidate
   on relevant changes. Prepare routes for the expected successive states before Play where
   possible; validate their start/state assumptions at execution. If actual state requires a new
   route, hold safely and show the reason and planning progress, with cancellation and a bounded
   failure outcome. Do not silently execute a stale route or disable collision checks. Measure
   first; optimise redundant geometry, pair traversal, world construction and allocation only
   where the measurements justify it, with correctness comparisons.
3. **SM14c — Meet the real-time preview contract.** After explicit preparation, run the actual
   physics, wired controllers, suction ownership, measured press following and springback at
   normal 1× speed. Target a sustained 30 rendered frames/s with 95th-percentile UI response
   below 100 ms; over a full uninterrupted cycle, simulated elapsed time must track wall time
   within 5 %. Benchmark on the recorded reference workstation with other heavy jobs paused or
   their load explicitly controlled. Measure steady-state physics/controller throughput as well
   as end-to-end playback, so frame rate cannot conceal slow simulation. No unexplained
   multi-second between-step planning waits in the accepted unchanged reference runs. Preparation
   duration is reported separately and remains visible/cancellable. Preserve the accepted physics
   timestep, collision margins, geometric checks and controller behavior; no animation-only
   substitute, skipped physics or fast-forward presented as real-time. Pause, Step, Reset and
   stop must remain responsive. Display named preparation/planning/execution/wait/failure states
   and both simulated and wall elapsed time. Add a measured full-cycle performance regression
   using the normal preview execution path; report misses instead of declaring success from
   a headless cycle or a screenshot.
4. **SM14d — Finish individual physical acceptance.** Rerun P1 and the press-clamp handoff on
   current code after checking the carried-material/direct-robot contact reporting distinction.
   Certify P2's final pickup pose and full approach/retreat against the stock and stand,
   select an accessible supported placement, then finish its regrip, second bend and outfeed.
   Regenerate affected programs and replay complete P3 and P4 missions. Retain one native stock root, measured previous bend
   angles, actual backgauge registration, supported regrips/outfeed and collision checks.
   Require every released bend within ±0.5°, maximum follow error below 1 mm, at least 10 %
   joint-range margin, supported outfeed within 2 mm/2°, and predicted versus simulated cycle
   time within 15 %. Record intended material/tool/support contacts separately from unintended
   robot or sheet collisions; relabelling contacts must not hide physical interference.
   Opening/extraction must be proved before admitting the remaining P2/P4 programs.
   A nominal return via ready with equivalent turns is insufficient when the selected
   grip fails the returning-punch check. The press must own any decompression hold;
   the robot only acknowledges checked material clearance. Wire the per-step return
   mode and a measured hold-ready acknowledgement through the two cabinets, retaining
   actual top-switch acknowledgement for completion. Bound stop travel using the
   controller scan delay, return speed and stopping response, and reject an extraction
   policy before opening if its safe release window cannot contain that bound.

   Certify the exit against the actual press/backgauge state, the complete carried
   material and measured preceding bends, including continuous motion between checked
   poses. Retain the normal 5 mm robot clearance; only physically intended sheet/tool
   support contacts may use the established contact policy. Prepare/reuse the exit
   before the stroke where valid, cover measured-state uncertainty explicitly and keep
   the extraction watchdog active. Then regenerate/replay P2 and P4 and repeat the
   affected physical and real-time preview acceptance. The controller groundwork below
   does not establish a working extraction cycle.

5. **SM14e — Run a continuous mixed-part batch.** P2, P3 and P4 run unattended, in that order,
   in one cell simulation using the common tooling, with explicit next-blank supply, finished-part
   clearance and per-part mission/stock lifecycle. Separate fresh-scene replays do not satisfy
   this requirement. Demonstrate the same batch in the real-time desktop preview and record
   per-part and whole-batch timing and physical results. P5 stays pending segmented-station
   simulation and must not be implied by P2–P4 acceptance.
6. **SM14f — Integrate and publish the local milestone.** Reconcile newer local-main changes
   without touching its live checkout; rerun affected ProjectKit, MachineKit, robot/suction,
   native collision/simulation and project-source checks. Freeze source edits during the live
   project-source gate. Record independently reproduced pre-existing workspace failures and
   fix any new failures caused here. Update results, benchmark conditions and launch instructions;
   commit coherent sub-steps and the final acceptance record on `sheet-metal`. Remote publication
   is separate. Neither this plan nor a launch of the draft preview establishes acceptance.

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

- 2026-10-16: authored-sheet modelling, unfolding, process and planning foundations are implemented;
  SM5 solid recognition/conversion remains deferred. The SM13 one-bend cycle and SM13R R0–R12
  are implemented and verified in the recorded scopes, with existing broader workspace failures
  retained explicitly. SM14 is in progress; finish SM14a–f, including real-time preview, before
  SM15/SM16. SM17/SM18 follow the cell foundation; SM19 follows SM15; SM20 follows SM14.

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

## Progress

| Step | State | Commits |
|---|---|---|
| SM0 | done: clean branch on 38601ac61, pins verified, prerequisite documents read; quick gate `sm0-setup` passes (ProjectKit 138, ManufacturingKit 54) | 6b4da1739 |
| SM1 | done: exact line/arc regions, permanent graph ids, edits/cuts/rips, bidirectional FK, neutral-length conservation, closure and P1–P5 bounds; quick gate `sm1-core` passes (2102 sheet assertions) | d6fe9b90e; 6069a6e35 |
| SM2 | done: named wall extrusions and bend revolutions fused for flat/folded/partial states; P1–P5 validity, single bodies, volumes, axes and stable names; quick gate `sm2-solid` passes (3757 sheet assertions) | e5407eceb |
| SM3 | done (required feature chain); optional corner closure tracked separately as SM3o: SM3a atomic graph publication; SM3b exact sketch-backed base, side A/B, stock codec and named thickness builder; quick gates `sm3a-staging` (3773) and `sm3b-base` (3813 sheet assertions); SM3c authored segment names and exact face-to-graph picks; quick gate `sm3c-edges` (3843 sheet assertions); SM3d exact flange geometry and alignment; quick gate `sm3d-flange-geometry` (3880 sheet assertions); SM3e typed flange features, authored shared identities, gaps/extensions, stock radius defaults and P1–P5 document acceptance; quick gate `sm3e-flanges-typed` (4044 sheet assertions); SM3f exact planar subtraction foundation; quick gate `sm3f-outline-cuts` (4068 sheet assertions); SM3g typed rectangular/obround reliefs and sizing, exact gap/bend-width semantics, atomic edits and codec; quick gate `sm3g-reliefs` (4132 sheet assertions); SM3h closed/open/teardrop hems, shared edge selection, typed codec and builder; quick gate `sm3h-hems` (4303 sheet assertions); SM3i permanent bend-id rip feature, typed codec and builder; quick gate `sm3i-rips` (4315 sheet assertions); SM3j exact through-wall cuts on staged attached sketches, shared region mapping, typed codec and builder; quick gate `sm3j-wall-cuts` (4348 sheet assertions); SM3k nominal seam datums, exact bend material regions and seam validation; quick gate `sm3k-bend-regions` (4368 sheet assertions); SM3l native mapped positive-radius regions and adaptive volume integration; quick gate `sm3l-native-regions` (4368 sheet assertions); SM3m developed cuts across wall/bend/flange domains, named native patches, typed codec and edits, certified material bounds; quick gate `sm3m-cross-bend-cuts` (4633 sheet assertions); SM3n graph-derived collapsed-axis sectors, exact closed-hem cuts, material connectivity and production save/edit checks; quick gate `sm3n-closed-hem-cuts` (5200 sheet assertions) | c5e330178; 135fa9338; bb3405a64; e389a06cb; df430dbcc; b910de05c; fff009f67; 91ef9dd8b; 54cdccd21; e072da63f; 234f2237b; 6e9e1c0b8; 9b0f694c4; 5555b1b14; 3fb6184c8 |
| SM3o | done: SM3o-a derives exact gap/overlap supporting edges from folded planes and both stock thicknesses; quick gate `sm3oa-corner-geometry` passes (7282 sheet assertions, including 34 corner checks); SM3o-b implements exact round/square relief tools and developed cuts; quick gate `sm3ob-corner-relief` passes all five suites (7321 sheet assertions, including 39 relief checks); SM3o-c implements atomic gap/overlap closure, graph-owned picks, named builder dimensions and saved corner features; geometry/feature checks pass 75/108 assertions, including partial folds and insufficient-relief refusal; document 16 fixtures regenerated and app regressions pass; full gate `sm3o-corners-full` passes every stage including project-source runtime (7504 sheet assertions); original MachineKit and router engineering baselines unchanged | ded995e8f; 85cf83c83 |
| SM4 | done: SM4a exact developed blank regions, typed domain owners, sorted bend data and interrupted fold markings, authored grain frame and typed version-14 snapshot; quick gate `sm4a-flat-verified` (5259 sheet assertions); SM4c typed shared drawing data, exact R12 DXF/SVG, bend annotations and grain arrow; quick gate `sm4c-drawing-exports` (5888 sheet assertions); SM4d typed cut/relief boundary provenance and propagation; quick gate `sm4d-boundary-provenance` (5911 sheet assertions); SM4e six typed manufacturability findings with exact geometry and minimum flange depth; quick gate `sm4e-checks-verified` (5944 sheet assertions); typed blank requirement with explicit order context; quick gate `sm4-flat-pattern-complete` (5963 sheet assertions) | 597df58d5; a736c6ab7; 51e4c1e0c; 94bff9496; cf88ef8e1 |
| SM4b | done: typed editor base/flange commands, explicit stock input, parameter inspector, folded/flat publication, bend table, exact fold-line overlay and DXF/SVG commands; P2 editor workflow passes; full gate `sm4b-editor-full` passes | c8ab1540c |
| SM5 | in progress: SM5a unique native ancestry count/index/bulk queries and typed owning Haxe wrappers; three native suites and focused ancestry checks pass; quick gate `sm5a-ancestry` (5974 sheet assertions); recognition and convert feature deferred by user direction on 2026-10-05 | 4d8fcd1a7 |
| SM6 | done: SM6a typed air-bending predictions, physical springback inversion and exact contact depth; focused process smoke passes 1235 assertions; quick gate `sm6a-air-bending` passes (7209 sheet assertions); SM6b explicit lot/tool/angle-band calibration with measured radius and additive depth correction, focused smoke passes 1257 assertions, quick gate `sm6b-calibration` passes (7231 sheet assertions); SM6 complete: typed grade defaults, editor selection, Process-rule persistence and tooling minimums; full gate `sm6-process-material-full` passes all stages (7248 sheet assertions, ProjectKit 155); final material integration and CAD workflow checks pass | 6c58c8568; 8631382b3; 05b8e3099 |
| SM7 | done: typed exact punch and single-/four-V die catalogue; standard segments and physical horns; independently segmented paired rows and validated bed layouts; derived process contact data; registered segment/clamp recipes and manual/powered clamp capabilities; strong unique tooling face names. Quick gates `sm7a-profile-foundation`, `sm7b-punch-profiles`, `sm7c-die-profiles` and full gate `sm7-tooling-verified-full` pass; original MachineKit and router engineering summaries unchanged | 378be6ba0; 28727fb72; d906fe49b; final tooling integration |
| SM8a | done: cylinder parts and coupled mechanical assembly; typed planning geometry derived from physical datums, independent reference comparisons, full-bed force/depth and conservative demo/frame checks; Start-page project with editable ram, X/R and depth-stop axes. Quick gates `sm8a-cylinder-parts`, `sm8a-mechanical-assembly` and full gate `sm8a-press-assembly-full` pass every stage; original MachineKit and router engineering summaries unchanged | 1d1517683; bc64109d8; final assembly integration |
| SM8b | done: MT5 is on local main 1484b924d and merged; shared typed fluid cylinder/valve/pressure-source interfaces replace pneumatic-only interfaces, and pressure resolution no longer casts components; explicit immutable phase-speed model added, its quick gate `sm8b-phase-speeds` passes all five suites; assembly format 7 hydraulic data passes focused tests (187 ProjectKit assertions), full gate `sm8b-hydraulic-format-full` passes every stage; quick gate `sm8b-fluid-interfaces` passes all five suites with unchanged original MachineKit summaries; typed shared cylinder runtime and current RobotModel 12 fixtures pass focused model (30), both-backend hydraulic (14), world (5004), maintained MuJoCo and four-platform ABI checks; full gate `sm8b-cylinder-runtime-verified-full` passes every stage including project-source runtime; actual press hydraulic service, distribution blocks, bore-area frame-pressure limit and both guide bindings pass quick gate `sm8b-fluid-bindings-verified`; authored passive-joint support reaches assembly/model/runtime, passes 36 model, 192 ProjectKit and both-backend ownership tests (MuJoCo gravity verified); full gate `sm8b-passive-joints-full` passes every stage with unchanged five engineering summaries and app engineering baselines; typed convex-hull contact settings and maintained primitive/hull finger-contact tests pass 6 MuJoCo assertions and the four-platform ABI audit; full gate `sm8b-hull-contact-full` passes every stage with unchanged original MachineKit and app engineering baselines; the later health audit strengthens contact proof to 12 fault-free outcomes; typed assembly 9, machine recipe 16 and scene 17 transport stops, contacts and native timed outputs; quick gate `sm8b-assembled-press-verified` passes all five suites with unchanged original MachineKit summaries; assembled press contacts, stroke, home and lifecycle pass in the rebuilt app; full gate `sm8b-assembled-press-full` passes every stage, including workspace, app build and complete project-source runtime (215 ProjectKit assertions and 12 fault-free finger-contact outcomes)  Post-rebase checkpoint on local main 943ab6eb3: quick gate `local-main-943-quick` passes all five suites (SheetMetalSmoke 7602, ProjectKit 217, ManufacturingKit 54, MachineKit press baselines unchanged); ProjectKit is 217 because local main adds Contact work saved format coverage. Full gate `local-main-943-full` passes app compilation, but workspace reports 8 failed actions (MotionKit/ToolpathKit stale `switchZhome` observations and RobotKit core missing `libnativekit.so`) and project-source stops at the gantry-picker homing check for the same stale observation.  Current main e6fc61d58 checkpoint: all five quick stages pass, rebuilt app build/runtime and isolated RobotKit core pass; full workspace has three unchanged configuration failures (five actions), detailed below. | 6cef6c0e4; 3e60efc0d; 4d75583a3; c26992364; df79b2c75; cec8715d6; 47312cd36; 6bffdf03c|
| SM9 | done: typed loaded-stroke evaluation, explicit process-compatible P1–P5 stock, physical manual finger datums, symmetric press placement and exact straight/arc backgauge registration; complete setup checks process compatibility, tonnage, both flange minima, material-bearing tool support and sampled nominal ram travel. Maintained checks pass independent P2 first/later oracles, folded R lift, physical contacts, loaded depth/force, sampled swing and named refusals. Quick gates `sm9a-loaded-stroke`, `sm9b-manufacturing-setup`, `sm9c-press-placement`, `sm9d-backgauge-registration` and final `sm9-single-bend-complete` pass all five suites (7594 sheet assertions); original engineering results unchanged | b1ad051ca; a47776fb1; 2bf6a43aa; 34b9d6102; 9715488e8 |
| SM10 | done: typed convex-prism data and narrow collision interface; interim exact SAT checks face normals and every edge-cross-product axis. Focused collision checks pass 24 assertions; quick gate `sm10a-prism-collision` passes all five suites with unchanged engineering results. SM10b wall decomposition preserves holes/concavity and explicit arc chord error; focused checks pass 19 assertions, quick gate `sm10b-sheet-prisms` passes all five suites. SM10c bend decomposition preserves developed holes through flat, partial, loaded and zero-radius hem states with explicit mapping error; focused checks pass 66 assertions; quick gate `sm10c-bend-prisms` passes all five suites with unchanged engineering results. SM10d press-frame collision assembly derives all installed tool rows, moving machine boxes and exact open frame volumes, retaining typed owners and approximation errors; focused checks pass 73 assertions; quick gate `sm10d-collision-geometry` passes all five suites with unchanged engineering results. SM10e analytic tool-contact refinement distinguishes material overlap from tip/shoulder tangency; focused checks pass 786 assertions; serial full gate `sm10e-exact-contact-full` passes every stage, including all five quick suites, workspace, app build and project-source runtime. SM10f exact uncut bend/prism refinement supports arbitrary axes, finite widths and hollow interiors; maintained contact checks pass 1082 assertions; quick gate `sm10f-bend-obstacles` passes all five suites with unchanged original engineering results. SM10g typed material query combines exact refinement, support-gap clearance and face-inset collision certificates; sampled stroke checks every installed tool and machine volume, including clamps and explicit backgauge withdrawal; maintained checks pass 50 prism, 1748 contact and 76 geometry assertions plus checked P2 withdrawal/collision/travel outcomes. Quick gate `sm10g-stroke-material` passes all five suites with unchanged engineering results. SM10h exact wall/prism refinement retains curved boundaries, holes and finite thickness at arbitrary orientation; typed GripCheck with an explicit gripper box checks full patch support and physical clearance through withdrawal/stroke, without exempting the gripped wall; 160 maintained grip assertions pass. Quick gate `sm10h-grip-geometry` passes all five suites with unchanged engineering results (52 prism, 1748 contact, 76 geometry assertions). SM10i: finite event candidates include seam and tool ends, horn transitions and finger datums; typed best-first search uses admissible bend/flip time bounds, explicit node/setup budgets and retained physical failure witnesses. Immutable `BendPreparation` derives each program step, checked withdrawal/regrip/flip cost and fresh final state. `GripCheck` returns ordered typed candidate outcomes, and the geometric checker shares per-setup stroke geometry across grips. Maintained checks plan P1-P5: P3 flips, P4 ends on gooseneck, P5 uses gapped V12 rows without horns in order 2,4,1,3 (22.0915 s); both orders of the negative fixture report physical collision witnesses. Final quick gate `sm10i-sequence-search-own-cadkit` passes all five suites: 7602 sheet assertions, ProjectKit 215, ManufacturingKit 54; press-brake checks include 101355 tool-support, 1751 contact, 76 collision-geometry and 164 grip assertions. All 11 original MachineKit engineering/diagnostic rows match baseline. No casts or saved-format changes. SM10j backend catch-up done: local main CL2–CL4 picked up; Coal replaces the interim SAT, returning certified directional clearance and validated signed penetration in mm. The maintained prism fixtures pass 58 assertions; final quick gate `sm10-coal-certificate-quick` passes all five kits, with P1–P5 times unchanged. Full gate and corrected world/press rechecks are recorded below, including upstream failures. | eeda1886e; cc0545645; 720ca4b49; 8d7b48ea6; 67c493959; 5067f196a; 9b7bcea80; 71f1d7fec; 0fd9ea94e |
| SM11 | done: typed measured press handshake and hydraulic adapter; scene schema 29, real registration/clamp/withdrawal/depth/return, flow timings within 5%, fault/reset recovery and convex tooling pieces; final quick gate `sm11-closing-quick` passes all five kits, corrected full app suite and app/worker supplement pass; all restructuring stages run, with recorded baseline manifest failures and native test stack requirement; P1–P5 times unchanged | 8c06e5235; d4f28d1da; 44025b3c9; e32798dd8 |
| SM12 | done: typed physical sheet bodies, exact developed mass/inertia, measured-depth motion, measured-angle recovery, free table rest and material A/B checks; maintained actual hydraulic/PLC acceptance passes at 54 sheet samples and 90.2265° released; five quick suites pass within full gate `sm12-hydraulic-sheet-final`; all RobotKit restructure stages run with recorded upstream failures and passing app/worker/native supplements; no casts or saved-format changes | b01f244b1; 116f5b9cc; final acceptance in this commit |
| SM13 | in progress: SM11, SM12, MT3, MT8 and MT10 are on local main `f28178ac7`. Typed follow, cabinet wiring, mounted tooling, grip reach, portable sheet graphs, physical stock, suction handoff and public flat-stock handling have focused passing checks. Quick checkpoint gates pass; P1–P5 and compared router/CoreXY summaries are unchanged. Prior full gates are failed gates: the default project-source suite stopped at the timed home assertion and later checks were unverified. R0 follows up that regression before further SM13 handling. Native P1 pickup, automatic finger registration, one-bend follow and outfeed now pass: 64.89 s, 0.693 mm maximum follow error, 90.067-degree released angle, zero unintended contacts and 23.59 percent minimum joint margin. Before the latest main merge, quick gate and complete default project-source pass (`sm13-cell-complete`). After merging main `84cc38d7a`, exact cup-contact permissions and process-owned tooling withdrawal pass the complete default project-source suite: 63.49 s, 0.688 mm maximum follow error, 90.056-degree released angle, zero unintended contacts. Quick gate `sm13-main-cap-reconciled` passes all five suites; complete project-source exits 0. Full acceptance remains blocked by the six diagnosed workspace actions; restructuring results are recorded below. | existing foundation checkpoints; implementation verified |
| SM13R | implemented and verified (broader gate failures recorded below): R0 removes private handling access, diagnostic output, the new environment selector and example tuning; restores the 2 rad/s² cap; and compiles the public test outside access overrides. R0 home-regression follow-up initially extended preview settling after SM12 changed hydraulic closure. Local-main `17908acce` now fixes the missing explicit ram-cap response; the merged model removes the extra dwell and retains the original 0.2 s schedule, with one assumed 50 µm cap allowance and critical response derived from maximum flow speed. Home/switch tolerances remain unchanged. Focused recovery and complete project-source execution pass (exit 0), including all checks after home. Full gate `sm13-r0-home-recovery` fails on six pre-existing workspace actions, explicitly blocked by their named causes below. Earlier full gates failed and do not establish completion. 2026-10-14: local main merged (`5ec8a39dd`); R9a (bounds-first prism distance, lazy grips, four MachineKit shards) done early; R1 done (gate `sm13r-r1`: P1–P5 1–12 ms shorter, P1 stock 0.11433 kg, cell 63.07 s, 0.677 mm follow, 90.028° released); R2 done (flanges, hems and corners store wall + segment identity, picked once; gate `sm13r-r2`, programs unchanged); R3 done (the ledger is the only id allocator; gate `sm13r-r3`); 2026-10-15: local main merged again (`06d9d915b`: per-case project-source runner, stored tending reach layout); follow-ups build sheet stock after the environment topology batch, publish project wrappers atomically (parallel loads read them truncated) and leave the artifact format version out of the reach fingerprint. R4 done (one physical `Sheet.evaluate`, named stroke refusals, follow from measured angles) and R5 done (one springback function, typed press carrier), gate `sm13r-r45m`: MachineKit 510 s in four shards; cell 62.62 s (main's via-point fly-by), 0.680 mm follow, 90.023° released, no collisions. R7 done (hosted press program in MachineKit, typed cabinet kinds and terminals, artifact v39), gate `sm13r-r7`; R8 done (part carriers, one flat mesher, suction resumes only at its sealed pose); R9 done (exact bounds certificates and per-pose bend sections: P4 132 → 21 s, P5 120 → 27 s, programs unchanged), gate `sm13r-r89`. R10 implemented and verified (2026-10-15): generic fluid rod/manifold, hydraulic package, one saved cylinder record; all 38 project-source cases pass with unchanged cell numbers. Broader gates retain the pre-existing failures recorded below. R11 implemented and verified (shared material validation, flat guides/setbacks, one grip API, removal of dead SAT/clamp metadata and small type files); quick gate and all 38 project-source cases pass, workspace retains its five existing failures. Rebased onto local main `fa9a50dd1607bcac66c5066214591f06189a5f90`. R12 implemented and verified (2026-10-15): welded frame, physical seats, supported services/gauges/robot, generic support and sampled travel checks. Cell 61.60 s, 0.609 mm follow, 90.024° released, no collisions; both regrips pass. All 89 MachineKit groups pass. Project-source 37/38 pass; printer path timing fails identically with R12 shelved. Broader workspace retains its five existing failures. R6 implemented and verified: all geometric machine members follow compiled assembly FK, including independent depth-stop positioning; 217 collision assertions, P1–P5 planning, measured follow checks and all seven affected project-source cases pass. Physical cell results exactly match R12. SM14 is next. | 73f06fc26, f718efd5c; home follow-up verified |
| SM14 | in progress: P1 and clamp full physical replays pass after streamed-braking correction; P3 full physical cycle passes. P2 fails on opening contacts and guarded regeneration finds no sequence. P4 completes three bends/regrips, then fails final entry routing; its final grip also fails opening checks. Press-owned extraction-hold controller groundwork is committed and tested, but cell wiring and measured stop-window proof remain open. Background sheet presentation/lifecycle passes focused tests. Measured real-time desktop preview, checked route preparation/reuse, complete carried-stock certification, continuous batch and latest-main integration remain open. See SM14a–f and preview checkpoints. | `0d5142690`, `5cd152d37`, `5f99988c7`, `82f160194`, `4f4a5c8fc` and earlier supporting commits |
| SM15 | blocked: requires SM14 multi-bend simulation to supply measured bends for calibration | |
| SM16 | blocked: requires SM15 calibration and the preceding simulated bending cell (SM13–SM15) for safe-state fault and recovery scenarios | |
| SM17 | blocked: requires SM13–SM16 bending-cell and tool-change foundation; external tending dependencies are on local main `e6fc61d58` | |
| SM19 | later: deflection and crowning, after SM15 | |
| SM20 | later: ElectricServo profile and controller-over-protocol press interface, after SM14 | |
| SM18 | blocked: requires SM11–SM16 simulated press/cell foundation; external tending dependencies are on local main `e6fc61d58` | |

### Implementation notes

- SM11a: prerequisites MT6/MT7 are present on local main e6fc61d58. The pure
  ProcessKit press interface uses immutable typed input/output images, named phases,
  commands and alarms. Tests cover registration, robot hold, positioned backgauge
  and depth stop, fixed program selection, clamp-only/full strokes, measured withdrawal,
  decompression/open ordering, held requests, conflicts, all pending phase timeouts,
  safety loss and reset interlocks (101 assertions). Both the focused manifest
  `machinekit/tests/haxeon.press-interface.json` and maintained MachineKit smoke pass.
  Quick gate `sm11a-press-interface-quick` passes all five stages; P1–P5 times remain
  exactly unchanged. No format, ABI, cast or compiler change. The full runner was
  stopped after its quick stages to continue the physical adapter; full workspace/app
  and all restructuring stages belong to the closing SM11 integration commit.
  At the SM11a commit, positioning-request hosting, feedback-driven hydraulics and the
  physical acceptance were still pending. Native snapshots expose actuator effort,
  but not chamber-pressure transients; SM-D13 now records the adapter's explicit
  unloading and finite-response timing models.

- SM11b integration (complete): `PressBrakeControllerPlayer` owns the
  press simulation clock, streams depth/X/R positioning through MotionKit and drives
  the existing shared hydraulic valve from the pure interface. It consumes process
  events between axis moves, preserving one event consumer and preventing analogue
  feedback from overflowing an idle queue. Press status channels persist across ordinary
  axis stops; native faults force an alarm image. Hosting faults preserve the first cause,
  neutralise both coils and require session reset; interlock faults use the pure reset rules.
  Scene artifact schema 29 saves semantic bindings, controller ownership, program steps,
  deadlines and unloading limits. Typed save/load tests reject aliased axes, missing
  switches/cabinets, foreign ownership, unsupported R and out-of-travel withdrawal.
  The original empty-stroke preview stays available; the controlled fixture is
  `machinekit/examples/press-brake/materia.controller.project.json`.
  Focused physical gate `sm11-controller-physical-focus-14.log` passes registration,
  clamp/withdrawal/depth/return, native fault/reset, fresh-request recovery and
  first-alarm preservation. The scripted fixture is restored off the gauge before
  reset: SimObject.teleport changes the reset pose, so retaining its registration
  pose collides with the returning carriage. Measured/reference flow times:
  approach 1.91/1.92 s, working 0.53/0.54 s, return 1.21/1.21 s. Physical home switch
  acknowledgement is 1.30 s, including 90 ms of compliant-stop settling. Four-target
  MuJoCo HXI audit `sm11-mujoco-hxi.log` passes. Full gate `sm11-controller-full`
  passes all five kit stages (7602 sheet, 275 ProjectKit, 54 manufacturing assertions;
  110 press-interface assertions), with P1–P5 planning times unchanged. Its workspace
  stage retains the same five baseline packaging failures. The corrected full app
  rerun `sm11-controller-project-source-final.log` passes. The RobotKit restructuring
  workspace stage `sm11-restructure-all.log` completes with the same five baseline
  packaging failures; all four MachineKit shards and ProcessKit pass. Remaining
  restructuring outcomes are recorded below. The closing quick gate passes.
  Compile-all also exposes the pre-existing `app/tests/project-source/haxeon.json`
  manifest defect: it omits the example source roots and fails at the existing
  `new RobotArm(true, new ArmGripperTool(...))` call with E1007. Both that manifest
  and call are unchanged from local main e6fc61d58. The correctly configured
  `app/haxeon.project-source.json` build and full runtime suite pass; this is a
  project configuration failure, not a new compiler issue.
  The full compile sweep builds 85/90 targets. Three other baseline manifests
  (`machinekit/tests/mobile-welder`, `machinekit/tests/weld-stations`, and
  `robotkit/tests/tool-capabilities`) omit `collisionkit-native`, although their
  existing sources import NativeCollisionWorld; these are unchanged from e6fc61d58.
  The remaining failure belongs to the press example: its preview-only manifest
  lacked an executable module main. The same standalone-check entry used by the
  CNC router is added to PressBrakePreview. Standalone build and execution
  `sm11-press-entry-recheck.log` pass all press checks, including P1–P5 with
  unchanged planning times.
  All restructuring stages have now run. The native stage passes (MotionKit
  Release tests, runtime-fixture comparison, and all three CadKit native tests).
  RobotKit Haxe and Rust tests pass; the native runtime test initially exhausts
  the 8 MB stack at runtime.cpp:1513, confirmed by `sm11-runtime-crash-gdb.log`.
  The unchanged test main alone reserves about 7 MB. All 19 native tests pass
  with a 32 MB stack (`sm11-runtime-stack-recheck.log`); no runtime code changed.
  Consumers pass robotd, humanoid and robot-welder checks before the unchanged
  VisionKit test manifest fails to declare its produced library. App and worker
  checks skipped after that failure pass separately (`sm11-consumers-supplement.txt`):
  the rebuilt app completes the rack-to-table worker job with no job failure.
  The final quick gate `sm11-closing-quick` passes all five kits, with unchanged
  P1–P5 planning times (archived in `sm11-closing-machinekit.log`).

- Current rebase gate (local main `e6fc61d58`): the five quick stages in
  `sm-suite-main-e6fc-integrated-full.txt` pass (7602 sheet, 265 ProjectKit and
  54 ManufacturingKit assertions; MachineKit smoke passes). The full workspace
  run reports five failed actions from three unchanged main issues: Humankit sim
  and VisionKit native manifests omit their produced libraries, so Haxeon's
  `src/build/native/NativeCMakeProvider.hx:36–49` searches for bare target names
  instead of shared libraries (two builds and two dependent tests fail); RobotKit
  core lacks the NativeKit library search path. Its isolated rerun with the existing
  library directory passes, including 38 hydraulic assertions (`sm-rebase-core-path.log`).
  These are configuration issues, not a new compiler bug; no Haxeon patch is made.
  The workspace's four MachineKit and four MotionKit shards and RobotKit world
  (5471 assertions) pass. The old gate script's app result is invalid because it ran
  a stale binary after a compilation failure. After fixing the standalone
  `app.GeneratedAssemblyScene` reference, `sm-rebase-app-final-build.log` and
  `sm-rebase-app-final-runtime.log` pass the full rebuilt project-source suite,
  including assembled press contacts, hydraulic stroke, homing and lifecycle.
  The runtime uses every generated native library directory (including newly moved
  CollisionKit) and explicit prebuilt-OCCT settings. Four-platform canonical runtime
  and simulation ABI audits pass. No unrelated source is changed to hide gate failures. The hydraulic fixture and
  both saved worker example models are regenerated with current codecs
  (`sm-rebase-model-fixtures.log`); duplicate stale fields in the rack model are removed.

- Rebase integration on local main `e6fc61d58`: MT6–MT8 and MT10 are now landed,
  so SM11 is ready. Preserve main's controller routing, motor brakes, process-channel
  fault handling, stop policies and explicit collision exclusions. Pneumatic latches
  commit after all cylinder targets resolve, including hydraulic backend phase reads. Shared cylinders
  use typed `CylinderControl`; pneumatic grippers and vise callers select pressure-effort
  control explicitly. Pneumatic coils retain main's normal-stop policy; hydraulic coils
  de-energize to closed centre on normal stop (covered by focused model assertions).
  Passive and process-owned joints share external command ownership. Main's brake wire
  field 27 remains stable; hydraulic data occupies field 28. Current formats are assembly
  definition 10, MachineAssembly 18, SceneArtifact 28, RobotModel 13 and runtime ABI 33.
  Main's typed DC voltage/current and phase RMS current constructors are used throughout
  the press. The 48 V press selects the low-voltage servo family with unchanged
  mechanical curves, 32 A phase-RMS amplifiers and an assumed 30 A DC source
  with a 1.5 kW regenerative shunt, checked against simultaneous peak demand.
  Submodule pins are inherited unchanged from main; Haxeon is checked out at
  `2620c1ec4` with its matching tools/runtime. No casts or compiler workarounds added.
  The original 38601ac61 engineering baseline is superseded where main changes the
  examples: spherical wrist clevis `014227c0d` removes the 35 mm lateral tool offset
  in robot/mobile tool coordinates. Main's electrical sizing in `78a508a01` and
  `47c13d648` increases base-mounted supply/amplifier envelopes: robot total mass
  changes from 150.1 to 155 kg and robot-welder mass from 315.2 to 320.1 kg;
  the robot remains 32 definitions / 38 occurrences and 20.3 kg above its base.
  Physical router home switches,
  steel targets and mounts in `522f4d1f9` and subsequent homing fixes add hardware.
  Router totals are now 41 definitions / 73 occurrences / 40 BOM lines; direct/folded
  masses are 37.013596686290356 / 37.15604020969244 kg and accelerations are
  6109.772820223436 / 3262.633657259342 mm/s². Both example sources match main.
  Press planning outputs remain P1 5.700528710751152, P2 11.264186794069769,
  P3 14.264186794069769, P4 38.62019968748436 and P5 22.091502960707004 seconds.

- SM0: `sm0-setup` passed; MachineKit's robot-arm and CNC-router printed summaries exactly
  match `sm-s-machinekit-baseline.log`. No baseline numbers changed.
- SM1a: SheetMetalSmoke covers table validation/ownership, ANSI/DIN conversion, published
  flange and mould-line dimensions, BA/OSSB/BD at 30°/90°/135° for either bend sign,
  length conventions, stock units and named invalid-input diagnoses (41 assertions).
  Haxeon rejects direct field access on `Null<SheetMechanical>` (`E1005`):
  `haxeon/src/compiler/types/typing/BodyTyper.hx`, `typedMember`, explicitly rejects
  `TNullable`. The test uses a typed nonnullable local for its known-present data; this is
  compiler policy, not a compiler patch or an unresolved blocker.
  Quick gate `sm1a-dimensions` passes all five suites; existing MachineKit summaries and
  ProjectKit/ManufacturingKit assertion counts are unchanged.
- SM1: `sm1-core` passes all five quick suites, including 2102 sheet assertions. Outline
  validation uses analytic intersections and winding (including circular holes); evaluations
  retain immutable wall snapshots, so later graph edits cannot corrupt derived bounds.
  P1–P5 cover both fold signs, 0/near-zero/partial/target angles, inverse traversal from another
  root, tangent contact on both sheet sides, restored edits and a changed closed-ring flange.
  No new haxeon issue or baseline-number change; existing MachineKit summaries match exactly.
- SM2: `sm2-solid` passes all five quick suites, including 3757 sheet assertions. P1–P5
  are valid single solids in flat/folded states, volumes match the separate graph formulas,
  partial-state cylinders match evaluated axes/radii, and every face name is strong and unique.
  Flat/folded name sets agree; angle, radius and flange-length edits preserve names. Circular
  outlines/holes, partial arcs and K = 0.5 equal volumes are also checked. The native source-name
  issue and logical seed encoding are recorded in SM-D4; no native or compiler patch was needed.
  Existing MachineKit summaries and ProjectKit/ManufacturingKit counts remain unchanged.
- SM3a: `sm3a-staging` passes all five quick suites (3773 sheet assertions). A test-only
  two-feature chain verifies consumption of staged graphs, isolated caller edits, preserved
  allocation counters, undo/redo, atomic graph/solid retention after downstream failure, and
  successful recovery. No saved feature type or compatibility path is introduced by this
  foundation. Existing baseline counts and MachineKit summaries remain unchanged; no new
  haxeon issue was found. Concrete features and codec acceptance remain required for SM3.

- SM3e: `sm3e-flanges-typed` checks production P1–P5 document chains, typed codec round trips,
  malformed numeric wire payload rejection and version-11 rejection, shared parameter binding,
  gap/extension native validity, thickness-derived default radius, undo/redo, conservative edge
  resolution and stable output identities after upstream topology growth (4044 sheet assertions).
  Root ledger counters and feature-owned ids are authored state, not reconstructed from wall counts.
  Runtime fixtures generate the current format; no static version-11 sheet fixtures exist.
  Sheet code and its tests have no unchecked casts. MachineKit's schema-version assertion
  now expects version 12; its original geometry summaries are unchanged. No new haxeon issue was found.

- SM3f: `sm3f-outline-cuts` includes 24 planar subtraction assertions, raising sheet checks
  to 4068. Rectangular holes, open/circular notches, circle-circle lens area, overlapping voids,
  coincident boundaries and stable fragment identities are checked. Curved and holed results
  build valid named native walls whose volumes match exact areas. Empty/disconnected cuts have
  named diagnoses. This foundation introduces no saved feature record or schema change; relief,
  hem, cut and rip features remain in SM3. No new compiler issue was found.

- SM3g: `sm3g-reliefs` checks both relief types with absolute dimensions and thickness ratios,
  exact removed areas and explicit bend widths, valid flat/folded solids, builder arguments,
  typed codec round trips, persistent face names after thickness edits, failed-edit atomicity and
  undo recovery (63 relief assertions; 4132 sheet assertions total). Boundary assembly now uses
  the wall's area tolerance rather than the length tolerance, with a small-region regression check.
  The flange record changes shape, so document version 13 replaces version 12 and MachineKit's
  version check follows it. Runtime fixtures use current code; no compatibility reader is added.
  Existing ProjectKit/ManufacturingKit counts and MachineKit summaries remain unchanged.
  No new haxeon issue was found. Hem, cut and rip features remain.

- SM3h: `sm3h-hems` checks closed, open and teardrop hems on either sheet side, including
  exact contact, explicit tip gaps, valid single flat/partial/folded solids, volumes from an
  independent neutral-length integral, partial-state conservation and named invalid geometry
  diagnoses. Production document tests cover codec identities and names, shared builder length,
  edit/undo/redo and thickness-derived default bulb radii (171 hem assertions; 4303 total).
  The shared edge-feature layer also reruns every flange and relief check. No native or compiler
  change is needed, and no unchecked casts are introduced. Existing suite counts and original
  MachineKit summaries remain unchanged. Cut and rip features remain in SM3.

- SM3i: `sm3i-rips` checks a production rip on a closed four-wall ring, source isolation,
  flattening into one plane, retained bend allowance and native validity. A second seam that
  disconnects walls is diagnosed and leaves the committed graph unchanged. Codec/builder
  checks preserve source and bend ids in an inactive tree-seam record; active ring-source
  codec coverage will use the convert feature in SM5 (the ring builder is test-only, not a
  saved feature). There are 12 new assertions, 4315 total. Existing suite counts and original
  MachineKit summaries remain unchanged. No compiler issue or unchecked cast was introduced.
  Wall cuts and exact cuts across bend zones remain in SM3.

- SM3j: `sm3j-wall-cuts` includes 33 production cut assertions, 4348 total. Circular cuts
  on persistent attached sketches work on side A/B of a rotated sheet; radius and thickness
  edits use staged exact geometry. Codec preserves authored wall/side and native names; undo/redo,
  consumed-wall rollback, builder integration, off-wall plane refusal and explicit bend-zone
  crossing refusal are checked. Base-region mapping now has the same implementation as cuts,
  and every earlier base/flange/hem/rip test reruns. Generic edge-selection diagnostics now
  describe both flanges and hems. Existing suite counts and original MachineKit summaries are
  unchanged; no new compiler issue or unchecked cast was introduced. Exact cuts across bend
  zones remain required before SM3 completes; this guard is temporary, not a compatibility path.

- SM3k: `sm3k-bend-regions` checks circular developed bend holes, split strip patches,
  interrupted wall seams, fixed fold transforms, copy isolation and precise disconnected/mismatch
  diagnoses (20 new assertions, 4368 total). Nominal attachments are typed immutable records,
  independent of contour indices. The native builder explicitly refuses trimmed bend regions
  until its mapped-region operation lands; SM3 remains in progress. A local CadKit build was
  configured early because this native work is needed before SM5. Its configure log explicitly
  says “CadKit uses prebuilt OCCT”; both OCCT build options are OFF, and all three native
  baseline tests pass. Existing suite numbers and original MachineKit summaries are unchanged.
  No new compiler issue or unchecked cast was introduced.

  Haxeon note (SM3k): a secondary typedef used inside its own module needs an explicit
  `import cadkit.sheetmetal.BendSeam.SeamInterval`. Without it, dependency scanning records
  `cadkit.sheetmetal.SeamInterval` and E2001 rejects a nonexistent module. The cause is
  `haxeon/src/compiler/semantic/ModuleAnalyzer.hx` dependency qualification (the class-name
  removal handles classes only, then unresolved names fall back to the package at lines 183–189)
  despite `indexDeclarations` registering the alias owner; `sourceModuleForDependency` at
  lines 473–484 probes source paths without consulting that owner map.
  `modules/ModuleReachability.hx:63` reports it. The local explicit import preserves typed
  data; haxeon is unchanged. The first quick gate exposed this after the import was removed;
  it was restored before the passing gate.

- SM3l: the native mapped-region operation preserves exact rational pcurves on analytic
  cylindrical skins, builds radial ruled cut sides, and sews a checked solid at OCCT tolerance.
  No sampled polygon profile is introduced. Standard 3D edge representations use OCCT's 1e-8
  approximation tolerance, with 1e-7 sewing tolerance; the flat curves and cylinder pcurves
  remain exact. Native tests verify circular-hole volume for up/down and partial bends and
  prove every generated history face belongs to the result. Positive radii are supported;
  collapsed zero-radius hem skins require separate handling before cross-bend integration
  is complete. All three native suites pass. OCCT's default nonadaptive volume integration
  differed by 0.009059 mm³ on a curved trimmed test face; adaptive integration matches its
  independent Jacobian integral within 1.3e-8 mm³. `Shape.volume(relativeTolerance)` exposes
  typed adaptive integration explicitly, retaining existing measurement behavior when omitted.
  The `sm3l-native-regions` quick gate retains 4368 sheet assertions, ProjectKit 143,
  ManufacturingKit 54 and unchanged original MachineKit summaries. No unchecked cast or new
  compiler issue is introduced. SheetSolid and document cut integration remain required.

- SM3m: `SheetCutGeometry` replaces the temporary wall-only guard; an authored developed
  profile trims every affected wall and bend domain in the flat atlas, then the sheet folds.
  Material contours are distinct from nominal datums, and each rebuild derives cut tools once.
  Named native patches preserve input-edge history; multiple patch skins use authored boundary
  identities instead of contour indices. Trimmed bounds use analytic second-derivative bounds
  and adaptive interval subdivision to certify coordinate enclosures within 1e-8 mm; this is
  numerical extrema evaluation of exact curves, not polygonal profile approximation. Uncut
  bounds retain their analytic path. Tests compare circular band areas with an independent
  integral, volumes for flat/partial/folded up/down states, native bounds, surviving end trims,
  native face identities, production codec, staged radius/thickness edits, undo/redo and atomic
  failed cuts (4633 sheet assertions total). The quick gate is `sm3m-cross-bend-cuts`; existing
  ProjectKit/ManufacturingKit counts and original MachineKit summaries remain unchanged.
  SM3 remains in progress for collapsed-axis topology at a zero-radius closed hem; such a
  trimmed folded skin reports `sheet.collapsed-bend-cut`, with its bend identity, while positive
  radii and partial states are supported. No unchecked cast or new compiler issue is introduced.

- SM3n: exact zero-radius radial sectors permit closed-hem cuts after the wall/hem union,
  including circular holes entirely inside a bend and profiles crossing both seams, on either
  sheet side. Open and teardrop cuts also pass flat/partial/target volume and identity checks.
  Production closed-hem codec and thickness/return-length/hole-radius edits preserve tested
  names and derive tools once. Material islands and wholly severed active bends are refused.
  Annular radial-tool decomposition preserves exact area and emits hole-free sectors; every
  partition is named by authored endpoints/extrema, never mutable contour indices or coordinates.
  Line/circle intersections now use closest-point projection with a relative roundoff bound:
  the previous quadratic discriminant produced spurious crossing pairs at translated small-circle
  tangencies. A translated 0.3 mm circle has one tangent contact in the regression test.
  No chord profile approximation, artificial hem gap, schema change or unchecked cast is added.
  All three native suites pass, including zero-radius up/down sector Jacobian volumes.
  The `sm3n-closed-hem-cuts` quick gate passes 5200 sheet assertions (567 more than SM3m),
  ProjectKit 143, ManufacturingKit 54 and unchanged original MachineKit summaries.
  No new haxeon issue was found. SM3's required features are complete; optional corner closure
  is explicitly SM3o after SM6, before phase B, as permitted by the SM3 step text.

- SM4a: exact mapped material domains produce connected P1–P5 blanks and preserve circular
  holes across wall/bend seams. P5 matches an independently constructed twelve-corner polygon
  by empty differences in both directions, exact area and extrema; authored contour subdivisions
  are preserved rather than coalesced away. Bend lines stop at removed material and the table
  retains nominal width separately from effective fold length. Nested disconnected rings retain
  the nearest containing hole owner. Grain normalisation, diagonal/right-angle stock bounds,
  isolated returned arrays, typed codec and named-thickness material copying are covered.
  The `sm4a-flat-verified` quick gate passes 5259 sheet assertions (59 new), ProjectKit 143,
  ManufacturingKit 54 and unchanged original MachineKit summaries. Schema version 14 replaces
  version 13; runtime fixtures use current code, with no compatibility reader or unchecked cast.
  No new haxeon issue was found. Exports, design checks and the blank requirement remain SM4.

- SM4c: the shared typed drawing model feeds pure DXF and SVG writers with all five specified
  layers. An independent minimal R12 reader reconstructs P1–P5 curves and bend markings,
  small/large arcs crossing zero in either direction, complete circles and upright text.
  A grained circular-hole blank reconstructs valid outer/hole loops with unchanged exact area;
  its etch arrow follows exported X. SVG layers, millimetre dimensions, circular holes and XML
  escaping are checked; DXF rejects embedded newlines instead of corrupting group records.
  The focused drawing suite passes 629 assertions. Quick gate `sm4c-drawing-exports` passes
  5888 sheet assertions, ProjectKit 143 and ManufacturingKit 54; original MachineKit summaries
  remain unchanged. No schema bump, unchecked cast or new haxeon issue is introduced.
  Design checks and the rectangular blank requirement remain before SM4 is complete.

- SM4d: typed boundary origins distinguish cuts from reliefs without interpreting edge-name
  strings. Focused tests cover notch/relief purpose, defensive copies, supporting-edge edits,
  gap fragments, reflected frames and unions. Production cut tests verify purpose after typed
  codec rebuilds and radius/thickness edits on both sheet sides. No origin is persisted separately:
  the current feature graph derives it again on every rebuild. The quick gate is
  `sm4d-boundary-provenance`, with 5911 sheet assertions (23 new), ProjectKit 143,
  ManufacturingKit 54 and unchanged original MachineKit summaries. No schema or compiler change
  is introduced. Manufacturability findings and the blank requirement remain in SM4.

- SM4e: every specified finding fires on a crafted bad sheet and stays silent on P1–P5.
  Tests cover tapered/circular flange minima, ripped free strips, exact hole and outer-notch
  clearance, explicit relief exemptions, internal crease endings, overlap, material minimum
  equality and inclusive 15-degree grain limits. Typed measurements carry units and findings
  keep exact geometry. A missing material interval has a named diagnosis, caught with a typed
  catch. N-ary union resolves valid final material whose wall-only intermediate contours touch
  at a point; curves are never polygonised. Quick gate `sm4e-checks-verified` passes all five
  suites: 5944 sheet assertions (33 new), ProjectKit 143, ManufacturingKit 54 and unchanged
  original MachineKit summaries. No unchecked cast, saved schema change or new haxeon issue.
  The blank requirement remains before SM4 is complete.

- SM4 final: exact flat bounds and stock identity derive the rectangular manufacturing blank.
  Caller context provides identities, revisions, quantity and asymmetric mm tolerances; invalid
  orders and tolerances have typed diagnoses. Tests cover P5 dimensions, arbitrary grain angle,
  allowed rotations and the current ManufacturingKit codec round trip. Quick gate
  `sm4-flat-pattern-complete` passes all five suites: 5963 sheet assertions (19 new),
  ProjectKit 143, ManufacturingKit 54 and unchanged original MachineKit summaries.
  No saved schema change, unchecked cast or new haxeon issue is introduced.

- SM4b: the editor creates sheet bases from solved sketches and flanges from persistent picked
  wall-side faces, edits dimensions with document history, displays the derived flat solid and
  exact bend intervals, lists sorted bend data and exports DXF/SVG. Stock identity and ANSI K
  remain explicit until SM6 supplies the library; numeric form input rejects trailing text.
  A publication-scoped flat snapshot prevents exact unions on every repaint. View state does
  not change the saved graph. Touched publication/refinement paths use typed shape locals.
  P2 editor acceptance verifies 60/120/40 mm outside dimensions, 1.5 mm flat thickness, parameter
  edits, explicit-rule form defaults, unchanged authored graph across view toggles and DXF output.
  Existing CAD workflow fixtures now write inside this worktree. The final focused CAD workflow
  runtime passes, and full gate `sm4b-editor-full` passes all five quick suites, the maintained
  workspace selection (peer tests excluded), app build and complete project-source suite.
  Sheet assertions remain 5963, ProjectKit 143 and ManufacturingKit 54; original MachineKit
  summaries match baseline exactly. The suite uses a local copy of the supplied gate script
  with HashLink's library directory added to its runtime path; the supplied script is unchanged.
  Population ran once; cloned nested Haxeon/NativeKit repositories needed local submodule
  registration to stop repeated cloning. Approved coal/proxsuite symlinks are unstaged.
  Every CadKit configure uses prebuilt OCCT; no vendor pin, saved schema or haxeon source changes.

- SM5a: OCCT's shape-to-ancestor map supplies unique containing shapes, preserving source
  names on returned owning handles. Identical geometry from another shape is not membership;
  invalid kind, index and buffer size are diagnosed. The typed `Shape` wrapper exposes count,
  indexed access and a cleanup-safe array query. Tests verify box edge adjacency, foreign-edge
  refusal, indexed/bulk agreement, retained opaque sheet face names after source closure and
  deduplication of the cylinder's twice-used periodic seam. All three native suites pass;
  the regenerated Haxe binding and focused ancestry smoke pass 11 new assertions.
  Quick gate `sm5a-ancestry` passes all five suites: 5974 sheet assertions, ProjectKit 143,
  ManufacturingKit 54 and unchanged original MachineKit summaries. No saved format, vendor pin
  or haxeon source change is introduced. Solid recognition and the convert feature remain SM5.

- SM6a: typed process/tooling inputs predict final/loaded radius, conserved neutral length,
  signed overbend, punch-bottom depth, kN force and assumed 90-degree flange minimum. The
  physical springback branch is inverted with a bracketed solve. Radius bends respect the punch
  under load and derive the released radius; tool angle/contact limits are diagnosed. Independent
  circle-centre tangent construction verifies depth over 20–150 degrees for nine stock/radius
  combinations. Focused process smoke passes 1235 assertions; quick gate `sm6a-air-bending`
  passes all five suites (7209 sheet assertions, ProjectKit 143, ManufacturingKit 54), with
  unchanged original MachineKit summaries. No schema, cast, native or compiler change is made.
  Calibration, saved Process rules and material-library integration remain required for SM6.

- SM6b: immutable calibration entries match an explicit lot, exact thickness/tool identities
  and half-open angle-magnitude bands. Overlap is refused; caller and returned arrays are
  isolated. Measured final radius derives fresh loaded radius, allowance, overbend and analytic
  depth, then the measured depth offset is added with explicit result provenance. Missing keys
  retain analytic predictions; incompatible measured/punch radii are diagnosed. Springback uses
  the factored cubic to avoid cancellation and the inverse brackets only the loaded physical
  branch, including large released radii. Focused smoke passes 1257 assertions; quick gate
  `sm6b-calibration` passes all five suites (7231 sheet assertions, ProjectKit 143,
  ManufacturingKit 54), with unchanged original MachineKit summaries. No cast, schema, native
  or compiler change is made. Saved Process rules, tooling-based sheet checks and material-library
  integration remain required before SM6's full gate and final commit.

- SM6 integration (complete): ProjectKit owns the canonical wire mechanical
  properties and ANSI K-factor rows; CadKit uses those types directly. Haxeon's wire generator
  deliberately rejects duplicate structural wire types (`WireCodecGenerator.hx:268`, E1024),
  so the duplicate CadKit declarations are removed rather than aliased. Mechanical records remain
  immutable. Specific mild-steel and 5052-H32 grades carry the plan's assumed strengths and
  assumed development defaults; generic visual materials retain no inferred grade strength.
  Demo parts obtain strengths from the library while keeping their explicit K=.38 reference rule,
  authored radius and unconstrained grain, preserving their acceptance geometry.
  Stock creation copies the library data and requires explicit root-frame rolling direction.
  The editor selects built-in or custom sheet grades and permits an explicit K override.
  Scene format 2 saves the material section through the typed wire codec; format 1 is rejected.
  The current fixture and worker examples are regenerated with current serializers, including
  their empty BIM sections formerly saved at CadKit version 11. The negative retired-human
  fixture uses the current outer scene format so it still exercises its intended diagnosis.
- Process rules save authored tool dimensions, optional explicit lot and immutable calibration
  entries, never derived predictions. Document version 15 replaces version 14. Allowance and
  deduction calculations consume stock directly, giving material properties and thickness one
  owner. Default flange radii derive from tooling on each rebuild; explicit incompatible radii
  receive `sheet.process-radius-mismatch`. The current air-bending rule refuses hems and other
  angles beyond its physical/tool limits instead of substituting a K rule.
  Sheet checks replace the temporary 4T minimum with the assumed 0.7V process minimum: default
  V=8T for T<=3 mm, selected tooling for Process stock, or an explicit tooling argument. Thicker
  stock without selected tooling is diagnosed. The 1.5 mm default minimum changes from 6 to
  8.4 mm by this planned replacement; demo geometry and original machine summaries must not move.
- Haxeon note (SM6): statement-switch definite assignment treats nullable enums as nonexhaustive
  even with a catch-all (`BodyTyper.exhaustiveEnum`, lines 2217–2219); `StatementTyper.typeSwitch`
  includes the unchanged incoming scope at lines 837–838, so a later read gets E1023. SheetChecks
  uses a directly initialized switch expression instead. No compiler source change is made.

  Focused SheetMetalSmoke passes 7248 assertions and the Process-rule production smoke passes
  14 assertions. The app regression entry passes material integration, scene documents and worker
  examples, then exposed a CAD test artifact path that assumed root cwd; a single worktree-aware
  artifact helper fixes it. The affected CAD workflow passes from app/tests after that fix.
  Scene format 2/current CadKit format 15 fixtures are generated by current serializers, and
  `make-worker-gallery.py --check` passes. Full gate `sm6-process-material-full` passes every
  kit stage, the app build and project-source runtime suite (all exit 0). The final material
  integration binary also passes, including explicit K stock retaining known strengths without
  sheet defaults. ProjectKit rises from 143 to 155 assertions for the canonical material data and
  wire validation. SheetMetalSmoke rises from 7231 to 7248 for Process-rule document acceptance
  and tooling-derived minimums. The original five MachineKit summaries and the SM4b router
  engineering summaries are unchanged; tick timings and collection counts are observations.

- SM3o-a: `CornerGeometry` derives two supporting-edge offsets from the current folded planes,
  selected authored outer segments and stock thickness. The closed `CornerJoin` enum names gap
  or which flange overlaps. Segment directions must match the planes' intersection; parallel
  planes, non-corner boundaries and invalid gap/overlap dimensions have named diagnoses. Both
  depth endpoints are included in the stand-off and overlap calculation at oblique corners.
  This is the geometry foundation only: document features, corner reliefs and their native/flat
  acceptance checks remain required before SM3o is complete.
  Quick gate `sm3oa-corner-geometry` passes all five suites with 7282 sheet assertions,
  including 34 slab-clearance, overlap, selection-order and diagnosis checks. Original five
  MachineKit summaries remain identical to baseline. No new haxeon issue or cast was introduced.

- SM3o-b: `CornerReliefGeometry` intersects the two nominal parent bend supporting lines and
  authors one exact developed cut there. Round size is diameter; square size is side length,
  with its first axis along the first bend seam. Both shapes retain their exact line/arc geometry.
  The shared developed-cut path carries an explicit `BoundaryOrigin.Relief` through parent and
  flange contours and `BendCut` records, so bend material rebuilt later retains its purpose.
  This avoids reporting a corner relief as a nearby ordinary hole. Folded and flat native solids
  pass the focused smoke (35 assertions); the gate adds exact connected-blank area checks.
  The gap/overlap closure operation, saved feature and builder, edits and codec acceptance are
  still required before SM3o is complete.
  Quick gate `sm3ob-corner-relief` passes all five suites with 7321 sheet assertions. The
  39 relief checks cover exact tool areas, root quarter cuts, permanent graph datums, purpose
  through both bend contours, valid native folded/flat solids and one connected developed blank
  whose union area equals its domains. Original five MachineKit summaries are unchanged.
  No saved format changes or haxeon issue occur in this geometry-only sub-step.

- SM3o-c: `SheetCorner` stages both supporting-edge contours and the exact corner relief in
  one material transaction. `SheetCutGeometry.applyEdits` uses the validated source's developed
  nominal frames, applies all contour changes and cuts, and verifies the complete result once;
  no invalid intermediate material graph is published. Real slab-position tests cover gap and
  both overlap directions with both relief shapes, including a larger gap that trims both ends.
  Picks own permanent wall and authored boundary identities; `fromFace` resolves a live side
  face through the existing graph matcher without parsing native names. Missing picks diagnose
  the failed selection. `sheet-corner` saves only these picks and its arrangement, gap, overlap
  and relief dimensions. The builder binds shared length dimensions. Its source allocator is
  retained; corners allocate no replacement wall or bend ids.
  The 108 production checks cover all six saved arrangements, byte-identical current codec
  round trips, exact blank area, native face names under gap and upstream leg edits, undo/redo,
  and committed graph/solid retention after an invalid gap. Pure corner checks pass 75 assertions, including partial folds and insufficient-relief refusal.
  Document format 16 replaces 15 for the new saved feature variant, following the one-schema
  policy even though existing record shapes are unchanged; no earlier format reader is added.
  Current empty BIM fixtures and worker examples are regenerated through current serializers;
  the gallery generator check passes. The complete app regression entry passes (`sm3oc-app-tests.log`,
  ending with `CAD part workflow tests passed`). Full gate `sm3o-corners-full` passes all five kit
  suites, the workspace suite, the app build and the project-source runtime, including 7504 sheet
  assertions. Original MachineKit summaries and router engineering baselines are unchanged. No new
  compiler issue or unchecked cast was introduced.

- SM7 reference punch body assumptions: straight and acute profiles are 100 mm high, with
  contact flanks to z=15 mm, a transition to a 16 mm wide upper section at z=30 mm, and the
  mounting datum at z=100 mm. The gooseneck is 120 mm high; its positive-Y relief has a
  boundary at y=-5 mm from z=35 to 65 mm, with transitions at z=25 and 80 mm. These are
  demonstration sections, not manufacturer drawings or strength ratings. R0.6 and 88/30-degree
  contact geometry come from the reference table. The exact nose is circular; collision sections
  use circumscribed tangent facets with an explicit maximum outward error.

- SM7b verification: native solids are valid and exact circular-segment volume matches an
  independent formula. Collision covers contain sampled exact noses at 30, 88 and 90 degrees
  with 0.1, 0.01 and 0.001 mm maximum outward errors; convex pieces preserve section area.
  The gooseneck relief stays empty. Quick gate `sm7b-punch-profiles` passes all five suites,
  retaining 7504 sheet assertions and all five original MachineKit engineering summaries.

- SM7 die body assumptions: single V8/V12/V16/V22 profiles are 40 mm wide and 30 mm high,
  with an 88-degree groove and R1 shoulders. The four-V block is a 60 mm square with the same
  grooves on consecutive faces. Opening measures between shoulder centres, as in SM6; exact
  shoulder tangents and groove depth are derived. All four grooves stay in both physical and
  collision geometry when a face is selected. No manufacturer dimensions or strength rating
  are inferred from these demonstration profiles.

- SM7c verification: sharp and rounded single-V native solids are valid; independent sharp
  volume and contact tangent/depth checks pass. All four-V face selections retain the same
  physical volume, including every groove, and leave the active opening clear. Conservative
  shoulder covers contain sampled exact contacts; convex pieces conserve section area.
  Quick gate `sm7c-die-profiles` passes all five suites with unchanged original MachineKit
  summaries and 7504 sheet assertions. No unchecked cast or new compiler workaround is needed.

- SM7 station representation: each station pairs independently segmented homogeneous punch
  and die rows at one bed offset. Row material length is the sum of segment lengths; row span
  includes every gap. Station length reports punch material length, while the die row exposes
  its own; the station reserves the larger row span, preventing another station from intruding
  into its tooling setup. Touching station ends are allowed. Process contact dimensions are
  derived from the installed profiles on demand, including the selected four-V face.
  Punch horns remove upper end material while retaining the contact nose; the mounting connector
  lies in the unrelieved length. Convex collision prisms are clipped by the same authored end
  interval and remaining height. Horn shape dimensions are explicit, with no inferred rating.

- SM7 clamp assumptions: a 50 x 40 x 60 mm steel envelope with no inferred holding rating.
  Manual clamps declare a manual tooling-lock capability. Powered reference clamps use an
  assumed pneumatic service (6 mm tube) with separate lock/unlock signal inputs and locked-state
  feedback output. This is the declared hardware interface; runtime actuation belongs to the
  later simulation steps. Segment and clamp recipes reconstruct catalogue selections, material,
  horn end/dimensions and powered/manual interfaces. A custom profile reusing a catalogue id
  does not acquire that recipe unless its complete authored specification matches.

- SM7 naming verification: the first full gate (`sm7-tooling-full`) exposed unlabelled section
  edges on the new default segment during MachineKitNamingAudit and was stopped. Tool contact,
  authored section edges and section faces now own names before extrusion; four-V groove cuts
  carry per-face provenance. The existing naming audit passes, and focused checks confirm strong,
  unique faces for every catalogue profile and both horn ends, including recipe reconstruction.
  Row homogeneity compares complete authored specifications, not ids alone.

- SM7 final verification: `sm7-tooling-verified-full` passes CadKit, SheetMetalSmoke
  (7504 assertions), ProjectKit (155), ManufacturingKit (54), MachineKit, all workspace
  suites (MotionKit 67533), the app build and the complete project-source runtime suite.
  The original five MachineKit summaries and router engineering baselines remain unchanged;
  only performance timings vary. No new cast or Haxeon compiler workaround was introduced.

- SM8a cylinder assumptions: two 160 mm bore / 100 mm rod cylinders, each with 100 mm
  stroke, 20 mm barrel wall, 40 mm end caps and 50 mm initial stem projection. Bodies and
  moving rods are separate parts on the existing guided ram; there is no extra cylinder joint.
  Pressure-area force is evaluated from authored dimensions, not inferred from the 40 t frame
  rating. These are explicit reference envelopes, pending a manufacturer drawing. The focused
  cylinder checks pass native validity, independent material volumes, full-bore/annular forces
  and invalid-dimension/pressure diagnoses. Runtime actuation and hydraulic service wiring
  remain SM8b on MT5's existing process-driven-joint mechanism.

- SM8a assembly assumptions: the bed top is 800 mm above the floor. Two 50 mm side
  plates provide the 230 mm throat and 320 mm open mount separation. The continuous
  ram beam attaches to its left guide; Y2 = Y1 is the torsion-bar coupling that
  maintains right-guide alignment. No redundant rigid loop repeats that coordinate relation. The guides and torsion bar sit in front of the side plates.
  The initial tooling station has a 150 mm straight punch row and 200 mm V12 die row.
  Upper clamp height derives from mount separation minus punch and die heights minus
  an explicitly assumed 80 mm open tool gap; this leaves 20 mm penetration within the
  100 mm stroke, instead of treating the 320 mm mount opening as tool clearance.
  X uses a 650 mm SFU1605, depth stop and optional R use 300 mm SFU1605 screws, all
  with preloaded SFU1605 nuts, physical BK12/BF12 supports and critical-speed limits
  derived over their bearing-centre spans. Servo classes are 200 W X, 50 W stop and
  100 W R, with existing generic bus amplifiers wired to a 48 V supply. These ratings
  and guide/frame envelopes are assumptions, not manufacturer specifications.
  Focused checks pass native validity and positive volume for every part, BOM coverage
  and coupled ram, finger and depth-stop poses with and without R at 0/37/100 mm travel.
  Integrating the moving rod exposed that its retained length must include the rear
  cap: rod length is stroke + cap length + initial stem, keeping its inner end in the
  bore at both stroke limits. Independent endpoint checks now verify this.

- SM8a planning geometry: `PressGeometrySource` declares member/joint identities through
  function-only typed behaviour. `PressGeometry.of` rebuilds bed and station contact datums,
  structural opening/throat, ram/finger bounds and finite travel intervals from the assembly.
  Optional R is a fixed zero interval when absent. `reference(layout)` is an independent
  numeric fixture; default and tallest gooseneck/four-V installations agree with it. The
  example accepts typed layouts, and the lowest installed die sets the gauge base height.
  Forces are converted explicitly from SM6's kN to the frame's declared N capacity.
  Demo/frame clearance uses an outer-arc plus straight-leg bound along each hinge chain,
  valid at every partial fold and ram position; checks require rectangular descendants
  and parallel nested hinges rather than silently applying the bound to other graph shapes.
  This is a structural frame check; die/punch/sheet contact and setup/order feasibility
  remain SM9/SM10. Nominal stroke is not an installed-tool safety limit.

- SM8a editor verification: the focused app test compiles the project, loads 56 physical
  members with material-derived masses, and moves Y1, X, R and the independent depth stop
  through editor operations. Its first run exposed a redundant rigid ram-guide closure:
  `AssemblyState.dependentJoints` treated the unmarked Y1 on that loop as solved. The
  torsion-bar coupling already owns Y2 = Y1, so the duplicate closure was removed instead
  of adding an editor exception or another saved input choice. Coupled guide/ram alignment
  remains verified by FK at 0/37/100 mm travel; the editor test now passes. No new cast,
  schema compatibility path or Haxeon compiler workaround was needed.

- SM8a final gate `sm8a-press-assembly-full`: CadKit, SheetMetalSmoke (7504),
  ProjectKit (155), ManufacturingKit (54), MachineKit, workspace, app build and
  project-source runtime all return zero. Original five MachineKit engineering
  summaries and router cutting/drive results are unchanged; no new compiler issue.

- SM8b shared fluid interfaces: `machinekit.fluid.CylinderSpec`, `ValveSpec` and
  `PressureSource` replace the pneumatic-only interface names, with no aliases.
  `MachineComponent` exposes typed optional capabilities, including pressure sources;
  air-pressure resolution uses that capability rather than a runtime type test and cast.
  The existing MT5 binding, saved data and runtime behavior are unchanged at this checkpoint.

- SM8b interface checkpoint gate `sm8b-fluid-interfaces` passes all five suites
  (7504 sheet, 155 project, 54 manufacturing assertions); original five MachineKit
  summaries match exactly. Hydraulic parts, saved drive data, phase speeds and switches
  remain for the subsequent SM8b checkpoints. No new cast or compiler workaround.

- SM8b phase-speed model: `CylinderPhaseSpeeds` owns positive finite approach,
  working and return rates, a nominal stroke and an explicit extension change point
  within that stroke. Extension selects working speed at the boundary; finite
  end-stop overtravel keeps the working phase. Ideal timing splits intervals at
  the change point and rejects reversed or out-of-travel timing intervals.
  Reference tests use an 80 mm tip gap, 1.5 mm sheet and 10 mm clearance, giving
  68.5 mm change travel, 4.79375 s extension and 1.42857 s return. The class does
  not infer a sheet thickness or supply pressure; setup supplies the change point.
  Quick gate `sm8b-phase-speeds` passes all five suites with unchanged original MachineKit summaries; saved/runtime integration remains in progress.

- SM8b saved drive checkpoint: assembly definitions and states now use only version 8. The rebased main already used v7 for sensor and process-velocity fields, so adding the hydraulic drive is a new format revision.
  Feature-dependent v3/v4/v5/v6 constants, codec acceptance and model upgrades are
  removed. `AssemblyHydraulicDrive` adds explicit bore/rod/stroke, pressure, three
  phase speeds, extension change travel and distinct A/B valve channels with a
  signed guide direction. Its declared valve is closed-centre when both coils
  agree; runtime actuation remains the next checkpoint. The bridge diagnoses the
  missing hydraulic simulation drive instead of treating it as an electric motor.
  Validation requires a prismatic guide of matching stroke and sufficient rate
  ceiling; nested assembly copying scopes both channels and owns the copied DTO.
  The new hydraulic fixture is written by the current codec using
  `PROJECTKIT_WRITE_FIXTURES=1`; existing assembly examples generate current v8
  records from code. Focused ProjectKit checks pass 187 assertions (+32 for format,
  nesting and invalid hydraulic inputs); full gate `sm8b-hydraulic-format-full` passes every stage.
  No new cast, old-version alias or compiler workaround was introduced.

- SM8b format gate `sm8b-hydraulic-format-full` passes CadKit, SheetMetalSmoke
  (7504), ProjectKit (187), ManufacturingKit (54), MachineKit, workspace, app build
  and project-source runtime. Original five MachineKit summaries and router
  engineering results match baseline; serialized assembly payloads change for v8
  and the new optional hydraulic field. Hydraulic runtime and press actuation
  remain in progress; no new Haxeon issue was found.

- SM8b runtime work in progress: the shared cylinder blueprint distinguishes pressure-effort
  pneumatic valves from flow-limited hydraulic valves. Hydraulic phase selection reads measured
  extension; agreeing coil states close the centre, and zero pressure applies zero effort rather
  than inheriting a joint force rating. RobotModel version 12 replaces all older accepted versions.
  Its hydraulic parameters use one typed wire payload within the existing JSON model boundary.
  The focused hydraulic model test passes 30 assertions, and the core-only package test passes
  (`sm8b-hydraulic-model-focus.log`, `sm8b-core-package.log`). Native binding regeneration passes
  the four-platform ABI audit (`sm8b-cylinder-hxi.log`). Hydraulic service wiring and physical press switches remain outstanding.

- The focused native hydraulic runtime passes 14 assertions on deterministic and MuJoCo
  backends (`sm8b-hydraulic-runtime-focus.log`): approach, working and return rates, closed-centre
  neutral, safe-coil emergency stop and zero-pressure loss of drive. The broader RobotKit world
  suite passes (`sm8b-robot-world-runtime.log`). Seven current-model fixtures are authored with
  typed model constructors and the current codec; comparison with their original facts preserves
  every existing field, including explicit collision policies. The MJCF importer writes version 12.
  The bridge derives the retracted coordinate from the signed guide limit after placement conversion.
  Full gate `sm8b-cylinder-runtime-full` passes the five quick stages with unchanged engineering
  baselines, then runs out of filesystem space during workspace compilation. The interrupted gate
  is retained as evidence; an obsolete isolated build is removed and the complete gate is retried
  serially as `sm8b-cylinder-runtime-serial-full`, without changing the original suite script.

- Haxeon issue encountered during SM8b: a null comparison on an inherited cylinder capability
  fails IR verification, including after a clean build. `IrInliner.splice` maps callee arguments
  directly to the actual receiver and substitutes a straight-line return without preserving its
  declared base type (lines 485–486 and 510–513); `IrVerifier` requires identical nominal types
  in equality (lines 309–316). The test checks the returned capability through a helper with an
  explicit `Null<CylinderDrive>` parameter instead. It compiles and preserves the force assertion
  without a cast. Haxeon sources are unchanged.

- SM8b runtime verification continues in `sm8b-cylinder-runtime-verified-full`. The serial
  retry first passed workspace tests but exposed one app test diagnostic still naming the
  removed pneumatic-only blueprint field; that diagnostic now uses `cylinderDrives`.
  The current complete retry passes the quick stages, workspace (including 5004 world assertions),
  app build and project-source runtime; every stage returns zero. Original five MachineKit engineering
  summaries remain identical to baseline. The maintained MuJoCo entry additionally passes seven
  hydraulic assertions (`sm8b-maintained-hydraulic-mujoco.log`) alongside the existing 64-assertion
  scenario. The current MJCF importer builds successfully (`sm8b-current-mjcf-build.log`);
  its existing complete-JSON fixture check also passes (`sm8b-current-mjcf-fixture.log`).

- SM8b runtime checkpoint is verified by full gate `sm8b-cylinder-runtime-verified-full`.
  SheetMetalSmoke remains 7504, ProjectKit 187 and ManufacturingKit 54. RobotKit world adds
  seven hydraulic assertions (5004 total); current model tests add 30 assertions, and the
  maintained MuJoCo entry adds seven while preserving its existing 64-assertion scenario.
  Both native backends demonstrate unloaded phase rates, closed-centre stopping, safe-coil
  stopping and an initially unpressurized cylinder supplying no effort; these checks do not
  assert a live pressure transition or loaded bend physics. Original five MachineKit and router
  engineering summaries are unchanged; model artifacts now carry the single current version 12.
  The shared bridge's edited-placement hydraulic home is derived from the signed nominal limit.
  The actual press cylinder/valve service bindings, physical switches and scripted stroke remain SM8b.

- SM8b fluid assembly checkpoint in progress: cylinder and valve capabilities now expose
  typed pressure-effort versus flow-limited/closed-centre variants. Hydraulic phase records
  save only authored speeds and change travel; cylinder geometry owns stroke. Every rebuild
  resolves pressure, forces, valve channels and guide sign from installed parts and hoses.
  Normal and reversed A/B hoses, current-codec rebuilding, authored phase edits/copy isolation,
  nested channel scoping and invalid pressure/phase/valve inputs pass the focused hydraulic
  tests (`sm8b-hydraulic-fluid-focus.log`). No cast or new compiler workaround is introduced.
  MachineAssembly has one current schema 14, removing the feature-dependent 9–12 readers.
  Version 13 is already a distinct hierarchical format on local main; 14 avoids reusing it.
  Hydraulic port id 7, cylinder/rod/source/closed-centre-valve recipes and modeled tank return
  are registered. The reference press wires both cylinders through one valve, two physical distribution blocks and eight hose
  assemblies, and derives regulated pressure as frame capacity divided by both bore areas.
  Joint connector datums move to the actual rod tips while guide placement and axis stay unchanged.
  Quick gate `sm8b-fluid-bindings-verified` passes all five suites; the physical contact switches and scripted stroke
  remain outstanding. Reference phase setup explicitly assumes 80 mm gap, 1.5 mm stock and
  10 mm clearance; other setups supply their profile rather than inferring stock thickness.

- The first fluid-binding quick gate exposed reused valve A/B outlets when wiring both cylinders.
  The service graph correctly requires a physical distribution fitting. Two hydraulic manifold
  parts now own distinct work outlets; the shared upstream tracer can stop at the bound valve,
  so cylinder compilation follows actual fittings before mapping A/B coil direction. Direct and
  distributed, normal and reversed work lines are covered by the focused hydraulic tests.
  `sm8b-fluid-bindings` is retained as the failed attempt; a fresh complete quick gate follows the fix.

- SM8b fluid assembly checkpoint passes `sm8b-fluid-bindings-verified`: CadKit,
  SheetMetalSmoke (7504), ProjectKit (187), ManufacturingKit (54) and MachineKit all return zero.
  Original five MachineKit engineering summaries match baseline exactly. Press checks cover both
  ram bindings, shared valve channels, geometry-preserving rod-tip joint datums and installed force
  equal to the assumed 392266 N frame capacity. Regulated pressure is approximately 9.75485 MPa;
  the independent 10 MPa cylinder area fixtures remain unchanged. The service includes a feed,
  tank return, A/B distribution blocks and eight explicitly assumed hose assemblies. Every saved
  MachineAssembly uses schema 14 and all tested recipe fixtures are reconstructed by current code;
  old feature-dependent format paths and pneumatic-only capability forwarding methods are deleted.
  The real finger contact mechanism and scripted empty-machine stroke remain the next checkpoints.

- SM8b passive-contact support is in progress. An authored passive joint carries no host
  position target or hold-at-rest servo; cylinders and motors cannot bind to it. Assembly
  definitions use current version 10 (hydraulic drive introduced v8, passive ownership adds v9, mechanical stop response adds v10), MachineAssembly uses 16 and RobotModel uses 13.
  Seven robot fixtures are regenerated through typed authors and the current codec, preserving
  every existing model fact. ProjectKit passes 192 assertions and the core-only package passes
  36 hydraulic/model assertions. The maintained MuJoCo entry passes three passive checks:
  host targets are rejected, a passive hinge falls under gravity with hold-at-rest enabled,
  and the equivalent ordinary hinge stays held. Existing hydraulic seven and wall-finishing
  64 assertions still pass (`sm8b-passive-maintained-mujoco.log`). The deterministic backend
  is deliberately kinematic for articulated bodies (`simkit/sim_core/src/physics_backend.cpp`);
  its ownership checks cannot establish gravity or contact response. Physical finger contact,
  switches and the scripted stroke remain outstanding; the final full gate is not yet run.

- SM8b passive-joint checkpoint full gate `sm8b-passive-joints-full` passes every stage,
  including workspace, app build and complete project-source runtime. ProjectKit increases
  from187 to192 assertions (current-version rejection and passive ownership/invalid bindings),
  core model checks from30 to36 (version rejection and passive save/load/actuator ownership),
  and RobotKit world from5004 to5007 (native command ownership and hold-at-rest behavior).
  MuJoCo adds three physical passive/controlled hinge checks alongside unchanged seven hydraulic
  and64 wall-finishing assertions. The original five MachineKit summaries, router cutting/drive
  results, pneumatic timings/force and welding engineering summaries are unchanged.
  AssemblyDefinition10, MachineAssembly16 and RobotModel13 each have one supported format;
  fixtures are written by current code. No new cast or Haxeon workaround is introduced.
  The physical press finger contact, ram switches and scripted stroke remain outstanding.

- The current MJCF writer also builds and reproduces its complete version13 walker fixture
  (`sm8b-passive-mjcf-build.log`, `sm8b-passive-mjcf-fixture.log`). The regenerated runtime
  binding retains the four-platform ABI audit (`sm8b-passive-runtime-hxi.log`).

- SM8b physical-contact checkpoint in progress: CAD-style per-link convex hulls now carry
  the same typed `ContactSurface` and `ShapeContact` settings as authored primitives.
  Unspecified settings keep backend defaults; the four-platform SimKit ABI audit passes.
  Maintained MuJoCo `PressFingerContactTests` checks gravity opening, sheet-contact closing
  and gravity reset for both primitive and convex-hull geometry (6 assertions at this checkpoint;
  the later assembled-contact audit below found a missing runtime-health assertion).
  The probe uses an explicitly assumed 2 ms contact time constant and damping ratio 1,
  with `PairsAndEnvironment` so environment defaults do not soften the contact by blending.
  These are simulation contact assumptions, not inferred material or manufacturer properties.
  Identical mass, geometry and switch windows fail with default compliance and pass with
  explicit settings; no mass or threshold tuning substitutes for contact physics.
  Finger assembly authoring and scripted stroke remain outstanding.

- SM8b hull-contact checkpoint full gate `sm8b-hull-contact-full` passes CadKit,
  SheetMetalSmoke (7504), ProjectKit (192), ManufacturingKit (54), MachineKit,
  every workspace suite, the app build and the complete project-source suite.
  The maintained MuJoCo runner passes all 6 finger-contact assertions alongside
  passive (3), hydraulic (7) and wall-finishing (64) assertions. All five original
  MachineKit summaries and 49 app engineering summaries match the previous
  passing gate; only planning/tick wall time and allocation statistics vary.
  Four-platform SimKit ABI audit `sm8b-hull-surface-hxi.log` passes. No new cast
  or compiler workaround. Assembled press switches and the scripted stroke remain.

- SM8b assembled-contact audit (2026-10-05, integration still in progress): focused
  ProjectKit scene-metadata and end-stop checks pass 215 assertions and `PressBrakeChecks` passes.
  The assembled MuJoCo test exposed a first-tick limit fault. The native debugger identified
  a reference slide at -1.151185936e-10 m with explicitly zero observed end-stop room.
  The reference slides now retain the bridge's established 1 mm default observation margin.
  The audit also found that the earlier 1 ms contact test faulted at tick 9 and could accept
  its last published position; its historical green result did not prove healthy operation.
  The maintained test now checks runtime fault and safety on every tick, and covers primitive
  and hull contacts at 1 ms and the normal app 10 ms tick. Explicit stops and contact response
  are derived from the gravity-drop energy under SM-D9; stock ends at its authored contact
  datum instead of being pushed 0.2 mm beyond it. Focused gate
  `sm8b-contact-resolution-focus.log` passes all 12 contact outcomes with no runtime fault.
  Native debugger evidence `sm8b-contact-native-substeps.log` confirms actual MuJoCo substeps.
  Assembly end-stop response is carried as typed current-schema data (assembly 9,
  MachineAssembly 16), including frozen descriptions and the regenerated hydraulic fixture;
  assembled press proof remains to be completed before
  the required quick/full gates and integration commit. The app event-time conversion now
  rounds in Float before Int64 truncation, avoiding Math.floor's 32-bit intermediate.

- The assembled-contact diagnostic confirms the authored finger mass (0.19782 kg), exact
  eight-corner CAD hull and 0.0004968594779560878 s contact/stop response survive lowering.
  An isolated test with the CAD-style offset child hinge frame passes all 12 outcomes
  (`sm8b-offset-finger-focus.log`), ruling out that frame convention as the cause of the
  assembled switch remaining open. The full assembly still needs physical contact proof.

- The assembled stock check must follow the measured backgauge carrier while contact settles;
  fixing the plate at an earlier carrier position accidentally overpushes the finger as the
  carrier settles. The typed timed-output player also accepts the runtime's documented cleared
  active plan id at terminal idle only after checking every submitted event receipt. Contact
  and stroke checks reset between scenarios so a looping second stroke cannot masquerade as
  the first stroke's home measurement. Stroke endpoint validation is still in progress.

- Empty-stroke timing audit: the first measured peak is 71.759993 mm and the same ideal
  70 mm return leaves 1.760022 mm above home. MuJoCo's velocity target uses a finite
  50/s acceleration response, and phase selection occurs on measured tick positions, so
  ideal flow durations are not exact position control. The demo now reserves the full nominal
  cylinder travel for return and checks actual positive installed-tool clearance plus the
  measured speed-change switch; the unsupported 70 ±1 mm test is removed. The 10 mm
  allowance is an ideal-timing assumption, not a claimed measured clearance. Exact depth
  control belongs to the press controller; physical home and safe end-stop behavior still
  need verification before the SM8b integration gate.

- The full-travel return reaches home at -0.000177 mm without a runtime fault, but a
  switch window starting exactly at zero excludes that seated observation. Sensor validation
  now permits windows within explicitly declared overtravel; commands and planning retain
  nominal limits. Reference slides explicitly declare the same existing 1 mm observation room,
  and top/bottom switches cover ±0.1 mm around their physical datums. Focused checks cover an
  accepted window within that room and rejection beyond it. This resolves the prior mismatch
  between end-stop observations and the nominal-travel-only switch validator.

- Focused assembled MuJoCo proof now passes (`sm8b-press-app-focus.log`): both CAD-hull
  fingers open by gravity, close against stock at the measured carrier datum and reopen on
  removal; the first native timed hydraulic cycle completes with a 71.759993 mm peak below
  the 80 mm installed-tool contact gap, and returns to its measured top switch. Reset/restart,
  native emergency-stop diagnosis and reset recovery also pass. Reference sensor validation
  checks pass `sm8b-press-switches-focus.log`, including the saved in-overtravel switch and
  rejection outside declared observation room. Required quick/full integration gates remain.

- SM8b final integration: quick gate `sm8b-assembled-press-verified` and full gate
  `sm8b-assembled-press-full` pass every stage. All five original MachineKit engineering
  summaries and the existing app engineering results remain unchanged; wall time and
  allocation statistics vary. The reference fingers now weigh 0.19782 kg each because their
  contact faces reach the stock datum (+0.01884 kg total). The new physical empty-stroke
  measurement is 71.759993 mm; it is not a depth-control guarantee. Saved formats are
  assembly 9, MachineAssembly 16 and scene 17, with typed contacts, stops and timed outputs.

- SM9a: typed manufacturing-stroke evaluation conserves the authored bend allowance and
  released radius, permits only the active bend to reach its process-loaded angle, and
  diagnoses incompatible predictions. Both signs, sampled strokes, loaded radius and
  ordinary/inactive-bend bounds pass 46 new assertions. Quick gate `sm9a-loaded-stroke`
  passes all five suites; original MachineKit engineering summaries are unchanged.

- SM9b focused checks: explicit process stock rebuilds P1–P5 with compatible radii and
  allowances (7594 SheetMetalSmoke assertions). The manual ±30 mm finger setup passes
  `PressBrakeChecks`, including connector-derived X/R datums and physical envelopes;
  default ±300 mm setup remains the reference. Quick gate `sm9b-manufacturing-setup` passes all five suites with unchanged original engineering summaries.

- SM9c placement foundation: typed orientation includes face, insertion direction and lateral
  bed centre. Each stroke sample aligns the evaluated bend bisector with the press, keeping
  its concave midpoint under the punch while both flanges rise symmetrically. The stable
  three-circle contact expression also handles the large-radius near-flat strip; the straight
  die-contact legs must remain positive. Calibrated depth offsets interpolate linearly from
  flat contact to the loaded endpoint, an explicit intermediate-motion assumption. Focused
  `sm9-placement-focus.log` passes both bend signs, insertion directions, near-flat and loaded
  samples, midpoint alignment, symmetric rotation and wrong-face rejection. Backgauge
  registration, setup refusals and the complete single-bend result remain to implement.

- SM9c quick gate `sm9c-press-placement` passes all five suites. Original MachineKit
  engineering summaries and diagnostics remain unchanged.

- SM9d registration foundation: exact wall-plane intersections derive contacts on straight
  and arc boundaries at each physical finger's lateral position. All contacts must share
  nominal X/R settings. Diagnoses distinguish a missed boundary, unreachable travel and
  incompatible contacts. Focused `sm9-registration-focus.log` passes P2 first-bend mould-line
  distance, later-bend `b + flange difference` (+20 mm), the folded flange's 40 mm R setting,
  both actual ±30 mm contacts, exact circular contacts and the three refusal cases. Quick
  gate `sm9d-backgauge-registration` passes all five suites with unchanged engineering results; complete setup feasibility/result remain.

- SM9 complete-API focused proof: `BendSetup` owns typed press geometry and takes the
  installed `ToolStation`, explicit orientation/gauge boundary and a `BendProcess`. Its
  derived result owns registration, process predictions, physical ram travel and sampled
  press-frame sheet poses/envelope. The sampled envelope is a broad-phase bound, not a
  collision-clearance certificate; SM10 consumes the actual poses. Stock/state compatibility,
  tonnage, both straight flange depths, material-bearing punch/die support and every sampled
  nominal ram position are checked with named diagnoses. `sm9-plan-focus.log` passes whole
  first/later setups, the independent flange oracles, depth/force, exact loaded endpoint,
  caller-state isolation, sampled bend containment and tonnage/short-flange/support/ram-travel
  refusals. Final quick gate `sm9-single-bend-complete` passes every suite with unchanged original engineering results.

- SM10a: local main `9e82c686b` has no CollisionKit, so SM-D10's interim exact prism
  SAT is used. Typed immutable prisms validate planar convex boundaries and positive
  transverse extrusion. The query tests both face-normal sets and all nonparallel edge
  cross-products, with an explicit 1e-8 mm penetration tolerance; mere contact is permitted.
  Focused `sm10-prism-focus.log` passes 24 checks: containment, contact/penetration,
  declared tolerance, skew rods whose faces all overlap but an edge axis separates,
  rigid transforms, nearly parallel directions, oblique extrusion/clockwise winding,
  array ownership and named invalid geometry. No RobotKit dependency or cast.

- SM10a quick gate `sm10a-prism-collision` passes all five suites; original MachineKit
  engineering summaries and diagnostics remain unchanged.

- SM10b: wall collision material is decomposed by vertical slabs across all authored loops.
  Straight boundaries are exact; arcs use chords with an explicit maximum sagitta and the
  actual maximum chord error retained in `SheetPrismProfile`. A one-million-chord guard
  diagnoses impossible requested resolution before the reduced Math.ceil Int conversion.
  Holes and concave reliefs are never bridged into a filled hull. The implementation is
  native-free and typed end to end. Focused `sm10-sheet-prisms-focus.log` passes 19 checks
  for exact line area/volume, concavity, square/circular holes, material/boundary probes,
  rigid placement, independently bounded annulus area error and array ownership. Quick
  gate `sm10b-sheet-prisms` passes all five suites with unchanged engineering results. These pieces carry curve approximation explicitly;
  their exact prism SAT result alone does not certify the original curved CAD geometry.

- SM10c: evaluated bend collision pieces reuse canonical developed material regions, so
  authored cuts remain holes through the loaded stroke. Uncut zones use annular sectors;
  cut zones clip developed regions into angular strips, triangulate material only, and map
  each triangle with a bounded constant thickness normal. Zero inner-radius hems use the
  outer face to avoid collapsed bases. Curvature, source chord and thickness-normal mapping
  errors are retained explicitly; SAT of these pieces alone is not an original-CAD clearance
  certificate. Focused `sm10-bend-prisms-focus.log` passes 66 checks for both bend signs,
  near-flat/partial/full/loaded states, independent sector volume, material probes, rectangular
  and circular cuts, and cut/uncut zero-radius hems. No native mesh dependency or cast.

- SM10c quick gate `sm10c-bend-prisms` passes all five suites, including the maintained
  66 bend-piece checks. The original 11 MachineKit engineering/diagnostic rows are unchanged.

- SM10d: `PressGeometry` retains the immutable installed `ToolLayout` from its assembly
  source. Single-bend setup rejects a foreign station specification reusing an installed ID.
  Collision bodies retain typed physical owners separately from piece names. Each evaluated
  stroke pose rebuilds wall/bend pieces with their existing material holes and error bounds.
  All installed punch/die segments participate at their actual bed/contact datums, including
  adjacent stations, independent gaps and end-horn/gooseneck reliefs. Punches follow the ram;
  dies stay fixed. Assembly-derived boxes cover the bed, front supports, ram/guide/bracket/
  torsion-bar members, backgauge carriage/lift and fingers with explicit motion ownership.
  Side-frame local boxes share their CAD dimensions and preserve the open throat, rather than
  filling its opening with a bounding box. The reference fixture supplies independent fixed
  frame/carrier dimensions. Focused `sm10-collision-geometry-focus.log` passes 73 checks for
  material/void probes, row ownership, ram/X/R movement, optional R absence/travel, frame
  volume against independent arithmetic and actual CAD, caller array ownership, foreign
  station refusal, wall holes and both bend signs through the loaded stroke. Geometry
  assembly does not yet classify intended contact or certify a collision-free setup; those
  checks, gripper feasibility and the complete sequence search remain in SM10.

- SM10d quick gate `sm10d-collision-geometry` passes all five suites, including the maintained
  73 press-frame geometry checks. All 11 original MachineKit engineering/diagnostic rows
  remain unchanged; sheet assertions remain 7594, ProjectKit 215 and ManufacturingKit 54.

- SM10e: exact line/arc contact sections reuse the authored punch/die profile data, including
  every four-V groove and end-horn clipping. This is analytic refinement of the interim
  prism query, not a whole-body contact exception. Positive-area overlap is found by exact
  curve events and alternating material intervals; tangency alone remains clear. Convex
  sheet prisms are clipped to the actual tool bed interval before projecting into Y/Z.
  Bed-parallel bend axes refine against exact annular/flat sections. Developed cut regions
  project only material present within that bed interval, preserving a hole that spans it.
  Other bend axes and curved wall approximations explicitly request the general error-aware
  query; they are never assumed clear. Focused `sm10-press-contact-focus.log` passes 786 checks:
  line/circle/circle contacts and penetration, holes, clipped skew prisms, exact catalogue
  and left/right horn volume against native CAD, conservative-tip/shoulder false-overlap
  witnesses, both bend signs through all 37 loaded-stroke samples, intentionally overclosed
  punch/raised die collisions, and developed-hole projection across narrow/wide tool spans.
- That cut test exposed a CadKit Boolean defect: joined retained fragments could partly
  duplicate an already retained coincident boundary, leaving a dangling open contour. The
  collector now subtracts already-covered coincident curve intervals before naming/assembly,
  preserving unaffected edge identities. Eight maintained regression assertions cover a
  strip ending exactly on a rectangular hole boundary in both operand orders; the sheet
  smoke count increases from 7594 to 7602 for these checks. Bend-strip clipping failures also
  retain the precise bend/sector and developed interval in their diagnosis. Because this
  fixes shared region Boolean code, SM10e runs the serial full gate, including its five
  quick suites, workspace, app build and project-source runtime. Full sequence feasibility,
  general curved-body clearance and gripper/search integration remain in SM10.

- SM10e serial full gate `sm10e-exact-contact-full` passes every stage. All 786 contact
  assertions are maintained in MachineKit; sheet assertions are 7602 (+8 Boolean regressions),
  ProjectKit remains 215 and ManufacturingKit 54. All 11 original MachineKit engineering/
  diagnostic rows and 58 selected app engineering/diagnostic rows match their earlier
  baselines after excluding planning wall time and allocation/profiling statistics.

- SM10f: `PressBendPrismQuery` transforms an exact convex obstacle into the uncut bend's
  own extrusion frame, clips it to the finite width and intersects the projected section
  with exact flat/annular material. Unlike tool-bed section refinement this supports any
  bend-axis direction, including previously folded flanges perpendicular to the bed. Cuts
  explicitly return an unsupported result because projecting them across the whole width
  would conflate material and obstacle at different along-axis positions. Approximate tool
  prisms still require their error-aware query. The maintained contact count increases
  786 to 1082 (+296 assertions): interior/exterior probes, rotated placement and hollow
  interior checks across both signed 37-sample strokes, and explicit cut refusal. Focused
  `sm10-bend-prism-focus.log` and quick gate `sm10f-bend-obstacles` pass; all 11 original
  MachineKit engineering/diagnostic rows match SM10e. Sheet remains 7602, ProjectKit 215,
  ManufacturingKit 54. No schema changes, casts or new compiler issues. This checkpoint
  supplies the exact bend-versus-machine primitive; full stroke feasibility/search remain.

- SM10g: `SheetCollisionQuery.separation` returns the largest signed unit-axis support
  gap, a certified lower distance bound when positive. `ConvexPrism.inset` clips each side
  face and shifts the caps by Euclidean face distance, including oblique extrusion. The
  material query distinguishes exact material overlap, gap clearance exceeding both errors,
  inset material collision, and unresolved geometry. Its explicit boundary-deformation
  contract preserves interior ownership; mere surface-distance proximity is insufficient.
  `PressStrokeCollision` checks every setup sample against all installed tool rows and
  assembly machine volumes, retaining typed physical owners, sample and active angle.
  It prefers a proved collision over an earlier unresolved pair and never labels uncertainty
  as clearance or physical collision. Installed upper clamps now participate and retain native
  volume and ram motion; returned frame-volume arrays cannot mutate the authored source.
- The P2 first-bend stroke exposed a real static-gauge interference: wall 2 hits the left
  finger at sample 1 (2.508145468378716 degrees). `BackgaugeStroke` makes withdrawal an
  explicit action: register, hold flat stock at first punch contact, sample X withdrawal,
  then bend at the withdrawn X/R. No finger or carrier is exempted. The maintained P2
  fixture's explicit 20 mm withdrawal clears every sample; zero withdrawal diagnoses the
  physical finger, and excessive/negative withdrawal is refused with named travel/input
  failures. Twenty mm is a fixture input, not a universal machine default. Sequence output
  must retain the checked withdrawal action and charge it to the time model.
- Focused `sm10-error-prism-focus.log`, `sm10-material-query-focus.log`,
  `sm10-clamp-geometry-focus.log` and `sm10-stroke-collision-focus.log` pass. The quick gate
  `sm10g-stroke-material` passes all five suites. Counts change only for new assertions:
  prism 24 to 50 (+6 metric gap and +20 inset), contact 1082 to 1748 (+666 material
  certainty), collision geometry 73 to 76 (+3 clamp/ownership). Sheet remains 7602,
  ProjectKit 215, ManufacturingKit 54; all 11 original MachineKit engineering/diagnostic
  rows match SM10f. No casts, schema changes or new compiler issues. Grip checks,
  refinement integration and search/BendProgram acceptance remain within SM10.

- SM10h: `PressWallPrismQuery` puts the stock normal on the canonical extrusion axis,
  clips the convex obstacle to the physical stock thickness and intersects its projected
  section with the original exact wall outline. It supports curved boundaries, all holes
  and arbitrary wall/obstacle orientation; tangency at either stock face is clear. The
  material query uses this exact refinement for all walls against exact machine/gripper
  prisms, even when their decomposed wall outlines retain a nonzero chord error. Tool
  contact refinement exposes its exact-prism path for grippers without inventing sheet
  ownership or exempting a tool.
- `GripCheck` is a function-only interface. `GripperBox` owns explicit rectangular patch
  and envelope dimensions; whole-patch Boolean subtraction checks material support.
  `SheetGrip` owns wall-local center and selected stock face and derives its outward frame
  from wall FK. `GeometricGripCheck` follows that box through every withdrawal and bend
  sample, checking all installed tools, machine volumes and sheet owners, including its
  own wall. It names physical interference separately from unresolved material geometry.
  The geometric candidate set is deliberately finite and deterministic: both stock faces
  at inset bounding-box endpoints and quarter positions, filtered by exact patch support.
  Sequence search will enumerate this set; it is not a completeness claim over continuous
  grip locations. Phase-C reach/IK remains an adapter through `GripCheck`.
- Maintained `GripChecks` passes 160 assertions: curved annular wall material and holes,
  boundary tangency/penetration, finite stock thickness and arbitrary rigid placement;
  a valid grip on either stock face through the 37-sample stroke and withdrawal; independent
  underside frame position/normal checks; full patch boundary refusal; an oversized box
  colliding with the actual ram; deterministic candidates; a valid grip after rebuilding a
  curved wall cut; and an off-center hole invalidating the patch although its center remains
  solid. The stand-in dimensions and withdrawal are explicit fixture inputs, not ratings.
- Face insets now reject subresolution remaining cap thickness and merge clipped vertices
  at the prism constructor's edge tolerance. Removing a near-duplicate convex vertex only
  shrinks the certificate. Two maintained regressions cover near-collapse cap thickness
  and a very long polygon whose area could otherwise conceal invalid tiny side edges;
  prism checks increase 50 to 52. Focused `sm10-grip-focus.log`,
  `sm10-grip-prism-focus.log`, `sm10-grip-contact-focus.log` and quick gate
  `sm10h-grip-geometry` pass. Contact remains 1748, collision geometry 76, sheet 7602,
  ProjectKit 215 and ManufacturingKit 54; all 11 original MachineKit engineering/diagnostic
  rows match SM10g. No casts, schema changes or new compiler issues. Refinement integration,
  search/time model, BendProgram and P1–P5 sequence acceptance remain within SM10.

- Local main `0650f8ee4` integration: unified CollisionGeometry replaces link and tool shape
  variants. Explicit press contact surfaces and filters follow the described collision shapes;
  hydraulic cylinder bindings remain typed and were regenerated from the merged header.
  The four-platform binding audit passes. Quick gate `sm-main-collision` passes all five kits
  (7602 sheet assertions, ProjectKit 275, ManufacturingKit 54); P1–P5 planning times are
  byte-for-byte unchanged. Submodule pins did not change. SM-D10's Coal backend catch-up
  is now due because CL2–CL4 are on local main.

- SM10j: CollisionKit uses micrometres internally and the planner returns mm. Signed native
  penetration and directional support-gap certificates supply the prism query, while exact authored wall/tool/bend queries
  still decide rounded contact. Each native query closes its world on success or failure;
  there is no retained native cache or RobotKit dependency. Independent analytic fixtures
  check 0.1 mm penetration and a 0.3/0.4 mm diagonal gap's 0.5 mm distance, including reversed
  object order. The maintained prism check count increases from 52 to 55 for these three
  additional assertions. Focused log `sm10-coal-prism-focus.log` passes.

- Main collision integration follow-up: the initial `sm10-coal-full` workspace compilation
  found our SM8b passive-joint fixture still passed the removed hull arguments to
  `Simulation.addRobotAtPose`. Remove both obsolete slots, retaining `holdAtRest=true`
  at the current typed argument position. The two world-test compilations require a
  corrected recheck after the active gate; this is an integration error, not a haxeon bug.
  The initial full gate's five quick stages pass with all P1–P5 times unchanged.

- SM10j numerical certificate correction: Coal's `QueryRequest` defaults to relative GJK
  convergence and EPA tolerance `1e-6` (`collision_data.h`, `narrowphase_defaults.h`).
  Its finite distance estimate is not a clearance lower bound. Project both convex vertex
  sets on the returned normalized direction instead; a positive support gap proves clearance
  even if that direction has not converged. A failed certificate returns zero for refinement.
  This tests one Coal-provided direction and does not reintroduce SAT's axis enumeration.
  Scale native coordinates by 1000 (micrometres), converting penetration back to mm; this
  reduces EPA's absolute tolerance without claiming to improve relative GJK convergence.
  Validate the witness points and normal as well as the scalar: Coal's hard fallback emits
  a finite negative maximum with NaN witnesses. Native refusals carry `press.collision-query`
  and both prism identities. Focused `sm10-coal-prism-certificate.log` passes all 58 assertions (+3 for the
  distant analytic lower bound and the named native refusal). Final quick gate `sm10-coal-certificate-quick` passes all five kits; P1–P5 planning
  times match `sm-main-collision` exactly. Counts remain 7602 sheet, ProjectKit 275 and
  ManufacturingKit 54. No new haxeon compiler issue, cast or saved-format change.

- SM12 groundwork: `LoadedSheetMotion` snapshots the sheet/state and inverts canonical
  `PressSheetPose` depth by bounded bisection, preserving signed bend direction and every
  wall frame. Nonfinite/out-of-contact depths and nonmonotonic contact construction are
  diagnosed. `sm12-loaded-motion-focus.log` passes both signs, reversed orientations,
  near-flat/partial/loaded states, caller-state isolation and depth refusal checks.
  This is the measured-depth geometry primitive, not the physical sheet acceptance.
- Session compound-convex objects retain separate hulls on one body, including ray/volume
  queries over their union. The four-platform ABI audit `sm12-compound-hxi.log` passes;
  `sm12-compound-session-tests.log` passes the whole native session test, including empty
  gap/material probes, malformed counts and teardown. The maintained Haxe wrapper checks pass in the full ordinary RobotKit world recheck;
  broad SM12 gates remain pending.
- Initial full gate `sm10-coal-full`: all five quick stages pass; workspace reports nine
  failed actions (five existing native artifact/library actions, two stale passive-joint
  compilation actions and their two dependent tests). App compilation fails in
  `checkTendingPayloadCarriers`: it iterates `CollisionDescription` as the removed hull
  array. The same function is present on local main `0650f8ee4`, so this upstream test
  failure is recorded without changing unrelated tending code. App runtime is skipped.

- Main integration corrected ordinary world recheck `sm11-world-collision-recheck.log`
  passes the whole suite (5483 printed assertions), including the compound-object Haxe
  wrapper. MuJoCo also needed the press finger fixture converted from the removed
  `SimulationLinkHull` type to a normal `CollisionShape` on its link; its old transport
  slots are removed. The whole MuJoCo world suite compiles after this correction but
  stops at upstream `SimulationPoseResetTests.posedToolShapes`, also after a clean build
  (`sm11-mujoco-world-collision-clean.log`). That fixture's robot root is kinematic and
  its obstacles static; main's unchanged MuJoCo contact filter explicitly excludes
  pairs where neither body can become dynamic. No test or filter is weakened. The
  independent press integration `sm11-press-mujoco-integration-recheck-fixed.log`
  passes passive (3), finger-contact (12), hydraulic (5) and pressure-loss (2) assertions.
  This does not turn the whole MuJoCo world failure into a pass.

- SM10j final comparison: 18 selected CNC-router, folded-Z, mobile-base, welder and
  industrial-arm engineering/diagnostic rows match `sm-main-collision` exactly, as do
  every P1–P5 planning time. Archive: `sm10-coal-certificate-machinekit.log`.
- SM12 rigid-tree groundwork: session-owned removable fixed joints use actual native
  creation references, including the scene's float-to-double boundary. Rigid children
  reset through their root rather than being independently teleported. One object has
  one motion owner (fixed parent or carrier); dependency cycles and attached-body
  removal are rejected. Session teardown removes owned joints before their bodies.
  `sm12-fixed-joint-hxi.log` passes four targets, and the corrected whole native session
  test `sm12-fixed-joint-session-tests-fixed.log` passes. The reset regression exposed
  a real native integration error, not a haxeon issue. The whole MuJoCo session test
  `sm12-fixed-joint-mujoco-session-tests.log` passes: a free rigid tree rests on the
  floor, child reconstruction preserves the root body and clock, and reset restores
  the rebuilt relative pose. Updated Haxe ownership/compound/fixed-joint checks pass
  in the whole ordinary world suite (`sm12-fixed-joint-world-recheck.log`, 5483 printed
  assertions). Full SM12 acceptance is not yet implemented.
- SM12 actual-state decision: `ManufacturedSheetState` snapshots explicit actual angles
  through the function-only `SheetAngles` interface. `Sheet.evaluateManufactured` uses
  the same FK and authored neutral lengths as design evaluation, but permits actual
  overbend and wrong-direction bends. It diagnoses missing/unknown/nonfinite angles,
  complete turns and negative inner radii. The existing design and predicted-stroke
  angle limits remain enforced by their respective evaluation entry points. This
  keeps released manufacturing errors out of authored targets and avoids casts.
- SM12 groundwork quick gate `sm12-rigid-groundwork-quick` passes all five suites.
  The final current-source `SheetMetalSmoke` rerun
  (`sm12-manufactured-state-final.log`) passes 7619 assertions, up from 7602 solely
  through 17 new manufactured-state checks. P1–P5 cycle times and all 18 selected
  CNC/folded-Z/mobile/welder/industrial-arm engineering rows exactly match the
  prior certified run (`sm12-rigid-groundwork-machinekit.log`). This is a sub-step
  checkpoint; the complete adapter, SM12 physical acceptance, final full gate and
  all restructuring stages remain pending. No saved-format version changed.
- Current-source press MuJoCo recheck (`sm12-rigid-groundwork-press-integration.log`)
  passes passive joints (3), box/convex finger contact at 1 ms and 10 ms (12),
  hydraulics (5) and pressure (2). The maintained finger fixture now authors its
  convex geometry through `CollisionShape` and uses the current runtime arguments,
  completing the SM11 fixture catch-up after main's collision API change. These
  focused successes do not clear the previously recorded upstream whole-MuJoCo
  posed-static-contact fixture or app collision-description iterator failures.

- SM12 physical adapter: `machinekit.pressbrake.SimulatedSheet` lives in the process overlay;
  physical contact inversion ignores planner depth corrections, preserves prior manufactured
  angles and uses native wall normals for springback. Exact developed mass/inertia accompany
  bounded convex patches, including authored holes. Density and actual lot data are explicit.
- Native diagnoses during SM12: held object chains previously sampled their carrier one tick
  late; current own-session targets now resolve in dependency order before any drive. MuJoCo
  rejected motion-type changes for fixed descendants; formerly dynamic rigid trees now retain
  their free root while held, without changing authored kinematic robot bases or articulated
  trees. A held rebuild also discarded the physical centre/principal inertia frame; these now
  restore on release, with MuJoCo's simple-body optimisation disabled only when that frame needs
  restoration. Whole core and MuJoCo session tests pass (`sm12-sheet-current-native.log`).
- Maintained focused adapter entry: `./haxeon/scripts/haxeon run --project
  machinekit/examples/press-brake/haxeon.sheet-simulation.json`, with the normal prebuilt OCCT
  environment. Its measured placement checks do not establish full hydraulic press contact
  acceptance. No haxeon compiler issue was found: using a private native bridge and omitting
  the generated in/out result's `.status` were integration mistakes corrected in the public API.

- SM12 adapter checkpoint gates: `sm12-physical-adapter-quick` passes all five suites;
  SheetMetalSmoke remains at 7619 assertions, P1–P5 planned cycle times are unchanged.
  `sm12-sheet-maintained-focus.log` passes 461 assertions (signed/reversed contact inversion,
  prior manufacturing errors, measured physical angle/placement, exact mass, unchanged native
  root, springback, transfer/regrip and stable table rest). The drop fixture uses a solid table
  support and checks that stock reaches it; a transferred part crossed the original thin slab.
  `sm12-physical-adapter-press-integration.log` passes existing measured press regressions:
  passive=3, fingers=12, hydraulic=5, pressure=2. These are separate regression checks, not
  combined sheet/hydraulic acceptance. SM12 remains in progress; final full and RobotKit
  restructure gates are pending with the full physical press acceptance.

- SM12 combined hydraulic acceptance: construct the physical stock at canonical first contact
  from the tooling-derived process blank, then drive it from measured ram depth beginning at
  actual first contact. The fixture shares registration, PLC, hydraulic timing, return, reset
  and fault checks with the original unloaded controller test. Recovery occurs after measured
  decompression. `app/haxeon.sheet-press.json` runs both conditions independently of the known
  upstream project-source compilation failure. No casts or saved-format changes are introduced.
- Contact-load diagnosis: the old velocity drive took 9.75 s for a nominal 0.52 s working stroke;
  observed punch penetration was 12.2 micrometres and actuator effort about 3283 N. The flow
  drive restores working time to 0.55/0.56 s without changing contact filters or stock mass.
  Closing the fluid path also removes neutral coasting: the unloaded fixture now measures
  0.55/0.56 s working and a 2.06 s home acknowledgement, previously 0.53/0.54 s and 1.30 s.
  Approach remains 1.91/1.92 s and return 1.21/1.21 s. These are measured simulator changes;
  planned P1–P5 cycle times use the independent engineering time model.
- Native hydraulic regression `sm12-flow-drive-native.log` passes all three core-session,
  MuJoCo and MuJoCo-session tests. Four-platform ABI audit `sm12-flow-drive-hxi.log` passes.
  Maintained `sm12-hydraulic-sheet-maintained.log` passes unloaded and loaded actual-host
  checks: 54 sheet samples, native angle error below 0.1 degrees, die placement error below
  0.05 mm and native released angle 1.5747493789739504 rad. Quick/full suites and
  restructuring stages remain pending.

- Final SM12 quick stages within `sm12-hydraulic-sheet-final` pass all five kits. All five
  P1–P5 planned cycle times and 22 selected cobot/CNC/folded-Z/mobile/welder/industrial-arm
  engineering rows match the physical-adapter checkpoint exactly. The full workspace runs
  every MachineKit shard successfully, but reports six upstream failed/blocked actions:
  missing Humankit-simulation executable and VisionKit library outputs, their dependent
  tests, RobotKit core's missing `libnativekit.so`, and the known posed-static-tool MuJoCo
  fixture. App compilation still fails at `ProjectSourceTests.hx:3290` because the tending
  fixture iterates `CollisionDescription`; app runtime is skipped. These are reported, not
  repaired or weakened. Archives: `sm12-hydraulic-sheet-final-workspace.log` and
  `sm12-hydraulic-sheet-final-appbuild.log`.
- Current-source focused run `sm12-hydraulic-sheet-maintained-final.log` passes both unloaded
  and loaded actual-host conditions. The home-delay diagnosis is measured top-stop settling,
  not delayed unloading: the loaded case acknowledges unloading at 0.02 s, reaches a minimum
  ram travel of -0.3930741624020777 mm, and acknowledges the debounced ±0.1 mm top switch at
  2.05 s. Flow compensation maintains opening against contact load up to the unchanged
  pressure ceiling; settling back into that switch window determines the later home signal.
  The earlier broad association of this delay with closed-valve coasting was incomplete.
  No switch window, debounce, pressure limit or timing assertion is relaxed.

- SM12 final restructuring stages (`sm12-restructure-results.txt`): workspace stops at the
  unchanged main package check, whose RobotKit core dependency assertion omits CollisionKit.
  RobotKit runs 19 native tests, device checks, ordinary world (5483 assertions) and CAD bridge
  (178 assertions), then stops at the known posed-static-tool fixture. Consumers run robotd,
  humanoid and robot-welder successfully, then stop at VisionKit's missing native output.
  Native stage passes all 16 MotionKit and 3 CadKit tests and regenerated runtime fixtures.
- Compile sweep integration correction: the alternate `app/tests/project-source/haxeon.json`
  needs the press-example source root for the shared maintained fixture. This is fixed, not a
  compiler workaround. Corrected `sm12-restructure-compile-final.log` builds 88/91 targets;
  remaining failures match the old baseline: missing unscoped RobotArm in the alternate app
  test manifest, and two obsolete WeldContactSelection imports. The original broad app
  manifest resolves RobotArm but still encounters the separately recorded collision iterator.
- Remaining consumer commands pass separately: app build and validated rack-to-table worker
  completion (`sm12-restructure-consumer-supplement.txt`, `sm12-restructure-worker-supplement.log`).
  Full and restructuring gates are not represented as all-pass; their upstream failures above
  remain. All SM12-specific maintained checks pass. No haxeon compiler bug was found.
- Prerequisite recheck after acceptance: local main remains `0650f8ee4`; SM13 explicitly requires
  SM11 and SM12 there. Completing them on this branch does not satisfy that written rule.
  SM14–SM18 remain blocked by the preceding cell steps. SM5 recognition/conversion remains
  the independent unfinished work deferred earlier by user priority.

- SM13 groundwork: `processkit.tool.BendFollowTarget` keeps sheet geometry out of ProcessKit.
  MachineKit's process overlay derives its target from the checked setup and measured ram travel;
  explicit press/base and grip/TCP frames use metres, while ram input stays millimetres.
  `processkit.skill.BendFollow` streams through `ServoSession` with required execution-plan options,
  measured-target feedforward and bounded pose feedback. A stationary ram reading settles at the
  same target; stop drains the stream to rest. This does not yet prove a physical bending-cell cycle.
  The assembled cobot exports no acceleration cap, so the cell explicitly records the existing
  handling assumption of 2 rad/s² in its own exported assembly, without changing cobot catalogue
  or ordinary handling baselines. The four-cup carrier and vacuum distributor are under study;
  final tool dimensions and reach must be recorded after actual collision and reach checks.
- SM5 recognition remains deferred by user direction. The unfinished surface-sample changes are
  preserved in the named Git stash `Deferred SM5 surface sample work before SM13`; they are not
  part of local main or the SM13 worktree changes.

- SM13 follow checkpoint: quick gate `sm13-follow-groundwork` passes all five kits. Focused
  `sm13-follow-protocol-runtime.log` rechecks 296 poses, actual assembled-arm execution streaming,
  stationary settling, braking and disposal (0.0755775424 mm maximum deviation on the isolated
  reachable path). The new request-wire checks also pass in that focused run; wiring into the
  application is still under development. This checkpoint is not the one-bend cell acceptance.
- SM13 wired-image checkpoint: the existing `CellSignals` bus now carries typed digital and
  analog values. It validates a complete image before publishing it and supplies no measurement
  before the first valid tick or after reset. `PressBrakeDevice` validates the press feedback and
  robot request images; numeric program selection remains numeric. The canonical declarations
  determine both cabinet outputs and receiving sensor kinds. Request outputs retain their image
  during a commanded servo stop; native faults and emergency stops still apply safe values.
  `sm13-cell-signals.log` passes image timing, ownership, invalid-value and reset checks;
  `sm13-native-analog-follow.log` passes actual native analog delivery and the follow runtime
  with the unchanged 0.0755775424 mm maximum deviation. No casts or schema fields were added.
  Full gate `sm13-wired-follow-full` passes the five quick suites with unchanged P1–P5 numbers.
  Its workspace has the same six baseline failures; the app build stops at the existing
  `CollisionDescription.iterator` error, so the project-source runtime suite is skipped rather
  than running a stale binary. Logs are archived as `sm13-wired-follow-full-<kit>.log`.
  The package checker also retains its baseline core-dependency failure: the core manifest and
  imports are unchanged by the generic external `analog_input` sensor kind.
  Wiring is now typed end to end, but physical registration feedback, startup arming, saved sheet
  ownership, full tool geometry and reach, mission mapping and the MuJoCo cell cycle remain pending.

- SM13 hydraulic regression: `sm13-hydraulic-regression.log` exits 0 using the SM12 physical
  hydraulic fixture against the current application source. It observes 54 bend samples and
  the unchanged 1.57474937897 rad (90.2265°) released angle; registration, withdrawal, depth,
  return and fault assertions pass. This is a regression fixture, not the complete robotic cell.

- SM13 registration-feedback checkpoint: both measured finger switches now travel through the
  PLC output image, canonical cabinet declarations and typed press device independently.
  `sm13-finger-follow.log` passes 112 PLC assertions (two added to prove readiness with only
  one measured finger), 296 target poses and the unchanged 0.0755775424 mm runtime deviation.
  The physical hydraulic regression `sm13-finger-hydraulic.log` additionally checks both native
  output channels against the sampled PLC image; all bend, return and fault assertions pass
  with unchanged 54 samples, released angle and timing results. This is an intermediate
  checkpoint; final SM13 still requires the full gate and all RobotKit restructure stages.

- SM13 mounted-tool checkpoint: the four physical cups share an explicit central working
  frame and one valve channel. `RobotScene` requires that frame for a multi-cup suction group;
  a single cup retains its existing contact. `sm13-tool-scene-roundtrip.log` passes the saved
  scene round trip, cup-plane and exact OCCT component-volume checks, 296 follow target poses,
  112 PLC assertions and the unchanged 0.0755775424 mm isolated runtime deviation.
- The original assumed 200 x 100 mm gripper cannot fit the reference parts' usable walls.
  The current study uses four assumed 8 x 8 mm cups at 10 mm pitch in both directions, an
  18 x 18 mm contact footprint, a 5 mm carrier, 5 mm bridge and 200 mm flange offset. The
  service plate's transverse dimension derives from the actual flange adapter. Service hardware
  runs along the bridge axis: a transverse service layout swung the valve/ejector toward the
  bed during folding. These are simulation design assumptions, not inferred holding ratings.
- The cell study checks every mounted tool component with enclosing CAD-mesh hulls and an
  explicit 0.1 mm tessellation error, before the bend sequencer accepts a grip. Press clearance
  is the ordinary 5 mm margin; stock retains half the explicit 1 mm suction gap, with all
  component/stock pairs participating. The first sample includes the backgauge withdrawal
  positions. Grip rotation is part of the typed attachment and its supported footprint,
  candidate bounds, follow frame and regrip comparison; the finite cell domain tests quarter
  turns. Native object IDs are mapped explicitly to diagnoses, including the failed component
  pair and rotation; they are not array indexes.
- `sm13-reach-axial-services.log` plans all nine bends of P1-P4 with the mounted tool. P1 uses
  the standard station; P2 uses the existing raised V12 block; P3/P4 use the gooseneck with an
  assumed 75 mm V12 block. Phase-B reference fixtures are unchanged. The subsequent arm screen
  rejects the selected P1 top-face program against the torsion bar for both cobot classes in
  the declared grid. It does not prove that other grips are unreachable: robot reach must
  participate through `GripCheck`, rather than selecting a geometry-only program first.
  Tables, fence, riser, registration/handling paths and the complete cell cycle remain pending.
- Haxeon issue at pin `8521d494`: `PackageResolver.resolveDirectory` accepts an absolute
  `native.cmake.source`, but `src/build/native/NativeCMakeProvider.hx` lines 26 and 151 prefix
  the package root unconditionally. The initial diagnostic manifest consequently configured
  a nonexistent doubled path. The maintained `machinekit/tests/haxeon.bending-reach.json`
  uses relative paths; no compiler or submodule change was made.

- Mounted-tool quick gate `sm13-tool-reach-checkpoint` passes all five kits: SheetMetalSmoke
  7619 assertions, ProjectKit 275, ManufacturingKit 54 and MachineKit smoke. P1–P5 predicted
  times and the compared router/CoreXY summaries match `sm13-follow-groundwork`. This is a
  checkpoint, not full SM13 cell acceptance; final SM13 still needs the full gate and all
  RobotKit restructure stages.

- SM13 robot-grip checkpoint: `BendingRobotGripCheck` extends the existing `GripCheck` boundary.
  The sequencer checks arm IK and full mounted-arm/tool clearance before selecting a grip;
  every declared distinct starting branch is continued through the sampled stroke, rather
  than giving up when the first branch collides later. Collision worlds are shared per setup
  and disposed on success or error. The factory uses the actual mounted end effector, including
  its selected flange adapter and offset. Planning returns typed `Planned`, `NoSequence` or
  `SearchLimit` outcomes; budget exhaustion is not reported as physical infeasibility.
- `PressBendFollowTarget.atPose` supplies the same canonical wall frame and millimetre/metre
  conversion to sampled reach, mounted-tool filtering and live measured-ram following.
  `BendingVacuumTool.gripFromTcp` owns the suction-axis alignment and explicit nominal gap.
  Accepted `BendingReachStroke` records retain copied joint samples and actual minimum joint
  and wrist margins, keyed to the exact rebuilt setup, grip and backgauge; they are not saved
  caches and do not certify continuous transit.
- `sm13-robot-grip-p1-p4.log` tests Reach1300 / 200 mm tool offset / 450 mm trial riser /
  550 mm stand-off. P1 and both P2 bends use underside grips; P3's second bend selects wall 2
  with a quarter-turn underside grip. P4 has no complete program in that declared
  grip/setup/starting-IK domain. Its bounded deepest-state reports contain press/backgauge
  witnesses; they do not identify every earlier reach rejection or prove other layouts
  infeasible. This trial does not select the final class/riser or certify table approaches.
- The current-code focused check `sm13-robot-stroke-p1.log` exits 0 with
  `--p1-only --first-layout --require-candidate`: all 37 sampled joint poses are retained,
  minimum joint margin is 0.2954006014091417 and minimum wrist sine is 0.8454288634144531.
  An underside press grip still needs an explicitly authored source stock face and validated
  pickup/flip/handling paths; no direct stack-to-press path or flip cost is inferred here.

- Focused `sm13-robot-aware-follow.log` exits 0: the original 296 measured-ram poses and
  888 additional quarter-turn/half-turn poses pass, as do the exact mounted-tool checks and
  112 PLC assertions. The isolated assembled-arm follow deviation remains
  0.07557754243372923 mm. The added pose count measures rotation coverage, not a changed
  engineering result or complete-cell tracking acceptance.

- Robot-grip quick gate `sm13-robot-grip-checkpoint` passes all five kits: SheetMetalSmoke 7619,
  ProjectKit 275, ManufacturingKit 54 and MachineKit smoke. P1–P5 predicted times and the
  compared router/CoreXY summaries match `sm13-follow-groundwork`; the only new follow count
  is the 888 explicit rotation cases. This remains an intermediate SM13 checkpoint.

- SM13 portable-graph checkpoint: native-free `materia.sheetmetal.SheetDefinition` version 1
  stores authored outlines, nominal bend seams, cut/relief origins, placement, rips and allocator
  state. Stock and process wire records move to ProjectKit; feature documents and standalone
  graphs share `SheetStockCodec`. Existing feature-document wire fields and enum IDs do not
  change, so their saved format stays unchanged; there are no old-path aliases or migrations.
  `SheetDefinitionCodec` restores nominal connections directly rather than looking up contour
  indexes that cuts may have replaced, then runs native flat-graph validation.
- Focused `sm13-sheet-definition.log` passes 769 assertions: P1–P4, placed circular cuts, a
  bend-spanning hole, an opened ring, relief purpose, calibrated process stock and reserved IDs.
  The comparisons cover developed area, grain orientation, manufacturing diagnoses, folded
  wall frames and actual solid volumes. The first rip fixture disconnected a channel wall;
  the native diagnosis was correct and the fixture was replaced by a valid opened ring.
- The quick portion of full gate `sm13-sheet-graph` passes all five kits. SheetMetalSmoke grows
  from 7619 to 8388 solely through the 769 portable-graph assertions; ProjectKit remains 275
  and ManufacturingKit 54. P1–P5 predicted times and the compared router/CoreXY engineering
  summaries exactly match the robot-grip checkpoint. Logs are archived as
  `sm13-sheet-graph-<kit>.log`. This is an intermediate SM13 checkpoint, not cell-cycle acceptance.
- Full `sm13-sheet-graph` gate completed: every MachineKit, MotionKit and StockKit shard
  passes, as do ProcessKit, ProjectKit, RobotKit world tests, CadBridge (including MuJoCo),
  CamKit, CncKit and ToolpathKit. The six failed workspace actions match the earlier baseline:
  missing Humankit-sim and VisionKit declared native outputs and their dependent actions;
  RobotKit core cannot load `libnativekit.so`; RobotKit MuJoCo retains the posed-tool-piece
  identity failure. App compilation still reports `CollisionDescription.iterator` at
  `ProjectSourceTests.hx:3291`; the current-source project suite is skipped rather than running
  a stale app binary. These unrelated failures are retained, not repaired by this checkpoint.

- SM13 suction-handoff checkpoint: the generic `SimulatedSuctionPayload` separates current contact
  bodies from the carried root. Rigid scene objects use the same interface; `SheetSuctionPayload`
  queries current walls after each physical release rebuild. The retained suction seal is distinct
  from native motion ownership: it does not steal a press-held root, resumes carry at its measured
  pose after release, and valve-off cannot release another carrier's stock. App held-object
  bookkeeping reports actual tool ownership. No casts or compatibility path were introduced.
  Native `SuctionPayloadChecks` passes ten assertions; `SheetSimulationChecks` passes 467
  (six added assertions check live contacts and stable roots). Both material masses and printed
  loaded/released angles exactly match `sm12-sheet-maintained-focus.log`.
- SM13 reach diagnostics now accept an explicit setup budget and focused part/placement domain,
  retaining bounded deepest robot-reach witnesses when later press failures hide them. The default
  search budgets and reference layout grid remain unchanged. Trial `sm13-p4-bounded64.log` uses
  Reach1300, 200 mm tool offset, 550 mm riser and 700 mm stand-off: it reaches the 64-setup limit,
  so the search is incomplete, not a proof of infeasibility. Reported witnesses include actual
  bed/tool collisions and insufficient joint margins. No class, riser or speed change is selected
  from this incomplete trial.
- Gate `sm13-suction-handoff`: all five quick suites pass. P1–P5 program times, router
  definitions/occurrences/BOM/belts/masses, folded-Z summary and both CoreXY summaries match
  `sm13-sheet-graph` exactly. Full workspace testing runs sequentially and retains the same six
  baseline failures: missing Humankit-sim/VisionKit native outputs and their dependent actions,
  RobotKit-core's missing `libnativekit.so`, and RobotKit-MuJoCo's posed-tool-piece identity check.
  The current-source app build still fails at `ProjectSourceTests.hx:3291` because an old test
  iterates `CollisionDescription`; project-source execution is skipped rather than using an old
  binary. Archived logs use `sm13-suction-handoff-<kit>.log`. This checkpoint does not establish
  the full cell cycle; final SM13 still requires the full gate and all RobotKit restructure stages.

- SM13 app-source follow-up: update the old tending payload assertion to inspect typed
  `CollisionDescription.objects` and each object's actual carrier in `bodies`. The app's
  project-source entry now compiles all 2,393 sources. The focused physical tending startup
  route passes and seats/clamps its blank at 39.92 simulated seconds; no cast or compatibility
  iterator was added.
- Gate `sm13-app-source-unblocked` passes all five quick suites with the same compared
  engineering summaries; the full workspace retains its six recorded failures (1,829 s).
  App compilation passes. The copied runner initially omitted the collision native library
  directory, so its app runtime failed to load `libcollisionkit_core.so`. The worktree-local
  runner now includes all current app native output directories, matching the successful
  focused fixture; the supplied cache script is unchanged. A current-source app-stage rerun
  then reaches the standalone timed hydraulic preview and fails its top-switch assertion.
- The newly exposed timed-preview failure is measured at program completion: ram
  -0.10760531204600721 mm, top switch false, simulation time 3.10 s. Its position is within
  the test's 0.2 mm endpoint bound but outside the switch's authored ±0.1 mm activation window.
  No switch window, hysteresis, pressure, speed or timing bound was changed. The diagnostic
  now names the measured position, switch and time. This was a failed gate, not baseline
  behavior; checks after it did not run. The R0 follow-up below corrects its schedule.
- Focused current-source `press-controller` and `sheet-press` app stages both pass. The latter
  reproduces `sm13-finger-hydraulic.log` exactly: 54 samples, released angle
  1.5747493789739504 rad, minimum ram -0.3930741624020777 mm, and home acknowledgement at
  2.05 s; approach/work/return summaries are unchanged. The separate undeformed registration
  fixture acknowledges home at 2.06 s. Logs are `sm13-app-feedback-controller.log`,
  `sm13-app-sheet-press-current.log`, `sm13-app-payload-carriers.log` and the measured failure
  `sm13-app-press-return-measured.log`. Full gate logs use
  `sm13-app-source-unblocked-<kit>.log`; app runtime with the corrected library environment is
  `sm13-app-source-current-runtime.log`. SM13 cell acceptance remains pending.

- SM13 cabinet-ownership checkpoint: `SwitchSourceRecord` names a declared joint switch and its
  actual component output terminal. Authoring rejects unknown sensors, duplicate sources and
  non-signal outputs. Flattening scopes both identifiers; copies and saved descriptions retain
  the source. `ControllerWiring` derives passive-coordinate ownership from actual cabinet input
  wires and rejects unwired sources. Existing port validation rejects wiring one output twice.
  No actuator or cast was added for the passive fingers.
- `PressBrakeController` has its own rebuild recipe and scene kind. Machine description schema
  19 retains the physical sources; scene version 30 requires a press program to name this cabinet
  kind. Runtime assembly schema 10 is unchanged. The previous machine and scene versions are
  rejected; current round trips and generated examples use the current encoders, without a
  migration or alias. No checked-in description or scene artifact at the former versions was found.
- Focused `sm13-switch-source.log` passes 38 assertions: nested source/wire ownership, current
  machine/scene round trips, missing/duplicate source diagnoses, and the actual installed press
  both with and without R. Every moving coordinate belongs to its cabinet; both fingers are
  measured independently and the shared ram valve has exactly two outputs. The same 38 checks
  pass in the quick suite and full MachineKit shard 3/4.
- Gate `sm13-passive-cabinet` passes all five quick suites. ProjectKit grows from 275 to 276
  assertions solely through the wrong-cabinet-kind refusal. SheetMetalSmoke remains 8388 and
  ManufacturingKit 54. P1-P5 predicted times, router assembly/BOM/belts/masses, folded-Z results
  and CoreXY summaries exactly match `sm13-app-source-unblocked`.
- Full workspace gate finishes in 1,894 s with the same six recorded failures: missing declared
  Humankit-sim/VisionKit native outputs and their dependent actions, RobotKit-core's missing
  `libnativekit.so`, and RobotKit-MuJoCo's posed-tool-piece identity assertion. All MachineKit,
  MotionKit and StockKit shards pass, as do ProcessKit and ProjectKit. App compilation passes;
  current-source app execution failed and stopped at the timed home assertion: ram
  -0.10760531204600721 mm, top switch false at 3.099999999999978 s. Physics and switch limits
  are unchanged. Logs use `sm13-passive-cabinet-<kit>.log`; the summary is
  `sm-suite-sm13-passive-cabinet.txt`. This remains an intermediate SM13 checkpoint.
- Current-source focused app checks with scene version 30 also pass: `sm13-passive-cabinet-feedback.log`
  acknowledges measured home at 2.06 s; `sm13-passive-cabinet-sheet.log` retains exactly 54 samples,
  the 1.5747493789739504 rad released angle, -0.3930741624020777 mm minimum ram travel and 2.05 s
  home acknowledgement. Phase timing summaries match the previous checkpoint. No new haxeon
  issue was found. Actual two-controller cell assembly, stock insertion/rendering, mission mapping,
  safe startup, registration/handling paths and the complete MuJoCo cycle remain pending.

- SM13 two-controller checkpoint: `BendingControllers` assembles the actual press, mounted
  vacuum tool, cobot, pedestal, air supply and two cabinets at an explicit trial placement.
  Nineteen canonical request/feedback channels are physically wired between the cabinets;
  the grouped vacuum command belongs to the actual robot output. The ready joint pose comes
  from the assembled arm, and press positioning commands derive from the supplied bend program.
  `PressBrakeControlSettings` owns the shared simulation limits used by both controller probes.
- The source project `machinekit/examples/press-brake/materia.controllers.project.json` exposes
  this stationary controller probe in Materia. It has no stock or handling mission and uses
  a geometry-only program to position the press. It does not select the final robot class,
  riser or handling paths; the actual bending mission still requires robot-aware grip planning.
- Focused `sm13-bending-controllers.log` passes 23 assembly/round-trip assertions. Current-source
  `sm13-bending-controllers-native.log` passes native startup and vacuum stop-policy checks:
  both controllers run, startup remains unarmed, commanded stop retains vacuum and emergency
  stop clears it. This probe carries no stock and makes no vacuum holding-capacity claim.
  All five quick stages of `sm13-two-controllers` pass: SheetMetalSmoke 8388, ProjectKit
  276, ManufacturingKit 54 and MachineKit smoke, including the new 23 assertions. P1-P5
  predicted times, router assembly/BOM/belts/masses, folded-Z results and both CoreXY summaries
  exactly match `sm13-app-source-unblocked`. Quick logs use `sm13-two-controllers-<kit>.log`.
  Full workspace finishes in 1,909 s with the same six recorded failures. App compilation
  passes and the new native controller startup/stop checks pass before the timed home regression stopped the suite: ram -0.10760531204600721 mm, top false at 3.099999999999978 s. Full logs
  use `sm13-two-controllers-<kit>.log`; no new haxeon issue was found.

- SM13 physical-stock checkpoint: scene version 31 adds typed authored stock metadata and rejects
  older scenes. Source loading, regenerated assembly scenes and project sessions retain the graph;
  stock density remains in the existing physical material record. No cast or compatibility reader
  was added. Each occurrence is dynamic and outside the robot joint tree.
- `SimulatedSheetStock` creates the actual sheet before the generic free-body branch and supplies
  a live `SheetSuctionPayload`. Display and mission clearance derive current native patch geometry
  and poses. The scene/preview origin is explicitly offset from the root wall's mass centre. Reset
  reconstructs child creation frames and actual starting angles, keeping the root and source pose.
  Render patches refresh only when their measured relative pose changes, within one tenth of the
  explicit surface-error setting; rebuilt child handles always refresh their geometry.
- `machinekit/examples/press-brake/materia.stock.project.json` exposes a physical P1 blank on a
  trial support table with the two controllers. The stock starts side A up. This is a stock loading
  and lifecycle probe, with no pickup or bend mission; underside press grips still need authored
  preparation/flip costs and checked handling paths. Vacuum-pressure modelling remains pending
  before pickup; no holding capacity or final robot/table placement is inferred.
- Focused current-source `sm13-stock-native-focus.log` passes 13 checks: authored graph retention,
  actual walls/bend patches, unchanged 0.1146580327603625 kg P1 steel mass, placement, free table
  rest, physical patch display, manufactured-angle release, live bent clearance, stable-root reset,
  refreshed child handles and restored native flat frames. The bend/reset portion uses an isolated
  carrier outside the cell; it is not the automatic press-cycle acceptance.
- Initial placement comparisons measured about 17 nm of rest-frame rounding. `nksim_pose` uses
  doubles, but `simkit/sim_core/src/session.cpp` creates native objects through float scene
  transforms and explicitly captures that rounded rest frame. The test uses a 0.1 micrometre
  placement bound. The temporary carrier also requires a stopped/unhosted session for topology
  changes; this is the native contract, not a compiler bug. Production positioning is unchanged.
- Gate `sm13-physical-stock` passes all five quick suites: SheetMetalSmoke 8388, ProjectKit
  285 (nine new metadata assertions), ManufacturingKit 54 and MachineKit smoke. P1-P5 times,
  router assembly/BOM/belts/masses, folded-Z and CoreXY summaries match the previous checkpoint
  exactly. Logs use `sm13-physical-stock-<kit>.log`. The full workspace finishes in 2,040 s with the
  same six recorded failures. App compilation passes; its current-source stock probe passes
  with 130 patches, the unchanged 0.1146580327603625 kg mass and 1.5707963267951264 rad
  isolated released angle. Full app execution failed and stopped at the timed home assertion
  (-0.10760531204600721 mm, top false at 3.099999999999978 s); final SM13 cell acceptance and all final RobotKit
  restructure stages remain required.

- SM13 vacuum and oriented-handling checkpoint: the four-cup service gallery now runs through an
  actual inline pressure sensor, connected to the robot cabinet's twelfth input. The sensor sits
  at x=-80 mm on the existing service plate; x=25 mm intersected the flange adapter and was
  rejected by the exact native component-volume check. No part overlap remains.
  The saved tool carries an explicit ideal zero-leak pressure of 60 kPa from the installed
  ejector rating, a 40 kPa grasp threshold and zero pickup penetration because its grasp datum
  includes the nominal contact clearance. Ordinary suction sources retain their explicit
  80 kPa / 40 kPa / 3 mm assumptions. These are simulation assumptions, not cup holding ratings.
- Scene version 32 replaces dynamic tool and mission readers with typed `@:wire` records.
  Handling steps may specify a robot-root quaternion and unit approach direction; a quaternion
  cannot mix with yaw overrides. Placement derives its offset from the measured held part/tool
  transform, including suction. Saved old versions remain rejected; no migration or cast was added.
  Focused ProjectKit adds six round-trip/refusal assertions (285→291). The focused follow suite
  retains 296 poses, 888 rotated poses, 112 PLC assertions and maximum deviation
  0.07557754243372923 mm. Suction ownership retains ten passing assertions. P1 retains its
  face-B grip at 9/9 mm, 37 samples, joint margin 0.2954006014091417 and wrist sine
  0.8454288634144531. The pressure sensor adds one physical tool body; existing press and
  planner results remain unchanged. Table handling and automatic bending acceptance are pending.

- Vacuum/orientation quick gate `sm13-vacuum-oriented` passes all five suites: SheetMetalSmoke
  8388, ProjectKit 291 (+6) and ManufacturingKit 54. Printed P1–P5 sequence choices/times,
  router assembly/belts/mass, folded-Z and CoreXY results match `sm13-app-source-unblocked`
  exactly. Logs are archived as `sm13-vacuum-oriented-<kit>.log`. Full workspace/app and the
  focused native pressure check remain pending; this is an intermediate SM13 checkpoint.

- Vacuum/orientation full gate `sm13-vacuum-oriented`: workspace finishes in 2273 s with the same
  six workspace failed/blocked actions (Humankit/VisionKit missing native outputs and dependents, RobotKit core
  missing native library, MuJoCo posed-tool identity). App compilation passes. The first app run
  exposed a new test error: pressure was read through `channelValue` although suction publishes
  typed sensor frames. The corrected check reads the actual snapshot frame, refuses a missing
  sensor, and confirms zero unsealed pressure. The focused native controller probe passes all
  seven checks (`sm13-vacuum-controller-native.log`); recovery also reads the saved model threshold.
  The rebuilt complete app retry (`sm13-vacuum-app-current.log`) passes the controller and physical
  stock probes, then failed and stopped at the timed home assertion. Later checks did not run. No Haxeon issue was found. Automatic cell acceptance remains pending.

- SM13 physical handling checkpoint: `materia.handling.project.json` opens a physical flat P1
  with side B upward, using the actual selected press grip and the mounted four-cup tool.
  `BendingRobotGeometry` supplies the same robot/tool conversion to stroke reach and handling.
  The table approach considers every installed fixture, including curtains, services, cabinets
  and the riser, and retains a checked conditioned joint branch. Table heights and landing
  positions derive from the installed table and seat frames. The source face is explicit in
  sequence preparation: a side-B-up blank charges its first flip; existing callers still
  specify or default to side A up, retaining their prior programs and timing.
- The actual cup must touch the stock before vacuum can seal. Its pickup penetration is now
  the existing 1 mm held clearance plus an explicit 0.1 mm support-settling/contact allowance,
  not a vendor cup compression rating. The native contact check rejects the former zero-depth
  approach. Explicitly oriented handling uses the existing gripper IK precision (0.1 mm and
  0.1 mrad), suitable for thin-stock seating. Cartesian `moveVia` points now request the same
  collision-planned joint motion as joint-valued points; the former default left them unplanned.
- The failed transfer was traced through live geometry and controller setpoints. Planning and
  native collision bounds agreed; the commanded approach was correct, but the measured wrist
  was about 50 degrees away when the motion ended. `Session::advance_held_objects` sampled a
  dynamic carrier before the physics tick and prescribed that old pose to its held object.
  The moving tool could consequently strike its own delayed payload. A separate free-fall
  experiment measured 19.252125 mm of hold error after 0.2 s at a 10 ms outer tick.
- SimKit now carries the actual rigid relation into both physics backends. Held roots follow
  measured carriers during substeps; changing local offsets retain interpolation, nested
  holds resolve in order, fixed descendants follow their root, and release retains the current
  point velocity. The measured pose and twist remain authoritative in snapshots and scene nodes.
  No contact exclusions were added. The free-fall hold error is now zero; native MuJoCo session
  tests additionally cover nested holds, inherited release velocity and reset. Existing session
  tests pass (`build/sm13-sim-session-tests.log`). The trial slower rates and alternative servo
  gains were discarded; the existing 2 rad/s² cell cap and physical module gains remain.
- Focused app check `build/sm13-handling-carrier.log` passes pickup of the same authored sheet
  root, a 99.99125 mm lift, planned transfer, zero unintended contacts, healthy runtime, a
  23.58988% minimum joint margin, physical vacuum release and outfeed seating within 0.2 mm.
  Its reported 14.61 s includes one second of post-mission landing verification. This is flat
  stock handling, not SM13 one-bend acceptance. Full gate `sm13-handling-carrier` has finished;
  final SM13 still requires automatic registration, the measured-ram bend mission and all
  required final gates, including the RobotKit restructure suite.

- SM13R R0 verification: the quick gate `sm13-handling-carrier` passes all five suites.
  Its full gate passes every MachineKit and MotionKit shard, ProcessKit, ProjectKit,
  StockKit and the toolpath checks; it reproduces the six recorded workspace failures
  (Humankit/Visionkit missing native outputs and their dependent actions, RobotKit core's
  missing `libnativekit.so`, and RobotKit MuJoCo's posed-tool identity assertion).
  The app builds 2405 current sources. Its default suite passes controller startup,
  physical stock and the public handling check, then failed and stopped at the timed home assertion: q = -0.00010760531204600721 m, top = false at 3.099999999999978 s.
  Dedicated `app/haxeon.bending-handling-tests.json` builds and runs without an environment
  selector, exits 0 and prints `Bending handling tests passed`
  (`build/sm13-r0-public-build.log`, `build/sm13-r0-public-native.log`).
  P1–P5 times, router assembly/belts/mass, folded Z and CoreXY assembly/drives are unchanged.
  The public test uses the runtime's measured contacts, snapshots, tool frames and session
  object identities; no private simulation access or per-tick diagnostic output remains.
  No cast, submodule-pin change or Haxeon patch was introduced.

- SM13R R0 public-surface follow-up: the existing `ProjectSourceTests` class has
  broad historical `@:access` annotations. Its first extracted check still read
  `MissionPlayer.robot`, a private field. The physical handling implementation now
  lives in `BendingHandlingTests`, which has no access overrides; the default suite
  delegates with its assertion callback. `MissionPlayer.assemblyRobot()` exposes
  the controlled assembly explicitly. The standalone entry compiles all observations
  without access overrides (`build/sm13-r0-public-isolation-build.log`, exit 0).
  The standalone native run also passes (`build/sm13-r0-public-isolation-native.log`, exit 0).
  Required full gate `sm13-r0-public-isolation` failed: the timed home regression stopped
  project-source execution, so checks after it were not verified. No further SM13 implementation
  was committed at that checkpoint; the required R0 home correction follows below.
- SM13 one-bend runner work: `processkit.skill.BendRunner` streams registration and
  follow through `BendFollow`, uses both sampled finger inputs before requesting a
  stroke, waits for measured clamp/bottom/decompression/top, bounds creep and phase
  deadlines, retains the tool hold and asks the press to hold on failure. It freezes
  the loaded target at bottom and observes the released grip pose after decompression.
  A focused wire fixture with the actual assembled arm runtime passes normal handshake,
  unilateral contact, missing-contact travel exhaustion and streamed braking
  (`build/sm13-bend-runner-check-native.log`, exit 0). The existing follow check retains
  its 0.07557754243372923 mm maximum deviation. This is a robot-side protocol check,
  not physical finger registration or SM13 cell acceptance; the saved bend/regrip
  metadata, mission mapping and actual one-bend cell remain to be implemented.

- SM13 cell draft: `BendingCell` adds fabricated stock, centring, regrip and narrow
  outfeed supports and a perimeter around the existing press and two controllers.
  Top-to-leg mates meet at the actual plate underside and leg ends. The stock and
  outfeed seats retain the accepted source and landing origins. A trial 50 mm outfeed
  top is intended to support P1's root while its downward flange overhangs; physical
  bent-stock clearance, stability and reach are not yet verified. The press process
  origin and robot base transform derive from solved assembly placements. A named
  sheet-grip connector derives from the installed contact datum and the existing
  declared tool transform, so future saved bend steps can reference that connector
  instead of copying a tool offset into every step.
  `BendingCellLayoutTests` checks those interfaces and frames; its build/run is queued
  behind the live `sm13-r0-public-isolation` full gate (no concurrent suites).
- Typed bend/regrip records are drafted in `SceneArtifactBend.hx`. Stock, bend, wall
  grip and press program step are identities; robot registration and follow bounds
  are explicit. Installed station geometry and tooling live once on the press binding,
  with tooling using the existing `ProcessToolingRecord`. These records are not yet
  fields of the saved scene or mission, so the scene schema remains 32. Integrating
  them requires the scene version bump, current-format fixture regeneration,
  validation and application mapping; no compatibility reader is planned.

- SM13 process binding draft: `BendingCell.bendingRecord()` derives installed station
  contact datums through `PressGeometry.of` and references the named process origin and
  bed carrier. `ProcessTooling` owns the shared record/from-record conversion; material
  rules reuse it without changing their saved data or formulas. The queued layout check
  also round-trips the typed binding and checks that its station ids refer to the actual
  installed punch and die. These additions remain uncommitted and await the queued check
  plus the final SM13 gates.

- SM13 saved-reference validation draft: `SceneBending` checks installed process frame
  and carrier references, distinct station ids, contact datums, stock/bend/wall ids,
  ripped bends, program-step range, registration direction and explicit control bounds.
  Tool contact validity has one shared `ProcessToolingRecords.invalid` contract used
  by CadKit construction and scene binding validation; named field diagnoses retain
  the existing `sheet.invalid-process-tooling` code. `BendRunnerSettings` reuses the
  control validator. The queued layout entry exercises valid references and rejects
  unknown stock/wall/program ids, ripped bends, zero directions/gains, invalid die
  contacts and repeated stations. These checks still need their queued compile/run.
- Review of the support draft caught a frame convention mismatch: MillPanel's `top`
  connector has its +Y joint axis along CAD +Z. The plate's leg seats now use the same
  axial frame; the layout check also requires every leg to remain vertical with its
  foot on the floor. This is a new fixture correction, not a change to existing press
  geometry or accepted machine numbers. The running `sm13-r0-public-isolation` quick
  gate passes all five suites and its P1–P5/router/CoreXY comparison is unchanged;
  its full workspace stage and the queued cell layout check remain live.

- SM13 physical stroke adapter draft: `SimulatedSheetStroke` shares
  `ManufacturedSheetMotion` with its streamed follow target. It starts only with an
  active loading request, measured tool-contact observation and contact depth; every
  wall's measured placement must match the registered contact construction before
  motion ownership transfers. It drives measured depth while loading, retains the
  loaded shape while opening and releases once on measured decompression. Released
  targets derive from the measured root and actual manufactured angles, avoiding
  dependence on stale child creation poses immediately after a topology rebuild.
  `BendRunner.loading()` exposes its current closing intent without guessing a PLC
  phase from channels. The adapter still uses the existing typed native ABI carrier
  argument; the higher-level carrier API cleanup remains R5.
  `BendingStrokeTests` uses an explicit scripted contact image to check contact/command
  gating, native angle and shared-target agreement, release-once behaviour and rejection
  of a displaced sheet without transferring or snapping it. That is not physical
  finger registration or one-bend cell acceptance. Its build/run is queued after
  the cell layout job, which itself waits for the running R0 full gate.

- SM13 application composition draft: `BendMissionSkill` implements the existing
  robot skill interface, updates the physical stroke before the streamed robot
  follow, and obtains tool contact from an explicit observation callback. Robot
  faults or loss of runtime safety skip the physical update and let `BendRunner`
  take its normal controlled-stop path. Physical diagnoses propagate through the
  application's existing skill runner, which cancels the robot process while
  retaining press-owned stock. Saved mission dispatch and the actual native
  contact observer are still to be connected after the queued checks; no private
  access or cast was added.

- SM13R R0 public-isolation correction: `ProjectSourceTests` retains historical broad
  access annotations for older tests. The initial extracted handling check still used
  the private `MissionPlayer.robot` field. Its implementation now lives in
  `BendingHandlingTests`, which has no access overrides, and the default suite delegates
  with its assertion callback. `MissionPlayer.assemblyRobot()` exposes the controlled
  assembly explicitly. The standalone entry compiles and runs successfully
  (`build/sm13-r0-public-isolation-build.log`, `build/sm13-r0-public-isolation-native.log`,
  exit 0). Full gate `sm13-r0-public-isolation` passes all five quick suites, preserves
  P1–P5/router/CoreXY summaries and reproduces the six recorded workspace failures.
  Its app builds 2415 sources, passes controller startup, physical stock and public
  handling, then failed and stopped at the timed home assertion:
  q = -0.00010760531204600721 m, top = false at 3.099999999999978 s.
  No new implementation beyond this R0 correction is committed at this checkpoint.

- SM13 checked foundations: corrected cell layout, support interfaces, process frames,
  typed process-binding round-trip and rejection cases pass
  (`build/sm13-cell-layout-native.log`, exit 0). The arm placement derives from installed
  base-flange pose relative to that flange in the original arm assembly; treating the
  flange's own origin as the arm include origin failed the reference check and was fixed.
  Physical stroke ownership, contact/command gating, measured angle, shared follow target,
  decompression release-once and displaced-stock rejection pass
  (`build/sm13-stroke-native.log`, exit 0; worst target/physical discrepancy
  2.222613395836815e-16 m). These use scripted contact observations, not cell finger proof.
- SM13 saved scene integration now uses schema 33: press steps name their installed
  station, the press binding owns its optional process facet, and mission steps carry
  typed bend/regrip records. Old scene versions remain rejected. Current fixture builders
  supply station identities; the ProjectKit suite passes (291 assertions), including its
  version/refusal and press round-trip checks. SceneCodec's editor document version does
  not change: it stores project references and authored overrides, not these generated
  mission/press artifacts. No saved binary scene fixture was found to regenerate.
- SM13 `bend` dispatch now constructs the process skill from the stock graph, current
  native stock, mounted sheet-grip frame and installed station. The existing typed
  `CellSignals.valueOutputFor` callback carries numeric program selection. The binding
  checks all canonical request/feedback wires and the distinct press runtime before
  use; native ram-to-stock contacts are constrained to the active bend/tool contact
  region. No private access or cast was introduced. Dispatch compiles successfully
  (`build/sm13-bend-dispatch-build.log`, exit 0). Schema-33 physical handling passes (`build/sm13-schema33-handling-native.log`, exit 0);
  automatic mission generation, regrip dispatch, calibration and full one-bend acceptance
  still remain, along with final full and RobotKit restructure gates.

- SM13 mission generation: `BendingCellPreview` and `materia.cell.project.json` generate
  the physical P1 cell from the checked mounted-tool bend program. Cell fixtures
  participate in stroke IK; press members are evaluated separately through moving
  stroke samples. The mission checks source pickup, pre-registration, folded-stock
  retract and outfeed targets. A straight 100 mm retract had no converged IK seed
  (smallest position residual 2.2316772678560204 mm); the checked 50 mm forward,
  20 mm upward retract succeeds. The full artifact generates with 76 parts
  (`build/sm13-cell-preview-native.log`, exit 0). This is reach/scene generation,
  not a passed physical cell cycle.
- SM13 regrip dispatch: ProcessKit's `Regrip` confirms supported placement before
  constructing its pickup child, and confirms pickup before publishing the new hold.
  The application derives the new contact from the stock's measured wall and an
  explicit mounted tool datum, retaining the same stock identity and observing
  fresh held transforms. A deterministic confirmation/cancellation check is added
  to the focused runner entry and passes (`build/sm13-bend-runner-check-native.log`,
  exit 0), alongside the 112 press interface assertions and native streamed follow
  (maximum deviation unchanged at 0.07557754243372923 mm). Physical regrip acceptance remains.
- SM13 native cycle integration is running through public APIs in `BendingCellTests`.
  Its first run reported `SafetyInterlock`: the robot-owned request image retained
  its safe false startup value before the mission reached its bend step. The mission
  now seeds an idle request image before the first wire sample, using actual runtime
  safety, and repeats that on reset. A retry's added diagnostic hit the known Haxeon
  E1005 nullable-field receiver restriction: `typedMember` in
  `haxeon/src/compiler/types/typing/BodyTyper.hx` rejects `TNullable` receivers; the
  compound guard on `press.outputs` did not narrow subsequent field reads. A guarded
  local image works without a cast or compiler patch. The current retry compiles
  (`build/sm13-cell-check-build.log`) and is executing the cell generator before its
  physical cycle. Calibration and final full/restructure gates remain outstanding.

- SM13 native cycle moved past the startup image and reached planned press approach.
  The first goal contacted the die, so the ordinary 5 mm path-planning margin correctly
  rejected it (`press/V12-die--100 / mission-arm/blank#0`, -0.01937311635439721 mm).
  The generator now stages 10 mm above the die and 1 mm short of the fingers. Its
  bounded registration direction descends and advances toward the canonical contact
  pose; the normal planner retains its margin and physical contact remains measured.
  That retry reaches bend step 2 but stops at 27.840000000001552 s with press alarm
  19 (`RuntimeFailure`), before either finger switch makes. The log reports a finger
  position -0.0098280767286347132 rad against a lower bound -0.0087266462599716477
  rad and 0.001 rad margin. A diagnostic retry includes the controller's exact fault
  and observed registration travel to distinguish the cause before changing motion.
  No contact exclusion or guessed finger input was
  added. The physical stroke adapter also exposes peak observed depth and loaded
  angle before release for the forthcoming measured calibration pass; those diagnostic
  fields await the next compile/run.

- SM13 registration diagnosis: the repeat reports `Press runtime fault 1, safety 3`
  at the same 27.840000000001552 s, after 0.009459999999999783 m of commanded
  diagonal registration. The finger exceeds its lower travel margin before contact
  is registered. The new preparation lowers the stock at a 6 mm gauge gap, waits for
  measured TCP translation to settle within one creep increment, then creeps horizontally
  toward the finger faces. The scene's typed `registrationEntry` supplies the lowering
  target in robot-root metres; both stages share the explicit total travel/deadline bounds.
  This avoids descending onto the finger tops. Physical confirmation is still pending;
  hinge limits, stop compliance and contact filtering are unchanged.
- The separated approach's first native retry still reports finger travel failure at
  28.640000000001677 s, after 0.014579999999999574 m of registration travel. Inspection
  found that `BendingMission` authored the lowering translation in the primary cup
  contact frame while the bend skill drives the mounted sheet-grip frame. The generator
  now removes `BendingVacuumTool.gripFromTcp()` for the lowering target, retaining the
  primary contact frame for ordinary approach IK. The next native retry includes measured
  per-wall displacement and rotation from the canonical contact pose, derived by the
  same method used for registration acceptance. The focused runner check passes its
  lowering/contact-order assertion (`build/sm13-bend-runner-check-native.log`, exit 0).
  The corrected full-cell retry is still pending; SM13 is not complete.
- The frame-corrected retry still fails at 28.66000000000168 s. Its root wall is
  displaced [-0.0017212791871001887, 5.207551771665923, 0.6330057239104514] mm
  from canonical registration, with 0.0009072191066348356 rad rotation error.
  The application now observes the held material-grip-to-mounted-tool transform from
  live wall and connector poses when constructing the bend skill. Preparation, loaded
  following and released following all use this same observed transform. The typed
  material-grip entry derives its orientation from canonical stock contact, then applies
  that transform. Registration distance/angle tolerances are explicit shared control
  fields; physical distance cannot exceed the plan's 0.05 mm limit. Native stroke tests
  now exercise a translated and rotated held-tool transform and pass
  (`build/sm13-stroke-check-native.log`, exit 0; 2.225860458774576e-16 m discrepancy).
  The full cell is being retried; this is not yet acceptance evidence.
- A dedicated public `BendingRegripTests` entry is prepared: real placement on the
  cell's regrip table, observed vacuum release, fresh pickup shifted 3 mm in wall
  material, same native root, changed measured carrier offset, zero unintended contacts
  and 10 percent joint margin. It has not run yet. The cell's idle startup image now
  also supports a regrip-only mission using observed robot safety; no ram stroke is
  requested for handling-only work.
- The observed-transform retry eliminates the recorded orientation error, but still
  stops on finger travel at 28.7800000000017 s: wall displacement
  [-0.0017458578373333311, 5.298241498055092, 0.5479309242931718] mm,
  angle 0 rad. The runner now reports preparation travel and its explicit entry/current
  targets separately from the physical contact pose, to localise the displacement.
  Because constructor signatures changed, the app build is archived outside `app/build/`
  before a fresh compile, following the documented Haxeon stale-build precaution.
  This is a diagnostic precaution, not a proven compiler defect. The physical regrip
  entry runs first after that clean build; native cell acceptance remains open.
- The fresh physical regrip entry compiles after correcting its joint reads to the
  native snapshot's `q` array. Its first run observes deliberate vacuum release, then
  the application stops with `Grasp sensor ... opened while carrying blank`: the old
  carrying guard exempts `place` steps but not the placement child of a `regrip`.
  The guard now exempts only that active placement child while its actual tool output
  is off. A lost seal with the output on still stops the mission. The process skill
  exposes its placement state explicitly; no holding feedback is fabricated.
  The physical regrip retry is pending.
- A new native stroke reference check proves the geometric program's initial wall
  poses match manufactured contact within the registration distance/angle limits.
  The translated/rotated held-tool follow checks still pass after the clean build
  (`build/sm13-stroke-check-native.log`, exit 0).
- Physical regrip passes after the carrying guard correction
  (`build/sm13-regrip-check-native.log`, exit 0): 14.75999999999973 s,
  measured carrier-offset change 0.0029933376851910584 m for a requested 3 mm shift,
  observed unsupported carrier/vacuum release followed by a fresh hold of the same root,
  zero unintended robot contacts and at least 10 percent joint margin.
- The remaining entry-frame error is in the generated coordinates: the reach-study
  arm is assembled at its own origin, while `AssemblySimulationBridge` frames the
  installed stationary robot at the cell root (`rootFrame = identity`). The source
  arm's transformed coordinates are therefore not that installed root's coordinates.
  Saved registration entry/direction now belong to the bound press process frame.
  The application derives root-frame targets/directions through measured
  `baseFromWorld.compose(worldFromPress)` before applying the observed grip transform.
  This keeps each placement in its owner and avoids packaging-dependent root assumptions.
  The full native cell retry is pending; no contact compliance or hinge limit was relaxed.
- The press-frame correction removes the observed finger travel fault and reaches a
  real stroke request. The PLC rejects it with `StrokeInterlock` at
  30.080000000001903 s: top, decompression, gauge, depth, selected/configured step and
  holding are valid, but both measured finger bits are false. The diagnostic retry
  measures hinge angles +0.0005458239124526494 and +0.0005458246138770952 rad,
  within the existing 0.001 rad upper-stop compression allowance. Installed switch
  windows ended at zero; the saved-machine fixture already included that allowance.
  `GaugeFinger.contactWindow()` now owns the common [-SWITCH_WINDOW, OVERTRAVEL]
  window used by both the installed press and fixture, with explicit saved-window
  checks. Mechanical travel, stop compliance and runtime fault margins are unchanged.
  The corrected full-cell retry is pending. `ProjectSourceTests.checkPressBrakeCell`
  now delegates to the standalone public cell/regrip checks in the default suite;
  final gates remain outstanding.
- The corrected switch window allows real registration and closing with no interlock
  alarm: at 32.0000000000022 s both fingers remain true, with root displacement
  [0.000032923586065769506, -0.00998806055867163, 0.00009890556562641706] mm
  and zero rotation error. Preparation travel is 10.002726573644235 mm and total
  registration travel 15.992726573643992 mm. The next diagnosis is measured depth
  -1.5194160583925083 mm, just above the contact interval beginning at -1.5 mm:
  the PLC acknowledges clamp within its 0.05 mm positioning tolerance before native
  punch contact. The physical follow adapter now keeps the registered contact pose
  while waiting for measured contact and stroke ownership; it enters manufactured
  motion only after that transfer. A focused pre-contact acknowledgement check is
  added and running. Physical ownership, contact conditions and depth inversion
  limits are not weakened.
- The pre-contact acknowledgement check passes
  (`build/sm13-stroke-check-native.log`, exit 0), retaining shared target/physical
  agreement of 2.225860458774576e-16 m with the translated/rotated held-tool transform.
  Updated press-frame records, registration controls and support-layout checks pass
  (`build/sm13-layout-check-native.log`, exit 0). The complete physical cell is being
  retried with both corrections and the added whole-mission joint-margin assertion.
- Native bending reaches working travel after actual contact, but the reference
  8 mm/s working flow produces 1.369799687010746 mm follow deviation at
  32.15000000000217 s, exceeding the unchanged 1 mm limit. The complete cell now
  uses an explicit assumed metered working flow of 1 mm/s, retaining the reference
  stroke, fast approach, return, phase-change position and the arm's original
  2 rad/s² limit. `PressBrake.referencePhaseSpeeds()` owns the reference setup;
  `CylinderPhaseSpeeds.withWorkingSpeed()` produces the cell variant, passed into
  `BendingPartPlan` and used consistently for physical drives and bend timing.
  Standalone press and reach-study defaults stay at 8 mm/s. The cell check verifies
  the installed flow before its cycle; native follow acceptance is still pending.
- Cell generation also checks the centring/regrip approach poses against the complete
  fixtures and joint-margin policy. The physical regrip entry additionally exercises
  the centring support using the same real release/pickup proof as the regrip table;
  this added support case remains to run.
- The metered 1 mm/s run also stops shortly after actual contact: follow deviation
  1.2583871986999043 mm at 39.31000000000075 s, ram 78.61177616874481 mm.
  The unchanged limit correctly rejects it. `BendFollowObservation` now retains the
  measured runtime snapshot and compared Cartesian poses from the actual follow
  update, before the runner aborts; the next retry will distinguish stream execution,
  commanded/observed motion and contact-transfer effects. Slower flow alone is not
  established as sufficient.
- The required smaller-arm trial is now recorded (`build/sm13-reach-check-native.log`,
  exit 0): Reach850, 200 mm tool offset, 550 mm riser and 550 mm stand-off, P1 and
  64 setup candidates. It returns `SearchLimit`, with joint-margin and collision
  witnesses, not a feasible program. This bounded result does not prove infeasibility.
  `--reach-mm` selects a focused study class without repeating the recorded Reach1300
  domain. The working cell remains Reach1300 on its 450 mm riser.
- The follow snapshot confirms an active execution stream (three queued chunks),
  not a stopped servo, at the 1.2583871986999043 mm failure. Target translation is
  [0.04099825237910753, -0.04968483949370103, 0.830889443821733] m;
  measured TCP is [0.04061879154409445, -0.05060466110347378, 0.8301190698717983] m.
  Angular deviation is 0.014464044499067373 rad and measured joint velocities are
  approximately ±0.13 rad/s. The next observation also records the servo's requested
  joint velocities, limited DOFs and fallback status to distinguish solver demand
  from physical response. Native host stop does not directly issue a robot abort.
- Both installed service supports now pass physical release/pickup acceptance
  (`build/sm13-regrip-check-native.log`, exit 0). Regrip table: 14.75999999999973 s,
  2.9933376851910584 mm measured grip shift, minimum joint margin
  0.31387850279951734. Centring table: 13.129999999999765 s, 2.9982478280361413 mm
  measured shift, minimum margin 0.3360041646990767. Both preserve the same root,
  observe vacuum release and fresh pickup, and report zero unintended contacts.
  Whole-bend follow, calibration and final gates remain open.

- SM13R R0 timed-home regression diagnosis (2026-10-13): the assertion originated in
  SM8b `6bffdf03c`, but that commit's archived full app log and summary pass it
  (`sm8b-assembled-press-full-sm-s-app.log`, `sm-suite-sm8b-assembled-press-full.txt`: project-source exit 0).
  SM10 and SM11 archived app runs also pass. SM12 `f28178ac7` changed hydraulic
  targets from soft velocity control to flow control, whose zero-flow closure immediately
  resists displacement. The full SM12 app runtime was skipped after a compilation failure;
  the old preview schedule was not revalidated. Later SM13 full gates are failed gates,
  not baseline passes, and do not cover checks after the uncaught home assertion.
  The measured ram reaches the top stop at about 2.50 s and compresses it to -0.360119 mm.
  After neutral valve closure it recovers slowly: -0.147073 mm at 2.90 s, -0.107605 mm
  with top false at the old 3.10 s completion, and -0.092144 mm with top true at 3.20 s.
  This is finite compliant-stop recovery slowed by closed hydraulic flow, not insufficient
  return travel, a CAD/switch-coordinate disagreement or a permanent follower/counterbalance hold.
  Commit `e56757222` initially compensated with a 0.5 s neutral settling allowance, covering
  the measured 0.30 s recovery with 0.20 s margin. This schedule compensation is superseded
  by local-main commit `17908acce`, which explicitly models the ram cap as described below. Return flow, pressures, nominal travel, switch window,
  hysteresis and the 0.2 mm endpoint assertion are unchanged. That earlier empty timed preview
  gained 0.30 s per cycle (removed by the cap reconciliation); the P1–P5 planned cycle times do not change. Investigative extended-dwell
  run `build/sm13-r0-home-settling.log` passes the original home and lifecycle checks;
  the final 0.5 s schedule also passes (`build/sm13-r0-home-fixed.log`, exit 0).
  All five quick stages of `sm13-r0-home-recovery` pass; P1–P5/router/CoreXY
  engineering summaries are unchanged (`build/sm13-r0-home-engineering-compare.log`).
  Full workspace exits 1 after 1950 s with six failed/blocked actions: Humankit-sim
  and VisionKit native builds omit their declared outputs (two dependent tests blocked),
  RobotKit core cannot load `libnativekit.so`, and RobotKit MuJoCo fails the existing
  posed-tool-piece identity assertion. These match earlier workspace logs and remain
  explicitly blocked by those causes; this is a failed full gate. The app build exits 0;
  complete default project-source execution exits 0 and reaches the final background-launch
  check. Every check after home ran; no later assertion failed. Temporary traces are removed.
  That R0 gate temporarily held the unfinished cell invocation out. SM13 commit `f5dcd4f30`
  restores it; the complete default suite, including the cell and all checks after home, passes.

- R0 follow-up numeric audit: the closed hydraulic-sheet fixture still takes 54 samples and
  passes its original 0.1 degree native-angle check. Its released angle is now
  1.5749796574685133 rad (previously 1.5747493789739504), and minimum ram travel is
  -0.38716364062847103 mm (previously -0.3930741624020777). A controlled native comparison
  using the exact nine pre-`73f06fc26` SimKit files reproduces both previous values exactly
  (`build/sm13-r0-sheet-previous-carriers.log`); the current carrier implementation produces
  both new values (`build/sm13-r0-sheet-current-window.log`). The difference comes from R0's
  intended per-substep kinematic carrier update: physical sheet patches follow their carriers
  within each physics step, changing contact loading slightly. An independent old/new finger
  switch-window comparison gives identical results (`build/sm13-r0-sheet-old-window.log`),
  ruling that pending SM13 change out. The home dwell affects only the empty timed fixture.
  The release difference is 0.0132 degrees and the minimum-ram difference is 0.00591 mm;
  pressure, material model and physical tolerances are unchanged. The current native
  implementation is restored after comparison; no earlier physics or sensor implementation
  is retained as a workaround.

- The completed source gate's belt-router diagnosis (1.755 mm, line 252/op 9, 128 plans,
  56 flagged, 62 accuracy diagnoses and zero stalls) matches the earlier
  `sm-rebase-app-final-runtime.log` exactly. It also stays identical under the pre-R0
  native carrier comparison (`build/sm13-r0-belts-previous-carriers.log`), so it is not
  a new R0 change. The earlier 38601ac61-era 1.758 mm result belongs to the prior main
  integration. No CNC tolerance or test was changed.

- SM13 solver diagnostic (pending final acceptance): assembled TCP Jacobian columns match
  finite-difference FK within 2.511e-7 m/rad. A standalone ProxQP replay shows that selecting
  `WARM_START_WITH_PREVIOUS_RESULT` before any result exists can report success with a
  non-stationary interior solution under offset acceleration bounds. Normal first-solve
  initialization restores the active bounds and optimality conditions; subsequent solves
  retain the previous solution with fresh numerical workspace initialization. The wrapper also refreshes preconditioning when task scaling changes.
  The native optimality suite exposed another premature-solve path: feasibility and dual
  residual alone allowed non-complementary interior steps. Enabling the duality-gap check
  fixes it; retaining previous solutions with fresh workspace initialization also passes.
  A two-variable offset-box regression checks initialization and changing task scales;
  the native suite passes all 709 assertions, including the physical-unit metric regression
  (`build/sm13-native-qp-regression.log`).
  Complete-cell acceptance below validates these changes under the unchanged 1 mm tolerance.

- SM13 onset trace: registration settles the TCP before actual contact. During the first
  bending samples the target rises, while the unnormalized bounded twist objective commands
  downward TCP motion to reduce angular error. A trial explicit frame-velocity angular length
  derives from bend follow's declared linear/angular speed caps (0.1 m/s / 0.5 rad/s = 0.2 m/rad),
  so equal fractional speed errors carry equal cost. Native cell acceptance of this metric
  remains pending; no flow, acceleration cap, gain or tracking tolerance is relaxed.

- SM13 measured follow trials: speed-normalized metric with queue extrapolation fails
  at 1.094470 mm; direct measured feedback fails at 1.105194 mm, both just after contact,
  with no QP failures. Traces show a settled arm at first contact and active acceleration
  bounds during the constant-flow onset. Trial an explicitly metered 0.5 mm/s cell setup
  to allow acceleration from rest under the unchanged 2 rad/s² cap and streamed queue.
  This changes only the cell's stated flow assumption; standalone press planning numbers,
  physical stock, registration and the 1 mm tracking tolerance remain unchanged.
  Complete cell acceptance remains pending; neither failed trial is a passing gate.

- The 0.5 mm/s cell completes physical pickup, registration, bending, return and outfeed;
  original follow, contact, joint-margin and root-release checks pass. Final angle fails at
  1.5577846063 rad (89.254 degrees), outside the unchanged +/-0.5 degree tolerance.
  The press host acknowledges bottom at programmed depth minus the axis positioning
  tolerance (0.1 mm), stopping closing flow before the required loaded depth. Bottom
  acknowledgement now requires measured travel to reach the programmed depth; positioning
  and clamp tolerances remain unchanged. Repeat native cell and hydraulic-host acceptance
  before declaring the fix complete. The failed angle run is not a passing gate.

- SM13 complete-cell focused acceptance now passes with measured bottom acknowledgement:
  64.89 s, 0.000693079272 m maximum follow deviation, zero unintended contacts, minimum
  joint margin 0.23589647, loaded angle 1.57707813335 rad and released angle 1.57196320157 rad
  (90.067 degrees). Deepest measured loaded depth is 2.71124057976 mm. The earlier 89.254-degree
  result was premature bottom acknowledgement; no angle, registration, tracking or joint
  tolerance is loosened. Evidence: `build/sm13-cell-complete-loaded-depth.log`, exit 0.
  Queue-extrapolation experiments and hardcoded onset/replay traces are removed; default
  project-source cell acceptance is restored. Hydraulic-host and complete project-source checks
  pass; the final gate ledger below identifies the remaining acceptance blockers.


- SM13 final acceptance ledger (2026-10-13): `sm13-cell-complete` passes CadKit,
  SheetMetalSmoke (8388 assertions), ProjectKit (291), ManufacturingKit (54), MachineKit,
  the current-source app build and the complete default project-source suite (exit 0).
  The installed TCP parity check, physical P1 cell, centring/regrip and every subsequent
  project-source check execute. Hydraulic-host checks also pass with unchanged 54 samples,
  release angle 1.57497965747 rad and minimum ram position -0.38716364063 mm.
  All five planned P1–P5 times and compared router/CoreXY engineering summaries are unchanged.
  The full gate fails on the same six pre-existing workspace actions documented under R0;
  it is not a passing full gate. Archived evidence: `build/sm13-cell-complete-evidence/`.
- SM13 restructuring blockers: the package checker still excludes CollisionKit from the
  RobotKit core boundary although committed change `9e527c17e` added it. Compile sweep
  reaches 88/91 projects: the older `app/tests/project-source/haxeon.json` lacks robot-arm
  source roots needed by the already committed `77f9a12b16` gripper test (the maintained
  `app/haxeon.project-source.json` passes); mobile-welder and weld-stations manifests omit
  MachineKit's process package containing `WeldContactSelection`. VisionKit's consumer
  manifest builds `visionkit_core` but requires a package-named hdll that is not produced.
  These unchanged manifests/checker block their respective stages; no tests are weakened.
  The native restructuring stage passes. RobotKit's native runtime test initially exhausts
  the default 8 MiB stack: main reserves about 7.17 MB and its trajectory helper about
  1.67 MB. With a 32 MiB stack all 19 native tests pass, followed by CadBridge (178 assertions).
  The full-stage rerun then stops at the same pre-existing MuJoCo posed-tool-piece identity
  assertion seen in the workspace gate; subsequent TCP checks remain unexecuted.
  Logs: `build/sm13-restructure-*.log`. SM13 full acceptance remains blocked by these causes.

- The consumer worker stage skipped after VisionKit's failure was run independently with
  the original snapshot command and original JSON assertions: app build exits 0;
  rack-to-table reports jobDone=true and jobFailure=null (`build/sm13-worker-demo.log`).
  This does not make the failed VisionKit consumer stage pass.

- R0 ram-cap reconciliation after merging local main `84cc38d7a`: `17908acce` fixes the
  underlying model rather than extending preview settling. The previous stop used generic
  compliance despite the ram reaching its physical cap; closing hydraulic flow then opposed
  recovery from excessive cap compression. Both Y guides now derive their explicit stop from
  the single `PressBrake.RAM_STOP_DEFLECTION_MM` assumption (0.05 mm) and the configured maximum
  flow speed: tau=d/v, with critical damping. Equating undamped impact energy to spring energy
  gives k/m=v²/d²; critical damping dissipates energy and avoids rebound. This is an assumed
  hard-cap response, not measured structural stiffness or a valve-recovery specification.
  Keep the original switch, position checks and main's independent 50 µm settled-cap assertion.
  Remove `HOME_SETTLING_SECONDS`; the preview returns to its original 0.2 s neutral dwell.
  `e56757222` remains historical evidence of recovery with the old stop, not the current fix.
  The merge retains SM13's wire-typed tool/weld data and main's exact CAD member/face identities;
  the merge checkpoint saved scene schema is 34 with no old-schema decoder. The withdrawal addition below advances it to 35; complete default project-source validation passes.

- The main merge exposed a new contact-policy integration failure before home: the exact
  mounted-tool collision policy allowed only the primary cup, rejecting the other cups at
  1.01 mm clearance against their held blank (ordinary clearance is 5 mm). Export all actual
  cup connectors as typed `suctionContacts` from `EndEffectorControls`, validate them against
  the mounted CAD members, and use those exact members for payload contact allowances.
  The tool plate and services retain ordinary collision clearance. No tolerances are loosened;
  the failed first project-source run is not a passing gate.

- Merged-cap measured validation: the original empty timed plan and home lifecycle checks
  pass with the restored 0.2 s neutral dwell; settled ram compression is
  7.088223798274042e-17 m, below the unchanged 50 µm cap assertion. The loaded hydraulic
  stroke keeps 54 samples, released angle 1.5749796574685133 rad and all phase timing checks.
  Its minimum ram position changes from -0.38716364063 mm to -0.00015045547436 mm because
  the explicit cap replaces generic stop compliance. Complete cell/default-suite exits 0; evidence:
  `build/sm13-main-withdrawal-project-source.log`. Final workspace results are below.

- Main's stricter held-stock clearance exposes the second process handover: at press top,
  the released blank is still 0.258 mm from a die piece, so ordinary 5 mm transfer planning
  correctly rejects its start. `BendRunner` now owns an explicit withdrawal phase after
  measured decompression and top, retains the vacuum hold, and waits for measured TCP arrival
  before braking and succeeding. The cell supplies its existing 50 mm forward/20 mm lift
  displacement in the press frame; ordinary outfeed transfer begins only afterwards.
  No die/stock pair receives a blanket clearance exemption. The scene schema is 35 and the
  old schema path is deleted. The runner's real execution-plan fixture passes with a 1 mm
  withdrawal; complete cell/default-suite subsequently exits 0. The failed merged default run
  stops at this transfer handover and does not establish acceptance of later checks.

- Stop-resolution audit: reference maximum flow is 80 mm/s, so the 0.05 mm cap assumption
  gives tau=0.000625 s. `SimulationSpace.requireStops` derives at least
  ceil(2*tick/tau)=32 physics substeps at the 0.01 s application tick, keeping the internal
  step at or below tau/2. The backend therefore resolves the authored response without
  MuJoCo's positive-solref two-step floor softening it. No example-specific integration
  or damping override is added.

- Current merged native acceptance passes (`build/sm13-main-withdrawal-project-source.log`,
  complete default suite exit 0): original 0.2 s dwell, 7.088223798274042e-17 m settled home,
  full P1 cycle 63.49 s, maximum follow error 0.6883601533 mm, released angle
  1.571781272905882 rad (90.056 degrees), zero unintended contacts and minimum joint
  margin 0.2358965503. Loaded depth is 2.7105841736 mm and loaded angle 1.5768966621 rad.
  The cell differs from the pre-merge 64.89 s/0.6930792722 mm/90.067 degree result because
  the ram now has its explicit cap response and tooling withdrawal is completed in the
  process stream before ordinary transfer. The deviation maximum is measured during follow,
  before withdrawal; it is not reduced by changing the check. Both regrip fixtures, robot-arm
  and gripper summaries are identical to the pre-merge gate. CNC belt checking still reports
  128 plans, 56 flagged, 62 accuracy diagnoses, zero stalls and 1.755 mm worst deviation.
  Every subsequent project-source check runs; no exception is carried forward.

- R0 final cap/SM13 handover gate (2026-10-14): `sm13-main-cap-reconciled`
  passes CadKit, SheetMetalSmoke (8388), ProjectKit (291), ManufacturingKit (54)
  and MachineKit. P1–P5 program times and router/robot summaries remain unchanged.
  The maintained app build and complete default project-source suite both exit 0;
  their independent executions use the final source and are included in the gate ledger.
  The dedicated bend runner also exits 0 with measured withdrawal arrival asserted.
  Workspace exits 1 after all four MachineKit shards pass: HumanKit-sim and VisionKit
  omit their declared native outputs (two failed builds and two blocked test actions),
  RobotKit core cannot load libnativekit.so, and RobotKit MuJoCo rejects posed tool-piece
  identity. These six actions match the diagnosed pre-merge workspace blockers; they
  do not make the full gate pass. Archived evidence is in `build/sm13-main-cap-evidence`.

- Final restructuring attempts: `build/sm13-main-restructure-results.txt` reports
  all=1, compile=1, robotkit=1, consumers=1, native=0. The all-stage package checker
  still excludes the declared CollisionKit core dependency. Compile builds 86/92:
  the older project-source manifest lacks main's machine-tending source root;
  mobile-welder and weld-stations lack WeldContactSelection; planner, process planning
  and tool-capabilities omit the source root containing CollisionFixture. These
  manifests are unchanged from local main. RobotKit's 19 native tests and CadBridge's
  178 assertions pass with a 32 MiB stack; the later MuJoCo posed-tool identity failure
  blocks the remaining robot gate. Consumers stop at VisionKit's native output contract.
  MotionKit native tests/fixture comparison and CadKit native tests pass.
  No haxeon compiler change or newly diagnosed compiler bug is part of this follow-up.
  The skipped worker consumer was run independently after these attempts: maintained
  app build exits 0 and the original rack-to-table snapshot reports jobDone=true,
  jobFailure=null (`build/sm13-main-worker-demo.log`). VisionKit remains blocked.

- SM13R R10 (2026-10-15): one `FluidCylinderRod` and `FluidManifold`, parameterised by
  pneumatic/hydraulic port kind, replace the paired components. Air and oil fittings, dimensions
  and geometry remain the same; rods and manifolds save their kind through shared recipes.
  Hydraulic cylinder, valve and supply now live in `machinekit.hydraulic`, with their existing
  stable recipe ids retained. Both cylinder families and all assembly/example consumers use the
  shared components; invalid fluid kinds, dimensions and outlet counts are refused.
- One `AssemblyCylinderDrive` and one RobotModel `CylinderDriveRecord` carry common cylinder
  dimensions/pressure/coils and a typed pneumatic/hydraulic control variant. The assembly bridge
  preserves unit conversion, hydraulic home coordinates and pneumatic stop response. The stale
  duplicate-drive diagnosis now says cylinder. Assembly format 12, scene artifact 40 and
  RobotModel 15 replace the old shapes; the hydraulic assembly and seven RobotModel fixtures
  are current. Hydraulic model coverage is 41 assertions, including current cylinder encoding
  and rejection of RobotModel formats 9–14. Component recipes round-trip both fluid kinds.
- R10 validation: CadKit and SheetMetalSmoke pass (8410 sheet assertions), ProjectKit 320,
  ManufacturingKit 54; all 87 MachineKit groups pass. The compile sweep builds 90/95 targets;
  its five existing failures are missing `TendingCell.TendingMissionChecks` in the standalone
  app test target, missing `WeldContactSelection` in mobile-welder and weld-stations, missing
  `CollisionFixture` in process planning and tool-capabilities. The workspace
  gate finishes in 436 s with the same five failing actions (Humankit/VisionKit native output
  contracts and their dependents, and the RobotKit MuJoCo posed-tool identity assertion).
  These are failed broader gates, not an all-pass result.
- R10 RobotKit restructure stages: native passes; the package-boundary check still rejects the
  existing core collisionkit dependency. Runtime passes 5524 world assertions, 178 CAD bridge
  assertions and all 19 native/device tests before the existing posed-tool identity assertion.
  Consumers stop at the existing missing VisionKit native output contract. The serial compile
  sweep above covers the compile stage; it uses one compiler after concurrent compilers reduced
  available memory. No failure caused by R10 remains.
- R10 app build passes and all 38 default project-source cases pass (31 other cases plus seven
  bending cases, run separately). Physical cell: 62.620 s, follow error 0.680 mm, released angle
  90.023 degrees, zero collisions; both regrip and centring table checks pass. P1–P5 programs
  remain unchanged. Regenerating the tending reach certificate through the full study changes
  only its fingerprint: every solved placement, path and margin is identical. Initial gate
  attempts exposed a nullable recipe-id test expression and the expected stale certificate;
  both are corrected and the final MachineKit/app runs pass. Evidence:
  `build/sm13r-r10-evidence/results.json` and adjacent logs. Local main now contains generic
  `AssemblyIntegrity` (`a21094223`), so R12/R6 no longer await its publication to local main;
  it has not yet been merged into this branch.

- SM13R R11 (2026-10-15): `BendDimensions.insideSetback` owns inner-sharp drawing and
  material-outside alignment math and its angle guard. `FlatPattern` publishes each bend's
  nominal fold guide alongside its clipped material intervals; `SheetChecks` uses that same
  guide, preserving whole-width relief checks and the grain-aligned frame.
- K-table and mechanical invariants have one owner: CadKit's `KFactorTable` and immutable
  `SheetMechanical`. They and `SheetDiagnosis` live in the source-only `cadkit-material`
  package (`cadkit/material`), with no ProjectKit or native dependencies. ProjectKit depends
  on that package and validates library inputs by constructing its types, so the main CadKit
  package can retain its ProjectKit dependency without a cycle. The material tests now require
  the named K-table/mechanical diagnoses. CadKit's direct compiler scripts and documented
  source roots include the new package. The wire records and saved formats are unchanged.
- The batch `GripCheck.checkCandidates` is the sole production grip-check API; all three
  single-grip forwarding methods are gone, and fixture checks unwrap batch outcomes.
  `ConvexPrism` no longer computes/stores SAT edge directions or exposes fixture-only face
  normals; it retains only the cap normal needed for inset. The independent skew-projection
  fixture derives its own axes from vertices. `ToolProfiles` drops unused local bindings
  while retaining face-index validation. The unused clamp-control mirror is gone; mode and
  actual component ports remain the interface.
- Six small data types now sit with their consumers: `Rip` in `Sheet`, `SheetCheckReport`
  in `SheetChecks`, `SheetBlankOrder` in `SheetBlank`, `SheetCheckMeasure` in `SheetFinding`,
  `PressStrokeCollisionResult` in `PressStrokeCollision`, and clamp mode in `ToolClamp`.
  `SheetBaseFeature` already stores `SheetMaterial`, and `ProcessBendRule` already delegates
  through `BendProcess`; those R11 requirements were verified without rewriting them.
- R11 verification: quick gate `sm13r-r11-cleanup` passes all five suites (8410 sheet
  assertions, ProjectKit 320, ManufacturingKit 54, all 87 MachineKit groups). P1–P5 programs
  and the existing tending reach certificate remain unchanged. The workspace gate finishes
  in 487 s with the same five failed actions as R10: Humankit/VisionKit native output
  contracts/dependents and the RobotKit MuJoCo posed-tool identity assertion. This remains
  a failed broader gate, not an all-pass result. The app builds and all 38 project-source
  cases pass (1623 s wall with two jobs). Physical cell results remain exactly 62.620 s,
  0.680 mm follow error, 90.023 degrees released and zero collisions; both table regrips pass.
  Evidence: `build/sm13r-r11-evidence/results.json` and adjacent gate/case logs.

- SM13R R12 (2026-10-15): rebased the sheet branch onto local main
  `fa9a50dd1607bcac66c5066214591f06189a5f90`, preserving the earlier merge-only
  topology ordering, atomic wrapper publication and version-independent reach fingerprint.
  The press is now one welded C-frame with a 1600 × 50 × 800 mm bed plate, guide pads,
  rear gauge beams, depth columns, curtain brackets and hydraulic platform. Named physical
  seats replace pose-derived mounts. The tank carries its pump, motor and valve, and the
  cabinet carries the supply and drives. Robot base/gearhead locating rings and wrist bushes
  close inherited support gaps; their CAD material and mass are included in dynamics.
  Reach500/850/900/1300 masses are 15.070816/21.577065/37.022049/37.359158 kg.
- R12 geometry changes: ram 1550 × 50 × 220 mm leaves the throat clear; X carriage starts
  at Y=250 mm behind the bed, with rails from Y=170 mm and forward-reaching lift arms.
  Depth rail/motor centres move outboard to X=640/730 mm to clear the gauge at interior X/R
  poses. Fingers retain their punch-line contact while gaining a raised nose and a real hinge
  bore. Frame/carriage CAD and authored collision pieces share their box descriptions; handling
  fixtures preserve those pieces rather than filling the throat with one convex hull.
  P1–P5 program times are 5.6993, 11.2631, 14.2631, 29.8663 and 22.0907 s.
  P4 changes from 38.6081 s: the new bed/ram/gauge clearances permit bends 1,2,4,3 with only
  the last reversed, replacing 2,1,4,3 with two reversed bends. Planner wall time under the
  concurrent gate is not directly comparable to the earlier isolated R9 measurements.
- R12 integrity uses generic `AssemblyIntegrity`, including a tested initial-pose option.
  Standalone variants check support, rest and service travel; controller/full-cell checks cover
  41 service states each, including interior X/R combinations, and seven installed-tool P1
  operating states each with the robot ready. Mechanical ram/cylinder stroke remains 100 mm.
  Independent full-travel combinations with installed tooling can crash the punch through the
  die or raised fingers into the holder; a negative check requires that crash to be rejected.
  Service sweeps therefore remove tooling, while installed operating strokes and the physical
  robot cycle are checked separately. No collision-pair exemptions or reduced travel were added.
- R12 validation (`build/sm13r-r12-evidence/`): CadKit, 8410 sheet assertions, ProjectKit 320,
  ManufacturingKit 54, all 89 MachineKit groups (three tending shards plus final 86-group shard),
  and the app build pass. All 38 project-source cases ran: 37 pass; `printer-cube-short` fails
  with MotionKit error -6 at op 23, line 455/layer 3, both on repeat and with R12 temporarily
  shelved and the baseline app rebuilt. This is an identified pre-existing failure, not an
  all-pass project-source gate. The workspace gate initially had six failed actions: the
  mirrored bracket identity issue is fixed and covered by the successful final MachineKit
  shard; the existing Humankit/VisionKit output contracts/dependents and RobotKit MuJoCo
  posed-tool identity assertion remain (five actions). Broader workspace is not all green.
- R12 physical cell: 61.600 s, 0.608839 mm follow error, released angle 1.571211392 rad
  (90.024°), zero collisions and 0.235896 rad minimum joint margin. The previous cycle was
  62.620 s/0.679927 mm; physical support, gauge and robot geometry changed. Regrip/centring
  checks remain 14.760/13.130 s, shifts 2.9937/2.9983 mm, zero collisions.
  Main's newly selected tending staging route initially reduced cutting utilisation to 73.9%.
  Earlier route proposals were recertified against current geometry, retaining current vise
  endpoints and repairing invalid paths. All 23 transfers and 17 closed-door routes certify;
  four physical parts take 284.690 s with 75.2% cutting utilisation (75% requirement unchanged).
  Earlier sheet baseline was 284.060 s/75.3%. No timing caps or acceptance tolerances changed.

- SM13R R6 (2026-10-15): `PressGeometry.of` discovers every geometric assembly member and
  places its local collision material through the assembly's compiled FK, including coupled rods,
  screws, nuts, depth-stop parts, motors and curtains. The hand-maintained fixed/ram/X/XR lists,
  `PressMemberMotion` and duplicate `PressMemberVolume` frame data are removed. Installed tool
  datums explicitly account for every punch/die segment; those members retain the analytic tool-row
  collision path. Extra members receive collision geometry automatically. Frame/carriage pieces
  still come from the same authored boxes as CAD. Exact FK poses and unchanged collision bodies
  are cached, preserving full coverage.
- R6 depth travel derives from its own joint limits and is supplied independently to collision
  evaluation. Stroke and grip checks hold the stop at the final program setting while the ram
  moves. `PressStationGeometry.ramTravel(depth)` owns contact-depth conversion, including the
  controller's clamping setting and simulated contact position. `PressBrake.OPEN_TOOL_GAP_MM`
  owns the assumed 80 mm gap, including holder height and approach transition. Independent
  reference geometry moves from the production API into `PressGeometryChecksFixture`.
- R6 verification: the app and full MachineKit test program build. Focused runtime checks pass
  all standalone press, registration, material/contact, grip and failure checks, P1–P5 planning,
  and measured follow (296 poses, 888 rotated poses, eight measured earlier bends). Collision
  coverage has 217 assertions, including automatic discovery of a new mated member, inherited
  X/R motion, a rotated assembly that reverses gauge motion, and independent depth travel.
  All seven affected project-source cases pass in 1203.5 s with two jobs: standalone press,
  sheet press, stock, handling, both controller cases and the full physical cell. The cell and
  both regrips reproduce every R12 engineering result exactly. Printed P1–P5 times, bend order,
  orientations, stations and grip choices also match R12 exactly.
- R6 planning wall time: isolated P4/P5 test groups, while the physical cell gate runs, take
  65.68/66.54 s. This is slower than R9's 21/27 s with the earlier partial collision membership.
  The measured cost is accepted here to include all hardware and its actual FK, rather than
  retain a smaller collision set to match that timing; further optimisation must preserve this
  coverage. Program times remain 29.8663/22.0907 s for P4/P5. R12's all-89-group MachineKit
  run and 37 passing project-source cases cover unchanged behaviour; R6 rebuilds the complete
  test program and reruns the affected checks. The pre-R12 printer timing failure and five
  existing broader workspace failures remain open; SM13R does not claim an all-pass workspace.
  Evidence: `build/sm13r-r6-evidence/results.json`, source snapshot, program comparison and logs.

- SM14 implementation in progress (2026-10-15): missions retain one native stock root through
  every bend, using measured earlier bend angles, per-bend gauge registration and supported
  outfeed placement. Table poses require a real contact polygon carrying the material centre
  of mass, clearance from the complete support, accessible grips and conditioned mounted-tool
  reach. Opposing horizontal grips cannot rely on an unclamped edge balance. Transfers move
  the released tool around the stationary stock; supported material retracts vertically.
  A press-clamp handoff releases the old seal, confirms a new seal while the press owns the
  stock, then resumes the bending operation through the wired controller.
- The P2–P4 draft cell uses one assumed tooling configuration: the gooseneck punch and a
  100 mm V12 die block, the original 200 mm mounted tool, 450 mm robot riser and 550 mm stand-off.
  The V12 groove/process and all reach, conditioning, registration and clearance limits are
  unchanged. Gauge routing lifts the actual R axis clear of the installed die before crossing
  it; below-zero registration remains bounded by physical joint stops. Stock poses and all
  press collision members derive from the assembled geometry.
- Latest-main integration: rebased onto `a61406111`, preserving the newer per-controller
  mission lists and screwdriver capabilities. Scene format v42 combines their typed records
  with bend transfers and predicted duration; integer identity/slot validation remains strict.
  Rebuilt native session, host and core tests pass; ProjectKit passes 398 assertions plus its
  independent wire suites. Supported-placement/assembly-integrity and backgauge route checks
  pass. The sequence regression verifies admission precedes handoff checking and a refused
  cheap transfer leaves alternate preceding grips available.
- SM14 acceptance remains open. A final-bend P4 witness at the taller die is not a complete
  program or physical cycle. The complete P2 program uses a supported pickup on another wall;
  the complete P3 program has now also been generated, while physical replays and a full P4
  program are still being checked. Earlier single-bend clamp
  and isolated table-transfer results do not establish current multi-bend acceptance.
- SM14 preview follow-up (2026-10-16): the current desktop code opens the immutable P2 artifact
  and starts its nine-step physical mission. The first transfer (`moveVia`, UI step 2) has an
  excessive runtime wait; a short native profile attributes roughly 42–48 % of sampled CPU time
  to CollisionKit. This does not establish a deadlock, real-time performance or the complete
  cause. The preview also shows `rebuild pending`, whose invalidation cause needs investigation.
  SM14a–f above now make real-time playback, explicit preparation/progress, responsive controls,
  full physical acceptance and a continuous mixed-part batch part of the remaining work.
- SM14 collision-query sub-step (2026-10-16): boolean motion-certificate queries use separate
  broadphase proxy boxes expanded by each body's own motion bound, rather than widening the
  entire world's search by twice the largest bound. Narrow-phase geometry, required margins,
  recent-blocker rechecks and ordered diagnostics remain unchanged. Proxy updates track pose
  and bound changes independently of ordinary queries. Native coal smoke, collision world,
  decomposition and loop/tree broadphase suites pass, including a new heterogeneous-bound
  regression alternating large, tiny and zero bounds and ordinary queries. The benchmark runs,
  but small-scene timings under concurrent load do not establish a consistent speedup. Full-cell
  replay profiling and the real-time contract remain open; no playback performance is claimed.
- SM14 physical-patch sub-step (2026-10-16): the P2 baseline represented its flat blank with
  259 physical patches, producing 1,036 active table contacts across 164 substeps per 10 ms
  tick. Flat bend strips now remain exact whole regions; the active strip is repartitioned
  before bending and released curves retain the same 0.05 mm geometric error bound. The root
  is retained throughout, and wall handles are preserved while the tool can still hold a seal
  during clamp handoff. Mass comes from the same developed material and all 164 substeps remain.
  The native probe now reports 69 world bodies instead of 323 and 20 initial table contacts.
  SheetSimulationChecks passes 867 assertions (including both materials, signed bend geometry,
  mass, seal handles, root identity, release and free rest); BendingStrokeTests passes ownership
  and measured-depth follow with maximum target disagreement 2.23e-16 m. Two stale fixture
  references left by the typed press-carrier conversion were repaired so these suites compile.
  On the same P2 artifact under concurrent workstation load, pickup completes at the same
  4.35 simulated seconds in 8.86 wall seconds, versus 69.08 wall seconds before the patch change.
  This is a diagnostic improvement, not real-time acceptance: transfer planning and complete
  cycle/batch performance remain unverified. Evidence is under `build/sm14-evidence/`, including
  `patch-checks.log`, `timeline-p2-inflated.log`, `timeline-p2-compact.log` and the physics-detail
  probes; those generated artifacts are ignored by Git.
- SM14 route timing diagnostics (2026-10-16): `PROCESS_PATH_PROFILE=1` now reports joint
  route-search iterations, nodes, edge checks, collision-check time and total time, separately
  from fly-by timing/certification and its resulting physical trajectory duration. This uses
  the existing Cartesian compiler profiling switch and does not change planning decisions.
  The planner suite passes all 310 assertions with profiling enabled, including narrow passages,
  interior-collision refusal, deterministic routes, timed validation and fly-by clearance.
  The compact P2 replay completed its first transfer initialization after a 151.89 s wall-time
  wait and reached 15.01 simulated seconds without a mission failure. Full stage attribution
  and the complete cycle are still pending; this is not real-time acceptance.
- SM14 trajectory enclosure prerequisite (2026-10-16): the profiled P2 transfer spends
  1.46 s on its direct first leg, 48.61 s searching the second leg (11 RRT iterations,
  128 edge checks), and 105.71 s certifying/timing the fly-by; the resulting motion is
  4.36 simulated seconds. TrajectoryKit now exposes a conservative closed-interval position
  enclosure using the validator's existing Bernstein bound, with reserves for polynomial
  translation and executor roundoff. It includes both sides of segment boundaries and refuses
  unrepresentable bounds. Both native trajectory/validation suites pass; interval checks cover
  interior peaks, quintic cancellation, point intervals, discontinuities and invalid inputs.
  The generated binding passes ABI audits on Linux, Windows and both macOS architectures.
  Applying the tighter bounds to fly-by certification and measuring the full cell remain next.
- SM14 fly-by certification sub-step (2026-10-16): the checker now covers actual trajectory
  polynomial enclosures instead of assuming every joint travels at its maximum permitted speed.
  Integer nanosecond windows cover the entire executor clock without gaps; actual midpoint
  checks, joint limits and subdivision depth remain, and unrepresentable enclosures retain the
  conservative speed-bound fallback. All 313 planner assertions pass, including adjacent executor
  ticks at a long epoch, narrow passages, dense independent clearance samples and continuity.
  In the initial full-cell comparison, P2 fly-by certification fell from 105.71 to 8.64 s with
  the same five waypoints and exactly the same 4.359800872 s motion. The final integer-clock
  version still needs the frozen-source full-cell regression. Local native-library copies in
  app, MotionKit and TrajectoryKit were updated atomically after discovering an older duplicate
  was selected first; the failed missing-symbol replay is not an acceptance result.
  Route search remains about 54 s and preparation/whole-cycle real-time acceptance is open.
- The older immutable P2 replay has now terminated with a diagnosed failure after its first
  bend: the transfer to the regrip table exhausts 5,000 RRT iterations; its direct midpoint
  collides between arm/joint2 and arm/joint4. This is not proof that no alternative transfer
  exists. The complete transit must be checked during planning, with another reachable branch,
  route or support placement selected when needed; endpoint/grip checks alone are insufficient.
  The updated compact-stock replay is running to establish its current behavior.
- SM14 route-query reuse (2026-10-16): RRT now uses the existing bounded exact-query cache
  for one immutable planning context, discarding it at every new plan. Nearby floating-point
  coordinates remain distinct, and no answers survive a later geometry/root/payload/policy
  change. The original uncached mode remains available for comparison. All 317 planner
  assertions pass, including an identical seeded cached/uncached route and clear/blocked/clear
  scene changes through the same planner instance. Full-cell timing with this change remains
  to be measured; this does not yet establish preparation reuse across steps or real-time playback.
- SM14 cache timing follow-up (2026-10-16): the current integer-clock/cached-query replay
  reaches 15.01 simulated seconds without a mission failure. The first transfer searches its
  second leg in 38.23 s (previously 53.83 s), certifies the fly-by in 8.56 s, and retains
  exactly the same 4.359800872 s trajectory and four-waypoint second-leg route. The total
  101.92 s wall time still fails real-time acceptance. The full physical replay is also slow
  during forming; a separate profile shows substantial MuJoCo mesh-support/GJK and contact
  solving work, so improving route search alone cannot establish a real-time cycle.
- SM14 tooling-bounded patches (2026-10-16): physical strip resolution now reserves the
  complete signed angle range permitted by the installed tooling's canonical depth inversion,
  rather than always reserving pi radians. The same 0.05 mm error bound, developed mass,
  physics timestep and full collision checking remain. The geometric-angle limit is exposed
  from ManufacturedSheetMotion, where it was already derived. Sheet physical checks pass
  937 assertions, including material conservation and the error guarantee at the narrower
  maximum travel; stroke ownership/follow checks pass with 2.23e-16 m target disagreement.
  Full-cell forming performance and multi-bend acceptance still require fresh replays.

- SM14 fresh replay and contact diagnosis (2026-10-16): the revised P2 support target
  uses elbow -2.095100481639662 rad instead of the equivalent +4.188084825539924 rad.
  Support checks pass and the current runtime compiles. The fresh full replay uses immutable
  `runtime-support-unwound.hl` and `p2-support-unwound.scene`, with hashes in
  `build/sm14-evidence/p2-support-unwound-run.json`; it has passed pickup and the first
  transfer and is still forming the first bend. The older compact replay was deliberately
  superseded after its first-bend checkpoint; no completion is claimed.
- An isolated native diagnostic built directly from current MuJoCo backend sources (no coarse
  collision-mask prototype) passes all 937 physical assertions and stroke ownership/follow
  checks. The stroke-only fixture reports 396 velocity degrees of freedom and 156 active
  contacts among the physical sheet bodies, including neighboring bend patches. This supports
  investigating artificial internal interfaces of the continuous material, but does not justify
  blanket sheet self-collision exclusions or establish full-cell throughput. Backend names and
  public generational handles are different identifiers and must not be joined by stripping
  generation bits. Logs: `patch-forming-details.log` and `stroke-profile-tests.log` under the
  evidence directory. Production native libraries and physics settings were unchanged.
- The older fourth MachineKit shard ended with exit 241 without a pass summary. It remains
  unverified and must be rerun; its earlier P4 progress line is not successful acceptance.
  A fresh P4 generator is running from the saved current planner (`plan-support-unwound.hl`).

- SM14 topology lifecycle prerequisite (2026-10-16): session contact exclusions are now
  permitted after the first tick only inside an explicit, unhosted world topology update.
  Ordinary sealed-session calls and hosted calls remain refused, and world ownership is still
  checked. Fresh native core and session tests pass; the new lifecycle test also verifies an
  excluded overlapping pair disappears while another overlapping pair remains, bad handles
  are rejected, and a foreign thread cannot change the policy. Existing host/session binaries
  pass against the isolated core. An older core test binary fails its obsolete joint descriptor
  setup; compiling current `sim_core.cpp` removes that failure. No sheet exclusions have been
  added by this prerequisite. Evidence: `build/sm14-evidence/sim-topology-exclusions*`.
- Fresh P2 completed its first bend at 54.41 simulated seconds; the revised table transfer
  remains under test. The fresh P4 generator ended with exit 241 after 10m36s. Earlyoom's
  journal explicitly records SIGTERM to its HL process (PID 2668049, resident 2599 MiB), so
  this is a resource-terminated run, not a planner failure. Reattempt P4 with controlled memory
  and concurrent load; do not count the run as a successful program or infer unreachable bends.

- SM14 internal bend interfaces (2026-10-16): physical bend patches retain their developed
  slice index. During a stroke topology update, only pairs in the same bend's same or adjacent
  slice are excluded: their tangent approximations meet inside one continuous material strip.
  Walls, other bends, non-neighboring slices and external geometry retain contact checks.
  Geometry, mass, patch error, timestep and measured driving/following are unchanged.
  All 943 physical assertions and stroke ownership/follow checks pass against the isolated
  topology-capable native core. In the diagnostic first stroke snapshot, active contacts fall
  from 156 to 4; in the die fixture they fall from 1168 to 1064 while all 1060 carrier/tool
  contacts (67 reported body pairs) remain. Three alternating whole-process stroke checks pass
  before and after; median wall time is 3.57 s versus 3.35 s under concurrent P2 load, including
  setup, so this is not a forming-throughput or real-time acceptance result.
  Evidence: `patch-interfaces-tests.log` and `stroke-interface-comparison.json`; the current
  full P2 replay uses the earlier physics build and cannot certify this change.

- SM14 P2 transfer result and route telemetry (2026-10-16): the fresh unwound transfer
  succeeds in 11 RRT iterations, 26 nodes and 125 edge attempts, reaching the table above pose
  at 59.11 simulated seconds and entering regrip. Its checks take 630.88 wall seconds: this
  is expensive certification with bent payload geometry, not an exhausted search budget.
  With `PROCESS_PATH_PROFILE=1`, RRT now emits phase transitions and throttled five-second
  progress (iterations, nodes, edge attempts, collision and total seconds) between check
  batches. Sampling, budgets and checking are unchanged; all 317 planner assertions pass.
  A single native check may still take longer than the reporting interval. This is worker-side
  diagnostic telemetry, not yet the editor's progress/cancellation flow.

- SM14 current P1 physical regression (2026-10-16): the complete current cell passes using
  the topology-capable native core and neighboring-bend-interface exclusions: 61.81 s simulated
  cycle, 90.06249 degrees released angle, 0.21607 mm maximum follow error, no unintended
  robot contacts, and 23.59% minimum joint margin. Prediction 60.60944 s differs by 1.94234%.
  `physical-p1-interfaces.log` and `p1-interfaces-run.json` record the immutable runtime/artifact.
  This is physical regression evidence, not desktop or real-time acceptance.
- The earlier unwound P2 full replay completes the table regrip at 72.25 simulated seconds,
  then correctly refuses the second transfer: tool bar to blank clearance is 2.62191 mm while
  runtime requires 5 mm. The preflight grip checks incorrectly give every tool/arm shape the
  smaller suction gap allowance. A draft correction applies that allowance only to components
  carrying a typed SuctionFacet, keeping the ordinary bar/arm margin; focused policy/support
  checks and fresh P2 generation are in progress. This failure is not repaired by disabling
  runtime collision checks or accepting the partial cycle.

- SM14 suction-margin policy follow-up (2026-10-16): a shared stock-clearance helper
  identifies contact members through SuctionFacet. Reach collision descriptions retain the
  ordinary 5 mm margin for the bar/arm and assign half the nominal suction gap only to the
  reference tool's typed cups. Focused native checks pass for both direct-world and described
  policy: a nominal-gap cup cannot hide a bar at 2.6 mm, while a bar at 10 mm passes. The
  complete support checks also pass. The companion early tool-grip filter remains in the
  SM14 feature draft, and fresh P2 generation/full replay must still validate grip selection.
  Evidence: `support-contact-policy-tests.log`.

- SM14 suction/handoff diagnosis (2026-10-16): the stricter P2 preflight generates the
  same artifact (SHA256 `786a5fbeb1da5a72ee566e10c66afaebf30aedce03bcfe656cbd9682b37bc76c`).
  A direct geometry probe gives the second grip 6.52988 mm nominal bar clearance and 6.50 mm
  with a small bend-angle perturbation; pickup depth alone does not explain the measured
  2.62191 mm post-regrip gap. Do not claim the stricter filter repairs that physical failure.
- An isolated suction probe reproduces a false seal on a tool-body side, more than 10 mm
  behind the intended contact face (`suction-side-tests.log`). Suction now accepts optional
  declared cup frames: contact normals must match the face within the existing seal tilt, and
  the contact must be within the existing reach of its plane. Seating uses that cup axis.
  The application adapter resolves typed cup connector frames (wiring remains in the SM14
  feature draft); primitive scripted tools retain their existing explicit no-frame mode.
- The current P1 clamp regression fails at 46.67 simulated seconds because the new seal
  is not confirmed. Native contact capture was still treating a formerly robot-carried root
  as internal after the shared session transferred it to the press. Capture now checks live
  carrier ownership before suppressing direct contacts or attributing payload loads. The
  focused new-seal-on-press-owned-root regression fails against the old native library and
  passes against the isolated corrected one; all 14 suction assertions and the freshly built
  native RobotKit SimKit suite pass. Evidence: `suction-contact-old-tests.log`,
  `suction-contact-live-tests.log`, `robot-live-carriers-tests.log`. Full clamp acceptance
  still requires a new replay with the corrected native runtime.
- Fresh P2 replay `physical-p2-suction-faces.log` is running from immutable hashed artifacts
  recorded in `p2-suction-faces-run.json`, with the cup-face adapter and bend-interface physics.
  It has completed the first bend and is checking the table transfer. It started before the
  corrected native contact-ownership library was installed, so it does not validate that fix.

- SM14 rigid co-motion certificates (2026-10-16): interval collision queries can now carry
  a caller-certified rigid partition, through the additive `ck_violation_sets_rigid` C API
  and optional RigidMotionCollisionWorld capability. The planner derives groups from the
  existing KinematicBodyPairs.rigidGroups model facts, mapping carried followers to their
  carrier. For two members in one fixed group, relative motion inflation is zero; their actual
  separation, object geometric inflation, pair rules and required margins are still queried.
  Other bodies, movable joints and unsupported backends keep independent motion bounds.
  An uncoupled diagnostic path remains available via certifyRigidMotion=false.
- All five isolated native collision programs pass, including the broadphase comparison and
  benchmark; the four-platform generated ABI audit passes. All 356 planner assertions pass.
  New checks independently sweep a rotating/translating small-gap pair, retain rejection for
  geometric error and real overlap, refuse invalid group arrays, prevent grouping a prismatic
  joint with its parent, and reject a foreign obstacle between otherwise clear endpoints.
  Evidence: `collision-rigid-groups/tests.json`, `collision-rigid-bindings.log`,
  `planner-rigid-tests.log`. Full-cell timing is not yet measured for this change.
- The cup-face P2 replay (before the corrected native ownership library) now fails safely
  during table pickup at 72.24 simulated seconds: no seal is confirmed. Its preceding transfer
  completes in 242.31 wall seconds with the same 11 iterations/125 edge attempts; this is not
  a controlled throughput comparison. Inspect face/contact diagnostics before another grip
  change. The corrected-native P1 clamp replay has completed its bend at 59.63 simulated
  seconds, including its previously failing new seal; outfeed/full acceptance remains running.

- SM14 full P4 program (2026-10-16): the current generator succeeds (exit 0) in 12m07s
  under the 3 GiB memory-high/4 GiB maximum scope. `scene-p4-rigid-current.log` contains
  the complete generated mission and `p4-first-complete.scene` preserves the artifact. This
  is a complete program, replacing the earlier final-bend-only witness; it is not physical
  or continuous-batch acceptance. The old native invalid-handle error did not recur in this run.
- Corrected-native P1 clamp acceptance now passes the full cycle: 65.90 simulated seconds,
  90.07975 degrees released angle, 0.21213 mm maximum follow error, no unintended contacts,
  23.59% minimum joint margin. Prediction 64.12333 s differs by 2.696%. Evidence:
  `physical-p1-clamp-suction-faces.log` and `p1-clamp-suction-faces-run.json`.
- The new rigid interval query is additionally checked against exhaustive loop/tree equality
  with zero, common and mixed rigid partitions; the native comparison passes. A carried
  follower's group mapping also has a direct interval test, bringing the planner suite to
  357 passing assertions. Evidence: `collision-rigid-followup-tests.log`,
  `planner-rigid-followup-tests.log`.

- SM14 handling-access prerequisite (2026-10-16): the existing polynomial-box trajectory
  certificate is now available to handling checks, with dimension/speed/depth validation.
  BendingReachClearance can check the immutable compiled plan's exact polynomial segments.
  Planner tests pass all 363 assertions, including clear endpoints with an obstructed interior,
  a complete clear detour, compiled-plan coefficient round-trip and invalid bound rejection.
  Evidence: `planner-handling-certificate-tests.log`. Draft support placement now rejects
  obstructed final pickup poses and checks complete generated handling curves against cell
  fixtures. This fixture certificate is separate from stock/grip checks; carried-stock path
  certification and a fresh complete physical P2 replay remain required. Program-generation
  experiments are not physical or real-time acceptance.

- SM14 support-access diagnosis (2026-10-16): strict endpoint checks reject the centred
  P2 pickup because the tool bar overlaps the stand column by 0.335 mm, against a 5 mm
  required margin. The first translated-placement search also rejects every candidate;
  interval diagnostics identify real cup-to-support-top clearances below 5 mm, rather
  than only an unresolved conservative bound. The certificate now reports the named pair
  and failing nanosecond interval; all 364 planner assertions pass, including that diagnostic.
  Evidence: `scene-p2-pickup-endpoint.log`, `support-access-diagnostic.log`,
  `planner-handling-diagnostic-tests.log`. Searching more of the existing support surface,
  full carried-stock path checks and complete physical replay remain open. No clearance
  requirement or fixture geometry was relaxed.

- SM14 transition-selection result (2026-10-16): the draft now runs a non-authoring full
  support-access check during grip-transition selection, caching by the formed state and
  complete held/next grip coordinates, faces and rotations. A failed table transfer can use
  the existing checked clamp fallback or another successor. Complete P2 generation passes
  with a different second grip (wall 2, x=18.31341463414634 mm, y=9 mm, face A, rotation pi/2).
  Its nine-step artifact `p2-support-selection.scene` has SHA256
  `2a04632ac00242cd592da48b25ec457e02f39a2898f6634737039e273928b983`.
  This run retains the stricter air margin and precedes the support working-contact policy
  below. Full physical replay is recorded separately in `p2-support-selection-physical-run.json`;
  generation alone does not establish execution acceptance.
- The new endpoint/continuous checker also exposed a policy mismatch: a cup holding thin
  stock intentionally comes closer to its support top than the 5 mm air margin. During that
  support's Cartesian handling stroke only, explicitly typed cups can use the existing
  0.5 mm working-contact margin against that named top. Bars, columns, other fixtures and
  ordinary transport retain 5 mm. Six isolated native cases pass: valid cup/top proximity,
  close bar rejection, close column rejection, sub-contact-margin rejection, real interference
  rejection and ordinary-air rejection. The canonical old grip also has a robot/support
  access witness with this policy (`support-working-contact.log`); physical acceptance remains
  required. The helper's focused evidence is `support-working-policy-tests.log`.

- SM14 current support-policy generation (2026-10-16): complete P2 and P3 generation
  succeeds with the compiled `plan-support-working-current.hl`. P2 uses an upward pickup
  at `regripTable/top`; its 6,890,471-byte immutable artifact has SHA256
  `e4113e383d86a5e88fead1494349165920d07efdc2fa72b7fc575a6eaf6af9db`.
  P3's 6,890,524-byte artifact has SHA256
  `c5311535045f25ed327d7150dadd8c47c0e344fbe95a457454af7f2d03a521a0`.
  Evidence: `p2-support-working-current-run.json`, `p3-support-working-run.json`.
  Full physical results are pending in the separately recorded replay logs.
- SM14 forming-worker experiment (2026-10-16): an isolated copy of the MuJoCo backend
  enables its existing worker pool, keeping production sources/library, timesteps, contact
  policy and response parameters unchanged. Native MuJoCo and session tests pass with zero
  and three configured workers. Four interleaved runs of the same physical stroke fixture
  take 2.312/2.295 s without workers and 2.287/2.427 s with three; all preserve the stroke
  ownership/follow assertions. No useful improvement is established, so the prototype is
  not promoted. This fixture and concurrent workspace load do not establish whole-cell
  throughput or desktop real-time acceptance. Evidence: `mujoco-workers/native-tests.json`,
  `mujoco-workers/stroke-benchmark.json` and the per-run logs.

- SM14 physical regrip checkpoint (2026-10-16): `physical-p2-support-selection.log`
  confirms the complete strict-margin regrip at 72.57 simulated seconds, retaining its new
  grasp into step 5 planning. The earlier false-side seal and blocked-centred-approach failures
  do not recur through this checkpoint. This is not complete P2 acceptance: the second bend,
  final placement, all physical limits and prediction comparison remain to be verified.
  Current-policy P2 and P3 full replays continue; current-policy P4 regeneration runs in its
  bounded memory scope. Their exact binaries/artifacts and process handles are recorded in
  `p2-support-working-physical-run.json`, `p3-support-working-run.json` and
  `p4-support-working-run.json`.

- SM14 common-ancestor motion certificates (2026-10-16): RelativeMotionReach derives
  per-DOF bounds on pair separation in the lowest common ancestor's frame. Shared rigid
  motion cancels; every descendant joint remains, including multi-source affine followers
  driven by a DOF also used above that ancestor. All 824 kinematics assertions pass, with
  451 explicit FK separation samples covering common rotation, prismatic motion and coupled
  followers. Evidence: `relative-reach-tests.log`.
- The additive `ck_violation_sets_relative` API accepts sparse caller-certified pair bounds.
  It uses the smaller of the relative bound and independent body sum; unlisted pairs keep
  their original bounds. The broadphase still encloses each complete independently moving
  body. Shape uncertainty, actual overlap, rules and margins remain checked. Existing APIs
  and ABI version remain unchanged. All five native collision programs and the portable
  four-platform ABI audit pass, including loop/tree agreement, set-major values, malformed
  input refusal, real overlap, geometric uncertainty and foreign-obstacle checks. Evidence:
  `collision-relative/tests.json`, `collision-relative-bindings.log`.
- CollisionPlannerSpace uses this optional capability with model-derived coefficients,
  retaining rigid-only and independent diagnostics and fallback backends. All 578 planner
  assertions pass; a conservatively clear common-motion edge takes one interval query versus
  1,101 with independent motion inflation, with the same result. Sparse CAD bindings now use
  the mapping's actual carrier ids; articulation declarations and packed poses omit absent
  model bodies consistently. A shapeless-root regression checks both a clear interval and
  actual descendant penetration. Evidence: `planner-relative-tests.log`. Full-cell timing,
  physical regressions and real-time desktop acceptance remain required.

- SM14 first cell observation with relative bounds (2026-10-16): commit `5add9ab0b`
  is installed by atomic library replacement; existing processes retain their older mapped
  inode. Fresh `runtime-relative.hl` replays the same current P2 artifact. Its first transfer's
  main route takes 3.89206 s versus 23.05990 s in the older run, with the same 11 iterations,
  128 edge checks and four route waypoints. The joined trajectory remains 4.359800872 s.
  Concurrent load is not controlled, so this is a diagnostic observation, not a performance
  acceptance run. Evidence: `relative-first-transfer-comparison.json`,
  `p2-relative-physical-run.json`, `physical-p2-relative.log`. The stricter alternative-program
  replay was deliberately ended after its successful regrip; it is not a full-cycle pass.
  The current-artifact baseline, new relative-checker replay, P3 replay and P4 generation
  remain active; physical completion and real-time preview acceptance remain open.

- SM14 press-return winding prerequisite (2026-10-16): the current P2 table pickup ends
  near +111 degrees on the base axis, while the next generated press target uses -134 degrees.
  A nearer +226-degree lift can preserve all endpoint geometry. KinematicPeriods checks every
  compiled joint, retaining fractional geared and translational affine followers; its full
  suite passes 844 assertions. BendingStrokeWinding chooses among legal lifts only when the
  complete sampled stroke retains its joint margin and wrist conditioning. Focused checks
  preserve every physical link pose, refuse a later sample crossing the limit, and refuse a
  singular later sample. Evidence: `kinematic-periods-tests.log`, `stroke-winding-tests.log`.
  Transfer collision certification remains required; the mission/predictor wiring is a draft.
- Fresh current-checker P2 replay reaches the second bend entry at 75.99 simulated seconds,
  then refuses lowering at 76.02 s because press readiness drops during the new program
  selection. The robot can still see the previous step's ready image. A configured-step wire
  acknowledgement and stale-ready regression are in progress; no fixed delay is substituted.
  Evidence: `physical-p2-relative.log`. P3 completes its regrip at 70.99 s and reaches the
  second bend, then its press runtime refuses a passive angular joint at +0.001060219 rad
  against upper limit 0 with 0.001 rad allowed overtravel. Identify that joint and correct the
  physical/control cause without widening its fault tolerance. Evidence:
  `physical-p3-support-working.log` (observed-limit diagnostic).
- Current-policy P4 regeneration was terminated by earlyoom at 04:55:03 local time, PID
  3077609, with 2,975 MiB RSS and global available memory at 9.36%. The session exits 241
  (the generator subprocess received SIGTERM). This is a resource termination, not a completed
  program or a planning refusal. New configured-step wiring will require fresh artifacts;
  regenerate after the protocol checks, with memory controlled.

- SM14 configured-step acknowledgement (2026-10-16): the press publishes its measured,
  configured program index on a typed analogue wire, with -1 as the unacknowledged safe
  value. The robot waits for that index to match its requested step before lowering; old
  ready/backgauge/top flags cannot acknowledge a newly selected bend. A matching index
  alone still cannot bypass the remaining readiness interlocks. Both cabinets derive the
  extra terminal from the shared channel declarations; old saved cell artifacts require
  regeneration with the new wire. The physical runner fixture, 126 press-interface assertions,
  and measured follow checks pass (0.07558 mm maximum deviation). Evidence:
  `ack-checks-tests.log`. Full physical P2 replay with newly generated wiring remains required.

- SM14 controlled registration stop (2026-10-16): `b79e45d13` discards queued creep
  through controlled robot abort once both fingers confirm, keeps declared hold outputs,
  and requests the press stroke only after the native session is idle, its trajectory queue
  is inactive and measured joint speeds meet the servo's rest threshold. A fresh follow
  session starts from the measured TCP. `71b5b798d` exposes the runner-owned stop phase
  so the full-cell verifier accepts STOPPING only there; fault codes and other safety stops
  still fail. The focused native runner fixture verifies queue draining, measured rest,
  hold retention and removal of the phase exemption after the stroke request; 126 press
  interface assertions and measured follow checks pass (0.07558 mm maximum deviation).
  Evidence: `registration-stop-owned-tests.log`, exit 0. The first P2/P3 attempts stopped
  at the verifier's former unconditional READY check; fresh immutable-runtime replays pass
  that checkpoint and reach 30 simulated seconds. Full-cycle results remain pending.
  Evidence: `p2-registration-owned-run.json`, `p3-registration-owned-run.json`,
  `registration-owned-replay-build.json`. Current P4 generation and normal/clamp P1
  artifact regeneration run in memory-limited scopes; these are not physical acceptance.

- SM14 native body-pair pruning (2026-10-16): the MuJoCo backend now mirrors its
  existing non-dynamic/non-dynamic contact rejection in aggregate body masks before
  geometry BVH traversal. Geom layers/masks, explicit contacts, proximity reporting,
  timestep, substeps and solver settings remain unchanged. Masks are refreshed after
  model construction and motion-type changes; held free bodies retain their ability
  to contact dynamic/static objects when released. Unmarked/flex models retain the
  normal policy. Both maintained native MuJoCo/session executables pass with the
  isolated candidate; a freshly compiled full MuJoCo test executable also passes
  against both normal and candidate libraries, including new non-default layer bits
  proving permitted contacts rest and disabled contacts fall through. The four-platform
  ABI audit passes. Diagnostic interleaved P2 runs advance 15.01 simulated seconds in
  47.90/46.68 s normally versus 41.38/43.27 s with body pruning (10.5% lower mean wall
  time). Concurrent cell replays/generation are uncontrolled: this is not a real-time
  acceptance benchmark, and does not cover full forming throughput. Evidence:
  `body-mask-comparison.json`, `mujoco-body-mask-regressions.json`,
  `mujoco-coarse-current-tests.json`, `mujoco-body-mask-abi.log`.

- SM14 current-controller P1 regression (2026-10-16): the fresh configured-step/winding
  artifact completes pickup, the new controlled registration stop, forming, withdrawal and
  supported outfeed; the full physical verifier exits 0. Cycle 61.86 simulated seconds,
  released angle 90.03236 degrees, maximum follow error 0.21585 mm, no unintended contacts,
  minimum joint-range margin 23.59%, predicted-time error 2.02%. Evidence:
  `physical-p1-registration-owned.log`, `p1-registration-owned-run.json`.
  This process retained the previous MuJoCo inode; a separate same-artifact P1 regression
  against the atomically installed body-mask candidate is running. P2/P3 complete their
  first bends and regrips and reach 80 simulated seconds in the second bend step; P1 clamp
  and P4 regeneration remain active. No complete multi-bend or real-time pass is claimed.

- SM14 current-controller clamp regression (2026-10-16): the normal-runtime fresh P1
  press-clamp handoff completes with verifier exit 0: 65.98 simulated seconds, 90.07881°
  released angle, 0.21276 mm maximum follow error, no unintended contacts, 23.59% minimum
  joint margin and 2.81% predicted-time error. Evidence:
  `physical-p1-clamp-registration-owned.log`, `p1-clamp-registration-owned-run.json`.
  Fresh P3 reaches 100 simulated seconds in its second bend without the prior finger-hinge
  overtravel fault at 92.48 s. Later bends, outfeed and complete P3 acceptance remain open.

- SM14 second-stroke diagnoses (2026-10-16): both current P2/P3 replays terminate
  with exit 1 after first-bend/regrip success. P2 at 104.53 simulated seconds reports
  measured depth -1.531137 mm below first contact -1.5 mm while the backgauge withdraws.
  `7623fe26b` keeps the physical sheet and shared follow target at flat contact while
  measured ram is above contact; no extrapolated negative forming stroke is evaluated.
  The native stroke fixture verifies settling 0.05 mm above contact, retained press
  ownership and matching position/rotation, then the complete forming/release checks pass
  (maximum follow disagreement 2.23e-16 m). Upper forming limits and finite-feedback
  validation remain unchanged. Evidence: `precontact-stroke-tests.log`, exit 0.
  P3 at 108.02 s fails with 66.34 mm follow error and large physical joint velocities;
  existing contact diagnostics lack other-side identity. A fresh immutable runtime adds
  contact kind, other robot/link, both shape pieces, carried-payload identity and active
  status, plus first observed release angle per bend. P2 corrected replay and P3 diagnostic
  replay are running; neither is accepted. Evidence: `p2-registration-owned-run.json`,
  `p3-registration-owned-run.json`, `runtime-precontact-build.json`.
- Installed body-pruning P1 regression completes with verifier exit 0 and physical results
  identical to the preceding normal-library run: 61.86 s, 90.03236 degrees, 0.21585 mm
  maximum follow error, zero unintended contacts and 23.59% margin. Evidence:
  `physical-p1-body-mask.log`, `p1-body-mask-run.json`.
- A short headless probe through SimulationBuildJob, installPrepared, background playback
  and pause prepares P1 in 1.54 s, keeps pending=false after installation/playback/pause,
  observes maximum UI-side pump call 0.194 ms and pause 44.74 ms over five wall seconds.
  This does not reproduce the original desktop rebuild label and does not measure rendering,
  input p95, long route planning, full-cycle throughput or real-time acceptance. Evidence:
  `prepared-preview-probe.log`, `prepared-preview-probe-run.json`.

- SM14 moved-stock patch placement (2026-10-16): a targeted native regression moves
  and rotates a blank away from its creation frame, then starts a stroke. Before the fix,
  the first new bend patch is 2.82905 m from the stock before physics; the carrier would
  interpolate that displacement through the cell in one tick. `decd73fbf` creates free
  stroke patches relative to the measured root. Rigid children retain creation-frame
  offsets because fixed-joint rest frames derive from them. The regression now passes,
  checking every new strip's position and rotation before physics, flat material after
  the first tick, rigid offsets after release and physics, and original placement after
  session/stock reset. Existing full forming/release and shared-follow checks also pass
  (maximum discrepancy 2.23e-16 m). Evidence: `moved-patch-regression.json`,
  `moved-patch-before-tests.log` (exit 1), `moved-patch-after-tests.log` (exit 0).
  Fresh immutable-runtime P2/P3 replays run alongside the earlier diagnostic cases;
  this proves the patch defect and its focused correction, not complete cell acceptance
  or yet the complete explanation of P3's contact impulse. Evidence:
  `runtime-moved-patches-build.json`, `p2-moved-patches-run.json`,
  `p3-moved-patches-run.json`. Current P4 generation remains active with continuing
  support certificates; it has not produced a new accepted artifact.

- SM14 P3 physical acceptance (2026-10-16): current moved-patch runtime completes all
  nine mission steps with verifier exit 0. Cycle 128.07 simulated seconds; released bends
  +90.01304° and -90.05265°; maximum follow error 0.29876 mm; zero unintended contacts;
  minimum joint-range margin 22.10%; predicted-time error 0.626%. Supported outfeed and
  one-stock-root checks pass. Evidence: `physical-p3-moved-patches.log`,
  `p3-moved-patches-run.json`. This is individual physical evidence, not real-time or batch
  acceptance. Current P2 reaches outfeed in 120.93 s but fails on 554 unintended robot
  contacts beginning at 113.18 s after second release; later final acceptance checks are
  unverified. The previous pre-contact-only runtime similarly ends with 568 contact samples.
  A fresh diagnostic names the other link/pieces and records actual joint positions and
  press state at the first contact. Evidence: `p2-moved-patches-run.json`,
  `p2-precontact-run.json`, `p2-contact-pairs-run.json`.
- SM14 desktop transport handoff (2026-10-16): a phase-triggered P2 probe confirms
  synchronous Pause blocks the UI-side call for 5.50 s during moveVia planning. `b11abcc93`
  adds requestPause: the UI acknowledges immediately, displays Pausing, polls completion
  without waiting, and performs Reset/Stop callbacks only after native ownership returns.
  The worker completes its current tick and checks the stop request before another tick;
  synchronous internal teardown remains available. Emergency stop retains availability.
  Separate phase-triggered pause/reset/clear probes exit 0, verify one callback, a stopped
  clock and subsequent UI-owner stepping/reset/world retirement. Requests take 1–2 us;
  native planning completion still takes about 5.1–5.4 s. Pause/reset pump maxima are
  0.137/7.50 ms, while final clear disposal takes 400 ms in one pump and remains to improve.
  The focused project-source gate passes with edits frozen: typed screwdriver fixture
  migration `7c9f07b39` passes 122/108/52 check groups on both backends; tending-interactive
  passes real command/lifecycle checks, presents 1,138 preparation layout frames, records
  a 16.63 ms slowest preparation frame and a 0.00787 ms pause request. This does not
  establish full rendered-cycle FPS, p95, 1× physics or prepared-route reuse. Evidence:
  `prepared-preview-phase-pause.log`, `prepared-preview-async-actions.json`,
  `preview-async-project-source-tests.log` (exit 0), `preview-async-gate-run.json`.

- SM14 opening-clearance checkpoint (2026-10-16): the named P2 replay identifies
  arm/link6 against press/rodLeft during Opening at 113.18 s and 75.014 mm ram travel.
  The new sampled opening preflight rejects the previously closing-safe trapped P2 grip
  and retains the P3 release grip; the native fixed-root released-state/follow check
  passes. Full P2 regeneration/replay and continuous opening/path certification remain
  required. This is focused regression evidence, not a complete physical or real-time pass.

- SM14 isolated opening-guard verification (2026-10-16): the guard also passes with
  the pre-existing per-branch checker, independently of the draft batched-world traversal
  refactor (`opening-isolated-tests.log`, exit 0). Released joint samples are retained
  separately for winding-limit checks; ordinary closing samples keep their existing
  length and meaning. P2 regeneration with the new guard terminates with NoSequence:
  the old colliding grip is no longer admitted, and no replacement is yet checked.
  A diagnostic search retains the robot-specific witnesses omitted by the bounded
  public failure list; identify a feasible grip/setup or a certified opening retreat
  without weakening the collision margins. Evidence: `p2-opening-generator-run.json`,
  `scene-p2-opening-guard.log`, `p2-opening-search-run.json`. P4 generation
  finished successfully and its saved artifact is now in physical replay; opening
  checks and full-cycle results remain pending. The maintained opening regression is
  wired into the draft MachineKit suite and will land with its multi-bend fixture foundation.

- SM14 current execution (2026-10-16): committed fixed-root release preflight as
  `a098eaf8f` and sampled return-travel guard as `1291fd536`. Native release/follow,
  batched guard and isolated per-branch guard checks all terminate with exit 0. P4
  physical replay and final moved-patch P1 regression are active, with immutable
  runtimes; neither is accepted until its verifier finishes. P2 remains a planning
  failure under the stronger opening policy, with a separate witness diagnostic active.

- SM14 prepared-preview stock ownership (2026-10-16): a new public native regression
  fails before the fix with "Installing the background scene must retain its physical
  stock". `installPrepared` now transfers `sheetStocks` and clears the donor's list.
  The same regression then passes stock/native-root identity across installation,
  stepping and reset, and retirement on clear. It also runs from the maintained
  bending-cell test entry; its standalone manifest is
  `app/haxeon.bending-prepared-stock-tests.json`. Stock disposal batches joint removal,
  carrier release and body deletion into one topology update; the native full-stroke,
  moved-stock, release/follow and disposal regression passes (2.23e-16 m maximum follow
  discrepancy). Evidence: `prepared-stock-red-tests.log` (exit 1),
  `prepared-stock-after-tests.log` (exit 0),
  `stroke-batched-retirement-fixed-tests.log` (exit 0). The earlier clear probe still
  measures 420 ms in one UI pump; no responsiveness or real-time acceptance is claimed.
- P2 opening diagnosis: the complete diagnostic finishes with NoSequence and retains
  36 robot-reach witnesses, 12 including the tool bridge losing the 5 mm rising-punch
  margin. A geometry-only sampled probe of immediate straight withdrawal at the existing
  0.1 m/s limit also fails (66 violating samples versus 51 while holding still). It does
  not certify carried-stock geometry, dynamics or another retreat policy. Preserve the
  guard and find a checked replacement. Evidence: `opening-search-tests.log`,
  `opening-retreat-tests.log`. P4 has physically completed its first bend and first
  table regrip; its later steps remain in progress.

- SM14 streamed braking limit correction (2026-10-16): native ServoSession tests
  reproduce RK_ERROR_LIMIT during braking when a declared rest threshold permits
  snapping the residual to zero beyond the per-period acceleration bound. The
  streamed controller now snaps only if zero is reachable within that bound and
  marks the final segment at rest only with exact zero velocities. Otherwise it
  queues the small residual and brakes it in a subsequent segment. The maintained
  servo-plan test covers 0.001 and 0.05 rad/s thresholds alongside the ordinary
  runtime and virtual-device trials. Before: `servo-brake-coarse-before-tests.log`
  exits 1 at native submitPlan. After: `servo-brake-after-tests.log` exits 0 for
  all plan trials and ordinary velocity servo checks. No runtime limit is relaxed.
  P1's last accepted joint-6 velocity (0.02006384 rad/s) is just above its
  0.01998 rad/s per-period braking allowance, consistent with this defect; rerun
  the same saved scene on a fresh runtime to establish the physical outcome.

- SM14 worker-owned sheet presentation (2026-10-16): extending the public prepared-stock
  regression to background Play/Pause exposes a native wrong-thread read (status -7).
  The physics owner now captures complete sheet mesh frames alongside the existing
  pose/sensor snapshot; the UI uploads only that captured data. Captures share unchanged
  immutable mesh buffers and never modify prior frames. The renderer compares buffers
  against its own last presentation, so skipping worker frames cannot lose a patch update.
  When patch count changes, all remaining patches are re-uploaded because the viewport
  replaces its part nodes. No physics shapes, timestep or collision policy change.
  `prepared-stock-background-before-tests.log` exits 1 on the wrong-thread read;
  `prepared-stock-snapshot-progress-tests.log` exits 0, including actual background
  physics progress, pause, archived-frame stability, patch-count shrink/restore and
  runtime-mesh retirement. The standalone test also passes from the normal project source
  with source edits frozen (`prepared-stock-from-source-tests.log`, exit 0), generating
  the current P1 program rather than relying on the saved replay artifact. This remains
  headless lifecycle/presentation evidence; rendered full-cycle FPS, latency and 1×
  throughput are unverified. P1 and clamp physical replays both pass after `82f160194`;
  P4 remains active after two bends and two table regrips.

- SM14 rotated-prism clipping correction (2026-10-16): probing non-cardinal P2 grips
  exposes `sheet.invalid-outline` from a clipped edge shorter than the outline's
  representable line length. A maintained skew-prism regression also proves the old
  fixed-area hull turn tolerance can remove a real tiny corner. Projection now retains
  positive hull turns and merges unrepresentable bevels outwards using neighboring
  supporting lines, checking enclosure; ill-conditioned intersections use a containing
  box rather than declaring the material absent. Collision margins are unchanged.
  All 1,870 press-contact assertions pass, including containment of the clipped corners.
  P1-P5 sequence checks pass. A controlled build using the old source first reproduces
  the regression, then emits exactly the same five reference programs and timing rows
  as the corrected build. Evidence: `short-bevel-before-tests.log` (exit 1),
  `short-bevel-enclosure-tests.log`, `short-bevel-controlled-baseline-tests.log`,
  `short-bevel-sequences-tests.log` and `short-bevel-verification.json` (all verified).
- P2 candidate investigation remains negative: 600 diagonal grips and 1,200 shallow-angle
  grips at its second setup now complete their geometry checks, but none passes the full
  stroke/opening policy. Fourteen shallow-angle candidates include opening rejections.
  The production candidate set is unchanged. Evidence: `diagonal-grip-fixed-tests.log`,
  `shallow-grip-tests.log`. P4's physical run terminates at its final transfer after
  three released bends (+90.03532°, -90.02534°, -90.00181°) and three regrips. A short
  profile at that transfer is dominated by CollisionKit pair traversal/margin lookup;
  it does not establish a deadlock or justify a larger search budget. Evidence:
  `p4-third-regrip-transfer-perf-report.txt`. An offline return-via-ready check is in
  progress and does not yet certify the carried-stock route or final bend.

- SM14 extraction-hold controller groundwork (2026-10-16): a return-mode input is
  latched on the open request. After measured unloading it enters AwaitingExtraction
  with neutral valves, no press ownership and no invented top acknowledgement. A fresh
  robot-clearance edge after the hold acknowledgement resumes Opening. Dropping the
  mode flag alone and stale/early clearance cannot resume the ram; a late unlatched
  mode change is refused. Safety, vacuum/hold, unloading, configured program and depth
  stop interlocks remain active. ExtractionTimeout has stable alarm code 21; existing
  codes and five-bit width are retained. The default full-open behavior remains the
  default input value. This change is not wired to cell missions yet.
  The desired hold fails before implementation (`extraction-interface-before-tests.log`).
  Current interface checks pass 233 assertions; a controlled build containing only these
  owned changes passes 219 assertions independently of the staged clamp-resume draft.
  The existing native wire fixture and streamed follow pass with 0.07558 mm maximum
  deviation. Evidence: `extraction-latched-mode-tests.log`,
  `extraction-latched-isolated-tests.log`, `extraction-latched-default-wire-tests.log`,
  `extraction-interface-verification.json` (all exit 0).
- The P4 final-grip check using measured previous angles rejects the current opening
  policy despite the nominal equivalent-winding route candidate. Taller-die probes at
  110 and 115 mm yield no accepted P2 grips; 125 mm exceeds the press's tool-stack space
  for the upper clamp. No tooling default or collision margin was changed. Evidence:
  `p4-stroke-checks-tests.log`, `raised-die-110-tests.log`,
  `raised-die-115-tests.log`, `raised-die-125-tests.log`.

- SM14 normal desktop preview baseline (2026-10-16): diagnostic captures now report
  actual rendered callbacks, simulation progress, elapsed wall time, playback ratio,
  per-window frame frequency and maximum callback gap independently. The first callback
  establishes the baseline rather than counting an extra interval. Instrumentation is
  enabled only by the existing desktop capture option; it does not change physics or
  ordinary preview pacing. A fresh compiler-only desktop build and three actual rendered
  P1 captures complete successfully, including a final build/run of the counter correction.
  A 30 s background-playback probe advances 11.03 simulated seconds (0.3676x), with about
  seven seconds stopped at the first transfer; pause completes in 48.3 ms in that run.
  The 30 s desktop capture reports 10.74 simulated seconds over its last 29.00 s sample
  (0.3704x). Median render duration is 10.99 ms (p95 19.35 ms), but median frame-start gap
  is 2.000 s. A focused-window repeat retains a 1.984 s median gap, so simply activating
  the window does not resolve delivery. The existing frame-request integration test from
  the actual vendored NativeKit also fails against the installed app library, before any
  cell/robot model is loaded. An instrumented copy of the equivalent test fails waiting
  for its first callback. Investigate native GTK frame delivery independently of route
  preparation and physics throughput; this evidence does not yet identify the root cause.
  Concurrent heavy jobs make these diagnostic baselines rather than controlled-load
  acceptance. Full-cycle 1x, 30 FPS and operator response p95 remain unverified.
  Evidence: `preview-p1-pacing-tests.log`, `preview-p1-desktop-capture/`,
  `preview-p1-visible-capture/`, `preview-p1-trace-final-capture/`,
  `gtk-vendor-request-frame-current-tests.log`, `preview-p1-baseline-verification.json`.

- SM14 display-power diagnosis and physics experiment (2026-10-16): the physical
  X11 monitor was DPMS Off during the earlier two-second callback-gap captures.
  Plain GTK reproduces the issue (two rendered frames in three seconds), while the
  existing native frame-request test passes on a virtual display. Waking the physical
  monitor with `xset dpms force on`, without changing automatic power settings, makes
  that same native test pass. The unchanged desktop preview then renders near 30-45 FPS;
  the virtual-display preview reaches about 60 FPS. No GTK scheduling bypass or NativeKit
  patch is justified by the powered-off-display result. Record monitor power state in
  future reference-workstation benchmarks.

  A 240 s awake-display P1 capture terminates normally but remains in its bend step:
  the last sample advances 47.89 simulated seconds over 239.06 wall seconds (0.2003x).
  Rendering and physics progress must remain separate acceptance checks. A forming-phase
  profile shows repeated collision work under actuator input calculation and `mj_step`.
  An isolated split-step candidate retains the initial contact-force solve used by flow
  sources, excludes RK4/plugin/callback cases and leaves integration timesteps unchanged.
  Both freshly built native suites pass for reference and candidate; 11,557 observed
  body/joint states match exactly. The existing wired follow also passes with unchanged
  0.07557753245 mm maximum deviation. However, the moving-base fixture regresses from
  1.57/1.73 s reference to 1.96/2.47 s candidate under the current load. The candidate
  stays isolated and is not installed or adopted. Resolve the measured forming/physics
  bottleneck with a representative comparison before making a production optimization.
  The obsolete prebuilt native test binary initially rejects the current joint structure
  on both variants; fresh builds using the current headers pass, so that old-binary failure
  is not a candidate regression. Evidence: `preview-display-power-verification.json`,
  `preview-p1-awake-full-capture/`, `preview-p1-forming-perf-report.txt`,
  `mujoco-split-fresh-native-verification.json`, `mujoco-split-state-verification.json`,
  `mujoco-split-driven-benchmark-verification.json`.

- SM14 exact native boxes (2026-10-16): a convex hull is represented by MuJoCo's
  box primitive only when all eight bounding corners exist and its center/half extents
  reconstruct the input bounds exactly. Interior/duplicate vertices are harmless;
  a single-ULP clipped corner remains a mesh. The box center is composed with the
  compound part's rotation and offset. Native tests cover that placement and the
  clipped-corner guard; both native suites and the prepared-stock desktop lifecycle pass.
  Comparing 11,558 recorded body/joint observations leaves joint values identical;
  the largest body-state component difference is 1.283e-10. The wired follow check
  retains 0.07557753245 mm maximum deviation. No collision margin, policy, integration
  timestep or controller setting changes; the failed split-step experiment stays out.

  The complete P1 physical verifier passes on the same saved artifact/runtime:
  61.92 s cycle, 90.01435 degrees released, 0.21583 mm maximum follow error,
  zero unintended contacts, 23.58965% minimum joint margin and 2.11654% prediction error.
  Root identity and supported outfeed checks pass. Before this representation change,
  that replay recorded 61.90 s, 90.01746 degrees and 0.21664 mm follow error. Intended
  material-contact samples change from 1,347 to 1,194 with the primitive's contact
  calculation; unintended contacts remain zero and contact reporting is retained.

  Similar initial-forming samples show median native tick cost falling from 220.29 ms
  (39 samples) to 166.39 ms (30 samples), under uncontrolled concurrent load. Both run
  164 substeps per 10 ms controller tick, with 121 bodies, 528 geoms and 412 native
  velocity coordinates after the stock partitions. These diagnostics explain the large
  forming cost but do not establish 1x throughput: tick time is still far too high.
  Further physics work, route preparation, affected clamp/multi-bend reruns and the
  controlled desktop acceptance remain open. The verified library is installed atomically.
  Evidence: `mujoco-exact-box-verification.json`, `physical-p1-native-boxes-tests.log`,
  `mujoco-boxes-final-native-verification.json`, `mujoco-boxes-final-state-verification.json`,
  `mujoco-boxes-wired-follow-tests.log`, `mujoco-boxes-prepared-stock-tests.log`.

- SM14 actuator-boundary step reuse (2026-10-16): after prescribed carrier motion
  makes derived state stale, supported Euler/implicit steps compute position/velocity
  and collision state once before selecting actuator inputs, then finish with `mj_step2`.
  The initial force solve remains because pressure-limited flow sources read its contact
  loads. RK4, plugins and control/passive/sensor callbacks retain the original path.
  Every integration substep and collision configuration is retained; only recalculation
  of the unchanged configuration after choosing its actuator input is removed.

  A new regression carries a remote part while the pressure source moves a real contact
  load, stalls against its force ceiling and closes its valve. Both native suites pass.
  Reference and final candidate record 11,562 identical body/joint observations. The wired
  follow retains 0.07557753245 mm maximum deviation. The full P1 replay passes with all
  four engineering summary rows identical to the box-only run: 61.92 s, 90.01435 degrees,
  0.21583 mm follow, zero unintended contacts and 1,194 intended material-contact samples.
  The prepared-stock background presentation/lifecycle regression also passes after atomic
  installation of the final library.

  The earlier moving-base wall-time trial did not establish a representative benefit.
  New diagnostics count actual fast-path use, and a matched 64-carried-body fixture at
  the cell's 164 substeps uses 9.02/9.98 reference CPU seconds versus 6.76/5.92 candidate
  CPU seconds on the same pinned core (about 33% lower mean CPU time). Two-substep and
  free-drive fixtures show smaller gains, so this is a scoped native improvement, not
  evidence of 1x cell playback. Other jobs remain active and full controlled desktop
  acceptance is still open. No failed experiment's timing is presented as a passing gate.
  Evidence: `mujoco-step-reuse-verification.json`, `mujoco-cache-final-native-verification.json`,
  `mujoco-cache-final-state-verification.json`, `mujoco-carried-164-benchmark-verification.json`,
  `physical-p1-cache-split-tests.log`, `mujoco-cache-split-wired-tests.log`,
  `mujoco-cache-prepared-stock-tests.log`.

- SM14 measured extraction-readiness guard (2026-10-16): a new pure-controller
  regression proves the earlier hold logic could resume on fresh clearance while
  residual ram motion was still reported. The input now explicitly supplies measured
  standstill (default false when omitted). The output acknowledges extraction only
  during an unloaded, stationary neutral hold. Clearance must rise after that readiness
  was published; an early/maintained signal or one arriving on the first standstill
  scan cannot resume opening. Early clearance also cannot excuse lost robot ownership.
  Motion after acknowledged hold trips ExtractionHoldLost (wire code 22); existing
  codes 0-21 and five-bit width are preserved. The extraction watchdog remains active
  while waiting for standstill, and the real top switch still completes opening.

  The desired moving-ram case fails before the controller fix. HEAD plus this owned
  change passes 291 assertions independently of the staged clamp-resume draft. The
  combined interface/default native wire run passes 305 interface assertions plus
  streamed follow at unchanged 0.07557753245 mm maximum deviation. This is controller
  contract groundwork, not a wired physical extraction pass: the host must still
  supply measured standstill, publish the ready signal through the cabinets, carry
  an authored per-step return mode, and prove stopping travel and the full exit route
  before the planner can admit P2/P4. Evidence: `extraction-standstill-verification.json`,
  `extraction-standstill-before-tests.log`, `extraction-standstill-isolated-tests.log`,
  `extraction-standstill-wire-tests.log`.

- SM14 desktop checkpoint after step reuse (2026-10-16): with the monitor awake,
  the 180 s partial normal desktop run advances 50.96 simulated seconds over its
  last 179.99 s sample (0.2831x) and renders about 30 frames/s; it remains in the bend
  step. The forming profile still contains substantial native collision/BVH work.
  No real-time or full-cycle desktop pass is claimed. Continue throughput work
  alongside the measured extraction/wiring work, with controlled-load acceptance
  and the continuous batch still required. Evidence:
  `preview-step-reuse-baseline-verification.json`, `preview-p1-step-reuse-capture/`,
  `preview-p1-step-reuse-forming-perf-report.txt`.

- SM14 wired extraction capability (2026-10-16): optional per-step decompression hold
  and explicitly declared measured standstill limits round-trip through the scene codec.
  New cabinets wire extraction readiness; legacy programs omit the capability and keep
  ordinary full opening. The host requires fresh measured sequence/time, neutral valves,
  speed below the configured band and a stable position dwell before readiness. Unit
  checks cover replay, time regression, drift, motion and reset (25 assertions).
  ProjectKit passes 404 assertions in the feature worktree. Native empty and physical-sheet
  extraction fixtures pass through both cabinets, including stale-clear rejection,
  fresh-clear resume, springback, normal return timing and fault/reset. The standard
  project-source registry now includes `press-extraction` and `sheet-extraction`; both
  pass. Loaded opening travel is 0.510025 mm, measured hold 0.16 s. Ordinary full opening
  and the saved legacy P1 complete cycle pass (61.92 simulated seconds).
  Isolation limit: unchanged HEAD ProjectKit already fails on missing `analogChannels`
  in a fixture; supplying current fixture records exposes a missing `decodeWeld` helper.
  The extraction-only codec probe reproduces the initial baseline failure. Working-tree
  results do not claim a complete isolated application or workspace gate pass.
  A scripted holding request is not a robot extraction certificate. Generated bend
  programs still use ordinary opening: stopping-window bounds, complete carried-sheet
  exit certification and production runner sequencing remain required before P2/P4
  hold policies are admitted. Real-time preview acceptance remains open. Evidence:
  `extraction-wiring-verification.json`, `extraction-wire-project-source-tests.log`,
  `extraction-host-sheet-tests.log`, `extraction-host-full-open-tests.log`,
  `extraction-host-legacy-tests.log`.

- SM14 extraction stopping-envelope prerequisite (2026-10-16): native tests now
  exercise pressure-saturated neutral braking with known translational inertia and
  adverse body acceleration, at 70 mm/s, one/two 10 ms scan delays, one/four physics
  substeps, 100/1000 kg and Euler/implicit-fast integration (16 cases). All stay
  within `v*delay + v²/(2*a_min) + v*substep`, where this fixture's verified minimum
  net deceleration is `forceCeiling/mass - adverseAcceleration = 0.5 m/s²`.
  Observed total travel is 5.25–6.2125 mm. This is a counterexample to treating
  neutral flow as an unconditional one-substep stop; pressure limits still apply.
  The complete native MuJoCo test executable passes. No backend law or cell
  settings changed. Before hold admission, establish the assembled press's
  inertia/load/braking-force envelope, reject nonpositive available deceleration,
  include cabinet transport and measurement uncertainty, and compare the resulting
  bound with continuously certified grip/stock opening clearance. The earlier
  0.510025 mm cell observation does not substitute for that bound. Evidence:
  `mujoco-neutral-stop-tests.log`, `mujoco-neutral-stop-verification.json`.

- SM14 assembled braking facts (2026-10-16): `PressRamBraking` derives moving
  mass, neutral cylinder force and return speed from the model used to build the
  runtime. It accepts only fixed-base, parallel root sliders, rigid unit coupling
  trees, rigid carried subtrees and one hydraulic cylinder per slider on a shared
  valve. It rejects unsupported topology, unknown mass/force and nonpositive net
  braking. Its conditional travel calculation takes explicit upper bounds for
  opening speed, signal delay, physics interval, gravity, adverse contact force
  and position uncertainty. Cylinder force is already SI; the assembly-to-SI
  transmission ratio must not multiply it. The reference cell yields 175.332997 kg,
  392266 N and 70 mm/s. Twenty unit assertions pass, including unit conversion,
  fixed tooling inertia, cycles, compliance, missing drives and force exhaustion.
  The fresh assembled controller check passes 31 assertions; the saved P1 artifact
  independently produces the same braking facts. Tests are registered in MachineKit.
  These are nominal rigid-model facts, not a bound on backend constraint softness
  or future material contact. No extraction policy is admitted by this change.
  Establish those uncertainties, validate transport/speed bounds and continuously
  certify the complete carried sheet's safe exit before enabling P2/P4 holds.
  Real-time preview and all later plan stages remain open. Evidence:
  `ram-braking-verification.json`, `ram-facts-tests.log`,
  `press-ram-assembly-facts.json`.

- SM14 complete carried-sheet clearance (2026-10-16): handling pose selection now
  checks the supplied complete folded stock against cell fixtures, as well as the
  mounted arm/tool. The stock's reference is attached at each converged IK branch;
  fixture-held stock retains the existing released-tool semantics. The new carried
  clearance mode binds every stock piece to the tool carrier with no inherited
  structural overlap exemptions and preserves the typed cup margin and normal
  5 mm air margins. It supports continuous joint-line and compiled-motion checking.
  Ten focused native assertions pass: clear endpoints with a non-root wall collision
  between them are rejected; the same path certifies without the obstacle; checking
  only the root misses it; pose selection rejects reachable tool targets with a
  sheet/fixture overlap; and an empty material decomposition is refused.
  Fresh P1 and P3 generation pass with byte-identical mission records to their
  previous programs. The regenerated P1 complete physical replay passes unchanged:
  61.92 simulated seconds, 90.014352 degrees, 0.215830 mm follow, zero unintended
  robot contacts, 23.58965 percent joint margin and 2.11654 percent timing error.
  Its 1194 carried-material contact samples remain separately reported, not proved
  harmless by the robot-contact count. A current P3 physical replay is running.
  No P2/P4 hold is enabled: stopping/contact/constraint bounds, actual ram/backgauge
  state and intended material/tool contact policy still need the extraction proof.
  The continuous cell batch, real-time preview and later milestones remain open.
  Evidence: `carried-clearance-verification.json`, `carried-clearance-tests.log`,
  `carried-endpoints-p1-tests.log`, `carried-endpoints-p3-tests.log`,
  `carried-endpoints-p1-physical-tests.log`.
