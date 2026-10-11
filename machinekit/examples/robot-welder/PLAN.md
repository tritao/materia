# Robot welder plan

Goal: a robot that MIG-welds the seams of a steel weldment, with the seams, the
torch and the welding equipment all coming from the CAD, and a simulated welder
that shares one interface with a real one.

It is built in two phases. **Phase 1 is a fixed welding cell:** the six-axis
arm on its pedestal, a torch, a mains-powered welding power source on the
floor, and a welding table holding the weldment. **Phase 2 puts the same
welding robot on the mobile base,** powered from a 48 V battery through an
inverter. Phase 1 is built so phase 2 only adds things and changes nothing.

## Keeping phase 2 open

- **The welding robot is a reusable assembly,** not part of the cell. The arm
  takes its tool as a constructor argument (today it hard-codes the suction
  tool). The cell includes `RobotArm(torch)` on the floor, and phase 2 puts the
  same `RobotArm(torch)` on `MobileBase`'s deck, as mobile-base M5 does with the
  suction arm.
- **The equipment's power comes in through a port.** The welding power source
  has a `mains` input port (230 V single-phase). In the cell that port goes to
  the wall, an exposed port of the cell. In phase 2 it goes to the inverter's
  output, which is fed from the pack. Nothing else about the power source
  changes.
- **The work is a mission, not a script.** Welds run as `weld` steps of the
  scene's `mission` section, through a RobotKit skill that only uses the robot.
  A fixed robot runs `weld` steps alone. Phase 2 interleaves them with the
  `goTo` steps the mobile base already runs.
- **The welder device reports its power draw from the start,** so the energy
  model in phase 2 only adds the battery and the other consumers.
- **Seam frames are found against the workpiece as it actually lies.** In the
  cell the workpiece sits on its fixture, so the correction is zero. Phase 2's
  touch sensing fills that correction in.

## What exists

- The six-axis arm example (`robot-arm`): pedestal, joints j1..j6, and an ISO
  tool flange with a suction tool.
- The mobile manipulator (mobile-base M0–M5): missions in the scene artifact,
  and tools that come from CAD capabilities. MachineKit `EndEffectorControls`
  writes the scene's `robotTools` section, and a RobotKit simulated device
  (`SimulatedSuctionTool`) reads the robot's channels. Skills run MotionKit
  programs (`HandlePart`, `HandlingPlanRunner`).
- MotionKit Lane B: `FollowPath` with timed channel events, holds on the path,
  and approach and retract moves.
- ProcessKit: `ProcessRun` (prepare, ready, active, interrupted, with recovery
  that re-approaches the path distance where processing stopped), the
  `ProcessDevice` boundary, and `ProcessRecipe`.
- The CNC router's runtime geometry (`EditorScene.setRuntimeGeometryParts`)
  shows material changing during a run.
- Topological naming: faces and edges keep their names across model edits.

Missing: no part models a torch, wire feeder or welding power source; nothing
finds seams in an assembly; there is no arc device, no bead, and no weaving
(Lane B left weaving and seam tracking out of scope).

## Phase 1: fixed welding cell

**W0. Welding equipment and the cell.**
- `RobotArm` takes its end effector from the caller. The arm and mobile-base
  examples pass the suction tool and behave as before.
- MachineKit gains:
  - a `WeldingTorch`: a swan neck (22°/45°), nozzle and contact tip, mounted
    on the tool flange through a breakaway mount. Its `tcp` connector sits at
    the wire tip at the nominal stickout, and the neck is its collision shape;
  - a `WireFeeder`, a `WeldingPowerSource` (`mains` input port, weld cable,
    gas and control ports), and a `GasCylinder`;
  - capabilities `ArcTorch(tcpConnector, controlPort)` and
    `WeldingSupply(processes, maxCurrent, interface)`.
- `EndEffectorControls` derives the welding channels from them, as it derives
  vacuum channels.
- `WeldingCell`: the arm on its pedestal, the feeder on the upper arm, the
  power source and gas cylinder on the floor, a welding table, and a weldment
  clamped on the table. The power source's `mains` is the cell's exposed port.
- Checks: the TCP pose at the ready pose; the torch neck clears the arm; cables
  are routed from port to port; the weldment's seams are within reach. Add a
  Start-page entry.

Done (see Progress). What was built and decided:
- **Arm tool.** `RobotArm(withCell, ?armTool)` takes an `ArmTool` (in
  `robot-arm/RobotArm.hx`): `build(flange)` makes the end effector, and
  `expose(arm)` publishes the tool's connectors and the inlets that must be
  supplied from outside. `ArmSuctionTool` is the default and exposes the same
  `toolContact` and `compressedAir` as before. `ArmWeldingTool` (in this
  directory) is the torch on an `EndEffectorPlate`, and exposes `toolTcp` and
  the torch inlets `torchPower`, `torchGas`, `torchWire`, `torchControl`.
- **Parts** in `machinekit.welding`: `WeldingTorch` (the breakaway mount is the
  torch's own base, not a separate part; 22° or 45° neck bending toward +X, 360 mm
  to the wire tip; `tcp` has +Z along the wire), `WireFeeder`,
  `WeldingPowerSource`, `GasCylinder`. Mass is declared, since the boxes are
  solid. All are code-only: no recipes yet.
- **New port kinds `Gas` and `Wire`.** Shielding gas must not connect to the
  compressed-air ejector, and the wire liner is a service of its own, so
  `PortKind` gained both (appended, so saved ids are unchanged).
- **Cabling follows the real set-up.** Cylinder to power source, power source to
  feeder (weld current, gas, control), feeder to torch (the four services). The
  feeder and the power source pass services through with port bridges. The
  work lead (`weldNegative`) is a port with nothing on it yet: it needs a work
  clamp on the weldment, which W2's "grounded work" will want.
- **Capabilities.** `ArcTorch(tcpConnector, controlPort)` and
  `WeldingSupply(processes, maxCurrentA, controlInterface)`, with
  `WeldingProcess` and `WeldingControlInterface` enums.
  `EndEffectorControls.derive` gives each torch an arc channel
  `<prefix>/<member>.arc` in a separate `arcs` list, not in `controls`: the
  RobotKit bridge switches exhaustively over `controls`, and W2 adds the
  binding there along with the `torch` robot-tool kind. Until then the
  preview emits no `robotTools`.
- **Feeder on the upper arm,** on a seat on the tube (`feederSeat`), so it moves
  with the arm. The torch's hose pack is a BOM line, not a routed hose.
- **Layout.** The table is 600 mm ahead of the arm and the weldment (300 x 150 x
  10 base plate, 300 x 8 x 80 upright, held by two fixture bars) sits 480 mm
  ahead. At the bisector torch angle the near seam would need the wrist 740 mm
  out, past the arm's reach at 600 mm, hence the closer weldment.
- **Checks** (`RobotWelderChecks`, in the MachineKit smoke suite): the services
  all reach the torch; the arc channel derives; at the ready pose the wire points
  down, 45° off the flange axis; a small damped-least-squares IK in the check
  reaches the start, middle and end of both seams with the wire on the
  plate/upright bisector; the torch clears every arm part, the feeder, the
  table, equipment and weldment in those poses, and the arm and feeder clear the
  fixed items; the BOM lists the equipment. That IK is only the check's: W4's
  reachability belongs to RobotKit.

**W1. Seams from the CAD.** The weldment is a small tube frame
(`FrameAssembly`) plus a plate T-joint, so there are fillet joints in tube and
in plate. A seam is not authored as a polyline. It is found where two members
meet: the intersection edges of their touching faces, named after the two
faces so the name survives edits. A `WeldSeam` has that edge reference, a
joint type (fillet, butt, lap), a leg size, a number of passes, and start/stop
direction. The seam frame is derived from the geometry: tangent along the edge,
torch axis on the bisector of the two face normals, then the travel angle
(push/pull) and the work angle.

Checks:
- a T-joint's seam frame bisects it at 45°;
- editing a tube size keeps the seam, which follows the new edge;
- a gap between members reports no seam.

Done (see Progress). What was built and decided:
- **Seams are found, never authored.** `machinekit.welding.WeldSeams.find(a, b)`
  takes two members' parts (in one frame) and reads their B-reps through
  CadKit's shape queries: faces with names, normals and boundary loops; edges
  with end points and adjacent faces. It needs no native change. Two kinds of
  contact between planar faces are looked for:
  - *edge on face* (fillet, lap): an edge of one member lies on a face of the
    other, and the member's face on that edge lies flat against it (opposite
    normals): the contact. The member's other face on the edge is the side face.
    The seam is the stretch of the edge where the other member's face continues
    past it, toward the side face's normal (a probe point a little beside the
    edge, tested in the face by even-odd over all its loops). Where the face
    stops (a flush end) there is no corner, so no seam. Only edges on the
    contact face's *outer* loop count, which leaves the inside of a hollow
    section alone. Joint type: fillet when the contact is narrower than the side
    face is tall (a T-joint), lap when it is wider.
  - *edge to edge* (butt, corner): an edge of each member coincides and the
    faces beside it meet flat; the seam is the groove the two other faces make.
    Flat groove faces give a butt, others a corner (mitred or square, inside or
    out).
  Both directions are tried, and a seam found from both sides is kept once.
- **Names.** A seam is `member:face|member:face`, the two faces being the ones the
  weld metal fills against (the plate's top and the upright's side), ordered by
  name, so the same pair always gives the same seam. `member` is the occurrence
  id and `face` is the CadKit topological name in that member's geometry. A
  second seam between the same two faces (a face cut into pieces) is numbered
  `~1`, `~2`, … by position.
- **Seam frame.** The tangent is `normalA × normalB` (so the direction is a result of the faces, and
  the two sides of an upright run opposite ways; flat butt faces go the
  positive way along the edge); `reversed()` flips it. The torch axis is the
  bisector of the two outward normals, pointing into the open side. The work angle
  tilts it about the tangent toward the first face; the travel angle then swings the wire toward the
  direction of travel (push, positive; the default is 10°) or away (drag).
  `SeamFrame.toAssemblyFrame()` gives the wire tip's pose: +Z along the wire,
  +X along the travel. `frameAt(distance)` and `frameAtParameter(fraction)` sample.
  Planar faces and straight edges only: planar-planar contact is always a line,
  and CadKit has no face normal at a point yet, so curved seams (round tube
  against a plate) are not found.
- **Weldment.** `Weldment(reference, members)` declares the joints with
  `join(a, b, legSize, passes, travelAngle, workAngle)`. `find(parts)` (or
  `findIn(assembly, poses)`) returns the seams and a `Diagnostics`: a declared
  pair with no seam is an error `weld.no-seam` naming the pair and the gap
  between their bounds, never a silent skip, and `require()` throws on any. The
  parts' pose is only used to place the parts: seams come out *in the
  workpiece's frame* (the reference member's pose), so a workpiece pose
  correction (phase 2's touch sensing) is just a different pose to
  `SeamFrame.transformed`, and seams don't change when the whole workpiece moves.
- **Tube perimeters** give one seam per side, since each side lies between a
  different pair of faces and the faces' angle (and so the torch axis) changes at
  every corner. `WeldSeams.chains(seams)` joins sides that meet end to end into
  ordered, direction-corrected chains with a `closed` flag, for W4 to weld a
  post as one run. The choice (a seam per side, a chain on top) keeps names and
  frames simple and still lets a program corner-weld.
- **The workpiece** (`WeldingWorkpiece`, a `MachineAssembly` included in the
  cell as `work`): the base plate and upright, and a `FrameAssembly` with a
  beam and two posts standing on it, each member its own occurrence
  (`FrameMemberComponent`). The beam is 20 mm wider than the posts so a fillet
  runs round each foot; with equal tubes the sides would be flush edges, which
  are not fillets and are rightly not found. The upright is as long as the plate,
  so its ends are flush and only its long sides are seams; a shorter upright gains
  end seams. Ten seams in all: two of 180 mm and eight of 40 mm.
- **Layout.** Posts 80 mm tall stand 140 mm apart, so the torch at 45° clears the
  opposite post, and 110 mm from the upright, which the same clearance needs. The
  plate is 180 mm long (was 300), the frame is 290 mm to its side, and the whole
  workpiece sits at x = −155 so that every seam is in the arm's reach with the
  10° push.
- **Checks** (`WeldSeamChecks`, run from `RobotWelderChecks`): the T-joint's
  seam names, ends and length equal the plate's; the torch axis is 45° to both
  faces and square to the seam, the push and work angles do what they say; each
  post has four fillet seams that chain into a closed loop; editing the upright
  length and the tube size keeps every name and moves the edge (and the shorter
  upright gains its end seams); the seams are the same on their own and in the
  cell; a 0.5 mm gap reports no seam with the gap; lap, butt and mitred-corner
  joints are told apart. The IK reach check and the clearance check now use the
  derived seam frames.

Left open: seams on curved faces; accessibility (a seam on the inside of a
tight corner is found even if no torch fits there: W4's reach and clearance
checks decide); touching tolerance (`WeldSeams.TOUCH`, 0.01 mm) is a constant;
leg size is declared, not derived from the geometry.

**W2. The welder as a simulated robot tool.**
- The scene artifact's `robotTools` gains a `torch` kind with its channels:
  `weld.arc` (digital), `weld.wire_speed` and `weld.voltage` (analog), and the
  sensors `weld.arc_established`, `weld.current`, `weld.voltage_actual`,
  `weld.touch`, `weld.fault` and `weld.power`.
- RobotKit gains a `SimulatedWelder`, a `SimulationStepObserver` like the
  suction tool:
  - the arc lights when it is commanded on and the wire tip is within reach of
    grounded work;
  - current and voltage come from a simple synergic model of wire speed and
    stickout;
  - touch closes when the wire meets work while the arc is off;
  - faults: no arc within a timeout, wire stuck to the work;
  - power draw is arc power divided by the supply's efficiency.
- ProcessKit gains a `WelderProcessDevice`, the `ProcessDevice` over those
  channels: ready means the supply is ready, and safe means the arc is off.

Done (see Progress). What was built and decided:
- **Work clamp and grounding.** `WorkClamp` is a magnetic clamp with a `lead` inlet and a `contact`
  connector (capability `WorkReturn(leadPort, contactConnector)`). The cell's `work-lead` cable runs from
  the power source's `weldNegative` to it, and the clamp is mated to the weldment's base plate, not to the table:
  a loose part lying on a table is not a dependable conductor (scale, paint, a thin edge), a magnet needs no
  re-clamping per part, and phase 2 has no table, so the clamp goes to the workpiece in both phases.
  `WeldingEquipment.of(assembly, weldments)` derives the grounded work: it traces each clamp's lead
  upstream to the power source's work lead, takes the member the clamp is mated to, and adds every member
  welded to it (a `Weldment`'s members are one conductor). A mate does not conduct (the table and fixtures stay
  out unless the clamp is on them). It throws when the work lead reaches no clamp or the clamp is mated to
  nothing. It also reads the supply's rating and efficiency (`WeldingSupply` gained `efficiency`, 0.88 for the
  inverter source) and the wire (new capability `WireFeed(wireDiameterMm, maxSpeedMPerMin)` on the feeder).
- **Channels** follow the suction convention, `<prefix>/<member>.<signal>`: `…torch.arc` (digital),
  `…torch.wire_speed` (m/min) and `…torch.voltage` (V), and one sensor `…torch.weld`. The six sensors of the
  plan are one `tool_weld` frame of six values (arc established, current A, voltage V, touch, fault code, mains
  power W; `WeldSensor`): one frame is a consistent snapshot of the circuit and one sensor to mount, where six
  would be sampled apart. A real welder publishes the same frame. `EndEffectorControls` now has an `Arc`
  control in `controls` (so cadbridge's exhaustive switch binds it, as an inlet check: the kinematic
  `ToolRuntime` has no arc) and the torch's analogue channels and sensor in `arcs`.
- **Scene artifact.** `robotTools` gains kind `torch`: `contact` is the wire tip, `channel` the arc, `sensor` the
  weld sensor, and `torch` (`SceneArtifactTorch`) has the wire speed and voltage channels, `groundedWork`
  (occurrence ids), the supply's `maxCurrentA` and `efficiency`, `wireDiameterMm` and `stickoutMm`. Validation
  checks the connector, distinct channels, one torch, existing distinct grounded occurrences and sane ranges.
  The section is JSON, so there is no format version bump (M5 added `robotTools` inside version 13 the same way).
  `AssemblyPreview.robotTools(tool, prefix, ?equipment)` emits it; the cell's preview does, and the W0 check that
  asserted none now asserts the torch.
- **Arc model** (`processkit.tool.WeldArcModel`, pure and deterministic; documented in its header). With the
  arc commanded, the supply ready and the wire fed (at least 1 m/min), the arc strikes when grounded work is
  within 5 mm ahead of the wire tip along the wire (the wire advances to scratch it), is established 80 ms
  later, and burns while the arc length (tip distance + 3 mm nominal) stays at most 12 mm. Current is the
  positive root of the burn-off law `MR = α·I·A0/A + β·l·I²·(A0/A)²` (MR in mm/s, α = 0.27, β = 7e-5, stickout
  l = 15 mm, scaled by wire cross-section against the 1.2 mm reference), capped at the supply's rating:
  8 m/min of 1.2 mm wire is 250 A. Voltage is the setpoint plus 1.2 V per mm of arc length beyond nominal
  (at least 10 V). With the arc off the sensing voltage is 24 V, collapsing to 0 on touch; touch is the tip
  within 0.5 mm of grounded work (or inside it) with the arc off. Power is `I·U/η`. Faults latch until the arc
  is commanded off (a stuck wire also until the torch is free): `NoArc` (commanded 1 s without striking),
  `ArcLost` (went out while commanded: pulled away, supply dropped out), `WireStuck` (arc commanded off with the
  wire still feeding while touching: no burnback). Stopping the wire first is a burnback and ends the arc
  without a fault.
- **Geometry.** The physics engine reports contacts of collision shapes, and the wire is none: it is
  millimetres of metal beyond the nozzle and the arc strikes across a gap, which contacts do not report. So
  `SimulatedWelder` (a `SimulationStepObserver` like the suction tool) asks the grounded work directly, in
  the world frame: the tip's distance to it and a ray along the wire. The work is `GroundedWork`, convex solids
  (`ConvexSolid`, planes from the hull vertices; boxed above 80 vertices) on the links that carry them, taken
  from the same collision hulls the simulation uses; an occurrence without a hull is refused. Outside a solid
  the distance is the largest face-plane distance, exact in front of a face and a little short at an edge.
- **Safe on stops.** `WeldChannels.declarations`: the arc and wire speed are not `keepOnStop`, so any stop
  or fault takes them to off and zero; the voltage setpoint keeps its value. The app wires it in
  `AssemblyRobot` (sensor kind, channel declarations, the hulls) and `SimulatedTools.welderFor`, built from the
  tool's connector, so a project with a torch tool runs a `SimulatedWelder`.
- **ProcessKit** `WelderProcessDevice` speaks `WelderOutputs` (arc, wire speed, voltage) and `WelderFeedback`
  (the `tool_weld` reading): `prepare` sets the voltage with the arc off and the wire still, `ready` is prepared
  and no fault, `fault` the supply's fault in words, `safe` arc off then wire stopped (and needs a new prepare),
  `apply` carries out fired records (the arc takes a digital or an analog rate above zero, as a process run emits
  it). Nothing in it is RobotKit's simulation.

Tests: `WeldTests` (RobotKit: solids, arc strike near work and not in air, ignition delay, burn-off current and
voltage, arc lost, touch, no-arc timeout, power, stuck wire and burnback, safe channels, frame),
`WelderProcessTests`, `ProjectKitTests.torchTool`, `CadBridgeTests.testTorchBindings`, and the MachineKit
smoke's `checkTorchTool` (grounded work is the weldment).

**Verification (done with W3).** W2 was first only compile-checked where it touches a physics backend. It has
since been run for real, in the repo's own test projects: `robotkit/tests/tool-capabilities` (the tool, process
and weld tests), `processkit/tests`, `projectkit/tests`, `robotkit/cadbridge/tests` (147 assertions, including
`testTorchBindings`) and the MachineKit smoke all pass. `SimulatedWelder` runs against the real simulation, on
MuJoCo and on the deterministic test backend, through the app's project-source suite: the robot-welder project
opens, the torch tool is created with its grounded work from the collision hulls, a program moves the wire tip to
the seam with the arc on, the arc strikes once the tip is at the work (after the model's 80 ms ignition delay) and burns
at 250 A (8 m/min of 1.2 mm wire, as the burn-off law says), a one-tick dropout of the supply loses the arc with the `ArcLost` fault and
the fault clears when the stop takes the arc channel to off, and a torch held 30 mm clear of the work faults with
`NoArc` each time. Nothing in W2 needed fixing; what the runs added is W3.

Left open: Grounded work
must be a part of the assembly robot (a free workpiece is refused). `supplyReady` is an input of the simulated
welder, not yet derived from the mains, gas or battery, which phase 2's energy model can give it. Shielding gas
is not modelled. Touch is a binary contact, not a model of the sensing circuit. The W0 note that the arc was
kept apart in `arcs` is replaced by the `Arc` control above.

**W3. Weld one seam.**
- The `mission` section gains a `weld` step that names a seam.
- A RobotKit `WeldSeam` skill runs a MotionKit program:
  1. a `MoveJ` to the approach pose and a `MoveL` to the start;
  2. arc on, holding on the path until arc established, with a start dwell;
  3. `FollowPath` along the seam frame at travel speed;
  4. a crater-fill dwell, arc off, burnback, then retract.
- `ProcessRun` drives it, so an arc loss mid-seam re-approaches and restarts
  with overlap.
- The bead grows as runtime geometry, appended per tick along the path the TCP
  actually travelled. Its cross-section comes from the deposition rate (wire
  speed × wire area ÷ travel speed), so the leg size it reaches is a result,
  and it is checked against the seam's leg size.
- Tests: one fillet weld on MuJoCo; the bead's leg is within 0.5 mm of the
  target; an arc loss is injected and the run recovers.

Done (see Progress). What was built and decided:
- **The `weld` step.** A mission step `{kind: "weld", weld: SceneArtifactWeld}` is a *path* of line segments (see
  Hardening below), each naming the seam it lies along by its W1 name (`member:face|member:face`) and carrying what the
  generator derived from it, so a player needs no CAD: the wire-tip poses at its two ends (they carry the work and push
  angles), the two faces' outward normals (they say where the metal sits) and the joint type (only `fillet` is deposited).
  The weld has the declared leg, the part that carries the weld metal (`metal`), the occurrence the path is relative to
  (`frame`) and a `process`. Lengths are metres, as in the machining section. Validation checks the names against the
  assembly's occurrences, the poses, the normals, ranges for every process value, and that the robot has exactly one torch.
- **The process lives in the step, derived from the leg.** `machinekit.welding.WeldingRecipe.fillet(leg)` picks the
  wire speed for the leg (`1.5·leg + 0.5` m/min), the voltage on a synergic line (`15 + 1.1·wire speed`), and the travel
  speed at which that wire speed deposits an equal-leg fillet's section: `v = wire speed · wire area · efficiency / (leg²/2)`.
  For the 5 mm leg: 8 m/min, 24 V, 11.46 mm/s, with 0.15 s start and crater dwells, 0.1 s burnback and a 40 mm approach.
  The values are written into the step, not looked up by a recipe name: the artifact is explicit and a player needs
  no table. The leg the weld reaches is then measured on the metal the torch laid, which is compared with the leg asked for (see Hardening: the recipe assumes the wire's deposition efficiency, the bead is what was laid).
- **`WeldSeam` skill** (RobotKit) is `HandlePart`'s sibling: a `WeldPlan` (the two tip poses and the parameters, read
  when the skill starts and taken from the map frame to the base's), a `WeldRunner` boundary that RobotKit names and
  ProcessKit implements, and the `tool_weld` sensor to read the outcome from. It succeeds when the runner is done and the
  welder reports its arc out and no fault. It only uses the robot - the torch's channels, the arm's motion and the welder's
  sensor - so a mobile base can run it from any station (phase 2).
- **ProcessKit `ProcessRun` drives it, with two additions.** The model fit for the path and the recovery
  (interrupt on a device fault, safe the device, re-approach `recoveryBackoff` before where it stopped, so the new bead
  overlaps the old), but a weld has to be engaged before the path and disengaged after it. A `ProcessRecipe` now
  carries an optional `ProcessEngagement`: operations that run after the approach move (`entry`) and after the path
  (`exit`), run again by every restart. With an exit the path's events do not zero the process output at the path's end,
  and the run ends when the caller says the program is done (`ProcessRun.finish`), not at the path's end. `interruptNow`
  lets the caller interrupt for a reason the device did not report (an arc that never established), and `followOp` says
  which operation follows the path. The recipe also has an `approachSpeed`, so the approach is not at the travel speed.
  Nothing changes for a recipe without an engagement (the paint and dispense tests are unchanged).
- **`WeldingPlanRunner` (ProcessKit)** is the `WeldRunner` over a `ManipulatorMotion` and a `WelderProcessDevice`. Its
  program: `MoveJ` to the approach pose (the start, `approach` out along the wire), `MoveL` to the start, then the process
  run's: wire speed and arc on (a restart's first move aims at the backed-up point on the seam), `WaitInput` on the
  established arc with a 2 s timeout, the start dwell, `FollowPath` along the seam at the travel speed with the wire speed
  that keeps the deposit per length constant, the crater dwell with the arc up, the wire stopped, a 5 mm lift over the
  burnback time (the arc, with nothing feeding it, burns back; the model goes out without a fault) and the arc command
  ended, then the retract to `approach` out along the wire from the seam's end. The runner watches the welder's fault while the program runs; a fault
  makes the process run interrupt, the arm stops (`abort`, which takes the arc and wire channels to off), and once the
  fault has cleared the run restarts; after `maxRestarts` (3) the weld fails with the reason. Where the plan says
  "arc off; burnback (wire stops after arc off)" the order is the other way round on purpose: the model, like a real supply,
  burns back when the wire stops first, and an arc commanded off while the wire still feeds sticks the wire (`WireStuck`).
- **Outputs of a process device in simulation.** A channel can only be written by a motion program, so
  `ChannelWelderOutputs` (the `WelderOutputs` of a welder worked through the robot's channels) holds the device's writes
  (`prepare`, `safe`) and the runner puts them at the start of the next program as `SetOutput` operations. A stop already
  takes the channels to their safe values, so a `safe` is the same value again. The input wait reads the established
  arc from the same reading the device reads.
- **MotionKit needed nothing.** Its output events attach to a motion (a `SetOutput` after a barrier leads the next move,
  and a program may not end on one), which shaped the exit: the wire stop leads the lift, the arc command ends it.
- **The bead** (`processkit.tool.WeldBead`, pure) takes each tick the arc state, the wire speed and the wire tip, and
  keeps the metal at each 1 mm station of the seam: melted wire (`wire speed · A · dt`) times the deposit efficiency (0.95)
  goes to the station the tip is over, so a station's section is deposition over travel speed, and standing still piles
  metal into a crater. An equal-leg triangular fillet's leg is `sqrt(2·area)`. It is the result that is compared with the
  declared leg. Metal that lands off the seam is counted as `stray`, restarts are told apart (`runs(i)`), and a bare stretch
  between metal is a `gap`.
- **Showing it** (`app/WeldBeads`, a session member): the part named by the step's `metal` (a 1 mm speck of steel,
  `machinekit.welding.WeldMetal`, mated to the workpiece's reference member, in the BOM as the weld metal) takes the bead as
  runtime geometry in chunks of 20 stations, re-meshed at most every 0.1 s of simulation time and only where the bead grew,
  with a triangular section per station, legs along the two faces, an end cap where the metal stops. A reset takes it off.
- **`MissionPlayer`** runs `weld` as it runs `pick` and `place`, from the one torch tool (the arm's tool frame is the wire
  tip). A mission that does not loop now stops after its last step; before it started the last step again, which for a weld
  would have laid a second bead.
- **The generator** (`RobotWelderPreview.cell`) finds the T-joint's `+y` seam from the geometry, places it where the
  workpiece stands, and writes the mission; `RobotWelderChecks.checkMission` checks the seam, the leg the recipe's numbers
  deposit, and the torch pointing down.

Results (project-source suite, `PROJECT_SOURCE_ONLY=welder`): on MuJoCo and on the test backend the mission welds the
180 mm seam in 20.2 s of simulation time: the arc burns for 1603 ticks (16 s) at up to 250 A, the wire tip stays within
0.1 mm of the seam line, the bead is 180 mm long with no gap, its mean leg over the middle 70% is 5.0 mm (4.8 to 5.1) against
the 5 mm asked for (the test allows 0.5 mm), and no metal misses the seam. A run that loses the arc half way (the supply
drops out for one tick) stops, backs up 10 mm along the seam, strikes again and finishes in 21.6 s: one restart, an 11 mm
overlap whose metal is doubled (the leg there is 9.4 mm, a restart hump), mean leg 5.2 mm, no gap. A seam held 30 mm clear of
the work faults `NoArc` four times in 7.5 s and the weld fails with "the arc could not be held in 3 restarts".

Left open: only straight seams of fillet joints are deposited (butt, lap and corner joints would need other sections, curved
seams a path of frames). The section is a straight-faced triangle; real beads are convex and the leg for a given area
differs by a few percent, which the equal-leg law does not capture, and a start hump and crater dip are shaped only by the
dwells. The wire speed, voltage and travel speed come from a rule of thumb, not a synergic table; the voltage setpoint does
not change the simulated arc beyond the arc length. The approach and retract are not checked for collisions (W4). The
`WaitInput` timeout and the restart count are constants of the runner. A restart re-strikes where the arm stopped, a few
millimetres past where the arc went out, so a long-lost arc leaves a bare stretch the backoff must cover (10 mm). Seam
frames are the workpiece as designed: no pose correction yet (phase 2). The suite's exit crash (a double free or segmentation
fault now and then after the results were printed) is explained and fixed under Hardening below.

## Hardening after W3

Done before W4, on the review of W0-W3. What was found and decided:

- **Native host libraries are the worktree's own.** The project-source runs borrowed another worktree's
  `app/build/host/native`, which can change under a run. A plain `haxeon build --project app/haxeon.project-source.json
  --output=<wt>/app/build/host/project-source.hl` (no `--compiler-only`) builds them into `<wt>/app/build/host/native`
  (`app`, `kinematicskit-native`, `stockkit`; 207 MB, about 8 minutes on 20 cores, against the shared prebuilt OCCT via
  `CADKIT_OCCT_DIR`). It needs the worktree's submodules for `animkit/native/vendor/*` and `haxeon/packages/ui/vendor/*`
  (`git clone --shared --no-checkout <src> <wt>/<path>` and `git checkout <pinned sha>`; no network). After that
  `--compiler-only` rebuilds the test program in a minute, and the run takes
  `LD_LIBRARY_PATH=<wt>/haxeon/out:<wt>/haxeon/.tools/hashlink:<wt>/app/build/host/native/{app,kinematicskit-native,stockkit}:$OCCT/lib`.
  The tests in `robotkit/tests`, `motionkit/tests` and the like build their own `robotd_native` the same way.
- **The exit crash: root cause.** A core from one crash (a segmentation fault 1 run in 24 with the borrowed libraries, none
  in 39 runs of the new ones) shows the main thread inside `exit()`, running static destructors (`~HandleMap<Session>` of
  the physics library, which tears a still-open MuJoCo session down), while three `ProgramPlanner` worker threads are
  still inside MotionKit's native library (`mk_time_path`, `mk_trajectory_append_segment`), one of them crashing in a
  `shared_ptr` release of the library's own tables. So the cause is the process exiting while program-planning workers
  were still planning: `ProgramPlanner.dispose` returns at once and the worker finishes the plan it is on (seconds, in a
  debug build), and a weld that gives up, or an arm that is mid-mission when its test ends, leaves such workers. The
  suite showed it at the end of the arm check (2 planners still planning), the weld in the air, and so on; the
  `simulation.clear()` the W3 agent added was a partial cure (it tore the session down in order, but waited for no worker).
  Fix, in the layer that owns the workers: `ProgramPlanner` keeps the list of planners with a live worker, and
  `ProgramPlanner.shutdown()` cancels them all and waits for the workers to stop. `ApplicationSimulation.clear()` calls it
  (a world must not go while its programs are planned), so does the editor's close handler, and the project-source suite
  calls it at its end and fails if a worker is left. MotionKit has a test for it.
- **Arc safe on every stop.** The runtime does it (`RobotRuntime::safe_channels`); `WeldChannelTests` (RobotKit world
  tests) prove it on the real runtime, with the declarations the app uses (`WeldChannels.declarations`,
  `SuctionChannels.declaration`): a commanded stop and an abort take arc and wire speed to off and zero and keep the voltage
  setpoint and a suction tool's vacuum; an emergency stop and a robot fault (a target beyond the joint's limit) take all of
  them safe. No gap was found. The declaration of the suction channel moved out of the app into RobotKit with the welder's.
- **The weld step is a path, relative to the workpiece.** `SceneArtifactWeld` is `{frame, metal, path, legSize, process}`;
  `path` is a list of segments `{kind: "line", seam, joint, start, stop, normals}`, each starting where the one before ends
  (validated), so a straight seam is one segment, an `arc` kind can come later, and the four sides of a tube post
  (`WeldSeams.chains`) are one step of four segments, each with its own faces. The process is one per step (one leg).
  An older step with `seam`, `joint`, `start`, `stop` and `normals` on the weld decodes to a path of one segment with no
  `frame` (the assembly as designed); the artifact version did not change (the section is JSON, as for M5 and W3).
  `frame` is the occurrence the path is relative to (the weldment's reference member): the generator gives the seams in
  that member's frame, and `MissionPlayer` places the path by the member's live pose when the step starts, as a pick finds
  its part; `WeldBeads` keeps the stations in the member's frame and takes the wire tip into it each tick, so the weld and
  its bead follow a workpiece that is not where it was designed (a test moves the table 6 mm, 4 mm and 3 degrees: the
  tip stays within 0.1 mm of the seam where the workpiece really is and the leg is 5.0 mm).
- **A chain in one step, with the torch turning at the corners.** `WeldingPlanRunner` follows all segments as one
  `FollowPath` with the arc up throughout. Where the next segment's orientation differs, the torch turns half the way on
  the last 12 mm (at most 45%) of one segment and half on the first 12 mm of the next, so the turn is part of the travel,
  at the travel speed, and no metal is piled where the torch would otherwise stand to turn (stopping and restarting at
  each corner was the alternative; it leaves a crater and a start at every corner). The roll of the torch about its wire is
  free for the weld, but the seam frame fixes it (the neck leads), and for the sides of a tube that fixes four rolls of
  which the arm holds one: so the runner picks, per segment, the roll nearest the previous one at which the arm can follow
  the segment, the corner and the approach or lift without leaving its IK branch (`withRolls`). The weld of one post's
  perimeter (four 40 mm sides, closed) on MuJoCo takes 19.9 s without losing the arc, the tip stays within 0.1 mm of the
  four seams, and the legs are 5.2, 5.1, 5.2 and 5.0 mm. A chain that is not weldable (no roll the arm follows) is
  reported by the planner as an unreachable pose, not skipped. `WeldPathBead` keeps a bead per segment, each with its own
  faces, and puts the metal into the segment whose line the tip is nearest. The closed chain ends at its start; there is
  no extra overlap there, and a start/stop hump at that corner is only what the dwells make.
- **Restart point.** A restart backed up 10 mm from where an interruption was *reported*, and an interruption before
  the torch reached the seam on a restart (a failed re-strike) reports the restart point itself, so each failed re-strike
  moved the point 10 mm further back. `ProcessRun` now backs up only when the process got beyond the point its program began at;
  a failed re-strike retries the same point (unit test, five failures in a row). A fault in the crater, burnback or lift,
  after the seam is travelled, no longer travels it again: the rest of the program ends the arc, which clears the fault
  (tested with a supply dropout in the crater: no restart, no overlap, the bead whole).
- **Preparing times out.** A welder holding a fault (a wire stuck to the work) never became ready and the weld hung.
  The recipe has a `prepareTimeout` (the welding runner uses 2 s) after which `ProcessRun` is `Failed` with the welder's
  fault as the reason, and the weld fails with it.
- **The leg is measured.** The deposition efficiency has one source, the wire feeder's `WireFeed` capability
  (`WireFeeder.SOLID_WIRE_EFFICIENCY`), carried in the scene's torch block to the recipe and to `WeldBead`, which has no
  default of its own. The recipe is made for the CAD's wire (diameter, efficiency, top speed): a leg that needs more wire speed
  than the feeder feeds is refused. The bead is what the torch laid, so the leg *is* a measurement, and an independent
  test (`testLegFollowsTravelSpeed`) welds at other speeds than the recipe's and checks the sqrt(1/v) law, the metal balance
  (bead volume = wire fed times efficiency) and another wire's efficiency. The earlier wording that the recipe and the
  bead agree "by construction" is replaced by this: they share one measured fact (the efficiency), not one formula.
- **Validation holes closed.** A mission that picks and welds is rejected (one arm, one tool); parallel face normals are
  rejected (they make no corner and would throw when the bead is built); the wire must point into the corner (against
  the sum of the outward normals); the burnback has a floor (0.05 s: with none, wire and arc stop together and the wire
  sticks); the wire speed may not pass the torch block's top speed.
- **Smaller.** The wait for the arc to establish is recognised by the program's operation index, not by matching an
  error string. A program from `ProcessRun.takeProgram` may not end on an output change (the caller gives the closing
  motion; the welding runner gives its retreat), or it throws. The welder device's `safe` writes the wire stop then the
  arc off, as the program's exit and `ChannelWelderOutputs.drain` do (burnback order); a robot stop or fault cuts both
  channels at once. `ConvexSolid.distance` is now the true distance to the solid (edges and corners were 0.71 and 0.58
  of it), found by projection with Dykstra's corrections when the perpendicular foot on the nearest plane is not in the solid.

Open after hardening: the roll search and the path's IK are about the arm's reach, not clearance (W4 checks the torch
and neck against the work along the path); the corner turn is a fixed length; the arc, wire and voltage channels are
declared by the app for a project's tool, while the runtime enforces what they say (a project that skips the declaration
has no stop policy).

**W4. Weld the whole weldment.** Generate the mission from the weldment's
seams, so adding a member adds its seams. Order the seams to minimise air moves
and torch reorientation. Approaches and retracts must clear the work: collision
plan CL4 validation when it lands, until then a swept-volume clearance check. A
seam the torch can't reach at its angles is reported, not skipped.

W4 implementation notes (done, 2026-10-04):
- Corner length comes from a rest-to-rest angular turn with half the wrist's speed and acceleration reserved
  for reorientation. With `w = 0.5 * angularSpeed` and `a = 0.5 * angularAcceleration`, its time is
  `2 * sqrt(angle / a)` below the speed limit, otherwise `angle / w + w / a`. Each side contributes
  `travelSpeed * time / 2`, bounded to 4–25 mm and at most 45% of that segment; straight joins contribute zero.
  The compiler still enforces the actual coupled joint limits, and process quantity follows any resulting slowdown.
- ProcessKit owns welding preparation, ignition, interruption/re-strike, crater fill, burnback and retreat.
  RobotKit's generic stop/fault policy cuts the tool outputs; neither the arm interface nor its spec table gains
  welding policy. CAD capabilities provide the torch stickout, supply limits, wire and grounded-work connections.
- The torch is three collision bodies: mount/handle, neck and nozzle/contact tip, rather than a single convex hull
  filling the crook. The cell uses an 8 mm neck radius and 10 mm nozzle radius; posts are 60 mm tall with centres
  80 mm from the beam centre. These CAD dimensions replace the initial draft's 80 mm height / 70 mm spacing and
  the original 9 mm neck / 13 mm nozzle radii. Seam side lengths remain 40 mm and the requested legs remain 5 mm.
  The full-cell planner checks 318,233 poses for the first post and 121,608 for the second; measured planning
  costs are approximately 112–177 s per post and 1–14 s per plate seam on this machine, separate from cycle time.
- ProcessKit checks the whole run before accepting an entry IK configuration. If the CAD tour's preferred corner
  cannot start a closed perimeter, the planner tries its other corners, preserving every seam and its direction.
  This is a reach/clearance decision; the CAD mission remains unchanged. The focused planning suite covers both
  a later entry branch needed to finish a seam and a different entry corner needed to weld a closed run.
- At corners, the roll search first tries the roll that continues the previous orientation by the wire's shortest
  swing without additional twist. Numeric roll proximity alone ignores the next seam frame's change. The discrete
  roll candidates remain alternatives for reach and clearance.
- The planner samples at 2 mm and enforces the compiler's per-joint continuity bounds before accepting a run.
  Individually reachable poses can otherwise hide a wrist branch jump until the arc is already up. A focused
  regression rejects such a path.
- Before ignition, each candidate's complete approach, weld, burnback lift and retreat is compiled using MotionKit's
  existing API, then the resulting native joint trajectories are checked against the cell. Trajectory samples are
  timed from the fastest joint's limit to bound travel between samples to 0.02 rad. Rejected candidates backtrack;
  no plan is submitted and no arc output is issued during validation. IK position accuracy is 0.05 mm, leaving
  headroom within the 0.5 mm compiled-path tolerance. Entry IK also uses the current arm configuration, since
  broad grid sampling alone can miss a reachable branch. If the CAD tour's chosen direction has no feasible entry,
  the planner tries reversed travel. It derives the reverse wire from the stored wire and seam tangent, reversing
  the push component and preserving the face cross-section component. No seam angles are guessed or hard-coded.
  Focused planning passes 44 assertions; full-cell execution passes on MuJoCo and the test backend.
- The cell owns its ready configuration (`WeldingCell.readyPose`); the preview writes that configuration into the
  scene's assembly state and uses it for CAD checks. The arm and its tool interface need no welding-specific method.
- Pre-path weld decoding is removed: a weld without an explicit segment path is rejected. ProjectKit's rejection
  check replaces its former migration check (131 assertions pass, commit `05f1b67f4`).
- Initial draft validation: ProcessKit's welder tests pass 52 assertions, weld planning passes 28, and the remaining
  process tests pass 23. The planning fixture chooses roll zero in free space (51 checked poses), then a quarter-turn
  beside a wall (126 poses); a blocked seam reports the colliding bodies and pose. Full cell validation is pending.
- Cell clearance uses 3 mm for arm and air motions and 0.5 mm for tool/work pairs in the working zone. The generic
  RobotKit default stays 5 mm. CAD inspection of X8's drive installation gives a 4.5 mm intentional gap at j2:
  the gearbox ends at 0.5 + 45 mm in the 90 mm housing, and the next tube extends back by its 40 mm radius.
  Thus the generic 5 mm margin rejects every welding configuration of that assembly; 3 mm retains positive
  clearance without excluding the gearhead or editing the arm. The runtime check uses the same configured margins
  on actual joint snapshots. No colliding bodies are exempted to obtain a plan.
- R3 and R4 landed before W4's final gate. They were merged from local main, and the remaining planner imports
  were repaired separately (`4f7e9ccaf`). ProcessKit still passes 52 welder, 44 planning and 23 process assertions.
- Full-cell execution reached all four runs, but the first post side measured a 6.98 mm leg: constant wire speed
  was overfeeding a trajectory slowed by joint limits. The correction stays in ProcessKit: validate the program's
  time law, then schedule wire rates as quantity per seam metre times each interval's actual progress speed.
  Held rates conserve the requested quantity over each interval; the schedule is bounded per native section,
  and the crater restores the recipe's wire speed. The motion and device execute the events together. Focused
  timing tests cover a tenfold slowdown, section offsets, event-budget coalescing and invalid time maps (11 assertions).
  The MuJoCo whole-cell check now passes: 106.5 s for four runs and ten seams, legs 4.9–5.1 mm,
  bead lengths 40 mm on each of the eight post sides and 180 mm on each plate fillet, tip within 0.1 mm,
  no clearance violation and no restart. The test backend also passes in 106.5 s with legs 4.9–5.1 mm,
  full bead lengths and no clearance violation or restart. The complete welder app gate exits successfully.
- Baseline timing changes are intentional consequences of W4's validated motion. The cell starts at shoulder
  0.25 rad instead of the arm's generic 0.4 rad, keeping the torch above the table. Entry selection now checks
  whole-path joint continuity and swept clearance instead of resolving an unchecked nearest pose target.
  The single-seam cycle is 20.6 s (formerly 20.2), and one arc-loss recovery is 22.0 s on MuJoCo / 22.1 s on
  the test backend (formerly 21.6). Both retain full 180 mm beads with no gaps; the undisturbed leg remains
  5.0 mm (4.8–5.1). Recovery retains one restart and 11 mm overlap; reducing its hump belongs to W5.
  The focused post cycle is 29.8 s (formerly 19.9), legs 4.9/5.0/5.0/5.1 mm, no restart. Its roll/entry
  must now clear the cell, and its turn is derived from wrist limits rather than the old fixed 12 mm ramp;
  MotionKit can slow the turn under those limits, with wire feed following the actual progress. The previous
  reach-only timing is not retained by bypassing clearance or angular limits. The in-air seam still fails with
  “the arc could not be held in 3 restarts”; crater dropout finishes with no restart and a whole bead;
  displacement by 12.3 mm leaves the tip within 0.1 mm of the real seam and the leg at 5.0 mm.
- Final W4 gates pass: ProcessKit 52 welder / 44 planning / 11 rate-schedule / 23 process assertions;
  RobotKit 27 tool / 33 process / 152 weld / 33 clearance assertions; RobotKit world 4,950 assertions;
  CAD bridge 157; ProjectKit 131. MachineKit smoke passes, including the complete mission and rejection checks.
  The generated tour covers 680 mm, with 386 mm air travel and 176 degrees of turning versus 846 mm / 290 degrees
  in discovery order. The app compiles against R5 and passes welder, arm and mobile. Arm remains 23.5 s;
  the MuJoCo mobile mission completes in 61 s and its obstacle round in 65 s with one replan.
  The whole-weldment test enforces 2 mm bead-length tolerance and 0.5 mm leg tolerance per seam.
  R3/R4 landed early and their import repair is separate; R5's package move is merged with ConvexDistance in core.
  W5 can start after this W4 sync, with the R0/R3/R4 prerequisites already present.

**W5. Weaving and multi-pass.** A MotionKit path modifier lays a weave (sine,
triangle or zigzag: amplitude, frequency, dwell at the edges) across the seam
frame, keeping exact timing and events. The motion check covers the woven path,
not just the centreline. Multi-pass seams get root, fill and cap passes offset
in the seam frame, the bead from earlier passes counting as work.

W5 design note while waiting for R3/R4 (2026-10-04; implementation has not started):
- Wrap `PosePrimitive` and retain its length as seam progress, so `PosePath` events keep their original distances.
  The lateral offset uses the CAD seam's material frame, independent of the torch roll chosen for clearance.
  Its first and second derivatives include the material frame's derivatives; zero amplitude returns the base path.
- Keep weave phase continuous across primitives. Convert a frequency in cycles per second to cycles per metre using
  the recipe's nominal seam speed. An edge dwell holds the lateral offset while forward seam progress continues.
  Piecewise patterns need explicit joins and one-sided derivatives; do not hide derivative discontinuities in a
  numerical approximation. Taper the offset to zero at sharp seam joins to preserve a connected path.
- Deposition follows actual seam progress per second, including kinematic slowdowns. The nominal wire/area ratio
  is the recipe's policy; lateral tip speed during weaving must not increase the deposited area per seam metre.
- Use one current saved weld representation: a non-empty pass list over one CAD path. Each pass carries its process,
  offsets along the path's face normals, weave and interpass dwell (zero when no cooling is requested). The common
  path remains the deposition station reference, avoiding duplicated or independently drifting seam geometry.
  Bump the then-current scene version and regenerate fixtures; reject older versions.
- For the required 10 mm example, split its 50 mm² area into root/fill/cap fractions 1/4, 3/8 and 3/8
  (12.5, 18.75 and 18.75 mm²). Derive offsets from the seam's face normals and previously deposited height.
  Earlier station geometry must participate in both grounded-work sensing and clearance before later passes ignite.

W5 implementation notes (completed, 2026-10-04):
- The intermediate 20.5/20.9 s seam timings and 106.0 s whole-cell cycle came from duplicate skill updates in
  `switch pass.update(...)`: the running pass's host clock advanced twice per snapshot. Native motion and deposited
  interior area were correct, but each 0.15 s start/crater dwell lasted only seven observed ticks. The strengthened
  saved-data check confirms both dwell values survive the codec. A focused sequencer regression fails with the
  direct-switch implementation; storing the returned status in a local before switching fixes it. On both backends,
  the focused app now observes fourteen ticks per dwell and restores ordinary/recovery times to 20.6/21.1 s,
  preserving one restart, 3 mm overlap, a 5.4 mm peak and no gap. The corrected full W5 app gate passes on both
  backends: all 10 seams in 106.5 s, legs 4.9–5.1 mm, exact bead lengths and no clearance violations. The in-air
  failure, crater dropout, displaced workpiece and post-chain checks also pass with the W4 baseline behavior.
- The full app quality checks pass on both MuJoCo and the test backend. Woven 7 mm: 6.998 mm measured leg,
  one strike, 27.17 s. Three-pass 10 mm: 9.999 mm leg, three strikes, 65.55 s. The later-pass strike checks verify
  preceding bead deposition, a tip within 0.6 mm of that bead's surface, and available deposited clearance hulls.
  The complete entry/weld/exit is checked clear, sampled every five simulation ticks; both beads cover the seam
  without gaps and end with the arc off. MachineKit smoke passes, including the CAD-derived 10-seam / 680 mm
  mission in four runs. Shared app checks pass: arm 23.5 s; mobile 400 mm in 1 s on both backends, mission 61 s,
  obstacle round 65 s with one replan and 416 mm closest clearance.
  Focused suites pass: MotionKit weave 738 assertions; ProcessKit 55 welder, 44 planning, 16 rate, 106 weave,
  13 pass-sequencer, 12 deposited-work, 19 offset and 23 process assertions; ProjectKit 138; CAD recipes 33.
- `WeldPassPath` intersects adjacent offset lines at CAD chain corners rather than leaving gaps between shifted
  segments. A closed chain includes its final join. Zero offsets preserve the exact original path object;
  skew/parallel joins that cannot meet and offsets consuming more than 45% of an adjacent side are rejected.
  Focused ProcessKit offset checks pass 19 assertions, including a lifted/expanded closed square and bounds.
  Recipe serialization now shares the single-pass weaving policy too: `fillet(7).step` includes its weave and
  face lift, and all multi-pass settings use the same unit conversion. Recipe checks pass 33 assertions.
- Pass skills are now created lazily after cooling, allowing each runner to compile clearance against the metal
  deposited by preceding passes. `WeldBeads` supplies measured station prisms in world coordinates; `MissionPlayer`
  transforms them to the robot base link and includes them in `ArmClearance`. No RobotKit API changes are needed.
  ProcessKit passes 12 sequencer assertions (including the fill factory observing the completed root), 12 bead-work,
  55 welder, 44 planning, 16 rate, 106 weave and 23 process assertions. App compile for the clearance integration
  passes 1,759 sources. New woven and multi-pass example entrypoints retain the CAD-derived seam and configure
  its target leg to 7/10 mm. The new focused `welder-quality` checks are being compiled and have not yet run.

- Runtime grounded work now accepts changing geometry providers. `WeldBeadWork` derives a convex triangular
  prism per deposited station from its measured leg and CAD face directions; empty stations contribute no metal.
  Queries use the live workpiece frame, cache unchanged prisms, and reject stations outside the query's seam
  interval before expensive hull work. The same local vertices are exposed for subsequent clearance integration.
  `WeldBeads` registers its deposited geometry with the simulated welder, so distance, ray and touch see earlier
  metal without changing RobotKit. Focused ProcessKit bead-work checks pass 12 assertions, including a later
  strike with only the root bead as grounded work, touch before ignition, moved/rotated frames, and reset clearing
  cached metal. App compile passes 1,759 sources / 16,112 functions. Later-pass clearance integration and the
  7 mm / 10 mm app gates remain open; this does not yet prove multi-pass execution quality.
- Scene artifact version 16 replaces the weld's root process with a required non-empty `passes` list over its
  shared CAD `path`. Pass offsets are two nonnegative distances in metres along the CAD face normals; spatial
  weave frequency is cycles/metre. Validation checks pass bounds, process/feeder limits, patterns and edge dwells
  that leave time to traverse the weave. Version 15 is rejected; the decoder also rejects a root `process`.
  ProjectKit passes 138 assertions, including a two-pass weave round trip and malformed pass settings. Existing
  fixtures are generated in tests; example previews now generate version 16 directly (no stored scene binaries).
  `WeldingMission` attaches the recipe's complete pass schedule. `MissionPlayer` evaluates each pass against the
  live workpiece frame when that pass starts, applies its face offsets and weave, and sequences it with `WeldPasses`.
  Cooling begins after a pass has completed its burnback/retract and confirmed the arc off. Sequencer tests pass
  11 assertions, including cancellation during travel/cooling and failure preventing later strikes. ProcessKit
  remains 55 welder / 44 planning / 16 rate / 106 weave / 23 process assertions. App compile passes 1,758 sources,
  16,100 functions against R6. Runtime earlier-bead grounding and offset joins at chain corners remain open,
  together with the required woven 7 mm and three-pass 10 mm app quality gates. The focused `welder-seam`
  check exits 0 on both backends: ordinary 20.5 s, leg 5.0 mm (4.8–5.1), 180 mm, no restart; recovery 20.9 s,
  leg 5.0 mm (4.8–5.4), 180 mm, one restart and 3 mm overlap, no gap or stray. These are 0.1/0.2 s shorter
  than the preceding focused build (20.6/21.1); this difference was subsequently diagnosed and fixed as duplicate pass updates (above).
- CAD-side `WeldingRecipe.passes` now chooses one pass through 8 mm and root/fill/cap above it (through 12 mm).
  Individual pass area determines wire speed, voltage and seam speed using the CAD wire's diameter, efficiency
  and feeder limit. Single-pass recipes now reject legs above 8 mm. Weaving starts above a 6 mm pass leg:
  amplitude is 20% of that leg, period 10 mm, and edge dwell 0.05 s. A woven first pass's centre opens toward
  both faces by one quarter of its leg. Fill and cap target alternate sides of the preceding fillet's exposed
  face (65/35 then 35/65 of its cumulative leg along the CAD face normals); optional cooling occurs only
  between passes. These offsets are recipe targets; runtime grounding and clearance still need validation.
  Focused `machinekit/tests/welding-recipe` passes 28 assertions: conserved area/volume, 7 mm weave settings,
  10 mm three-pass split, prior-surface offsets, cooling, and feeder/single-pass limits. This recipe policy
  is not yet connected to the saved pass schema or mission generation. R6 main `af673c4f4` merged cleanly.
- MotionKit's `WeavePath` wraps pose primitives without changing seam-progress length, feed or event distances.
  The lateral material frame supplies its axis and exact first/second derivatives separately from torch roll;
  product-rule derivatives include the frame's motion. A quintic endpoint envelope starts and ends on the seam
  with zero added velocity and acceleration. Phase continues across base primitives.
- Sine uses cosine half-waves between edges. Triangle uses equal linear traverses; zigzag uses a 3:1 outward/return
  traverse ratio. Edge holds consume forward distance at nominal seam speed within the requested cycle, so the
  frequency remains unchanged; holds that consume the whole period are rejected. Frequency helpers accept
  cycles/mm or cycles/s. Pattern joins become explicit primitive boundaries with one-sided derivatives.
- Focused command: `haxeon/scripts/haxeon run --project motionkit/tests/weave/haxeon.json` with the standard
  OCCT/library environment. It passes 738 assertions, including numeric first/second derivatives in a rotating
  material frame, zero amplitude, endpoint taper, edge holds, frequency units and unchanged event coordinates.
  Saved recipe integration, multi-pass schema and grounding, restart hump, and app quality gates remain open.
- ProcessKit's weld parameters can carry the spatial profile. `WeldingPlanRunner.pathOf` applies it per CAD seam,
  deriving the lateral axis from the travel tangent and open-face bisector; torch roll never supplies that axis.
  Endpoint envelopes meet at the seam corners while phase continues across seams. The same generated path is used
  for native preflight and execution, so preflight IK and swept clearance see the woven trajectory. The existing
  bead projection deposits the woven tip into seam stations without a separate travel-length normalization.
  Focused ProcessKit weave tests pass 106 assertions: a quarter-turn of torch roll leaves the weave unchanged,
  authored seam length remains unchanged, and a simulated woven pass measures a 7 mm leg with no gaps or stray
  metal and the prescribed total volume. This is a bead-model test; MuJoCo quality remains to be proven. Existing
  ProcessKit welder/planning/rate/process checks still pass 52/44/11/23 assertions.

- Recovery engagement now has its own sequence in ProcessKit, with the original engagement retained by default
  for other processes. Welding re-strikes at `WeldArcModel.MIN_WIRE_SPEED`, waits for the arc, and omits the
  initial pooling dwell over existing metal. The first strike and crater/burnback exit stay unchanged. The
  ignition-watch operation index follows the shorter recovery sequence. ProcessKit passes 55 welder / 44 planning /
  11 rate / 106 weave / 23 process assertions. Overlap-dose compensation and the measured restart peak were subsequently validated below.

- Restart backoff is 2 mm, with maintenance wire feed over the already deposited prefix and normal validated
  rates restored exactly at the interruption distance. The low-rate re-strike and omitted pooling dwell avoid
  depositing another full section into the overlap. The original 10 mm / full-dose overlap is removed.
  `PROJECT_SOURCE_ONLY=welder-seam` proves the result on MuJoCo and the test backend: 21.1 s with one restart,
  3 mm measured overlap, a whole 180 mm bead with no gap or stray metal, mean leg 5.0 mm and peak 5.4 mm
  (previously 9.4 mm). The undisturbed seam remains 20.6 s, leg 5.0 mm (4.8–5.1). The app asserts the
  restart peak is at most target + 1 mm. Focused ProcessKit rate tests pass 16 assertions; other process checks
  pass 55 welder / 44 planning / 106 weave / 23 process assertions. The app compiles 1,748 source files.

**W6. Real welder interface.** Map the channels to:
- the retrofit I/O board: an optoMOS relay for the trigger, an isolated 0–10 V
  output for wire speed and voltage, a Hall-effect current sensor, an isolated
  voltage input, and a separate touch-sense circuit;
- a robot power source protocol: Modbus TCP registers, or I/O.

Then carry them over RKD6 like other process channels, with the arc channel
going safe (off) on every stop.

W6 implementation notes (started after W5 main sync, 2026-10-04):
- R0 is complete on main: generation 6 / wire revision 12 naming is frozen and `RuntimeEndpoint` exists.
  `main` was merged before starting W6. `WeldContract` owns channel declarations and the six-value feedback layout;
  `WeldChannels` and `WeldSensor` refer to it. Arc is digital, wire is m/min, voltage is V, and an optional job is
  a nonnegative integer carried as an analog value. Arc and wire go safe on commanded stops; fault and emergency
  stop safe every output. Voltage and job may retain their setpoints on an ordinary stop.
- Device-side welding must use the scheduler's existing safe channel policy, including its link watchdog.
  A Modbus connection failure cannot rely on a final network write to stop the physical source: the register map
  must express a device watchdog/lease, and the fake server must enforce its expiry independently of the host.
  The same process mission must run through each backend rather than replacing it with backend-specific scripts.
- The virtual device now observes scheduler-controlled arc/wire/voltage channels through its configured welding
  profile. Deployment refuses unsafe arc/wire stop policies. Its ignition/current/power model latches no-arc and
  arc-loss faults; a generic `ProcessFault` stop safes every channel on the device before another host frame is needed.
  Three model tests and three framed-device tests pass; the latter cover ignition, abort, commanded stop, emergency
  stop, link loss, no-arc and arc loss. Seven focused existing protocol stop tests also pass. Feedback still needs
  its wire transport and host sensor mapping; the unchanged shared mission has not yet been validated on this backend.
- RKD6 keeps its frozen generation name and advances to wire revision 13 for generic `SENSOR6` feedback packets.
  The protocol's pre-hardware policy requires a revision bump for wire changes; revision 12 is rejected, with no
  compatibility path. Sensor packets carry a compiled slot, device ticks, sequence and finite numeric values;
  welding semantics remain in ProcessKit. The schema lock/codecs/current shared vectors are regenerated. Nine Rust
  wire tests and the C++ codec/vector test pass. Device publishing and runtime snapshot mapping remain to be connected.
- The virtual welder publishes all six feedback values in `SENSOR6`, with a configured sensor slot and device
  acquisition clock. Its C interface exposes profile configuration before deployment and grounding changes for
  host tests. The RKD6 endpoint packs samples into the existing runtime sensor pool, retaining source/reception
  times and sequences. Wrong-session, stale-sequence, backwards-time and aggregate pool-overflow packets are ignored.
  Four framed virtual-device tests and the native endpoint suite pass, including sensor metadata, values and stale
  packet handling. The host's native endpoint test uses a mock transport; the unchanged welding mission still needs
  to exercise the complete virtual-device link and the Modbus backend.
- The retrofit policy lives beside board configuration and maps an optoMOS trigger, two external 0–10 V outputs,
  calibrated Hall current/isolated voltage inputs and independent digital touch. Current derives arc established;
  no-arc and sustained high-current/low-voltage faults latch and safe the outputs. A persistent short uses the
  existing wire-stuck code 3; brief MIG shorts reset the persistence timer instead of faulting.
  Nucleo's optional PA4/PA5 DAC, PB0/PB1 ADC, PB2 trigger and PB10 touch profile passes `cargo check --offline`,
  with HAL traits checking analog pin capabilities. Three virtual I/O tests pass for scaling, feedback, no-arc,
  short persistence, reset and invalid command safety. The bench firmware remains a virtual-output UART image;
  the pin profile is defined and checked, but no physical welding firmware is enabled or flashed.
- Modbus foundations are in ProcessKit: MBAP framing with big-endian words, holding-register reads/writes,
  engineering-unit scale/offset data, swappable output/feedback addresses and bit masks, and an optional job register.
  The current register encoding is unsigned 16-bit; unsupported wider or vendor-specific encodings are not silently
  reinterpreted. Every map requires an independently enforced device lease of 20–1000 ms; a source without that
  watchdog needs an external safety interlock before this adapter can satisfy link-loss safety.
  The focused Modbus suite passes 37 assertions, including malformed frames, setpoint overflow and invalid maps.
  This proves the codec/map foundations only; TCP transactions, the in-process fake and mission integration remain open.
- The nonblocking Modbus TCP client now executes bounded, acknowledged transactions through NativeKit. Its stream
  decoder handles fragmented and coalesced MBAP records; responses must match transaction, unit and function.
  An in-process fake uses a real loopback socket and an independent device watchdog clock. The focused suite passes
  74 framing/map/stream assertions plus real TCP setpoint writes, feedback-bit reads, connection-fault detection and
  arc/wire shutdown after the connection drops without a final write.
  NativeKit's transport worker can wait 100 ms before noticing outgoing data; a 50 ms request timeout was therefore
  invalid. The client uses a bounded 500 ms default; the TCP test uses a 1 s device lease. The adapter must budget
  lease renewal against transport delay instead of assuming a write is applied synchronously. Focused TCP tests need
  the existing app native directory on `LD_LIBRARY_PATH` for `libnativekit.so`.
  The `WelderOutputs`/`WelderFeedback` adapter and unchanged process mission are still pending.
- `ModbusWelder` now implements both existing welder interfaces. Its owner polls acknowledged atomic setpoint/lease
  writes and a coherent feedback block; initialization begins with the source off. Stop discards unsent ignition
  commands and sends arc/wire off; a lost connection faults feedback while the independent device lease expires.
  Output registers, including the lease and optional job, must be contiguous, preventing writes into unmapped
  vendor registers. Feedback must fit one 125-register read. The lease must exceed two bounded transactions plus
  100 ms owner allowance. The adapter test uses a 300 ms transaction bound and 1 s lease, rather than the generic
  client's 500 ms default (which is intentionally refused with that lease).
  Supply faults and connection loss use the existing supply-drop/arc-loss code (2), preserving RobotKit's frozen
  external sensor contract (codes 0–3). Adapter diagnostics expose the detailed cause separately; introducing codes
  4 and 5 in the draft was incompatible with that contract and was removed. Feedback is validated before publication.
  The fake safes and clears stored ignition on a supply
  fault, so clearing it cannot reignite. Tests pass: 78 focused assertions plus TCP safe initialization, ignition,
  scaled feedback, stop/restart, supply fault, explicit restart, link-loss fault and watchdog shutdown; affected
  tool regression suites pass 27 tool / 33 process / 152 weld / 33 clearance assertions.
  These are adapter-level checks; running the unchanged welding process/mission on all three backends remains open.
- `WelderChannelBinding` forwards executed channel transitions through the device-neutral outputs/feedback boundary
  and polls the supply continuously. It does not consume the runtime's event queue or rewrite the authored program;
  the runner retains its existing channel commands and tool-sensor waits. Repeated off samples do not discard queued
  feedback reads. Stop inhibits ignition until the robot's arc channel has actually reported off, preventing stale
  on samples from reigniting a stopped source. Invalid channels/feedback and reported faults safe the outputs.
  Focused binding checks pass for unchanged values, channel transitions, continuous polling, stop inhibition and
  invalid setpoints; the 78 Modbus assertions and TCP adapter tests remain green. Runtime sensor publication and
  complete CAD-mission execution through this binding are still to be connected and verified.

- `WelderRuntimeBinding` now publishes supply feedback through RobotKit's existing external-sensor API, preserving
  authored sensor identity, mount, source timestamp and explicit clock domain. Transport polling time is supplied
  separately from the observation timestamp. Publication errors safe arc/wire, and sequence advances only after
  successful publication. Focused checks use a real in-memory runtime: six-value frame/mount/clock preservation,
  fault code 2 publication, safe outputs and backward source-clock rejection. The 78 Modbus assertions and real TCP
  adapter/watchdog tests pass; the fault-contract change also passes 27 tool / 33 process / 152 weld / 33 clearance.
- **W6 stopped at the ownership boundary; not complete or landed.** The full unchanged CAD mission has not run on
  the RKD6 virtual welder or Modbus fake. The virtual board's C ABI can configure the welder only before its session,
  but `robotkit/runtime/src/virtual_device_endpoint.{hpp,cpp}` creates and privately owns that board without an
  initialization or tool access hook. `VirtualDeviceOptions`, `Simulation`, `robotkit_simkit.h` and the simulation
  native adapter likewise expose no configuration, grounding-input or tool-feedback access. RKD6 numeric packets
  reach native snapshots, but the Haxe snapshot layout accepts only encoder/IMU/lidar native sensors; `tool_weld`
  remains an authored external sensor. A clean completion needs generic endpoint/device initialization and numeric
  sensor access, with welding configuration, CAD grounding and external-sensor publication owned by ProcessKit.
  These generic host endpoint/simulation files belong to the restructuring session under the handoff. The goal
  explicitly requires stopping when finishing needs those files beyond post-merge compile fixes; no such edits
  were made. Resume after that session supplies the hooks or the ownership restriction is explicitly revised.
  The Modbus CAD-mission harness, cross-backend stop/abort/fault/link-loss mission checks, final W6 app gate and main
  sync remain open. Local main remains `757127cf01605ef843a7e24c22b74a0ee13e6c61` (W5).

### W6 resumed: host hooks implemented; latest-main regression blocks the mission gate

The user explicitly authorized the endpoint/simulation extensions after the ownership stop above.
Local main `38601ac61c60461548899007ef9db33d476a801a` was merged as `2c5bab9ac`.
The conflict retained both welding safety validation and main's active-actuator subset support.

- Generic virtual peripheral profile parameters, numeric inputs and cached sensor observations now cross the host
  interface. ProcessKit owns the welding profile, derives grounding from the CAD including deposited metal, and
  publishes on the authored external sensor. Explicit external-slot routing prevents welding values from being
  mislabeled as native encoder data. Device epochs retain increasing host publication sequences and have distinct
  clock identifiers. STOP6 is processed before a paused simulation clock freezes, with unsent UART work discarded.
- The arm is a servo model, so physical stepper `DeviceBinding` correctly refuses it. A virtual-only servo adapter
  derives its observation grid from the authored encoder, gearing and speed, capped at one count per board tick.
  It exposes the resulting joint error budget (0.000100692 rad in this cell), without editing the CAD motor or
  claiming a physical servo deployment is implemented. The native braking bound uses the existing mission policy,
  2 rad/s², tightened by any lower authored bound; it is not an invented motor acceleration.
- The Rust welding profiles now use sensor indices generated from the canonical ProcessKit channel contract.
  The app can select virtual-device or supplied Modbus feedback; that same feedback drives bead deposition.
  A focused harness loads the unchanged single-seam CAD mission. Modbus uses a real loopback socket, an independent
  server watchdog clock, CAD grounding, and wall-clock pacing instead of advancing motion ahead of TCP responses.
- **Passed:** native runtime build; simulation ABI audit on Linux, Windows, Intel macOS and ARM macOS; host RKD6
  ignition, numeric sensor metadata, stop/abort/estop, link loss, arc loss, reset, shutdown with a frozen clock, and
  exclusion of external slots from native encoders; 13 Rust virtual/profile tests; generated contract check;
  78 Modbus assertions plus binding/TCP/watchdog checks; 27 tool / 33 process / 152 weld / 33 clearance assertions;
  focused app compilation. These component results do not prove the unchanged mission gate.
- **Failed, outside W6:** the CAD mission reaches plan submission and fails at 0.03 s with
  `plan chunk [0,4] of 26 ... Array index out of bounds`. On latest main,
  `robotkit/core/haxe/robotkit/execution/ExecutionPlanSubmission.hx:107–108` defaults and validates
  `controlAcceleration` against the segment count. `RobotRuntime.hx:240` reads one entry per joint. The focused
  reproduction proves a six-joint, four-segment plan has only four control accelerations and fails with
  `Control-acceleration defaults are sized by segments instead of joints`.
  Reproduce with the brief's kit environment and
  `haxeon/scripts/haxeon run --project processkit/tests/device/haxeon.json`.
  Both default sizing and length validation need to use the joint count. These unrelated main files were not edited.
- **Stop required:** the user requires reporting an unrelated main regression instead of repairing it in this task.
  W6 remains incomplete. The Modbus CAD mission, cross-backend mission shutdown checks, final welder gate and
  arm/mobile checks (shared app code changed) remain open. No MachineKit code changed in this resumed work.
  Main was not advanced to W6 and remains `38601ac61c60461548899007ef9db33d476a801a`.
  The merged main records haxeon `8521d494e43233d6c0433e831e1219aa24caa88d`, which is absent from this submodule's
  local objects. The clean submodule working copy remains at `4f1ac30fec7ec8a28e9ae84e1979027387753292`; checks used
  that existing compiler. No pins were manually changed or fetched.

Resumed W6 commits (branch only):

- `2c5bab9ac499cd9ee531fdc20ef3846ff8267ea8` Merge main into mobile-welder for W6 host integration
- `3dac0dc69d4d8508e312d0221749bc3972b4cc5f` RobotKit: expose virtual peripheral profiles and numeric device observations
- `a084f1a1406f6a0a558e225535631d7db59a7c99` ProcessKit: generate the device welding sensor layout from its channel contract
- `71eb2bff05174acec86c47bb466a52cd8b7e9594` ProcessKit: reproduce the main plan control array length regression
- `1f898b2ea4c323379c62aecd73a20c67828c121f` RobotKit: route external device sensors outside the native sensor layout
- `1809a3b098519856a80143e4efa26d3c8c15bab5` RobotKit: derive virtual servo command grids from model drive data
- `68034eb23837750bbc6ff4d2367f267209455477` ProcessKit: connect CAD welding observations to external supply backends
- `bde03e2e139eef80bc37050397050a93b3e4f620` App: exercise an unchanged CAD weld mission through RKD6 and Modbus

### Phase 1 commit ledger at the W6 ownership stop

First-parent task history, including main sync merges; W6 is unfinished.

W4:

- `3106781d543edc7173253da37a03d1b57118bd82` Robot welder handoff: synced with main 712019dbc, RobotKit restructuring R0/R3 constraints
- `c67506284f7d7851b59cdd967f7b1ee94b9928cd` Robot welder handoff: coordination with the RobotKit restructuring (sync points A and B)
- `05f1b67f44e0871f247032e7063382ad6f269dfb` ProjectKit: reject weld steps without a path
- `e8eb7795a90490a3eef968ec4a1ce2862c497555` Merge branch 'main' into mobile-welder
- `6d8c9a1199d018bb13d53ab008b559de4a528109` RobotKit: check swept arm clearance between convex hulls
- `0f8c82e9530aa4ebfc382d16dc82e526e8010bbc` ProcessKit: plan weld paths with reach and clearance
- `cceb415023a424b45efd0b327c28805962a49d56` ProcessKit: reverse weld runs when their entry is unreachable
- `0badaeae682900bf090b32d2b2c24c87ade6e567` Merge branch 'main' into mobile-welder
- `4f7e9ccafa81c2b83410c9e3a6ea6a376dcfb653` ProcessKit: follow the extracted weld plan namespace
- `0c248c7e153b12460bf31c2d74631145db424054` ProcessKit: schedule wire feed from validated seam progress
- `362e0a64fca10cf9a5d00c72e77e48da26cf205e` MachineKit: derive torch stickout and split its collision bodies
- `8d9a034e5e37920025663ea14163ef73c6f01ca1` MachineKit: generate the welder mission from every declared seam
- `e7879f9057b4fea563cb278b2acae522814e5607` App: check complete welder missions against swept clearance
- `44604b5a4fba60ee841d4617d51175d7d452d377` Merge branch 'main' into mobile-welder
- `b6f588d3e920d3cde79146b7b052ec4169e1cbe5` MachineKit: record W4 clearance and process timing decisions
- `1245b8c9923212228e33fd1bded5cabfe520d148` MachineKit: complete the whole-weldment W4 validation gate

W5:

- `ced4a77e3322bfb851e29ce2ee9ecf0442cf568a` MotionKit: weave pose paths in authored seam progress
- `3dbedfd1b6a50fa82c718dd70ee176cf2ec7ceca` MotionKit: ignore generated weave test builds
- `30ef670b637ce7e9330775db09e55ce7456d36d4` ProcessKit: validate and execute woven weld paths in the CAD frame
- `c6e936c4300c97555171fd59c627741ac5e646c3` ProcessKit: separate re-strike engagement from the initial dwell
- `761543995199f60db9b9a73856ab64d58fb593be` ProcessKit: limit restart deposition over the existing bead
- `e3ee4ea8fdec697e4cec20fa50ba970b96496a83` Merge branch 'main' into mobile-welder
- `aa31a409c01c0ef626f41846c76ce7e0e2fd73b6` MachineKit: derive fillet pass recipes from deposited area
- `401da9d020795c99fef491b052ad5c79dc2bf4a2` ProcessKit: sequence weld passes with interpass cooling
- `2b1e24b489f1f12a89e3c553e7b9f79aaa407c91` ProjectKit: represent welds as passes over a shared CAD path
- `0ec3f5b545bb2345e663eb17b63296edff2fd1be` ProcessKit: ground welds on deposited bead geometry
- `c8f451a340ee54153669cf59fdf6ec7a8e8b49a4` ProcessKit: plan later passes against deposited weld metal
- `9832c564ba0b41a78d765591c49d807193b8adad` ProcessKit: join offset pass paths at CAD chain corners
- `a5a0b4e94689602089660d42f904095298318c19` MachineKit: generate and verify woven and multi-pass weld examples
- `23c5b95933e09a22970881eea121aae277a7e059` ProjectKit: verify weld pass dwell round trips
- `e3267f30916242474f6061f4c75af009ff70d201` ProcessKit: update each running weld pass once per snapshot
- `4d1734becd08035a1db5c33b3ad0e887cf70e6a7` ProcessKit: record corrected W5 app validation
- `757127cf01605ef843a7e24c22b74a0ee13e6c61` ProcessKit: complete W5 validation record

W6 (partial, branch only):

- `b8d552a6f9e37f25132c5af2792dadad6ae07933` ProcessKit: centralize the welder channel contract
- `9bda6e6b6fd2023a6abce247e72749594949b9c3` RobotKit: model a welder in the virtual device
- `b67f12ba60f2cd9a9bb037017ea97249a2df890a` RobotKit: safe the virtual welder through device stop policies
- `71f5fb745d0f879e9e5004077ce7b77779722d79` RobotKit: carry numeric sensor samples in RKD6 revision 13
- `113affcec3bff12bbf1eb403658f01f4039160b5` RobotKit: publish virtual welder feedback into runtime sensor snapshots
- `e17f2cd9415069d9a311f81b8ca1396f7f230465` RobotKit: define and check the retrofit welding I/O profile
- `994cb63c5e3d64571f2cdcb0bc344688fb210716` ProcessKit: ignore generated Modbus test builds
- `2e34f4f8e3e6264b65cd7c47a5779f23eacd3b91` ProcessKit: define Modbus welding register maps and TCP frames
- `e5bc4e5654bd393a97a1b5e7ba60289103da0ac7` ProcessKit: execute Modbus TCP transactions against a watchdog fake
- `a1a81fdb0ac14b798ffab719fc7f76c2289d4481` ProcessKit: adapt Modbus supplies to the welder process interfaces
- `51da75921e7ee75fa8301973ff574c2e7c10dbf3` ProcessKit: bind executed welding channels to device-neutral supplies
- `abcc33df689f435072e3a262e04e20dc4f2726d2` ProcessKit: preserve the external welding sensor fault contract
- `d3178440cbfbadcb24d9fa7a827497a379ba6b51` ProcessKit: publish supply feedback through authored welding sensors

## Phase 2: mobile welder

These are the hardware choices made on 2026-10-02: a 48 V LFP pack (16s,
about 25 kWh for a shift) feeding a 48 V to 230 V pure-sine inverter (8–10 kW,
low-frequency type) that feeds the same single-phase power source as phase 1.
The arm, base and computer run from the pack through isolated DC-DC
converters. The pack floats (not connected to the chassis), and the work clamp
goes to the workpiece only.

**P1. On the mobile base.** `MobileBase(RobotArm(torch))`, with the power
source, inverter, pack and gas cylinder on the base. If they don't fit, the
base gets a variant with a larger plate. The power source's `mains` port mates
to the inverter instead of the wall. MachineKit gains `Inverter` and
`BatteryPack` (capability `BatteryStorage(nominalVolts, capacityWh)`).

**P2. Stations.** Choose the parking poses from reachability (RobotKit
construction M8): the fewest stations that cover every seam at its torch
angles, then order the stations and the seams within each. The mission becomes
`goTo` and `weld` steps.

**P3. Finding the part after parking.** The base parks with ±20 mm and ±2° of
noise (realistic AMR localization). Touch-sense search moves on two or three
faces near each station's seams give the workpiece's offset, and every seam
frame at that station is corrected by it. Test: with injected noise, the seams
still pass the leg-size check.

**P4. Energy.**
- A simulated 48 V pack integrates the welder's `weld.power`, the arm's draw
  (from joint torques and speeds), the drive's, and a fixed load for the
  computer into `BatteryState`. Its voltage sags with charge and load, and
  below a cutoff the arc can't be held.
- Before each seam, the mission checks there's enough energy left for the whole
  seam plus the drive to the dock. If not, it docks and charges first, because
  a seam must not stop part-way.
- The inverter's efficiency is a parameter (about 0.92; the whole chain is
  about 0.78).

**P5. Seam tracking (stretch).** SensorKit gains a laser line profiler built on
depth rendering. The seam is found before welding and corrected during it
(Lane D servoing).

## Order

W0 → W1 → W2 → W3 is the core: one seam from CAD, welded in simulation. W1
carries the modelling risk, because seams have to come from geometry, not from
authored lines. W4 completes the cell, W5 is process quality, and W6 is the
step to hardware. Phase 2 starts after W4.

Dependencies:
- W4's collision checks lean on the collision plan's CL3/CL4, with a fallback
  until those land.
- W1 leans on topological naming's edge persistence, which TN9 covered for edge
  picks.

## Progress

| Step | State | Commits |
| --- | --- | --- |
| W0 | done | tool-agnostic arm; welding parts and capabilities; cell, checks, Start entry |
| W1 | done | seams found from member faces (`WeldSeams`, `WeldSeam`, `Weldment`); workpiece with a tube frame; checks |
| W2 | done | work clamp and derived grounded work; `torch` robot tool in the scene artifact; `SimulatedWelder` + `WeldArcModel`; `WelderProcessDevice`; tests |
| W3 | done (+ hardening: paths, live workpiece frame, exit crash, safety tests) | `weld` mission step; `WeldSeam` skill and `WeldBead`; process engagement and `WeldingPlanRunner`; weld metal part and recipe; bead as runtime geometry; welds on MuJoCo and the test backend, restart with overlap |
| W4 | Done (2026-10-04) | Whole CAD weldment: 10 seams / 680 mm in 4 runs; swept clearance and derived corner turns; 106.5 s on both backends, legs 4.9–5.1 mm; affected gates pass. Timing changes recorded above. |
| W5 | Done (2026-10-04) | Seam-progress weave; CAD-derived pass recipes; deposited bead grounding and clearance; scene schema 16 rejects older versions; smaller restart hump. Woven 7 mm measures 6.998 mm, three-pass 10 mm measures 9.999 mm on both backends; all affected gates pass. |
| W6 | Done (2026-10-04) | RKD6 numeric feedback and virtual welder; checked retrofit profile; Modbus map/adapter with independent ProcessKit owner; unchanged seam and all six shutdown cases pass. Full welder, arm, mobile and MachineKit smoke gates pass; phase one lands on local main. |
| P1 | Done (2026-10-05) | Mobile welding carrier, insulated storage and converter service graph; CAD fit/mass checks and both-backend carrier movement pass. |
| P2 | Done (2026-10-05) | Minimum verified candidate cover: 2 stations / 10 seams; complete goTo/weld/stow mission passes both backends in 270.3 s; affected milestone gates pass. |
| P3 | Done (2026-10-06) | Executed touch searches, corrected registration and checked live stow; both-backend mission and milestone gates pass. |
| P4 | Done (2026-10-10) | CAD battery/dock profiles; measured load and sag integration; complete full-pack and dock/charge/resume missions on both backends; executed voltage cutoff, parking precision and affected milestone checks pass. |
| P5 | Open; required | Rendered-depth laser profiler and executed live seam correction. |


### W6 latest-main retry: nonzero device start anchor blocks the mission

User authorized the plan-control regression repair and continuing W6. Local main had advanced to
`1484b924d9789334503781fce4ec1515021fdc6c` (machine tending MT5); it already contains the joint-count
control-acceleration correction. Merge `95f6109ca` preserves both pneumatic/velocity simulation tails
and appends virtual peripheral fields after them; regenerate the four-platform simulation HXI.
Commit `aab794fa8` extends the focused control-array reproduction: six joints/four segments produce
six defaults, accept six explicit accelerations and reject four. The test passes with main's recorded
compiler `8521d494e43233d6c0433e831e1219aa24caa88d`, now checked out locally without changing the gitlink.
Fetching that object succeeded; automatic recursion reported unavailable `vendor/hashlink`, but the
existing local tools work and the focused app compiles (1810 files, compiler 21.953 s).
The merged RobotKit native runtime builds successfully, using the prebuilt OCCT install.

The unchanged RKD6 CAD seam mission still fails at 0.03 s before motion/ignition:
`runtime.submitPlan failed with RobotKit status -2` (`RK_ERROR_INVALID_STATE`). Temporary native
diagnostics identify the start-state guard in `RobotRuntime::submit_plan`: joint 1 has requested and
polynomial start position -0.25 rad, but held commanded anchor 0 rad; all start derivatives are zero,
with position/velocity/acceleration tolerances 0.005/0.02/0.2. The virtual endpoint derives this initial
joint position from the CAD transmission offset. Generic runtime construction/reset initializes its
commanded anchor to zero and does not establish it from the initial device observation. This needs
an explicit generic initialization policy, not a welding tolerance increase or a fabricated CAD offset.
Diagnostics are removed from source and the native runtime rebuilt cleanly.

Per the user's stop rule for unrelated main errors, W6 pauses here. Modbus mission, mission shutdown
cases and final welder/arm/mobile gates remain pending; no W6 cycle time or bead result is claimed.
Main is not fast-forwarded to incomplete W6. The next authorized repair must establish the initial
held device state once, retain commanded anchors after execution, and verify nonzero deployment
origins and reset before retrying the same mission.


### W6 initial-anchor repair: passed; short Cartesian segments block qualification

The user authorized the generic held-origin repair. The first **validated** observation now seeds
untouched joints' commanded anchors once, after construction or reset. A command or plan already
owns its anchor, and later observation drift cannot move it. The focused native runtime suite passes,
including nonzero -0.25 rad initialization, subsequent drift, reset to -0.4 rad and existing following-error
and held-command checks. No changes to `RobotRuntime.hx` or `RobotArm.hx`.

RKD6 then exposed missing startup integration: its plan clock needs two synchronization observations,
so the app now waits on an explicit virtual-device readiness query before feeding the first mission.
Readiness clears on rebuild/reset; once started the mission continues receiving failures. This is a
native endpoint fact, not a fixed delay. Four-platform simulation ABI audit, native rebuild, focused
host welding shutdown/readiness test and app compile pass. The host test still verifies stop, abort,
emergency stop, link loss, grounding fault and synchronous stop, with arc/wire off, and reset.

The virtual servo link defaults to configurable 3 Mbaud: the first six-axis polynomial chunk requires
1,423,437 baud, above the stepper-oriented 921,600 default. A separate 2% acceleration planning reserve
covers the clock fitter's up-to-0.5% rate adjustment and float polynomial conversion. Physical/native
limits remain 2 rad/s²; ordinary simulation defaults remain unchanged. Without the reserve, conversion
correctly rejects joint 0 acceleration 2.0005428791046143 against limit 2 and tolerance 0.000002.
Device conversion errors now retain these values for diagnosis. The focused device-converter suite passes.

With these changes the unchanged CAD seam mission executes the initial motion. At simulation 2.47 s,
it fails submitting Cartesian plan chunk [0,199] of 672 (events=0, jerkUnchecked=true), with status -10:
`Rkd6Endpoint: plan exceeds serial qualification: minimum_baud=18446744073709551615 minimum_queue_depth=4`.
`minimum_baud` returns UINT64_MAX when the shortest converted segment is at most the configured
2 ms per-segment processing allowance. Increasing baud cannot qualify this plan. Resolving that requires
a generic trajectory-generation or buffered-queue qualification design; it is outside the authorized
held-anchor repair. Stop here under the user's scope rule rather than bypass the native qualification.
No full bead/cycle result is claimed. Modbus mission, mission shutdown coverage and final welder/arm/mobile
gates remain pending. W6 is incomplete and not fast-forwarded to main, still
`1484b924d9789334503781fce4ec1515021fdc6c`. The worktree uses main's recorded haxeon revision.

Commits for this retry:

- `5b99eb1bc7232a514d7c9162ff2e13a3048de4c8` RobotKit: establish held origins from initial device observations
- `eae3c12bf0de5afcf62a1a8c591df2f04b358355` RobotKit: expose virtual device plan readiness
- `70e6ab5dd7e704852a2c2110727ffcf0533c9b71` App: wait for virtual device clock qualification before welding
- `2daa96c825b93c60cd4340582e236236b8c39fe9` RobotKit: report rejected device conversion limits
- `fd82c53d704cba654963343e74e5dd00e3ad8cfc` RobotKit: configure virtual servo link and planning headroom
- `28233766033c792226f513b8db14a646ae0db416` App: apply virtual servo acceleration headroom to weld planning

### W6 buffered-link repair: unchanged RKD6 CAD mission passes

The user authorized buffer-aware serial qualification. Main's MachineKit restructure is merged as
`083aa07211212a4d0eab21089998f703019fdf4e`, from main
`a5d1e7e4008a8970fb7f627e124881aa4d4e7659`; the focused app compiles with its new hierarchy/facets.

Choose qualification in the native device-link layer, preserving CAD polynomials and process events.
Commit `5c20666415cf1d306899c9ace13b42bc8a5e2c52` qualifies actual converted row durations against
finite FIFO refill deadlines. A prefetched initial queue permits bounded short bursts; retained
refill debt prevents later chunks from borrowing a new full queue. Revisions replace only their
future rows, and retired rows fold into bounded scheduler state. Admission accounts for exact
serial frame sizes, owner-tick whole-frame batching, queue-release guards and clock uncertainty.
Startup reserves the prefill and actual queue/event/commit serialization before playback.

The configured 2 ms processing allowance is documented as one-way target-streaming latency,
so it stays a pipelined latency guard rather than being charged as serialized CPU service for
every row. Baud determines serial service time. Sustained overload and unbufferable bursts still
fail admission before any queue or segment write; CAD trajectories are not coalesced or stretched.

Focused endpoint tests pass, including equal-average streams with different burst order, finite
prefill, continuation debt, sustained overload, pipelined latency, owner-cadence throughput and
existing replacement/clock/backlog checks. Native runtime rebuild and host welding shutdown/
readiness checks pass. The unchanged RKD6 CAD seam mission passes at **20.36 s**, mean leg
**4.99734 mm**, bead **180 mm**, no gap, and arc/wire off at completion. This is the first complete
W6 RKD6 mission result. Modbus mission, mission shutdown cases and final app gates remain pending;
W6 has not been fast-forwarded to main.

The first full Modbus CAD mission exposes a separate owner-scheduling issue. The focused app compiles,
but its fake server eventually reports `client=Modbus response timed out, requests=3` before a complete
bead. Preparing CAD before opening TCP removes the long compiler gap, and initializing at supply
attachment removes the early rebuild gap; neither makes the synchronous setup/planning thread a
bounded transport owner. The harness now preserves the client fault in its error instead of masking it
with the subsequent server receive failure. No Modbus mission result is claimed.

Next choose an explicit ProcessKit transport owner that keeps Modbus I/O and watchdog refresh polling
independent of synchronous CAD/mission planning, with synchronized setpoint and feedback exchange.
Do not increase deadlines or suppress timeout faults to make the mission pass. Prove shutdown and
link-loss behavior through that owner before running the remaining W6 gates and landing W6.

### W6 independent device owner: Modbus mission passes

The user authorized the independent-owner architecture. `PolledWelderDevice` separates a nonblocking
supply from its host scheduler; `WelderDeviceOwner` owns all adapter calls on one thread. Planning
publishes only desired arc/wire/voltage to a mutex-protected latest-state mailbox, and reads copied
feedback snapshots. There is no growing command queue. Stops clear ignition and wire under the same
lock used to apply setpoints; fault inhibition is latched, healthy feedback alone cannot re-ignite,
and explicit reset clears the latch without replaying old commands. Close services an off request
until acknowledgement or a bounded 2 s attempt, then closes the connection; hardware retains its
independent watchdog. The Modbus adapter and vendor register map remain transport-specific, while
the owner is ProcessKit device policy. The fake hardware has its own clock/thread too.

The focused Modbus gate passes: 78 map/frame assertions, channel-binding checks, real TCP adapter/
watchdog cases, and new owner cases covering a 1.5 s caller stall (longer than response timeout and
lease), isolated snapshots, stop priority, explicit reset, supply faults and dropped connections.
The unchanged Modbus CAD seam now passes at **21.10 s**, mean leg **4.99734 mm**, bead **180 mm**, no
gap, with the fake's arc/wire off. TCP round trips extend ignition-feedback waiting relative to RKD6;
CAD geometry, trajectory and weld deposition values are unchanged.

Mission shutdown coverage exposed a device watchdog gap at rest: an ignition dwell could finish
before the lost-link timeout, disabling the motion-only watchdog while the arc remained on. Device
event policy now supplies a generic `requires_link` fact when a safe-on-stop channel differs from
its safe value. The scheduled core checks the lease during such process activity as well as motion;
completed safe programs retain their existing idle behavior. Focused scheduled-core tests (16),
event tests (3), Rust virtual-device tests (14), native rebuild, host shutdown/numeric-feedback tests
and Nucleo `cargo check --offline` pass. The host link-loss test now ends its dwell before cutting
the link and requires numeric arc-off feedback, rather than checking only physical channel outputs.

Commits for this repair:

- `f4d5abcdf8b925cf4f060ebb559dda1c7d4e9ca9` ProcessKit: move the shared Modbus fake into its test package directory
- `f5c2d1bd207df6ff27611f67dfe32e03f73b5d25` ProcessKit: resolve the shared Modbus fixture by its explicit package
- `2a9977f51556ed4596c95d46ebca9f602cbe1244` ProcessKit: service welding devices independently of planning
- `c7eeb86ef31da49666c69224555fcb2efb2160e3` App: run the Modbus weld mission through its independent device owner
- `d7a5e443e85828050df83443df3a35842b1e9854` RobotKit: enforce link leases for active process outputs at rest

All six active CAD mission shutdown cases pass on RKD6 and Modbus: stop, abort, emergency stop,
simulation pause, supply fault and link loss leave arc and wire off. RKD6 link loss is rechecked after
the lease repair, with a generic runtime fault even if the welding sensor itself reports a clean off.
The Modbus repeat is **20.92 s**, with the same leg and bead; actual TCP scheduling introduces small
ignition-feedback timing variation. `52316f89b6d75952b25000e2c9f03344071af371` records those mission tests.

`ed6409f803b9b10dd94d9a12fb5a4e72344691ce` refines device event policy to track applied output values,
including safe-on-hold values that are not restored on resume. Four event-policy tests and five focused
Rust welding cases pass. The final app compile passes (1835 files, compiler 26.974 s).
Final app gates are still being checked; W6 is not yet landed.


### W6 final gate record: owner repair complete; mobile baseline blocks landing

The independent-owner repair and mission shutdown coverage are committed and validated. The final
`PROJECT_SOURCE_ONLY=welder` gate passes once, including both complete weldments and all standard
seam/recovery/quality cases. Its main results match W4/W5:

- Whole weldment, both backends: **106.5 s**, 10 seams / 680 mm, legs **4.9–5.1 mm**, no clearance violation.
- Single seam, both: **20.6 s**, mean leg **5 mm** (4.8–5.1), bead **180 mm**, no gap.
- Arc loss, both: **21.1 s**, one restart, 3 mm overlap, peak **5.4 mm**, no gap.
- Air seam: expected failure after **7.4 s**, `the arc could not be held in 3 restarts`.
- Crater dropout: **20.6 s**, no restart; displaced workpiece: **12.3 mm**, tip within **0.1 mm**, leg **5 mm**.
- Post chain: **29.8 s**, legs **4.9/5/5/5.1 mm**, tip within **0.1 mm**.
- Weave, both: **6.998213 mm**, **27.17 s**, one strike.
- Three passes: **9.999356 / 9.999193 mm**, **65.55 s**, three strikes, both backends.
- `PROJECT_SOURCE_ONLY=arm`: pass, pick/place cycle **23.5 s**.

The final native rebuild and focused host welding shutdown test pass. The Nucleo profile passes
`cargo check --offline` after the applied-output policy refinement. The generated welding contract
matches its checked-in Rust output. Commit `15fa95fdba7c8313d3484da83d7708d6c3a511d7` adds the missing CMake dependency on
`device_events.rs`, so changing event policy rebuilds the embedded virtual-device library.

**Failed gate:** `PROJECT_SOURCE_ONLY=mobile` exits 1 at
`app/tests/src/app/ProjectSourceTests.hx:461`:

```
deterministic: the wheels spin at v / r, the right one negative (0, 0)
```

The preceding chassis displacement check passed. This assertion reads literal joint slots 0 and 1;
its actual CAD-resolved wheel indices and the root cause have not been isolated. The W6 application
paths are disabled for this test (`virtualWelder=false`, no welding factory); the new process lease
runs only on device endpoints, and the native held-origin repair leaves zero-origin untouched joints
at zero. No mobile code or assertion was repaired under the welder task. Per the user's instruction
to stop on unrelated breakage, stop here and report the exact mobile error rather than landing W6
with a failed required gate. MachineKit smoke and final sync remain pending.

Local main remains **a5d1e7e4008a8970fb7f627e124881aa4d4e7659**. W6 is branch-only. Hardware bench
calibration, vendor-specific maps and flashing the checked retrofit profile remain hardware follow-up;
phase 1's device tests use simulated hardware. The next step is to inspect the mobile drive's authored
joint mapping and observations, repair the cause in its owning layer, and rerun only that failed gate
before the pending smoke and guarded main sync. Passed welder/arm suites need no repeat unless that
repair affects them.

### W6 complete branch commit ledger before the mobile stop

First-parent commits since the W5 landing, in order (including local-main merges):

- `b8d552a6f9e37f25132c5af2792dadad6ae07933` ProcessKit: centralize the welder channel contract
- `9bda6e6b6fd2023a6abce247e72749594949b9c3` RobotKit: model a welder in the virtual device
- `b67f12ba60f2cd9a9bb037017ea97249a2df890a` RobotKit: safe the virtual welder through device stop policies
- `71f5fb745d0f879e9e5004077ce7b77779722d79` RobotKit: carry numeric sensor samples in RKD6 revision 13
- `113affcec3bff12bbf1eb403658f01f4039160b5` RobotKit: publish virtual welder feedback into runtime sensor snapshots
- `e17f2cd9415069d9a311f81b8ca1396f7f230465` RobotKit: define and check the retrofit welding I/O profile
- `994cb63c5e3d64571f2cdcb0bc344688fb210716` ProcessKit: ignore generated Modbus test builds
- `2e34f4f8e3e6264b65cd7c47a5779f23eacd3b91` ProcessKit: define Modbus welding register maps and TCP frames
- `e5bc4e5654bd393a97a1b5e7ba60289103da0ac7` ProcessKit: execute Modbus TCP transactions against a watchdog fake
- `a1a81fdb0ac14b798ffab719fc7f76c2289d4481` ProcessKit: adapt Modbus supplies to the welder process interfaces
- `51da75921e7ee75fa8301973ff574c2e7c10dbf3` ProcessKit: bind executed welding channels to device-neutral supplies
- `abcc33df689f435072e3a262e04e20dc4f2726d2` ProcessKit: preserve the external welding sensor fault contract
- `d3178440cbfbadcb24d9fa7a827497a379ba6b51` ProcessKit: publish supply feedback through authored welding sensors
- `46788d2e4def64d541736dfa4ca5cab59c8a83fb` MachineKit: record phase-one commits at the W6 ownership stop
- `2c5bab9ac499cd9ee531fdc20ef3846ff8267ea8` Merge main into mobile-welder for W6 host integration
- `3dac0dc69d4d8508e312d0221749bc3972b4cc5f` RobotKit: expose virtual peripheral profiles and numeric device observations
- `a084f1a1406f6a0a558e225535631d7db59a7c99` ProcessKit: generate the device welding sensor layout from its channel contract
- `71eb2bff05174acec86c47bb466a52cd8b7e9594` ProcessKit: reproduce the main plan control array length regression
- `1f898b2ea4c323379c62aecd73a20c67828c121f` RobotKit: route external device sensors outside the native sensor layout
- `1809a3b098519856a80143e4efa26d3c8c15bab5` RobotKit: derive virtual servo command grids from model drive data
- `68034eb23837750bbc6ff4d2367f267209455477` ProcessKit: connect CAD welding observations to external supply backends
- `bde03e2e139eef80bc37050397050a93b3e4f620` App: exercise an unchanged CAD weld mission through RKD6 and Modbus
- `b5453e8e60c8a0ed6fbe1c023ae650de00225eed` MachineKit: record resumed W6 integration and the main plan regression
- `95f6109caf9d1c6d1d593c875e29be0ebc175f4e` Merge main into mobile-welder for the W6 mission gate
- `aab794fa8742ae394634dc86e20a6d2a337ff67f` ProcessKit: verify plan control arrays use joint count
- `c188fd90893c9baaeb97795f273280e0abccf2d1` MachineKit: record the W6 nonzero device anchor blocker
- `5b99eb1bc7232a514d7c9162ff2e13a3048de4c8` RobotKit: establish held origins from initial device observations
- `eae3c12bf0de5afcf62a1a8c591df2f04b358355` RobotKit: expose virtual device plan readiness
- `70e6ab5dd7e704852a2c2110727ffcf0533c9b71` App: wait for virtual device clock qualification before welding
- `2daa96c825b93c60cd4340582e236236b8c39fe9` RobotKit: report rejected device conversion limits
- `fd82c53d704cba654963343e74e5dd00e3ad8cfc` RobotKit: configure virtual servo link and planning headroom
- `28233766033c792226f513b8db14a646ae0db416` App: apply virtual servo acceleration headroom to weld planning
- `00eda3131102fa27b7b0cd1636a3111ee770f852` MachineKit: record the W6 anchor repair and serial qualification blocker
- `083aa07211212a4d0eab21089998f703019fdf4e` Merge branch 'main' into mobile-welder
- `5c20666415cf1d306899c9ace13b42bc8a5e2c52` RobotKit: qualify buffered device streams by refill deadlines
- `cb8a30de92c1eb1c748fdf4f9c80daca954c32cd` MachineKit: record buffered-link qualification and RKD6 mission result
- `b4bf08d1948face07ff5a82b4e0a2ea9d1e32ad4` App: prepare CAD before opening the welding test connection
- `bc35cc79aa69a947aa92eaf6afcbcb0b54d38db5` MachineKit: record the Modbus mission owner scheduling failure
- `f4d5abcdf8b925cf4f060ebb559dda1c7d4e9ca9` ProcessKit: move the shared Modbus fake into its test package directory
- `f5c2d1bd207df6ff27611f67dfe32e03f73b5d25` ProcessKit: resolve the shared Modbus fixture by its explicit package
- `2a9977f51556ed4596c95d46ebca9f602cbe1244` ProcessKit: service welding devices independently of planning
- `c7eeb86ef31da49666c69224555fcb2efb2160e3` App: run the Modbus weld mission through its independent device owner
- `d7a5e443e85828050df83443df3a35842b1e9854` RobotKit: enforce link leases for active process outputs at rest
- `52316f89b6d75952b25000e2c9f03344071af371` App: verify device shutdown during active CAD weld missions
- `ed6409f803b9b10dd94d9a12fb5a4e72344691ce` RobotKit: derive process link requirements from applied channel values
- `15fa95fdba7c8313d3484da83d7708d6c3a511d7` RobotKit: rebuild the virtual device when event policy changes


### W6 final mobile gate repair and phase-one landing

The user authorized repairing the remaining mobile gate. The error came from the test reading
robot joint slots 0 and 1 as wheels. The restructured CAD assembly does not promise that ordering;
the drive already resolves the authored wheel joint names into the robot blueprint and supplies
those indices to its odometry. The long-term choice is to measure through that existing mapping,
without changing production joint ordering or introducing compatibility rules. The test still
checks the independently authored wheel radius, opposite shaft directions, chassis travel, turn
and wheel odometry. An explicit local odometry type also avoids haxeon's captured-local field
inference failure.

- `7143da2cab31aa89cec154f84699d269c6b169b5` MachineKit: record the completed device owner repair and final gate results
- `b1155a8b3fe2c5c523c802d6baf37b3200203cbf` App: check mobile wheel rates through the CAD joint mapping

Incremental app compilation passes (1,835 sources). The complete
`PROJECT_SOURCE_ONLY=mobile` gate now passes: deterministic and MuJoCo both travel 400 mm in 1 s,
turn 0.5 rad, and estimate 400 mm through wheel odometry. The MuJoCo mission retains 61 s;
obstacle recovery retains 65 s, one replan and 416 mm closest clearance. The production mobile
code is unchanged, so passed welder and arm gates were not repeated.

The full W6 validation includes the earlier passed welder gate (whole weldment 106.5 s,
680 mm, legs 4.9–5.1 mm on both backends), arm gate (23.5 s), RKD6 seam (20.36 s),
Modbus seam (20.92 s), all six shutdown cases on both device routes, 78 Modbus assertions,
16 scheduled-core checks, four applied-output policy checks, virtual/native device checks,
and the offline Nucleo profile check. Earlier baseline timing changes remain explained above.
MachineKit smoke passes (exit 0, `MachineKit smoke passed`), run once with the prebuilt OCCT
and read-only shared CadKit build. No OCCT rebuild or shared-build write was needed.

Local main has remained `a5d1e7e4008a8970fb7f627e124881aa4d4e7659` and is already an ancestor
through the W6 merge. All required gates pass. The completion-record commit is the landing commit; its full SHA
is reported after the guarded `git update-ref` fast-forward from that exact old main SHA.
Hardware bench/flashing and a verified vendor register map remain follow-ups: phase one proves
the unchanged CAD mission against simulated devices, including the independent supply owner and
arc-off shutdown behavior.


### Phase 2 execution scope (2026-10-05)

The user requested completing P1 through P5. P5 is now required rather than an optional stretch.
Work remains in `mobile-welder`; merge only local main before each milestone and land a milestone
only after its affected focused checks and its app gate pass. Hardware commissioning remains
separate from proving this complete mobile workflow against simulated hardware.

- P1: one mobile welding assembly with CAD-derived equipment placement, footprint and service
  connections; reusable battery/inverter parts, declared mass and discoverable capacity; no tool-specific
  requirements on ArmTool and no RobotArm changes. Validate fit, mass, power tracing and scene generation.
- P2: a reach/clearance-based station cover and ordering over every CAD seam, generating actual
  `goTo` and `weld` steps; validate coverage and a complete mobile weld mission.
- P3: executed contact-search moves on multiple work faces produce the observed work frame;
  injected parking errors up to 20 mm and 2 degrees must still yield correct bead length and leg.
- P4: battery observations integrate measured welder power, torque/speed motor power and auxiliaries,
  conversion losses and voltage sag; reserve the whole seam plus a route to the dock and execute
  charging before resuming. Validate discharge, cutoff, reserve decisions and an actual charging mission.
- P5: SensorKit's line profiler uses rendered depth observations; pre-weld localization and live
  seam correction run through the servo lane. Validate sensor geometry and correction with injected
  seam displacement during an executed weld, including stale/missing observation behavior.

P1 starts with `machinekit.power.BatteryPack`, `BatteryStorage` and `Inverter`. Storage is a
component facet; immutable runtime `robotkit.power.BatteryState` remains the observation type.
The inverter owns its conversion rating and efficiency; the service graph records a conversion,
not a transparent DC bridge. Envelopes, capacity and mass are explicit CAD inputs, avoiding
manufacturer claims or inferred battery mass from a solid enclosure. The focused power suite passes
12 checks covering capacity discovery, supply tracing through the inverter, losses, overload and
invalid ratings. No native build was needed. P1 assembly integration and its gates remain open;
the original example-local battery will be replaced rather than kept as a compatibility layer.


### P1 mobile carrier implementation (2026-10-05)

The carrier reuses the existing `RobotArm(false, new ArmWeldingTool())`. No RobotArm or ArmTool
changes were needed. `MobileBaseLayout` provides instance plate dimensions, payload and battery
positions; posts, caster seats and lidar placement follow the plate. The default base keeps its
600 mm plate, 380 mm track and geometry; its previous example-local battery is removed in favour
of `machinekit.power.BatteryPack`. Default pack capacity (480 Wh) and mass (5.148 kg) are explicit
fixture assumptions; the mobile welder's 48 V-class, 25 kWh LFP envelope (1,000 x 600 x 180 mm,
230 kg) and inverter envelope (600 x 400 x 300 mm, 45 kg) are engineering profile inputs,
not vendor-verified hardware claims.

The 10 kW inverter feeds the unchanged welding source's mains port. Separate isolated DC branches
feed the arm, wheel drive and computer. Four pack outlets feed those three branches and the inverter. The pack has no conductive connection to the chassis; the work lead
ends at the clamp on the separate weldment. `replaceComponent` preserves a local member's mating
and port interfaces, allowing the arm's standalone supply to be replaced by an isolated converter
without editing the reusable arm. Supply voltage resolution uses the nearest electrical conversion
output, while energy-source tracing traverses that conversion to the battery. Focused tests prove
that a 48 V pack through a 24 V converter preserves the 24 V motor curve, and a rejected replacement
does not mutate the assembly.

The initial layout placed the battery too close to the wheels; actual posed-solid overlap caught
it. Its forward edge now includes the wheel radius plus a 40 mm service gap. The equipment layout
then derives a 2,450 x 820 mm platform. Tests verify the battery, power source, inverter, cylinder
and both deck-mounted DC converters are within the platform and intersect no other carried component.
Total carried mass is **579.6 kg**, with no unaccounted component mass. Drive effort, wheel radius
and that mass set **0.209 m/s²** acceleration, including a 20% effort reserve. The yaw acceleration
uses the platform rectangle's mass-inertia approximation; this is an explicit conservative operating
profile, not a claim of measured yaw inertia. The actual mounting envelopes and source dimensions
remain CAD-derived.

The mobile scene is `materia.mobile.project.json`, with a grounded weldment on an independent
worktable. It has a torch, planar scanner and drive, but no generated welding mission until P2.
The CAD-to-runtime bridge now distinguishes robot membership from dynamic/free ownership: it selects
the declared mobile robot's kinematic subgraph and leaves joined stationary surroundings outside it.
A genuinely dynamic joined part or a joint/coupling/network crossing the robot boundary still fails.
Robot selection works on the flattened copy and does not mutate the source assembly. Grounded work
hulls outside the robot follow their actual simulated object poses, using the same preview-centred
body frame as those objects; hulls on robot links keep their existing path.

Validation: 17 power checks and the existing PowerSupplyTests pass; default MobileBaseChecks
and the mobile equipment fit, mass, service graph, scene and bridge-selection checks pass.
Final `PROJECT_SOURCE_ONLY=mobile-welder` passes on deterministic and MuJoCo: **400 mm in 2 s**,
with the battery and power source following the chassis (66 component records, including drive
isolation). App compilation passes (1,840 sources). The full fixed-welder gate completes with
exit 0: whole-weldment cycle **106.5 s**, 10 seams / 680 mm, legs **4.9–5.1 mm**, tip within
0.1 mm and no clearance violation on both backends. Single seam is 20.6 s, recovery 21.1 s with
one restart, woven 7 mm measures 6.998 mm, and three-pass 10 mm measures 9.999 mm. These match
the W5/W6 baselines and their previously recorded timing corrections.
Shared-app regressions pass: arm mission **23.5 s**; mobile handling round **61 s**;
mobile obstacle round **65 s**, one replan, closest 416 mm. MachineKit smoke passes with exit 0, including the mobile carrier checks. All P1 gates pass;
the milestone is ready for the guarded main sync. The captured-local IR bug was avoided by using direct
expressions in the inherited track-width method; no haxeon checkout or pin was changed.

P1 commits so far (since the W6 landing):

- `8d26c6e57080feee474ca1ba149e5e851bcfb785` MachineKit: model mobile battery storage and inverter conversion
- `b995b593bbb91fb49bc07c724bb2f6dd4c328eae` MachineKit: support an isolated DC supply in reusable assemblies
- `b5e4a8f6fdd86fd7ddf8cd52be4efe9a8b7ec3c2` MachineKit: resolve driver voltage at the nearest conversion output
- `4f8c7ecaa2e3d06286dc7c7970e2db445a6c3f8a` MachineKit: derive mobile platform geometry from its payload layout
- `1e5e320b060116a299e0cc3708c1dc99e5e98b63` CadBridge: select mobile robot membership separately from free parts
- `8b5b827ccb1315e2b610a5ba25f165ff13fd720f` App: ground external weldments through their live object poses
- `6d48e10bbc8afd77751ebb91e6824925e88eed0f` MachineKit: assemble the battery-powered mobile welding carrier
- `60d00e14721c5fb70f132058fa61b1b94771803f` App: verify the mobile welding carrier on both simulation backends

P1 drive-isolation completion: the wheel drivers now receive 48 V through a dedicated isolated
DC converter, matching the phase-2 hardware contract. The optional converter belongs to the reusable
base layout; the default base remains directly battery-fed. Posed-solid fit and service tracing
pass with the additional 2 kg component. The full fixed-welder gate completed with exit 0;
both three-pass checks measure 9.999 mm at 65.55 s. Carrier, arm, mobile and smoke gates now all pass.

### P2 station-planning design

Station policy belongs in ProcessKit; MachineKit supplies CAD seams, mounted-arm geometry and
posed collision bodies. A finite candidate grid is derived around the weldment with spacing and
standoff documented as planning parameters. Each accepted coverage relation must prove the actual
torch angles, whole path, approach and retreat reachable and clear; sampling only endpoints is
insufficient. Navigation feasibility and transition costs use the same footprint/map as execution.
Select the minimum number of stations over this explicit candidate set, then minimize feasible
route cost among equal-cardinality covers. This is not a claim of a global continuous optimum.
Uncovered seams or disconnected covers fail with a reason; the mission never silently drops work.
Within each station, retain the existing weld-run ordering and direction policy. The output uses
existing goTo/weld steps, so planning alone does not require a saved-format schema change.

P1 final commits: `fd2845b0f7282a907a25e37eac2ada846415191b` records the carrier decisions;
`3941a1a7e52b011b30da24db8e4d04668d78b2fa` isolates the mobile welding wheel drive supply.
P2–P5 remain required and open; carrier movement is not proof of a mobile welding mission.

P2 first implementation: `processkit.WeldStationPlanner` selects an exact minimum cover over
supplied candidates, then the cheapest feasible directed open route from the initial pose.
Access callbacks own full-motion reach/clearance evidence; navigation callbacks own feasible
route cost. Route edges are computed lazily and cached, including unreachable edges. Each seam
is assigned once even when station coverage overlaps. Missing coverage and unreachable complete
covers fail explicitly. The focused `processkit/tests/stations` compiler-only suite passes
26 checks, including a greedy-cover counterexample, count-before-cost priority, directed blocked
edges, overlapping assignment, input validation and route-call caching. No native build needed.
CAD candidate generation, actual swept access checks and complete mobile mission execution
remain open. Inspection also found that MissionPlayer's weld reference-frame lookup and clearance
currently assume work on robot links: P2 must include independent object frames/hulls, as P1's
simulated grounding already does. This cannot be claimed complete from the selection unit tests.

P1 landed on local main at `7e3474144d11ab731d01b661ce4a5b0d5228879c` using the guarded
fast-forward from `8a209d9ff03522eac26200b1595947da14c41225`. Main was merged before P2
and was already up to date. No branches were created and no remote was changed.

P2 external-work integration: `SimulationAssemblyParts` resolves CAD occurrence frames and convex
hulls uniformly from robot links or independent scene objects, restoring the CAD origin from each
preview centre. Weld grounding, mission reference frames and bead geometry now use that resolver.
External collision hulls are transformed from their current object poses into the arm's base frame
when each pass is planned, alongside the robot and deposited-metal hulls. The internal WeldBeads
constructor no longer takes a robot-only membership list. No RobotArm, ArmTool or saved schema changed.
Focused `PROJECT_SOURCE_ONLY=mobile-welder-frames` passes with exit 0 on deterministic and MuJoCo:
an external weld mission builds, both motion and deposition follow a live 12/-8 mm work displacement,
the carrier's ready pose clears, and putting the external base plate through the torch produces a
clearance violation naming that workpiece. App compiler-only build passes (1,842 sources).
The complete mobile weld execution and once-per-P2 full welder/arm/mobile gates remain pending.

P2 planning cost: station selection now supports conservative screening followed by deferred
full-motion verification of every assigned station/seam edge. Rejected full checks remove edges
and rerun exact selection; proven edges are cached. A successful minimum optimistic cover is also
minimum over proven feasible covers, since removing other provisional edges cannot improve its
count or route cost. Screens may reject only impossible edges, not merely unproven ones.
The focused station suite passes 37 checks, including a provisional one-station cover whose
swept entry fails, retry to a proven two-station cover, cached full checks and no unverified
assignment. This is an optimization of proof order, not a substitute for swept motion checks.

P2 candidate geometry: `WeldStationCandidates.around` proposes a documented heading/standoff grid
around CAD seam endpoint bounds in the work frame. The chassis pose subtracts the actual mounted
arm offset, so standoff describes arm access rather than a long platform's centre. Work-frame
translation and yaw transform every station; no world parking coordinates are authored. Grid
resolution and standoff band are explicit planning parameters. Candidates remain unproven until
navigation and full-motion checks accept them. The focused station suite passes 148 checks,
including mounted-arm distances, heading, rigid-work-frame equivariance and invalid bounds.

P2 shared planning boundaries: the existing posed-obstacle floor rasterizer is extracted into
`robotkit.navigation.FloorMap`, preserving navigation ownership and the public MissionPlayer
helper surface. Focused tests pass 82 assertions for rotated-obstacle detours and blocked parking.
The follow-up map fix anchors cells to world multiples of the resolution; 482 assertions now
also prove that adding candidate goals does not move obstacles between cells. Mission maps must
include the robot's initial live pose, not only destinations, because a one-station mobile weld
can start farther from its destination than the previous fixed map margin.

`WeldingPlanRunner.planning` exposes the same compiled swept-motion checks used by execution,
without creating a robot/channel owner. `PlannedWeld.endJoints` records the verified retreat's
joint configuration, including the compiled trajectory endpoint, so ordered runs can continue
from the actual branch instead of resetting their proof to a home seed. The focused planning
suite passes 44 existing planning assertions and 19 pass-path assertions, plus a complete compiled
factory check and a retreat-endpoint check within 0.5 mm. No native build needed.

P2 stow validation exposed a real nozzle/upright collision on the direct retreat-to-ready joint
move. `robotkit.manipulation.JointRoute` supplies a generic bounded bidirectional joint-space
search with deterministic low-discrepancy sampling, finite joint bounds and caller-owned directed
edge checks. It keeps exact endpoints and shortcuts only checked edges. Search exhaustion is
reported as a budget failure, not proof of geometric impossibility. The focused suite passes
21 assertions for detours, exact endpoints, deterministic output, blocked endpoints, bounded
failure and direction-sensitive checks. The mobile integration checks each proposed air edge
against both the joint-space sweep and the actual compiled exact-stop trajectory; the CAD
station integration result remains pending.

P2 scene pass interpretation is moved unchanged from MissionPlayer to `processkit.WeldScenePlan`.
The CAD station checker and live mission runner now share process, weave, corner-normal and
pass-offset conversion. ProcessKit depends on ProjectKit's scene data contract; ProjectKit has
no dependency on ProcessKit, so this introduces no dependency cycle. Scene schema stays 16.
The focused CAD station target compiles this shared conversion and uses it in full-motion checks;
the complete mobile execution gate is still pending.

P2 CAD station integration now passes: two stations cover all ten CAD seams, with 14 mission
steps and 9.323968 m of A* route. Candidates come from work-local seam bounds and the mounted
arm offset, then conservative parking screening and full compiled weld checks select the cover.
Actual ordered runs continue from verified retreat joints. Stow uses checked joint-space detours
and emits absolute mechanical joint targets by restoring the CAD initial-position offset.
The previous nozzle/upright collision is resolved by the validated detour. Physical views are
created from the normalized current-schema scene so resolved material properties are available.
`materia.mobilemission.project.json` exposes the planned mission while the carrier-only manifest
continues serving the focused carrier check. This CAD result proves planning and coverage; P2
remains incomplete until complete mobile execution and the required regression gates pass.

P2 first complete execution reached the first station's welds and checked stow, but failed on
step 9 (the second `goTo`) at 111.72 s: AStarPlanner could not find a traversable route. The
focused floor-map regression reproduces the cause: a fixed one-metre margin clips the enlarged
carrier's detour when the map bounds include only selected stations, while the proposal map has
more distant candidates. `FloorMap.navigationMargin` now derives bounds from the actual footprint
radius, soft inflation distance and two grid cells, keeping the old one-metre minimum for light
carriers. CAD planning and execution use the same rule. All 485 floor-map assertions pass,
including rejection of the clipped route and successful detour with derived bounds. The app
execution retry and milestone gates remain pending.

P2 execution after the map repair reached both stations and all welds, then rejected the last
stow submission at 268.71 s (step 13): RobotKit status -2. MissionPlayer cached a joint runner's
old commanded endpoint across intervening welding ownership. Each new joint step now resets
the completed runner's planning anchor and acquires the live robot start while retaining its
compiler and plan sequence. A focused executed handoff passes on both native backends: cached
owner to 0.2 rad, independent owner to 0.4 rad, cached owner reacquires and returns to 0 rad.
This is application ownership policy; no RobotRuntime or MotionKit semantics change. App compile
passes with 1846 sources. The full mobile mission retry and milestone regression gates remain open.

P2 complete mobile execution now passes on both native backends using the same generated scene:
two stations, ten unique CAD seams, 270.3 s cycle, lengths 40/40/40/40/40/40/180/180/40/40 mm.
The test backend measures legs 5.0–5.1 mm; MuJoCo measures 4.9–5.1 mm. Every bead meets the
2 mm extent and 0.5 mm leg tolerances with no gap; tip tracking stays within 1.5 mm while the
arc is established. Weld and stow clearance checks pass, and driving/stow transitions require
the arc out. The cover is minimum among the documented CAD-derived candidate grid; this is
not a claim of global optimality over continuous parking space. The final welder, arm, mobile
and MachineKit milestone regression gates and main sync remain pending.

### P3 observation and registration design, prepared while P2 gates run

Use three CAD-derived, nonparallel work faces and a 3–2–1 contact pattern to constrain the
complete rigid work frame: three separated contacts on the first face, two on the second and
one on the third. Fit point-to-plane constraints from measured joint configurations and fresh
`tool_weld.touch` observations; reject deficient rank or inconsistent residuals. Do not reuse
`SurfaceRegistration` as a complete weld-frame solution: its documented single-plane result
leaves translation in the plane and rotation about its normal unobserved.

CAD supplies the nominal faces, reachable probe regions and search bounds. Executed contacts
supply the correction. The registration input must not include live simulation object poses.
Those poses remain valid for physical grounding, bead attachment, clearance and test assertions.
Keep contact search and welding registration in ProcessKit, CAD probe selection in
`machinekit.welding`, and generic motion/servo mechanisms in their existing owners. Reacquire
the frame after every parking step, and use the accepted observation for all station seams.
Injected parking displacement must change the real base pose without giving the estimator the
same correction: Simulation.placeRobotBase applies a jump without stopping the clock or resetting
sensor history, and wheel odometry can retain the estimated pose. The test must demonstrate that executed contacts,
rather than an exact simulation localization or work-body lookup, recover the weld frame.
P3 implementation, saved-format changes and executed noise checks have not started.

P3 probe uncertainty must include parking yaw about the chassis origin, not only translation.
At 1.7 m from that origin, 2 degrees contributes about 59 mm of position error; add the
translation bound and the tool's clearance when deriving search envelopes from CAD. A fixed
30 mm search would not cover the requested parking error. Use provisional observable pose
components from early face contacts to place later probes on narrower faces. Provisional
estimates can guide searches but cannot authorize welding; the final registration must pass
the full observability and consistency checks.

### P2 final gate record (2026-10-05)

All affected gates passed, with heavy suites run one at a time. App compiled 1846 sources;
MachineKit smoke compiled 1307 sources. No native rebuild or OCCT rebuild was needed.

- Focused station policy: 148 checks for minimum covers, directed routes, deferred verification
  and CAD-derived proposals. Shared welding planning: 44 planning and 19 pass-path assertions
  plus compiled-motion/end-joint checks. Joint-route search: 21 assertions. Floor map: 485 assertions.
- CAD station integration: two stations, all ten seams, 14 steps, 9.323968 m planned route.
- Complete mobile welding: both backends, 270.3 s, all 680 mm covered without gaps; legs
  5.0–5.1 mm on the test backend and 4.9–5.1 mm on MuJoCo; weld and stow checks pass.
- Independent frame and collision checks passed earlier on both backends. The focused joint-owner
  handoff passes on both backends with moves to 0.2 rad, 0.4 rad and back to zero.
- PROJECT_SOURCE_ONLY=welder: terminal exit 0. Whole fixed weldment remains 106.5 s on both
  backends, all ten beads within length/leg tolerance and tip within 0.1 mm. Single seam 20.6 s,
  recovery 21.1 s with one restart and 3 mm overlap, no gaps. In-air failure retains the exact
  three-restart reason. Crater dropout has no restart; displaced work remains within 0.1 mm and
  leg 5 mm. Post chain remains the recorded W4 baseline of 29.8 s, not the former unchecked
  19.9 s; the clearance/wrist-limit reason is recorded above. Woven 7 mm measures 6.998 mm at
  27.17 s; three-pass 10 mm measures 9.999 mm at 65.55 s on both backends.
- PROJECT_SOURCE_ONLY=arm: terminal exit 0, pick/place round remains 23.5 s.
- PROJECT_SOURCE_ONLY=mobile: terminal exit 0. Both bases move 400 mm and turn 0.5 rad; handling
  round 56.4 s, obstacle round 60 s, one replan, closest 413 mm. The prior 61/65 s and 416 mm
  record changes with world-aligned map cells and bounds that include the starting pose. This
  changes discretized routes and turn/guard timing while retaining handling success, obstacle
  avoidance and one replan; the enlarged-carrier route-clipping regression is fixed.
- MachineKitSmoke: terminal exit 0, including mobile carrier and welding generation checks.

P2 preserves scene schema 16 and the public ArmTool/RobotArm interfaces. The planned mobile
mission has its own manifest; the carrier-only manifest remains a distinct motion/fit fixture.
P3 executed contact registration, P4 measured energy/docking and P5 rendered-depth tracking
remain required and open. P3 design notes above are preparation, not implementation evidence.
Local main was still 7e3474144d11ab731d01b661ce4a5b0d5228879c throughout these gates; perform
the guarded fast-forward after committing this milestone record.

P2 commit ledger before this final record:

- `dc16212bb637c176d9029c9b3edd10c0852d7702` ProcessKit: select minimum welding station covers and feasible routes
- `a7637b14e8adc1ba800f5627d2ed303e7fccf0b4` App: resolve independent welding work through live assembly frames
- `833dc0b88b416b8b60b9172f0b48a02455d3eb8a` ProcessKit: verify selected welding station coverage before accepting it
- `18f000453447fc73f25ef1f956859b258e99a722` ProcessKit: derive welding parking candidates from work bounds and arm mounting
- `1c63277550263eeb2c38eb7ddfc37b5c6dc37fbb` RobotKit: share posed floor obstacle mapping with upstream planners
- `7c0624d0c3ba00a47a414f9fabc6cf520a2b4c50` ProcessKit: expose complete welding motion checks for station planning
- `54c918cfb396cc4be63ed29aeeb9f09f6000467c` RobotKit: plan checked joint-space detours around obstacles
- `75c98a5639ec87e99e420df8523fb9dde2be0fb7` RobotKit: keep floor cells stable across mission goal sets
- `e0262617dcc2d1d890b25f6bd49e56a853c51e90` ProcessKit: share scene welding pass conversion with CAD planning
- `591a02580f78ad091afa5040690b0fa0da15e395` MachineKit: generate mobile welding stations and checked stow moves
- `aa75823205c08a7a4c5e14ad8697104a55dcba19` RobotKit: size navigation map margins for enlarged footprints
- `574d49ba97fa49250c1650de4a806dec13b0e14c` App: reacquire live arm starts between mission motion owners
- `0e20c96730971d68e02d969280381216ac447a65` App: verify complete mobile welding missions on both backends
- `619f2cf2734a048e37823d030fda4a197b6ed873` ProcessKit: record the observed-frame design for mobile weld registration

### P3 rigid contact fit implementation (2026-10-05)

`processkit.perception.ContactRegistration` fits nominal CAD planes to measured observer-frame
contact points. The scaled six-dimensional normal system uses a symmetric pseudoinverse so
partial fits update only observable directions. One face gives rank three, two faces rank five;
only a converged rank-six fit inside residual, translation and rotation bounds authorizes welding.
Partial estimates remain available to guide subsequent probes. No live work-body pose is an input.

The focused contact-registration suite passes 109 assertions: full rigid-frame recovery,
chassis-origin parking extremes (20 mm per axis and 2 degrees yaw), observer-frame equivariance,
scaled plane equations, deficient/duplicate contacts, inconsistent observations, exceeded limits,
iteration exhaustion and invalid inputs. This is numerical solver evidence only. Executed contact
searches, CAD probe-region selection, saved mission integration and displaced-parking weld checks
remain open; P3 has not passed its milestone gate. P4 and P5 remain required and open.

### P3 bounded touch-search policy and servo adapter (2026-10-05)

`ContactSearch` owns the arc-off contact-search policy: a measured TCP origin, inward direction,
finite distance/time/corridor bounds, and an explicit calibrated sensing-threshold offset. Fresh
noncontact feedback must arm a search before a new touch can finish it. Missing, stale, future,
regressing or clock-mismatched observations, invalid frames, active arc/current and welder faults
stop probing. Sensor skew is bounded on the joint clock rather than inferred from host receipt time.

`ContactSearchRunner` connects this policy to an exclusively owned fresh MotionKit servo session.
It reads measured joint positions for TCP FK and captures that point on touch before requesting
braking. Completion waits until the servo reports rest. The caller must first execute a checked
approach with arc and wire channels off; this adapter does not replace approach planning or CAD
probe-region clearance checks. Existing MotionKit servo deadlines bound a stalled host's commands.

The focused suite passes 20 search assertions plus the existing 109 registration assertions.
The servo adapter compiles, but its executed native motion has not yet been exercised: the unit
suite proves the search policy and constructor validation, not a mobile contact-search mission.
CAD probe selection, safe approach/retreat, saved mission steps and observed-frame use remain open.

P3's focused native-motion suite now passes 15 assertions on the deterministic backend. A
prismatic probe executes the real ServoSession and native runtime against WeldArcModel contact
feedback: calibrated contact is within 0.06 mm of a physical plane, the recorded point precedes
braking, and stale feedback and a no-touch search both brake to rest without a registration point.
This proves the adapter's executed motion boundary, not the multi-face mobile mission or MuJoCo.

### P3 CAD probe patches and parking envelopes (2026-10-05)

`machinekit.welding.WeldProbeGeometry` extracts polygonal planar B-rep faces in the nominal
weldment reference frame. Face boundaries and holes determine sample regions; table and clamp
faces can obstruct nominal approach rays without becoming registration targets. Containment of
an entire rectangular uncertainty region checks boundary crossings as well as corners, so a hole
inside a region cannot be missed. Unsupported curved geometry fails explicitly instead of being
silently dropped from visibility. This initial implementation supports the example's polygonal
solids; curved registration geometry remains unsupported.

`WeldProbeParkingBounds` derives conservative face-plane intersection bounds from the nominal
CAD chassis frame, per-axis translation limits and yaw about that chassis. Projected yaw extrema
are analytic over the continuous angle interval, rather than a discrete corner-only sample. Ray
normal projection and tangential rotation expand the region bounds. Planar parking error introduces
no artificial vertical uncertainty on horizontal CAD faces. At a 1.7 m chassis lever arm, the
20 mm/2 degree envelope can exceed 70 mm laterally, rejecting narrow first-contact patches.

The focused CAD suite passes 3,101 assertions, including actual mobile-workpiece patches (468
nominally exposed samples), hole/boundary rejection, fixture masking, world-placement invariance,
unsupported geometry and dense displaced-ray checks of the continuous parking bounds. No native
build or OCCT rebuild was needed. These are geometric candidates, not reach-approved probe moves.
Multi-face selection, checked approach/refinement/retreat and mission observed-frame integration
remain open. Probe order must follow observable uncertainty and feasible patch width rather than
always assuming the top face is the first usable datum.

P3's `WeldProbePatterns` now builds CAD-derived 3–2–1 stage candidates. Three contacts must be
noncollinear; the second pair separates along the two planes' intersection to observe the remaining
rotation; the final plane's normal must complete an independent basis. Pattern ordering favors
geometric spread, while later arm planning must still prove each complete move. An uncertain
approach prism conservatively masks every other face's projected bounds, including off-centre
fixtures; yaw-induced search-ray tilt expands that prism. This can reject usable patches but must
not accept a nominal centre ray whose uncertain contact could hit a neighbour.

The CAD suite passes 3,167 assertions, including generated pattern observability and full rigid
frame recovery from the selected six CAD constraints. Its later-stage tests deliberately use zero
uncertainty to verify pattern geometry; they do not claim that runtime observations have reduced
uncertainty. Actual posterior bounds and staged probe execution remain to be integrated.
For planar parking error a broad vertical datum can be followed by an independent vertical datum,
then a horizontal one: the second vertical face measures the unresolved horizontal displacement
before a narrow top patch is approached. Choose feasible stages by current measured uncertainty,
not by a fixed top-first order. Fine contact refinement is needed so detection-period error divided
by the first-stage baseline does not amplify into unacceptable seam error far from those contacts.

### P3 observed-rest correction (2026-10-05)

The complete probe integration exposed an ownership boundary in `ContactSearchRunner`: a servo
braking tick's `atRest` describes its commanded zeros, which are applied on the next native owner
tick. Search completion now also requires observed joint velocities below 1e-5 and no active
trajectory. Waiting for measured rest has a finite bound derived from observed speed and configured
joint acceleration plus two seconds; a brake that does not settle fails instead of waiting forever.
Detection-time contact capture remains unchanged. The focused native suite passes 31 assertions,
including observed rest at every basic search handoff and the prepared refinement integration.

### P3 complete single-probe execution (2026-10-05)

`ProbeMotionPlanner` checks complete compiled approach and straight refinement/retreat trajectories,
including short swept clearance edges. Approach IK candidates use bounded JointRoute detours; a
blocked endpoint-to-endpoint sweep cannot become an accepted move merely because its goal is clear.
Prismatic checks sample at 1 mm joint increments, revolute checks at 0.02 rad, and actual compiler
end joints are retained. A measured per-joint deadline-brake prediction is also screened during
searches. This is a predicted stopping reference from observed velocities and configured acceleration,
not a proof of every possible Cartesian QP braking path or an independent safety controller.

`ContactProbeRunner` executes an arc/wire-off checked approach, a coarse search, checked withdrawal,
a fresh slow contact measurement and checked retreat. Servo and motion programs own the arm in
separate phases. Observed rest alone does not release a sticky native velocity target: the runner
submits a measured position hold, waits for its native owner tick, and reacquires the program start
before retreat/refinement. This resolves the native -2 rejection at the first withdrawal without
changing RobotRuntime or weakening the plan anchor contract. Fresh servo instances are disposed
between searches. Failed probing clears its contact result and stops the robot with its existing
channel-safe policy; a contact is only complete after retreat.

The focused deterministic native suite passes 31 assertions. The full one-axis probe executes two
separate touch episodes, refines a 20 mm-deep plane observation to within 6 micrometres, returns to
its prepared air pose and leaves the joint at rest with arc and wire off throughout. Separate cases
verify stale/no-touch stops, unreachable goals, intervening fixtures and predicted braking obstruction.
This proves a complete single probe; CAD stage selection, measured posterior bounds, mobile scene
steps and the noisy multi-face welding mission remain open. P3 has not passed its milestone gates.

### P3 measured pose uncertainty (2026-10-05)

`ContactPoseEnvelope` retains a bounded set of chassis pose errors consistent with measured plane
contacts. Conservative interval rotation, translation contraction and same-plane contact differences
reduce the set without treating unobserved degrees of freedom as zero. A finite subdivision/cell
budget leaves wider feasible regions; reducing the cell cap merges them conservatively. Inconsistent
contacts fail explicitly. Its provisional centre places subsequent probes but does not authorize
welding: the final six-observable-component rigid fit remains required.

Search-ray intersection bounds include the chassis yaw lever arm and remaining translation/rotation,
with explicit metre units and calibrated contact error. Focused tests pass 51 envelope assertions,
20 search assertions and 109 rigid-fit assertions. They cover parking extremes, partially observed
interior poses, general six-component uncertainty, exact tolerance boundaries and budget exhaustion.
CAD selection using these measured bounds and the executed mobile registration mission remain open.

P3 CAD pattern selection now accepts a `WeldProbeUncertainty` region provider. The analytic parking
prior implements this interface; observed bounds are supplied through an explicit provider without
adding a ProcessKit dependency to MachineKit. Region extents/travel use CAD length units while tilt
is dimensionless. The focused CAD test converts measured metre bounds explicitly and selects all
three 3-2-1 stages using the surviving pose set, updating it after each stage rather than substituting
zero uncertainty. For an interior displaced chassis pose, each selected search-ray intersection is
inside its predicted region, and the six contacts produce an accepted rank-six fit. The CAD suite
passes 3,177 assertions with 468 exposed samples. These observations are synthesized for the focused
geometry test; execution on the mobile robot, saved registration steps and noisy mission gates are
still required before P3 can land.

### P3 measured registration execution sequence (2026-10-05)

`ContactRegistrationSequence` owns the 3-2-1 measurement policy. A caller supplies checked CAD-derived
probes on one nominal work plane per stage; the selector receives previous independent normals and
the measured pose envelope. Each complete stage refines that envelope before selecting the next.
Parallel planes, inconsistent observations and deficient final contact rank fail explicitly. Only an
accepted six-component rigid fit publishes a result, with residual tolerance tied to calibrated
contact error. A sequence is single-use so measurements cannot be carried across parking events.

`ContactRegistrationRunner` drives the sequence through one `ContactProbeRunner`, accepting each
measurement only after its checked retreat completes. Probe failure, selector failure and cancellation
leave no published work frame. ProcessKit owns this execution policy; the selector boundary keeps
CAD shape extraction and candidate/motion preparation outside the measured registration state.

Focused tests pass 18 sequence assertions plus 51 envelope, 20 search and 109 rigid-fit assertions.
The native contact-motion suite passes 34 assertions: its new wrapper case executes three full probes
(six coarse/fine touch episodes), rejects an unavailable second independent plane, and leaves arc/wire
off with observed joint rest. This one-axis case proves the execution/failure boundary, not successful
six-component mobile registration. Saved mission integration, CAD-aware request preparation on the
six-axis arm and both-backend injected-parking mission gates remain open. P4 and P5 remain required.

### P3 saved contact job boundary (2026-10-05)

SceneArtifact schema 17 adds `findWork` with the actual torch contact connector and a nominal CAD
contact job. It stores the work reference occurrence, nominal assembly_T_work in metres, bounded
chassis XYZ/RPY errors, calibrated observation error/contact offset, and polygonal target/fixture
faces in the work frame. It stores no measured result or live body pose. Each face carries its
occurrence/face identity, outward normal, plane centre and all contour edges, including holes.

The strict decoder requires typed numeric/vector fields. Validation rejects missing occurrences,
invalid frame quaternions, unsupported bounds, repeated face identities, non-unit normals,
nonplanar/open boundaries and a target set without three independent normals. Probing must name
the torch's connector, not another valid connector. Schema 16 is rejected; there is no migration.
Tracked scene-envelope JSON examples have their own unchanged version 1; no tracked binary
SceneArtifact fixtures were found to regenerate. Generated artifacts use the current schema.

ProjectKit passes 18 new saved-contact assertions and 143 existing assertions. The new mission step
is not yet emitted by the mobile generator or executed by MissionPlayer: those are the next P3
integration changes, followed by actual noisy multi-face registration on both backends.

MachineKit now exports probe patches to the saved contact face format with explicit CAD-to-metre
conversion and reconstructs them without reopening CAD solids. The actual mobile cell's faces,
fixture masks, holes and material samples survive this conversion. Its exported geometry passes
saved-job validation, and the focused CAD suite passes 4,912 assertions with 468 exposed samples.
This establishes the CAD data boundary; it does not prove arm reach, actual multi-face execution or
the injected-parking welding mission. No native build or milestone-wide gate was run for this change.

### P3 normal probe pose preparation (2026-10-05)

`ProbePosePlanner` prepares a normal sensing corridor from a nominal root-frame CAD point, outward
normal and conservative remaining normal travel. Wire +Z points inward. Sixteen rolls are tried,
nearest the observed torch orientation first; each accepted prepared air pose has a complete checked
approach through ProbeMotionPlanner. The air offset is normalTravel plus 3 mm, and the bounded search
distance is twice normalTravel plus 3 mm, covering either sign of the unknown plane displacement.
Continued IK is checked at 1 mm intervals over that entire corridor, rather than accepting a reachable
nominal point while a possible displaced contact lies beyond the arm's reachable branch.

Corridor kinematics do not turn a search into a nominal buffered contact move: before localization,
that nominal move might penetrate the real plane. CAD patch/approach-region screening checks geometric
exposure, and the executed search retains its measured collision/braking checks. This separation is
necessary under parking error; checked approach and post-contact refinement/retreat remain unchanged.

The focused native motion suite passes 43 assertions. New cases verify wire alignment, both signs of
normal uncertainty and rejection specifically at an unreachable corridor despite reachable nominal
contact/approach poses. On the existing six-axis arm fixture, three independent plane normals produce
prepared wire orientations and checked approaches ending within 0.1 mm of their requests. This is
six-axis preparation evidence, not an executed registration of the actual mobile CAD weldment. Saved
mission emission/execution, actual mobile probe selection and both-backend parking-error gates remain
open. No native build or milestone-wide app gate was run.

### P3 mission integration draft (2026-10-05)

The current uncommitted integration emits `findWork` after each mobile parking step and executes it
through `FindWeldWork`/ContactRegistrationRunner. A measured root_T_work is scoped to that station;
starting another goTo or resetting the mission clears it. Welds whose frame has a contact job require
an accepted measurement and compose it with the same wheel estimate used by WeldSeam, cancelling
that estimate when expressing the motion in the robot root. Registration's nominal input uses the
wheel estimate and saved CAD assembly_T_work; live body poses are used only by clearance checks and
test assertions, not by the registration fit or nominal prior.

The saved-CAD-to-probe adapter is in an optional `machinekit-process` integration package under
`machinekit/process`, in the `machinekit.welding` namespace. Adding ProcessKit to machinekit-robot
would create a dependency cycle through CadBridge, so the core packages remain unchanged. ProcessKit
owns measured sequence execution and probe motion; MachineKit supplies CAD patch selection and the
adapter. The application wires those owners to its skill lifecycle and station frame scope.

The application compiles (1,862 sources). A focused production-scene check is running: it injects a
12/-9 mm chassis-frame translation and 0.025 rad yaw after parking, without resetting wheel odometry,
then requires contact registration and the first weld on both backends. The first run failed before
probing: geometrically selected broad patterns included blocked/unreachable approach endpoints.
This draft is not a passing P3 milestone and is not landed on main.

P3 candidate-screening repair: ProbePosePlanner now screens prepared approach configurations over
its torch rolls and IK candidates, including endpoint clearance. WeldProbePatterns accepts an
optional point predicate before selecting its broad contact pattern. A geometrically good but
unreachable extreme no longer displaces all reachable interior points. This remains candidate
screening: selected probes still require the complete checked approach and bounded corridor, and
execution rechecks its actual measured start. Focused native tests pass 45 assertions; CAD tests
pass 4,913 assertions. The mission adapter tries 9/17/33-point-per-axis lattices in order until a
checked pattern succeeds, retaining finite search and avoiding the densest scan when unnecessary.
The repaired focused mission check remains pending.

P4 preparation audit while the P3 production preview runs: declared component mass is currently
lost at the preview boundary. MachineComponent.massProperties returns declared vendor kg/COM and
optional centroidal inertia in kg mm², but AssemblyPreview.scene exports Part.massProperties from
the preview solid. MateriaProjectRunner then computes kg as volume*density*scale³, and CadBridge
uses that same geometric mass unless its occurrence callback overrides it. The saved scene currently
has geometric inertia moments, scaled by density*scale⁵, rather than explicit physical mass/inertia.
P4 must repair this producer/data/consumer boundary before claiming measured motor-energy realism;
changing pack ratings or multiplying loads afterward would hide the physical-model mismatch.
No energy implementation or mass-format change has been made during this P3 execution check.

The filtered focused run is live after production CAD generation; no pass/fail result is available
at this point. Its source geometry artifact is cached beneath app/build/project-cache using the
existing content/dependency/native-stamp fingerprint, keeping cache writes in this worktree. The
next compiled focused check additionally requires twelve coarse/fine touch episodes, verifies that
wheel localization did not receive the injected base jump, and measures frame error at the first
weld's actual CAD seam endpoints rather than an arbitrary nearby point. Those added assertions have
not yet been compiled/run; the current live process uses the preceding test binary.

### P3 clock ownership stop (2026-10-05)

The filtered focused run has terminated with exit 1. It now reaches the coarse contact search, then
fails exactly: `step 1 (findWork): Coarse: contact search needs fresh welding feedback on the joint clock`.
The scene generator completed and emitted 66 component records (2,877,017-byte artifact). No successful
registration or weld is claimed; the enhanced contact-count/odometry/seam-endpoint assertions remain
uncompiled and unrun.

The concrete framework mismatch is RuntimeRobotAdapter.snapshot (robotkit/core/haxe/robotkit/runtime/
RuntimeRobotAdapter.hx, source-clock argument): it labels all joint snapshots `unspecified`.
VirtualWelderSupply publishes raw device-clock observations as `robotkit.device.<epoch>`.
VirtualDeviceEndpoint::sensor_sample converts board timestamp ticks to nanoseconds at the device
rate, retaining its device epoch; it does not map them into the joint observation clock. Equal numeric
units do not establish a shared clock, and republishing at receipt time would hide sampling uncertainty.
The existing strict ContactSearch condition is therefore correctly failing.

A clean prerequisite is authoritative source-clock metadata from the runtime adapter/endpoint plus
an explicit bounded device-to-joint mapping, using RobotKit's existing ClockMapping/ClockMappings
contracts or an endpoint-owned equivalent. Its uncertainty must count against the permitted contact
skew/position error; clock epochs, missing mappings and stale observations must fail. RobotRuntime.hx
has not been edited, and the clock equality/freshness guard has not been weakened. This crosses the
brief's RobotKit framework ownership boundary, so execution work stops here for an owner repair or
explicitly authorized scope change. The mission adapter/application/generator draft remains uncommitted;
main remains f4dc7456a65fb32dd2459d9a36d36dd8c80457a1. P3, P4 and P5 remain incomplete.

### P3 authorized clock prerequisite (2026-10-05)

The user authorized the framework repair across the earlier ownership boundary. RobotRuntime.hx
and RobotArm.hx remain untouched. Inspection corrects the earlier diagnosis: RKD6 joint records,
like its peripheral samples, retain board ticks converted to nanoseconds. They already share the
same board oscillator; their source clock must not be called the host/simulation clock and does
not need a fictitious device-to-joint calibration. Direct simulation joint records use physics time.

RuntimeEndpoint now exposes its source-clock identity. Factories supply endpoint-owned identities
with instance tokens and reset epochs; RuntimeRobotAdapter preserves that identity on joint and
native sensor observations, while external frames retain their actual publisher's clock. SimKit
notifies observers after a successful session reset so RobotKit can invalidate every endpoint epoch
even when a later timestamp numerically repeats; individual robot resets invalidate that endpoint.
This is a Haxe lifecycle change with no native ABI change or rebuild. Unexpected backward endpoint
time also starts a distinct epoch; no mapping across it is inferred.

SimulatedWelder publishes the completed physics observation's actual joint source timestamp and
endpoint clock, rather than the separately monotonic step-observer integration time. The virtual
supply retains raw board sample time and uses the same board clock identity as its joint records.
For genuinely independent devices, ContactSearch and its execution wrappers accept explicit
ClockMappings. The complete mapped uncertainty interval must precede measured FK and fit inside
the existing age budget, retaining the speed*age contact-position bound. Unknown identities,
missing/expired mappings, excessive uncertainty and a changed joint or sensor epoch fail probing.

Final focused checks pass: 24 endpoint-clock assertions including a 70 ms device offset, 125 ppm
drift, preserved external clocks and repeated-timestamp resets; a separate-process clock-identity
check; 20 existing search assertions plus 10 mapping/epoch/invalid-time assertions; 50 native
probe-motion assertions. The latter also prove that a repeated-timestamp reset aborts search,
buffered probing and the entire registration sequence before points from different epochs can
be combined. The final app source compiles 1,863 sources, using compiler-only builds and existing
native libraries. No OCCT/native rebuild was performed.

The production registration retry completed CAD generation (66 records, 2,877,017 bytes), passed
the former clock prerequisite and reached the coarse servo search. It then terminated with exit 1:
`step 1 (findWork): Coarse: Joint target must be finite`. The twelve-contact/seam checks did not run
to completion; neither backend has a successful P3 registration result. The final epoch-guard
additions were checked in the focused native suite and the app was recompiled after them.

A separate diagnostic beneath ignored app/build/servo-diagnostic reproduces the framework error
without CAD: one bounded prismatic DOF, velocity limit 0.1, absent maxAcceleration, requested TCP
speed -0.005 m/s and dt 0.01. ManipulatorServo produces `velocity=NaN, fallback=true, status=-1`.
The same call with acceleration override 1 produces `velocity=-0.004999989999781267`, finite,
`fallback=false, status=0`. ManipulatorServo maps an absent acceleration to positive infinity;
StepLimits.brakingSpeed then evaluates infinity times zero for a finite travel distance, and its
NaN bounds propagate through the differential-IK fallback into the joint target. No MotionKit or
KinematicsKit source was changed in this clock prerequisite. The user's outside-scope stop rule
applies to this newly exposed framework defect; the clean next repair belongs to the acceleration
limit contract and bounded differential IK, followed by resuming the P3 mission check.

Clock repair commits are `bcfcd3e07f79869cb89a633a71e1f7898b92be7b` (RobotKit endpoint clocks
and reset epochs) and `cfe73e334` (ProcessKit mapped-clock probing and simulation observations).
The mission adapter/application/generator draft remains uncommitted. P3 is not a passing milestone,
so no main fast-forward was attempted; main remains f4dc7456a65fb32dd2459d9a36d36dd8c80457a1.
P3 full two-station and 20 mm/2-degree boundary validation, P4 energy/docking and P5 rendered-depth
tracking remain required and open.

### P3 authorized unlimited-acceleration repair (2026-10-05)

The user authorized repairing the newly exposed kinematics prerequisite and resuming P3.
Local main was merged before this work (already up to date at f4dc7456a65fb32dd2459d9a36d36dd8c80457a1).
KinematicsKit owns differential-step travel and braking limits, so the repair is in StepLimits.
The braking roots are now evaluated in their rationalized form: it is algebraically equivalent
for finite positive acceleration, avoids cancellation at high acceleration, and has a finite
travel-bound limit when acceleration is positive infinity. Absent acceleration, zero and positive
infinity consistently mean unlimited acceleration; position, velocity and ramp turning-point
bounds still apply. Invalid previous velocities fail before QP bounds can be produced. No motor
rating or arbitrary acceleration cap was added to hide the numerical defect.

Focused checks pass: 39 pure bounds assertions (including multiple numerical scales and interior
ramp overshoot), 32 native differential-IK assertions (including the bounded fallback after QP
failure), and the 50 native contact-probe motion assertions. Builds remain compiler-only with the
existing native libraries. The production app rebuild passed (1,863 sources). The repair is
committed as 00e80e2b43e8a0daaa0952069cdfce79fb724082, `KinematicsKit: keep unlimited acceleration
steps finite`.

The production registration retry then stopped before CAD generation with exit 1:
`Could not compile Materia project entrypoint (exit 1)` and
`/tmp/materia-project-3098987-1791196217.54144-804289383/preview.hl: No such file or directory`.
The producer reports MateriaProjectModuleBuild.hx:75, its File.saveBytes call for the compiled
module; the runner rethrows at MateriaProjectRunner.hx:222. The exact log is in ignored
app/build/p3-limits-registration.log. The cause of the missing temporary output directory is
not established. No compiler change, stale artifact bypass or production registration pass is
claimed. This new tool/environment failure triggers the user's outside-scope stop rule.

P3 remains incomplete, with production registration, full two-station coverage and boundary
validation still open. Main remains f4dc7456a65fb32dd2459d9a36d36dd8c80457a1; no fast-forward was
attempted. P4 energy/docking and required P5 rendered-depth tracking remain open.

### P3 disk-space retry and lazy single-contact screening (2026-10-05)

The user asked to continue and suggested low disk space as the temporary-output failure's cause.
With 4.9 GB free, a retry using TMPDIR under app/build/project-tmp compiled and generated the
expected production artifact (66 components, 2,877,017 bytes). This demonstrates that the tool
failure no longer reproduces; it does not establish its original cause. No compiler/runtime or
producer change was needed. All temporary files and the existing dependency-fingerprinted cache
remain inside this worktree.

The first uninstrumented registration run was stopped after approximately 25 minutes without a
result. Test-only parking/contact progress messages were added and the app rebuilt successfully
(1,863 sources). Its retry loaded the cached scene and executed ten touch episodes on the
deterministic backend, from 27.05 through 52.48 simulated seconds, passing the former nonfinite
servo prerequisite. It was stopped while still computing after approximately 20 minutes, to
repair an identified avoidable candidate-screening cost. Neither interrupted run is a pass or
a terminal registration failure; measured frame accuracy and bead acceptance remain unverified.

For the one-contact stage, WeldProbePatterns formerly screened arm configurations for every
geometrically admissible point, then selected the nearest reachable point to the face centre.
It now screens nearest points in order and stops at the first reachable point on each face.
Grid-order ties remain deterministic, rejected points fall through to the next nearest point,
and an entirely unreachable face is rejected. The approach bound is derived from the selected
point. Three- and two-contact broad-baseline selection, exposure/uncertainty checks and full
checked motion preparation are unchanged. This avoids redundant IK/clearance work without
reducing the candidate lattice, search bounds or physical proof requirements.

The affected CAD probe suite passes 4,940 assertions and retains 468 exposed samples, including
nearest-point preservation, one screening call per immediately reachable face, rejection
fallback ordering and entirely unreachable faces. The production retry after this optimization
is still required. P3 is incomplete and main has not been advanced.

### P3 executed-phase diagnosis and probe wire model (2026-10-05)

The subsequent retry reproduced the ten-touch sequence and was interrupted without a terminal
registration result. A phase-instrumented app retry then established that all executed searches
so far were the three probes on the first face, not two completed faces. Four touch episodes
occurred during air approaches (two before the first coarse search and two before the third).
The first face's final retreat began at 52.51 simulated seconds; computation then delayed the
second-face selection/preparation. The single-contact screening optimization is valid focused
work but did not address this observed delay. The diagnostic run was stopped to repair the
confirmed air-contact omission and an identified envelope refinement inefficiency.

ContactPoseEnvelope now bounds yaw sensitivity by point radius times the horizontal component
of the observed plane normal. This follows d(Rz p)/d(yaw) = Z cross Rz p. A horizontal plane's
residual is yaw-invariant, so splitting its unobserved yaw interval cannot improve a constraint.
The previous all-axis radius bound could create 256 redundant cells. The full parking prior
remains present in one cell for that case; no pose component is assumed known. Focused tests
pass 67 envelope assertions (including all planar parking corners), 18 sequence assertions,
109 fit assertions and the existing 20 search assertions. The affected CAD suite still passes
4,940 assertions and 468 exposed samples. Commit: 4cae123ecb9b76e79f0cefcadc9b8d1f18435ec5.

The rigid physics hull deliberately excludes consumed wire, but the unlit protruding wire is
real geometry during contact probing. ProcessKit ProbeWireClearance derives a conservative
circumscribed wire envelope from the supplied CAD diameter, stickout and link-local tip. It
checks wire pairs against non-tool solids, including intervening air paths and predicted
braking. The wire's own rigid tool skins are excluded from these additional pairs; ArmClearance
continues to check the complete arm/nozzle with its original margins. Air wire clearance is
3 mm. Near-contact sensing permits positive separation below that air margin but rejects
touch/overlap of the wire envelope. No physical simulation collision body or saved schema was
changed, and no nominal contact motion is used to locate the real plane.

ProbeMotionPlanner and ProbePosePlanner include this optional, matching-arm wire check. The app
supplies it only for registration, from the current saved torch facet; fixed welding planning
keeps its original clearance. Scene collision-body extraction is shared so both checks use the
same posed hulls. Native probe tests pass 57 assertions, including wire-only intervening
collisions and braking, near-contact sensing and penetration rejection. Commits:
db47f8a261504e6f287f493ab525e0d9186729db (wire checks) and
f02af8e5180c83403736ac94d97b8339010c5fd8 (sweep input validation).

The updated app compiles 1,864 sources. Its production retry is running with per-probe phase
diagnostics; no production pass is claimed yet. All builds remain compiler-only using existing
native libraries. Main remains f4dc7456a65fb32dd2459d9a36d36dd8c80457a1; P3, P4 and P5 remain open.

### P3 parking-fault publication boundary (2026-10-05)

The wire-aware production run removed the two first-probe approach contacts, but one contact
remained during the third approach. Its diagnostic retry terminated with exit 1 at that contact:
FK matched the physical tool point within 8.968100940422724e-16 m, while the frozen clearance
world returned null. The measured joints were 0.6676030989851316, -0.21797454761040297,
-0.9093220264586326, -1.3662865416110088, -0.7644976321991027, 2.464939730522297.
The stricter test now rejects unexpected touch during any checked air approach instead of
waiting for the final touch-count assertion. Log: ignored app/build/p3-air-diagnostic.log.

A focused posture replay parks the production carrier, applies that joint configuration and
compares the sensor/FK and hull queries without executing the expensive probe selector. It
passes: sensor/FK error 8.955206467987463e-16 m, physical touch true, grounded distance
-0.0008329146493810356 m, wire clearance correctly rejected against work/postRight. The matching
point-to-hull distance is -0.0008329046672925777 m and the convex wire distance is zero. This
rules out the hypothesized wire-query or sparse-sampling explanation for the remaining contact.
Diagnostic geometry is saved only beneath ignored app/build/p3-wire-posture.json. Its focused
PROJECT_SOURCE_ONLY filter is mobile-welder-wire-clearance.

The fault-injection test violated placeRobotBase's documented next-tick semantics: it queued
the jump, then started findWork before the plant published it. Planning captured clearance
against the old root pose and execution used the jumped pose. The test now advances the plant
and sensor observers once directly after injection, before feeding the mission. It does not
reset wheel odometry, copy the physical root into the registration prior, or reset source-clock
epochs. A consistent post-jump observation precedes planning, while the same stale wheel pose
and injected parking uncertainty remain inputs to contact registration. No simulation/runtime
source change was needed. The new full registration retry is pending.

### P3 checked sensing branch and direct approach preference (2026-10-05)

Preparation now retains its checked joint goal in the runtime contact request. Execution
checks an air route to that same configuration, verifies the resulting TCP against both IK
tolerances and rechecks continuation through the complete bounded sensing corridor before
submitting movement. Manually supplied TCP requests receive the same executed-corridor check.
This closes the previous mismatch where execution could select a different IK branch from
the one proved during preparation. These requests are ephemeral; no saved format changed.

Approach policy tries checked direct IK alternatives across the existing torch rolls before
spending the bounded detour budget. Rolls retain their nearest-orientation order within each
pass. If no direct approach has a reachable sensing corridor, the complete original detour
search remains the fallback. Clearance sampling, wire guards and the 1,024-proposal detour
budget are unchanged. This is a ProcessKit planning choice, not a runtime or CAD exception.

The focused native probe suite passes 64 assertions, including retained joint goals, manual
corridor rejection, mismatched-goal rejection before motion and obstructed direct approaches.
The rejection tests publish the queued stop before retrying; otherwise the native owner is
correctly unavailable for a new plan. Compiler-only builds use existing native libraries.
The production P3 retry remains outstanding; main has not advanced.

The branch-preserving production retry generated 66 records (2,877,017 bytes) and completed
three coarse/fine pairs on its first face without air-approach touches. The last retreat
started at 59.49 simulation seconds. It was deliberately interrupted with exit 143 while
planning the second face; this is not a complete registration pass. Log:
ignored app/build/p3-branch-registration.log. Commit for the tested branch policy:
97ff470b267acd3edfc959aeb6c5901c0ce4e749.

Two-contact CAD selection previously screened every eligible lattice point for IK before
using only the extrema along the planes' intersection. It now screens those extrema lazily,
rejecting unreachable points from the outside inward and preserving lattice-order ties.
This retains the same broadest reachable pair and face score/order for a fixed predicate;
interior points cannot change either extremum. The stage approach bound is derived from its
two selected points. All geometric region and exposure checks remain in force, and three-
contact breadth selection is unchanged. The focused CAD probe suite passes 4,975 assertions
with 468 exposed samples, including unchanged extrema/order, unreachable-extreme fallback,
all-unreachable rejection and two checks per face when both extrema are reachable. An initial
call-count assertion incorrectly ignored geometrically narrow patches discarded after
screening; that assertion was corrected. No production speedup or P3 pass is claimed yet.

Three-contact selection now applies the same lazy ranking policy to the original four
farthest-point sweeps and largest-area third point. It first finds the earliest reachable
lattice point, then rejects unreachable points in each geometric rank order. Already
rejected points cannot affect any later sweep. With a fixed feasibility predicate this
produces the same choices as eager filtering; lattice-order ties remain deterministic.
The approach bound is derived from the three selected points. Reachable patterns need six
ranked checks per face rather than a complete lattice of IK checks. Focused CAD tests pass
5,141 assertions and 468 exposed samples, including unchanged geometric scores, ordering
and point choices with six reach checks per face. The two-contact-only production retry was
interrupted (exit 143) during initial-face planning; no additional production pass is claimed.
The next retry includes lazy screening for all three contact-pattern sizes.

### P3 profiler diagnosis and demand-driven CAD faces (2026-10-05)

The combined lazy-pattern retry again completed the first face with six touch episodes and no
air-contact fault; it remained in later-stage computation and was interrupted with exit 143.
A cached-artifact retry used HashLink's existing loopback diagnostics profiler, without edits
to the compiler or runtime. The finalized capture reports 86.09% inclusive time in
ProbePosePlanner.hasClearApproachConfiguration and 85.59% in numerical sampleCandidates;
individual planning windows are entirely IK. Logs/capture remain under ignored app/build.
The sampler attempts up to 384 seeds per pose and the unchanged welding IK tolerance permits
300 iterations per solve. Thus unused-face screening is a measured cost, not a disk symptom.

An analytic-IK prototype was removed without committing it. The numerical unit fixture is
UR-style, and the production CAD arm also fails the existing OPW adapter with the exact error:
"OPW joint robot/arm/j4 violates the parallel-base/spherical-wrist axis pattern". No solver,
model, RobotArm or MotionKit change remains. The production posture replay still passes with
sensor/FK error 8.955206467987463e-16 m and rejects physical wire contact. The app compiles
1,864 sources; no complete registration pass is claimed.

The CAD bridge now ranks geometric stages first and proves one candidate face at a time,
accepting the first fully prepared stage. This replaces global ranking over every face's
reachable pattern with geometric observability preference followed by checked feasibility.
It avoids solving unused faces after an acceptable stage has been found. Failed faces and
all existing lattice resolutions remain available; search budgets, sensing proofs and
clearance checks are unchanged. WeldProbePatterns can restrict screening to one CAD face.
The focused CAD suite passes 5,148 assertions and 468 exposed samples, including exclusion of
unused faces and preservation of the selected geometric stage. Main remains unchanged and
P3 production validation is pending.

The demand-driven production retry generated the artifact and entered first-face motion
within roughly 37 app CPU seconds, compared with minutes of eager unused-face screening.
It completed six first-face touch episodes without air contact, then reached the second
face's first coarse touch at 65.45 simulation seconds. The deterministic run terminated
with exit 1: "Coarse: Contact probe predicted braking motion is obstructed". This is a
concrete guarded-execution failure, not a pass or a disk error. Log:
ignored app/build/p3-demand-registration.log. CAD bridge commit:
2564c246d (compiled optional machinekit-process dependency and demand-driven stage selection).

The braking inspector now preserves the named CAD pair or joint travel-bound violation.
ContactProbeRunner includes that finding and observed joints/velocities in its rejection.
Its guard remains unchanged; no unsafe search speed, contact clearance or deadline was
relaxed. The focused native probe suite passes 65 assertions, including named wire/fixture
findings. Production diagnosis must distinguish stopping-speed limits from a contact patch
whose required sensing motion cannot clear another body before changing policy. Main and
P3 completion status remain unchanged.

The named-violation retry reproduced the seventh-touch failure: the conservative wire
against work/beam reached zero separation during predicted deadline braking. Observed joints
were 0.3258992621434045, 0.89290211905716, 1.1071958311472911, 2.361256812989156,
-3.417395752561875, 2.5245429725158504; velocities were 0.00040074658884161794,
-0.026254886297125357, -0.0693552988105068, 0.011303023065705617,
0.030346696573941727, 0.03264635749882565. The deterministic retry terminated with exit 1.
No clearance, sensing threshold or stop guard was weakened.

ProbeMotionPlanner now derives a sensing-speed upper bound instead of assuming the requested
coarse speed can always stop inside the calibrated touch stand-off. It walks the checked IK
branch in existing 1 mm corridor steps and solves unit normal differential motion. A sum of
CAD joint-to-joint lengths plus the distal wire extent bounds rotational lever arms; bounded
distal prismatic strokes are included, and prismatic rates contribute directly. Independent
joint deadline/braking travel therefore has a conservative path-length bound quadratic in
TCP speed. The rationalized positive root caps the requested speed at each corridor sample.
The reaction budget includes maximum sensor age and command keepalive (20 ms each); IK
position tolerance and the circumscribed wire-box excess are reserved from calibration.
A physical wire without a positive sufficient stand-off is rejected. Actual measured-joint
braking collision checks remain in force, so this speed estimate cannot override them.

The executed probe selects its speed before creating the fresh servo owner, for coarse and
fine searches. Requested recipe speeds and saved formats are unchanged; only the new P3
registration can take longer because the effective sensing speed respects stopping geometry.
Fixed welding and arm mission paths do not use this policy. Focused native tests pass 74
assertions: complete refined probing still succeeds, three six-axis sensing branches have
positive bounded speeds, the prismatic deadline/brake travel fits its reserve, longer reaction
reduces speed, larger calibration permits more speed, and absent/insufficient wire calibration
fails. Production validation with derived speed remains pending.

The calibrated-speed production retry completed the second face’s first coarse and fine
touches (eight touch episodes total), then rejected the next approach with a blocked joint
route endpoint. The preceding retreat preserved the measured contact rotation rather than
the checked air configuration. Probe preparation now reserves IK position tolerance plus
wire extent times angular tolerance beyond its minimum air offset. Retreat first withdraws
linearly at the measured orientation, then restores the original checked joint goal through
a collision-checked correction; its final endpoint must satisfy full air clearance. This
keeps rotation away from contact and preserves the proved branch for the next probe. Named
start/goal clearance failures replace the generic endpoint message. Focused native tests
pass 92 assertions, including exact restoration of all six joints on three probe normals.
Production registration remains pending; main has not been advanced.

The restored-goal production retry completed ten touch episodes and passed the formerly
blocked second-face approach. Final-face selection succeeded, then its coarse search began
at 175.96 s with a calibrated speed of 0.00003682122177501335 m/s. The test reached its
300 s watchdog while still sensing, with no runtime motion-guard failure. The registration
test budget is now 1,200 s, matching the full mission test, to accommodate the physically
bounded speed; runtime search deadlines, freshness and collision guards are unchanged.
Ignored log: app/build/p3-retreat-registration.log. No registration pass is claimed.

Production registration now passes on both backends with the measured work frame feeding
the first weld. Deterministic: 12 touch episodes, 0.004839356540509003 mm maximum seam-frame
error; MuJoCo: 12 episodes, 0.008527291404108734 mm error. Both satisfy the 0.1 mm requirement,
retain at least 8 mm wheel-estimate error, keep arc off throughout contact registration, and
produce the first weld without wrong leg or gaps. Deterministic final fine touch occurs at
567.04 s, MuJoCo at 551.89 s. The extended integration-test budget is supported by executed
calibrated sensing durations. App compilation passes 1,864 sources. Exit 0 log:
ignored app/build/p3-registration-budget.log. Full two-station, parking-boundary and baseline
validation still remain before P3 can pass or main can advance.

The first full-mission trial was deliberately terminated after over 30 minutes of CPU-active
execution without a completed backend result; exit 143 is not a validation pass or a motion
failure. The candidate-screening loop still performed global numerical branch discovery for
each roll before trying the next roll on the observed branch. Screening now tries all 16
rolls from observed joints first, then preserves the same 12-candidate global searches for
every roll as fallback. This changes discovery order, not Boolean eligibility, budgets or
clearance authority. Native focused tests pass 92 assertions including reachable and
unreachable normal screening. No production speedup is claimed yet. Full-mission retries
will print station-step progress, and a separate registration entry point injects the
20 mm per-axis/2-degree parking boundary without rerunning the smaller-error test.

The observed-roll-first retry still remained at first-station findWork after 18 minutes of
app CPU time and was deliberately terminated (not a pass). A five-minute HashLink capture
with probe-phase logs then showed first-face probing complete at 206.56 simulation seconds
and the delay in second-face selection. Across the whole capture, candidate screening is
55.86% inclusive and numerical sampleCandidates 56.33%; individual selection windows are
100% numerical IK. Capture/report: ignored app/build/p3-full-mission.hlpc and
p3-full-mission-profile-report.txt. The diagnostic execution was stopped after capture.

Stage selection now prefers reachable observed-branch patterns across all CAD faces and
existing 9/17/33 lattices before globally discovering branches on any face. Geometric ranking
remains within each pass; this is an explicit policy preference for continuation from measured
configuration, not global optimality over every possible IK branch. If no checked observed-
branch stage succeeds, all original global-discovery orientations, seed budgets and lattices
remain available. A fresh immutable helper binding supplies each screening policy to avoid
captured loop-state ambiguity. Both passes require full prepared trajectories and sensing
corridors before accepting a stage. ProcessKit exposes observed-only configuration screening
separately from the full discovery API; neither authorizes movement. Focused native tests
pass 94 assertions, including observed-branch reachable/unreachable normal checks. Full
mission production validation and measured speedup remain pending; main is unchanged.

The observed-stage full-mission trial completed deterministic station-one registration at
282.52 s, its five welds and checked stow, then drove and completed five probe pairs at
station two (second-face retreat at 671.39 s). This proves the previously expensive
second-face discovery now progresses through executed stages, but the complete mission
is not passed: final-face selection remained expensive and the trial was stopped. The
selection policy is refined to preserve 9/17/33 resolution priority: at each lattice size,
try observed branches across faces, then full global discovery across faces, before moving
to a finer lattice. Thus branch changes on the coarse lattice do not wait behind every
fine-grid continuation attempt. Every global/fine fallback and its original budget remains.

App tests now expose a separate 20 mm per-axis/2-degree registration boundary and log
mission/probe phases. The full-mission watchdog sums the original 1,200 s allowance with
the established 1,200 s per-registration allowance; runtime safety deadlines are unchanged.
These test modes compile (1,864 sources); boundary and full-mission execution remain pending.
The artifact producer completed 66 records / 2,877,017 bytes again, without the old missing
preview.hl failure. Disk recovered to 6.3 GB free. Local main advanced independently to
111384a5f4e06d1be1e6412e74b19c12f0718c90; merge only local main before final gates and adapt
the registration bridge to its shared PlanningLimits APIs. No main sync is authorized by
these partial results.

### P3 latest-main build stop (2026-10-05)

Merged local main 111384a5f4e06d1be1e6412e74b19c12f0718c90 as c116f20a4, then its
follow-up 213d24ef9235f0e9bdb19e3345222e48bb2e74c9 (extracted platform/GPU package
descriptors). Three conflicts preserve endpoint-owned source-clock observation/reset epochs
alongside main’s endpoint snapshots, drive-coordinate calibration and simulation homing
reset operations. Endpoint-only observations update the same clock owner as full snapshots.
No RobotArm or RobotRuntime source edit was made for the merge. Existing submodule working
checkouts were aligned to main’s recorded commits, fetching missing objects into this
worktree’s clones; no recorded pins were edited and no shared checkout was modified.

The compiler-only app check on these recorded Haxeon/NativeKit sources fails outside the
welder code with the exact error:
robotkit/transport/NativeTransport.hx:72:18: E1008: Function
"nativekit.ffi.NativeKit.nk_transport_receive" expects 2 arguments, got 3.
The compiler loads the tracked nativekit/bindings/haxe/nativekit.hxi; its data parameter
is an input array whose size is projected away. NativeTransport still supplies buffer and
capacity separately, and the unchanged call is present on current main. This is not a disk
error or a missing local object. Log: ignored app/build/p3-latest-main-app-build.log.
Per the user’s outside-scope stop rule, do not repair unrelated RobotKit transport here.

P3 is not complete and mobile-welder has not advanced main. Latest focused native result
(94 assertions) and the earlier two-backend injected-registration pass apply before this
main merge; no latest-main runtime pass is claimed. Full-mission, 20 mm/2-degree executed
boundary and final welder/arm/mobile/MachineKit gates remain pending. P4/P5 remain open.
All production trials are stopped; no heavy check is left running.

### Authorized transport repair and package-boundary stop (2026-10-05)

The user authorized repairing the transport prerequisite. NativeTransport.receive now passes
its allocated Bytes buffer to nk_transport_receive without a separate capacity argument: the
tracked input-array FFI projection derives that count from the buffer. Buffer allocation,
partial-result slicing and would-block/error handling are unchanged. No compatibility API
or NativeKit pin change was introduced. git diff --check passes.

The focused robotkit/tests/integration compiler-only build is blocked before compilation by:
haxeon: Package "haxeon-gpu" path source does not exist:
/home/joao/dev/materia-worktrees/mobile-welder/haxeon/packages/gpu
Log: ignored app/build/p3-transport-integration-build.log. Main’s scenekit/uikit descriptors
require this extracted package, but recorded Haxeon 99893ce3031fea2569ab076c52da87b5278719a8
has no packages tree and no GPU package submodule. This is not an uninitialized dependency
or disk failure. Resolving it requires the matching package sources/pin to land consistently
on main; the user prohibits changing submodule pins here. Stop at this new outside-scope
boundary. The transport runtime check and all remaining P3 checks are still pending; no
new passing build or runtime result is claimed.

### Authorized extracted-package repair (2026-10-05)

The user authorized the narrow Haxeon pin exception after the missing-package stop.
Haxeon now records be53817d9ab611072b95ecee49513e6fcb529e38, which supplies the
platform/GPU extraction required by main. Direct first-party Haxe dependencies on
NativeKit now use haxeon-platform; SceneKit/UIKit already own their haxeon-gpu
dependencies. Native CMake providers remain unchanged. This gives each FFI interface
one package owner, rather than filtering duplicate declarations or adding compatibility.

Focused integration compilation passes (665 sources), its native build passes, and
the outbound scheduler runtime passes latest-wins/fairness with exact received payloads.
This validates the projected receive buffer repair. The complete app compiler-only
build passes (1,936 sources, 29.3 s). MCAP and LZ4 were initialized at main's recorded
pins for the native build; neither pin changed. Disk was checked before native builds;
OCCT was not rebuilt. Logs are ignored app/build/p3-platform-*.log.

P3 execution gates remain pending; these prerequisite passes do not complete P3 or
authorize advancing main. P4/P5 remain open.

### P3 demand-driven weld entry discovery (2026-10-05)

The latest-main app native build passes after initializing main's seven recorded
MuJoCo dependency pins. Its boundary trial spent over eleven minutes in the CAD
producer and was deliberately stopped (exit 143), not counted as a test pass.
A separate 60 s loopback-only live profile attributes 94% of samples to global
IK candidate generation in station verification. That diagnostic producer was
also stopped; no diagnostic process remains running.

WeldPathPlanner now tries the current configuration's continuation through the
entire existing air/chain/compiler acceptance path before generating broad IK
candidates for that entry. Global discovery retains its twelve-goal limit and
all other candidates, avoiding a duplicate of the already checked continuation.
This deliberately prioritizes a proved current branch over the global candidates'
travel-cost ordering; it does not weaken reach, continuity, clearance or compilation
checks. The policy belongs in ProcessKit rather than a mobile-example shortcut.

Focused WeldPlanningTests pass 54 assertions, including no global discovery for
a proved continuation, alternate-branch fallback after compiler rejection,
blocked-entry pruning, corner selection and collision refusal. Logs are ignored
app/build/p3-lazy-weld-entry-*.log. Full mobile execution and fixed-welder gates
remain required; no claim is made that path/time baselines are unchanged.

### P3 latest-main boundary and observed preparation (2026-10-05)

The 20 mm per-axis / 2-degree executed parking boundary passes on both rebuilt
backends: exactly twelve touch episodes each, 0.007946892 mm deterministic and
0.008690203 mm MuJoCo seam-frame error, with the first weld's bead checks passing.
The CAD producer emits 66 records / 2,885,787 bytes on latest main. Its full
verification remains expensive (about eighteen minutes); no producer speedup
is claimed. Log: app/build/p3-lazy-entry-registration-boundary.log.

The subsequent full-mission trial completed five probe pairs at station one
(233.99999999993216 simulated seconds), then spent over eleven wall minutes
in final-face selection. It was deliberately stopped (exit 143), not passed.
Inspection found that ProbePosePlanner's supposedly observed preparation pass
called directApproach, which eagerly sampled global IK candidates before using
continuation. That defeated the tier's intended policy.

ProbeMotionPlanner now exposes observedApproach: solve from observed joints,
prove the complete joint edge and compile/check its motion. ProbePosePlanner
tries this for every roll before its unchanged global/detour second pass. The
misleading directApproach entry point is removed from its three callers. No
KinematicsSolver contract expansion is needed for this repair; lazy global
visitation can remain future work if execution evidence requires it. All
existing global candidate, roll and route budgets remain unchanged.

Latest-main focused native contact motion passes 95 assertions, including a
counting solver proving zero global discovery for the observed preparation
pass, blocked-fixture refusal, sensing corridor coverage and measured contact
execution. Logs: app/build/p3-true-observed-probe-*.log. The earlier boundary
pass predates this preparation repair; the full mission and final milestone
gates remain open. Main has not advanced; P4/P5 are still required.

### P3 explicit local refinement and sequential stages (2026-10-05)

Focused clock observations pass 24 assertions on latest main. The corrected
observed-approach full-mission trial regenerated the same 66-record / 2,885,787-byte
artifact and executed five probe pairs at station one (223.97999999994127 s),
then again spent substantial time selecting the final face. It was stopped
(exit 143), not counted as a full-mission pass.

A second tier leak remained: the observed CAD screen called full prepare, whose
second pass could invoke global discovery. ProcessKit now has prepareObserved
with no global fallback, and full prepare retains that fallback. Focused native
contact motion passes 98 assertions, explicitly proving both failure behaviors.
The app compiles 1,936 sources (28.9 s). No solver interface or search budget
change is needed.

With the local tier now bounded to observed continuation, CAD selection refines
all original 9/17/33 local lattices before global discovery at those same sizes.
This revises the earlier per-resolution priority: its motivation assumed the
observed tier was cheap, but it was inadvertently executing global preparation.
The new separation permits local refinement without paying for that discovery,
and retains every original global/fine fallback.

Multi-point stages are prepared sequentially from each preceding probe's checked
approach configuration. Execution's checked retreat restores that configuration;
proving every point from the initial stage posture could reject a valid sequence
and did not represent its actual transitions. Execution still plans from measured
joints and rechecks all clearance/corridor guards. Logs: ignored
app/build/p3-tiered-*.log. Complete mission and final milestone gates remain open.


The tiered full mission was stopped after five probe pairs at station one
(179.64 simulated seconds); final-face selection had not advanced after over
30 wall minutes. Its completed 5,494-sample live profile resolved every sample:
57.37% was local clear-approach IK and 36.57% uncertainty-region evaluation.
No global candidate sampling appeared in that capture.

MotionKit's manipulator adapter now rejects poses outside a conservative reach
bound derived from the authored fixed/revolute joint frames. The triangle
inequality bounds the last pivot about the first pivot; the TCP offset and
position/orientation tolerances enlarge it. Free tool spin retains the axial
offset and allows the entire perpendicular offset. Unrestricted orientation
uses the weaker TCP sphere. Prismatic chains and work-frame groups keep their
existing behavior. All existing IK seeds, roll/lattice resolutions, clearance
checks and route fallbacks remain available inside the bound. This belongs in
the generic kinematics adapter, rather than a welding-specific reach heuristic.

Focused reach tests pass 5,058 assertions (rotated parent/child frames, intervening
fixed joints, tool offsets, dense FK samples, free spin, boundary/tolerance and
unsupported-chain cases). Native contact motion passes 98 assertions. The app
compiles with the change. These are unit/integration results, not a complete
P3 mission pass; the full mission and final milestone gates remain pending.
Logs: ignored app/build/p3-reach-*.log.


Main advanced to 3bc5f73aa2b3f6185416ef4a8e25fdbefea72295 during these checks;
merge 28ec1d1f4645c77a9939278c6c1a7f3251d7e710 brings it into this worktree.
Clay was checked out at main's recorded revision, without authoring a pin change.
The app's native build passes (four incremental UIKit steps), with prebuilt OCCT.

The same completed mission profile justifies caching uncertainty regions within
one synchronous CAD selection call. Keys include canonical face identity and
all 24 IEEE coordinate bytes, so close points cannot share a rounded bound.
The local cache is discarded before the next observation; no stale envelope is
reused. Bounds are immutable and all geometry/clearance checks still execute.

Coarse-to-fine selection now tries observed then global branches at each of the
original 9/17/33 resolutions. The earlier local-all-resolutions priority assumed
cheap observed screening; the 30-minute final-face trial and its local-IK profile
contradict that assumption. Trying a coarse alternate branch before fine local
refinement retains the complete search and can resolve a blocked observed branch
sooner. Both changes are confined to the optional CAD/process bridge, so they do
not invalidate the already running CAD producer. The app compiles 1,937 sources;
full mission validation remains pending (app/build/p3-region-cache-app-build.log).


The coarse selector progressed through five station-one probe pairs at 216.42
simulated seconds, but final-face discovery was still running when stopped for
the next repair. Its completed 5,990-sample profile had no unresolved frames or
dropped records: 99.03% was global IK candidate sampling. This confirms that the
remaining cost is branch discovery, rather than stale repeated region evaluation.
Two obsolete ignored profiler captures were removed after retaining their text
reports, reclaiming about 1.6 GB; the latest captures remain available.

Contact probing physically requires an inward wire axis and a clear roll, rather
than an independently prescribed spin. ProcessKit now solves FreeAboutTool first
on the observed branch, then globally if needed. It checks the actual FK position
and axis against the existing IK tolerances, proves the complete air motion and
sensing corridor, and locks that actual pose/joint goal for execution. Local
preparation uses a direct checked joint edge without global discovery or detours.
The original 16 full-roll candidates and their global/route fallbacks remain.
This makes task freedom explicit in its owning process layer, rather than
weakening collision checks or changing numerical search budgets.

Focused native contact motion passes 104 assertions. A five-axis fixture proves
that contact-axis preparation works without independent tool spin, uses no global
discovery locally, locks the actual pose, and retains its checked sensing corridor;
a forced independent spin on that fixture is explicitly unreachable. The app
compiles 1,937 sources (32.9 s). Full mission and final P3 gates remain pending;
this ProcessKit change legitimately invalidates the CAD producer fingerprint.
Logs: ignored app/build/p3-axis-*.log.


The axis-first full trial completed five probe pairs at station one (203.35
simulated seconds), but final-face selection continued. A 1,502-sample profile
with no unresolved frames/dropped records attributed 17.18% to axis discovery
and 81.56% to the retained full-pose DLS fallback. The trial was stopped for
another geometric reach repair; it is not a mission pass.

The original triangle-only pivot sphere loses cancellation of axial offsets.
MotionKit now derives a tighter sphere from projected pivot-chain prefixes.
The first pivot span's component along the first axis is a fixed centre shift.
For each following prefix, components parallel to the second axis add signed,
while perpendicular lengths bound their rotating sum. Every arbitrary carrier
axis is covered by a rotation error allowance: Rodrigues' formula gives
||R(u,t)-R(+/-b,t)|| <= 5 min(||u-b||,||u+b||) for unit axes at every angle;
telescoping these errors over each span bounds the position deviation. Taking
the smallest conservative prefix sphere preserves all configurations without
requiring a parallel-axis pattern threshold or joint-limit approximation.
Remaining spans, TCP offsets and task tolerances retain their existing bounds.

Focused reach checks pass 17,059 assertions, including 6,000 six-axis FK samples
with parallel/nonparallel axes and rotated child frames, and rejection of an
impossible pose inside the former triangle-only sphere. Native probe motion
passes 104 assertions; weld planning passes 54. The app compiles 1,937 sources
(34.5 s). Complete mission validation remains pending; logs are ignored
app/build/p3-projected-*.log.

Operational recovery: removal of the mobile-base worktree invalidated borrowed
Git object paths in this worktree's libwebsockets and sokol clones. They were
repacked into their own object stores using read-only shared objects, and the
alternates removed. Recorded pins remain 2491a1b101283cf7886d05033345b7e821825319
and ab128b97b27d33b8cc7e19e0c98f850e08315569. Git status works again.
Obsolete owned native-test build caches/intermediates were also removed as disk
space fell; current app/integration libraries and verification reports are kept.

### P3 budgeted IK seed coverage (2026-10-06)

The six-axis candidate lattice has 729 combinations, while the existing
candidate-discovery budget visits only the first 384. Lexicographic enumeration
left the highest-index joints without one of their three coarse levels in that
prefix. The near-limit fallback varies one joint at a time and cannot cover the
missing combinations. MotionKit now applies a bijective ternary shear to the
same lattice before visiting it. This preserves the seed set and every search
budget while ensuring each joint sees all three levels in every initial block
of three attempts; no arm-specific limits or policy are introduced.

Focused seed coverage passes 13 assertions for three- and six-joint groups,
including uniqueness, unchanged attempt counts, and all three levels per joint.
Native contact motion passes 104 assertions, weld planning passes 54, and the
app compiler passes 1,937 sources (27.3 s). These checks do not establish that
the final registration face is reachable: the full two-station mission has not
yet passed with this ordering. MachineKit smoke, the current displacement
boundary, full mission, and milestone app checks remain open.

### P3 checked retreat after physical probing (2026-10-06)

With balanced IK seed coverage and the original sampler order, the 20 mm /
2-degree boundary passed deterministic registration with twelve contact
episodes, 0.012279905 mm seam-frame error, and the first weld's bead checks.
MuJoCo reached the first fine-probe retreat, where the Cartesian withdrawal
could not solve at 11.760731 mm (0.196619 mm position and 0.000280402 rad
orientation residual). The short live profile attributed 76.56% inclusive time
to damped-least-squares IK during contact candidate screening.

A trial that ranked returned contact branches by joint travel then failed before
probing with a bounded-route endpoint error; that ranking was removed. ProcessKit
keeps the straight axial retreat as its preferred behavior. If IK cannot compile
that line from the measured servo stop, it can use the previously checked air
joint goal only when the complete joint trajectory passes the same contact-aware
clearance sweep. The focused native contact-motion suite passes 106 assertions,
including a forced Cartesian-solver failure and the checked joint-return path.
The displacement boundary and full mission remain open with this fallback.

### P3 finite joint-limit roundoff and boundary pass (2026-10-06)

The latest-main 20 mm / 2-degree boundary first passed deterministic registration
with twelve touch episodes and a 0.012279905 mm seam-frame error. MuJoCo
completed its first six touches, then rejected a checked IK goal for `j5` at
0.6084073464102079 rad against the authored upper limit of
0.6084073464102069 rad: a 1e-15 rad representation overshoot. ProcessKit now
canonicalizes IK goals only when their joint-limit overshoot is within a
scale-relative 1e-12 roundoff tolerance. Materially invalid goals and observed
starts remain rejected, with the joint and bound in the diagnostic.

The contact-motion suite passes 109 assertions, including exact-limit
canonicalization and rejection of out-of-range starts and goals. The app
compiler passes 1,937 sources. The full injected parking boundary now passes on
both backends: twelve contact episodes, 0.012279905 mm deterministic and
0.002439543 mm MuJoCo seam-frame error, and first-weld bead checks on each.
The regenerated 66-record / 2,884,840-byte preview is cached in the worktree.
The full two-station mission and final P3 milestone gates remain open.

### P3 fine-probe range correction (2026-10-06)

The dynamic-stow two-station mission passed on the deterministic backend before
this correction: 2 stations, 10 seams, 746.1 s, 5 mm legs, 40/40/40/40/40/40/
180/180/40/40 mm beads and clear stow. The 20 mm / 2-degree boundary also
passed on both backends in the preceding check. Neither result is yet a
post-correction validation.

The latest MuJoCo mission stopped at 170.03 s during the second probe's fine
search. Its previous backoff sample showed the TCP 0.169 mm short of the
checked backoff target. A fixed 0.125 mm local IK replay then reached 19 of 20
samples, failing only at the 2.5 mm endpoint. The 2.5 mm request was
`backoff + contactOffset`. ContactSearch already shifts the sensed threshold
point by the calibrated offset to report the material point, and
ProbeMotionPlanner already uses the same offset for the stopping reserve.
Adding it again extended fine search 0.5 mm beyond the corrected material
point. ContactProbeRunner now bounds fine search to `backoff`; the calibration
remains in contact correction and braking policy, where each belongs.

The focused native contact-motion suite passes 120 assertions, including a
regression that checks the executed fine-search range, and the app compiler
passes 1,938 sources. At this point in the work, the post-correction mission
and displacement boundary were still pending; one mission retry was stopped
before its trace when root free space fell to 11 MB. Their final results and
the remaining P4/P5 scope are recorded in the closeout below.

### P3 final gates and closeout (2026-10-06)

The fine-probe correction is validated end to end. The 20 mm / 2-degree
injected-parking boundary passes on the deterministic backend with twelve
touch episodes and 0.012311799 mm seam-frame error, and on MuJoCo with twelve
touch episodes and 0.002256648 mm error. Both execute the first weld. The
two-station mission completes on both backends: 2 stations, 10 seams, 4 runs,
40/40/40/40/40/40/180/180/40/40 mm beads and a live, clear stow. Deterministic
simulation reports 746.2 s and 5.0 mm legs; MuJoCo reports 790.6 s, with nine
5.0 mm legs and one 5.1 mm leg. Runtime registration returns to its measured
starting posture before welding, and stow clearance is checked against the
current workpiece and deposited metal.

The final `PROJECT_SOURCE_ONLY=welder` gate passes on both backends. Its whole-
weldment result is 10 seams / 4 runs in 114.4 s on the test backend and 114.5 s
on MuJoCo, with 4.9–5.0 mm legs and no clearance violations. The single seam
is 21.5 s, 5.0 mm leg, 180 mm bead and no gap; a mid-seam arc loss recovers
once in 21.9 s; an unsupported seam fails with “the arc could not be held in 3
restarts”; crater supply dropout needs no restart; the displaced workpiece
keeps the tip on the seam and a 5.0 mm leg; the post-perimeter chain completes
in 36.2 s with 4.9–5.0 mm legs and no restart. The 7 mm weave reaches 6.998 mm
on both backends. The three-pass 10 mm weld reaches 10.00196 mm in MuJoCo and
9.99913 mm on the test backend. `PROJECT_SOURCE_ONLY=arm` passes at 23.5 s;
`PROJECT_SOURCE_ONLY=mobile` passes its driving, obstacle-replan and welding
mission scenarios.

Focused ProcessKit contact/stow checks pass 120 assertions and ProjectKit
artifact checks pass 144 assertions. The Robot Welder example suite and
MachineKit smoke both pass. The corrected mission and boundary executions,
all three app source checks, and both MachineKit checks are recorded in the
ignored `app/build/p3-*-final.log` reports.

The measured single-seam and recovery times are 1.3 s and 0.3 s above the
original 20.2 s / 21.6 s reference. The post-perimeter result is 16.3 s above
the original 19.9 s reference. These are measured safe-path costs: the W4
record already documents the clearance- and wrist-limit-driven increase for
perimeter roll/entry, and P3's demand-driven entry discovery preserves complete
clearance, continuity and compiler checks while prioritizing a proved current
branch. The final gates retain those checks; no timing equivalence is claimed.
The checked registration return and semantic live stow add the required
transitions to the mobile mission.

P3 is closed. P4 remains open for declared physical mass/inertia propagation,
measured electrical load integration, voltage sag/cutoff and dock/charge/resume
behavior. Required P5 remains open for rendered-depth laser profiling and
executed live seam correction under displacement, noise and stale/missing
observations.

### P4 full-pack mission regression investigation (2026-10-07)

The current uncommitted P4 work fails the full-pack MuJoCo mission at the second
station's final contact-registration stage, with no charging trip. It reaches
that station, completes the 3-contact and 2-contact planes, then cannot prepare
an independent 1-contact plane. The reported blocked configurations include
the table and the neighboring right post. This does not invalidate the earlier
P3 closeout result; the P4 branch changes the mobile cell and power model, and
the cause has not yet been isolated.

A temporary second-station-only runner reproduced the five contacts, then spent
over two wall minutes in final-plane selection without progress and was stopped.
A diagnostic 30-degree heading shift made the first coarse probe take over 250
simulated seconds and was also stopped; it did not establish a usable alternate
station. Both temporary runner hooks were removed. The useful next repair is to
include complete registration access in CAD station-candidate verification,
then retain runtime checks against the measured pose. This keeps station
selection in the CAD/ProcessKit planning boundary instead of adding a fixed
parking pose or weakening probe clearance. The focused failure report remains
in ignored `app/build/p3-mission-mujoco-lift-10mm.log`.

### P4 station coverage retry (2026-10-07)

The station integration now performs a bounded exact look-ahead for the final
one-contact probe before preferring a two-contact registration stage. The
look-ahead checks the selected approach and sensing corridor; an exact first
stage remains as fallback, and the complete station preflight still decides
whether the candidate is usable. The focused project compiles 1,306 sources.

The runtime station check still finds no complete cover. `station:9:2` and
`station:9:3` complete all six nominal 3–2–1 contacts, prove the checked return
to ready, and select several seam paths, but the planner still has no station
for `work/basePlate:box.+z|work/upright:box.-y`. Candidates `station:2:4`,
`station:3:2`, `station:3:3`, `station:3:4` and `station:10:4` reach the fifth
contact but cannot prepare the final independent probe on
`work/postLeft:side(seg.1)@0`. Other candidates fail earlier in registration;
the two successful stations cannot substitute for the missing seam access.

The bounded exact look-ahead therefore has not repaired P4. The next repair is
to improve CAD-derived station pose proposals or registration-stage planning
so the complete contact sequence and all seam paths are checked together.
Keep the approach-clearance checks intact. The P4 load, voltage-cutoff and
dock/charge/resume gates remain unrun until a complete mission is feasible.

### P4 station pose and ordered-schedule repair (2026-10-07)

The failed pose grid tied chassis yaw to the radial direction of the mounted
arm. `WeldStationCandidates.aroundWithHeadings` now keeps CAD-derived arm-mount
locations and samples chassis headings independently. Each pose is still only
a proposal: the floor map, full registration, seam motion, ordered mission and
stow checks decide whether it is usable. The finite grid remains a practical
search, not a claim of a continuous optimum.

The station policy now accepts an optional whole-plan verification callback.
After individual coverage edges pass, MachineKit checks the exact generated
run order from the ready joints and the checked return before accepting the
cover. If a run or stow fails, the assigned seam edges are rejected and the
minimum-cover search retries. This closes the gap where individually reachable
seams produced an unreachable ordered mission.

The focused ProcessKit station suite passes 727 checks. The CAD station
integration passes with two stations, all ten unique seams, six-contact
registration and checked stow at each station; the route is 8.780004 m. The
first station covers the `work/upright:box.+y` plate seam, and the second covers
the `work/upright:box.-y` seam. P4's full-pack, voltage-cutoff and derated
dock/charge/resume simulation gates are now the next checks.

### P4 live registration reach correction (2026-10-07)

The first MuJoCo full-pack run reaches station one and completes five nominal
3-2-1 probes, but runtime cannot prepare the final one-contact plane after
applying the measured contacts. CAD preflight still proves the nominal pose;
the runtime pose uses the measured work-frame estimate. The failure preserves
the 3 mm air-clearance rule and shows the endpoint reach screen is insufficient
to choose the final contact by itself.

The bounded one-contact lattice already provides up to eight spread samples per
CAD face. Selection now fully checks every endpoint-screened sample instead of
only the two points closest to the face centre. This keeps the same finite
candidate set and clearance margins, but the full-pack rerun failed at the same
final plane and simulation time; the broader spread did not repair this station.

The deterministic backend reproduces the same final-stage failure. A focused
diagnostic shows five measured contacts, two independent planes, a fitted pose
shift of 0.11 mm / 0.02 mm / 0 mm and a final arm posture identical to the
preflight posture within floating-point error. The exact prepared approaches
miss the 3 mm air minimum by up to about 0.13 mm after live contact refinement.
Changing the base parking tolerance from 10 mm / 1 degree to 2 mm / 0.2 degrees
did not fix it, so the original half-envelope tolerance is retained.

The first conservative retry used a 3.5 mm patch boundary and 3.5 mm probe
standoff. It preserved the 3 mm body-clearance and 0.5 mm contact-zone rules,
but runtime could not prepare the first 3-contact plane at station one. The
patch boundary is restored to 3 mm; the probe start keeps a 0.2 mm reserve
above the standard 3 mm standoff. The bounded patch search still checks the
full eight-point spread after endpoint screening. The energy mission remains
the focused validation; voltage cutoff, derated charging and P5 remain open.

### P4 dock-return work-frame repair (2026-10-07)

The derated MuJoCo run reaches the CAD charger, delivers 634.4 Wh on its first
trip, returns, and resumes welding. Later seams cause additional top-ups. After
four dock trips and 691.8 Wh delivered cumulatively, a post-dock re-registration
fails while selecting its final one-contact plane. A read-only debugger trace
places the cost in repeated candidate approach and clearance checks; the
failure is not in charging or dock alignment.

The workpiece is clamped and stationary for a charging excursion. Keep each
authored station's executed contact measurement in the map frame, anchored by
the current valid map-localization observation. On dock return, require a fresh
map observation with uncertainty inside the saved contact envelope, rebase
wheel odometry from it, and resume with the retained map work frame. A later
authored station still clears the prior frame and performs new contact probes.
This avoids treating dock alignment as localization and avoids re-probing a
stationary fixture after every charge. The map-frame change and focused
displaced-workpiece check are pending validation; P4 remains open.

### P4 registration stage checkpoint repair (2026-10-07)

Each selected registration plane now owns an optional, defensively copied arm
checkpoint for choosing the next plane. Runtime look-ahead tries the checked
terminal posture first, then the saved registration start, and proves the next
exact plane from that target. Each later plane is selected again after its new
contacts arrive, avoiding a duplicate nominal prediction of downstream IK
search. The registration runner follows the selected transition through the
probe planner; station preflight applies the same checkpoint contract. A
missing checkpoint retains the conservative return to the saved start. Probe
clearances and CAD-derived contact candidates are unchanged.

The first two displaced-workpiece app runs did not finish. The first reached
the nested look-ahead after project generation and runtime setup but was
stopped before it returned. The second removed that nesting but spent over ten
minutes in exact next-stage route planning. Prediction now checks eight roll
branches, while the selected live stage still checks all sixteen. This limits
only pre-contact prediction; it does not authorize motion or relax the executed
path and corridor checks.

The focused ProcessKit registration sequence passes 109 assertions and the
native probe-motion suite passes 127. The CAD station integration proves two
stations, all ten unique seams, full six-contact registration and checked
stow; its route is 8.915212 m. The app compiler passes all 2,002 sources. Both
displaced-workpiece runtime checks were stopped before returning a result: the
first after about 25 minutes and the second after about 30 minutes. The second
spent about 14.5 minutes in generated-project compilation and over ten minutes
in exact next-stage trajectory checks. The eight-roll prediction bound still
needs runtime validation. The registration app gate is unresolved. P4 energy,
voltage-cutoff and dock/charge/resume validation remain open.

### P4 loaded voltage-cutoff regression (2026-10-10)

The focused power suite now distinguishes stored-energy exhaustion from a
voltage-sag cutoff. A 30%-charged test pack still holds more than 20 Wh when a
5 kW demand pushes its terminal voltage below the CAD cutoff and disables its
supply. Removing that unsupported demand restores open-circuit voltage without
adding charge. All 25 power checks and the existing voltage-resolution checks
pass. This verifies the pack model; the executed welding cutoff and complete
charge/resume app gates remain required. The registration app check is running
with the eight-roll prediction bound and has not returned a result.

### P5 implementation boundaries (2026-10-10)

Use SensorKit's existing rendered metric-depth path to produce a calibrated
laser-sheet cross-section. SensorKit owns the profile geometry, validity and
capture/delivery timestamps; its output is an observation, without a CAD seam
coordinate. Declare the profiler's mounting frame and calibration with the
torch assembly. Keep SceneKit's camera axes (+X forward, +Z up) explicit at the
adapter boundary rather than silently treating them as optical +Z-forward axes.

ProcessKit owns seam extraction from the measured profile, correspondence to
the CAD weld, pre-weld alignment and bounded transverse tracking correction.
CAD provides the intended seam and face directions, while rendered samples
provide the measured intersection. Reject insufficient or ambiguous profiles;
retain observation freshness and frame checks through execution. Missing or
stale samples must lead to a controlled arc-off stop rather than continued
welding against an unobserved correction.

Execute tracking through MotionKit's existing servo lane with one arm motion
owner. Feed the intended weld motion and measured correction to that owner;
do not run an independent correction stream alongside a queued weld trajectory.
The welding process remains in ProcessKit, and RobotKit's device protocol stays
generic. Validate rendered profile geometry separately, then pre-weld alignment
and injected displacement during a live weld, including stale/missing samples.
These are implementation decisions, not completed P5 features; P4 gates still
precede P5 implementation and milestone validation.

### P4 uncertainty-aware pre-contact clearance (2026-10-10)

The static sensing-ray witness previously ran to ten micrometres before the
nominal CAD plane. An actual surface may lie closer anywhere inside the saved
normal uncertainty, so that witness could reject a valid touch search by
checking through its potential contact interval. A prepared probe now derives
its pre-contact distance from nominal plane travel minus normal uncertainty
and calibrated touch offset. Static swept clearance covers that guaranteed
interval. Full search kinematic reachability remains checked, and every live
sensing tick still proves its deadline/braking path against observed geometry
at the existing contact margins. A missing positive pre-contact interval is
rejected.

The native probe-motion regression places an obstruction inside the contact
uncertainty: the guaranteed pre-contact corridor is clear while the path to
the nominal plane is blocked. All 129 assertions pass. Checkpoint selection
also fails immediately once its existing continuation budget is exhausted;
previously it kept preparing candidates that could no longer obtain a
checkpoint. Its limits and acceptance rules are unchanged.

The eight-roll app attempt completed CAD generation but remained in exact
next-stage route planning. It was stopped without a result after finding the
range defect; it is not a passing registration gate. The rebuilt app compiles
all 2,002 sources. Its displaced-workpiece retry with these repairs is running
and recorded in `app/build/p4-registration-precontact.log`; runtime validation
is pending. P4 and P5 remain open.

### P4 executed voltage-cutoff gate (2026-10-10)

`PROJECT_SOURCE_ONLY=mobile-welder-voltage-cutoff` reuses the executed
displaced-parking registration and first-weld setup on both backends. After
the first established arc, the test injects a pack-state fault with positive
stored energy and open-circuit voltage halfway between the CAD empty voltage
and cutoff. It requires all twelve registration touch episodes, disabled
pack/welder supply, zero arc and welding power, and the process runner's
three-restart failure. The scenario is bounded to sixty simulated seconds
after fault injection. Normal registration and complete-mission gates still
require correct, gap-free beads.

The updated app compiles all 2,002 sources. This new gate has not run yet;
the repaired normal registration retry remains live in CAD generation and
heavy app checks will run serially. No executed-cutoff result is claimed.

### P4 measured stage entries replace nominal look-ahead (2026-10-10)

The pre-contact-range retry returned a deterministic-backend failure after
executing the first plane's three contacts, with six coarse/fine touch
episodes. Selection prepared two-contact candidates but rejected them after
eight checkpoint trials because their nominal final-plane prediction failed.
The captured diagnostic reports nozzle/base-plate clearance below the 3 mm air
minimum. MuJoCo was not reached. The log is
`app/build/p4-registration-precontact.log`.

A nominal rollout before the next contacts arrive cannot establish that
plane's real measured pose. Remove that prerequisite and select every next
stage from the completed contacts and current arm posture. If no full checked
stage is available there, prove a transition to the saved registration start
and prepare the stage from that fallback. Each stage owns a defensively copied
entry posture; the runner selects it after measurement, follows its checked
entry, and only then starts its probes. CAD preflight uses the same contract
with nominal observations. It still verifies all six contacts and the final
return, while execution still publishes the work frame only after the full fit
and a checked return to the saved start.

This supersedes the pre-measurement checkpoint prediction and eight-roll
experiment above. All actual probe preparation uses sixteen roll branches;
there are no nominal future-stage approval gates or checkpoint-trial caps.
The bounded CAD lattice and actual path, clearance, kinematic and braking
checks remain. The focused sequence/envelope/fitting suite passes, including
24 sequence assertions and 109 fitting assertions. The native probe-motion
suite passes 130 assertions, including selection at the measured endpoint
followed by the chosen entry before probing. The app compiles all 2,002 sources.
Its adaptive-entry registration retry is running, with line-buffered output in
`app/build/p4-registration-adaptive-entry.log`. Runtime validation is pending.
P4 and required P5 remain open.

### P4 registration chain-distance oracle (2026-10-10)

The adaptive-entry retry executes all six deterministic-backend contact probes
and all twelve coarse/fine touch episodes. Its accepted frame passes the
0.1 mm seam-frame bound, and the first weld completes. The test then reports
a 40.002788 mm tip error because it takes the maximum distance to every
segment of the first weld. The current station schedule starts with a chain,
so a tip on one segment is naturally far from another segment.

The oracle now takes the nearest segment distance at each arc tick, then the
maximum of those distances over execution, matching the complete-mission
check. The 1.5 mm tip tolerance and bead checks are unchanged. App rebuild
and the focused both-backend registration rerun are pending; the prior run
is a failed test, not a passing registration gate.

The corrected both-backend check passes using the cached 67-component
artifact. Deterministic simulation executes twelve touch episodes with
0.024992379 mm seam-frame error and 0.024975265 mm worst tip error; MuJoCo
executes twelve episodes with 0.068839169 mm and 0.068794507 mm respectively.
Both complete the first weld and pass its leg/gap checks. Results are in
`app/build/p4-registration-chain-distance.log`. The 20 mm/2-degree boundary
regression is running; complete energy, cutoff and charge/resume gates remain
pending. P4 and required P5 remain open.

### P4 parking-boundary accuracy investigation (2026-10-10)

The 20 mm/2-degree boundary check completes twelve touch episodes on both
backends. The MuJoCo frame misses the real seam by 0.112878084 mm, exceeding
the unchanged 0.1 mm limit (`app/build/p4-registration-boundary.log`). This
is a failed gate. Add test-only per-plane contact residual diagnostics to
distinguish sensing bias from amplification by the selected contact geometry
before changing the measurement policy. The executed voltage-cutoff gate is
running separately; no result is claimed yet.

The executed voltage-cutoff gate subsequently passes on both backends
(`app/build/p4-voltage-cutoff.log`, exit 0). Each completes twelve touch
episodes before the established-arc pack fault. Both report 40.938289660 V
with 1,712.328767 Wh remaining, disabled supply, zero arc/power, and the
expected three-restart process failure. The boundary accuracy gate remains
open; its focused MuJoCo filter avoids rerunning the passing deterministic
case while investigating per-plane contact errors.

The test-only diagnostic rerun reproduces the MuJoCo boundary failure
exactly (`app/build/p4-boundary-diagnostic.log`, exit 1). The first plane's
three residuals are -4.854201, -4.274431 and -1.532131 micrometres, on a
triangle approximately 11 mm long and 4.5 mm high. The other three residuals
are -4.173022, -4.535181 and -2.165163 micrometres. Thus individual contacts
satisfy the saved 10-micrometre measurement envelope, while the narrow
triangle can amplify their differences into a frame error above 0.1 mm at
the seam. Investigate geometry-dependent sensing precision and fit
conditioning; do not loosen the seam tolerance or bypass the six-contact
rank-six acceptance gate. No production accuracy repair is implemented yet.

### P4 geometry-dependent probe precision (2026-10-10)

ProcessKit now allocates fine-contact precision over the selected 3-2-1
pattern and the complete CAD work extent. Triangle barycentric leverage and
its gradient account for displacement and tilt away from the sampled plane;
pair spacing and plane independence account for the remaining components.
Each stage gets one third of a 0.1 mm work-point error budget. The allocation
caps the motion-dependent observation error at the saved contact envelope;
it does not replace that envelope or the full rank-six fit.

The CAD bridge supplies target-member contour vertices and the selected probe
points. ContactProbeRequest caps fine speed against both sampling and
feedback-age uncertainty. It also bounds the fine entry backoff from the
coarse speed and feedback age, avoiding long slow searches over the former
fixed 2 mm backoff. Preparation, independent plane checks, six contacts,
clock checks, braking/clearance checks, and final checked return are retained.
No saved-format change or old-format compatibility is introduced.

The focused registration suite passes its existing 20 search, 67 envelope,
24 sequence and 109 fitting assertions, plus 517 precision assertions. The
new checks exercise all 64 signs of bounded contact errors through the
independent rigid fit over eight work-extent corners. The native motion suite
passes 141 assertions, including an executed precision-limited probe within
1 micrometre after the shortened backoff. App build and both-backend parking
boundary validation remain pending. P4 and P5 remain open.

The app subsequently compiles all 2,003 sources
(`app/build/p4-registration-precision-compile.log`). The both-backend boundary
check is live in CAD regeneration
(`app/build/p4-registration-precision-boundary.log`). Its confirmed child is
working inside probe approach/arm-clearance checks; no runtime boundary
result is claimed yet. Other heavy gates remain queued serially.

### P4 complete-pack measurement gate (2026-10-10)

The full-mission project-source filter now runs both supported backends,
rather than only MuJoCo. During execution its test integrates the exposed
bus load, welding AC power and positive arm/drive mechanical power. For the
full pack, stored-energy loss must equal the bus demand plus the observed
current's internal-resistance losses within 0.002 Wh. This balance follows
energy conservation and does not duplicate the battery's current solver.
Both full and derated missions must report positive welding/bus energy and
remaining stored energy, in addition to their existing bead, clearance and
dock/resume checks. Per-backend energy totals will be printed for review.

The updated app compiles all 2,003 sources
(`app/build/p4-mission-energy-balance-compile.log`). Runtime full/derated gates
are queued after the live boundary check, not yet passing evidence.

### P5 rendered-depth access and capture frames (2026-10-10)

Inspection confirms that SensorKit's native SceneCameraAdapter already
captures metric depth, but SceneKit's exported C/Haxe renderer currently
offers RGBA capture rather than depth capture. Expose generic depth capture
at SceneKit's rendering boundary instead of deriving distances from CAD seam
coordinates or coupling SensorKit to private SceneKit snapshot internals.
Keep depth unprojection, laser-sheet calibration and stamped profile data
in SensorKit; ProcessKit consumes profiles to estimate the seam.

Capture-time arm poses must accompany or be retained for profile alignment;
using the latest arm pose for an older profile introduces a motion-dependent
frame error even when the sample is fresh. Keep camera-forward +X and image
up +Z explicit, and convert the editor's CAD units to metric sensor units at
the adapter boundary. These are design choices for the still-unimplemented
P5 work, not a rendered-profile or tracking gate result.

### P4 parking-boundary precision gate passes (2026-10-10)

The geometry-dependent precision repair passes the unchanged 20 mm/2-degree
boundary check on both backends
(`app/build/p4-registration-precision-boundary.log`, exit 0). Both execute
twelve coarse/fine touch episodes and complete the first weld with correct
leg size and no gaps. Deterministic seam-frame error is 0.001627361 mm and
worst tip error 0.001627359 mm; MuJoCo errors are 0.002509396 mm and
0.020083007 mm. The original 0.1 mm frame and 1.5 mm tip bounds are retained.

Registration finishes at 356.89 simulated seconds on the deterministic
backend and 302.58 on MuJoCo. The increased duration is intentional: the
narrow triangle requires slower fine sensing to avoid amplified sampling
error. Broad stages use their less demanding geometry-derived budgets.
The complete both-backend full-pack mission, including energy conservation,
is now running (`app/build/p4-full-pack-mission.log`). Dock/charge/resume and
remaining affected milestone checks are still pending. P4 and P5 stay open.

The full-pack mission passes on the deterministic backend: two stations,
ten seams, 1,003.9 simulated seconds, 4.9–5.0 mm legs, complete bead extents,
no gaps, checked stow and zero charging trips. Bus demand is 166.462091275 Wh
and internal-resistance loss 7.145366345 Wh; the final 24,826.392542380 Wh
matches their sum against the initial 25,000 Wh pack within the gate's
0.002 Wh tolerance. Welding AC contributes 120.739818710 Wh. The ideal test
backend reports zero joint efforts, hence zero measured arm/drive mechanical
energy; the MuJoCo run is still live and will exercise its actuator-effort
feedback. Results are in `app/build/p4-full-pack-mission.log`; the overall
both-backend gate is not yet claimed complete.

The full-pack gate subsequently completes on both backends (exit 0).
MuJoCo finishes the two-station, ten-seam mission in 911.7 simulated seconds,
with 4.9–5.0 mm legs, complete extents, no gaps, checked stow and zero charging
trips. Its bus demand is 163.578848702 Wh and resistance loss 7.145214849 Wh,
leaving 24,829.275936450 Wh. Welding AC contributes 120.760337865 Wh; measured
positive arm and drive mechanical work are 0.222787192 Wh and 0.000594441 Wh.
The energy balance passes the same 0.002 Wh bound. These are actuator-effort
measurements from the current simulator; the mobile pose plant remains its
existing ideal kinematic drive rather than a new traction model.

Local main has advanced to `0f574ed490335e15e08f0b238e147e256a329a60`, with
changes to planning, simulation/collisions and app presentation. Integrate
only main, preserving this draft with a unique tagged stash and restoring by
SHA, before the remaining dock/charge/resume and affected milestone checks.
P4 has not been committed or synchronized; P5 remains required and open.

### P4 latest-main integration (2026-10-10)

Merged local main `0f574ed490335e15e08f0b238e147e256a329a60` as
`1878168c11887b11356939c56fb0cef7b57f93ce`. Restored the P4 draft by its
saved stash SHA and resolved its three conflicts by retaining measured
registration stage entries and probe precision while adopting main's
CollisionClearance and NativeCollisionWorld boundary. Preserve the new
project-settings payload in scene schema 20, but reject all other versions;
replace main's schema-17 compatibility assertion with a rejection check.

The merged app compiler-only build passes (2,079 sources). ProjectKit passes
185 assertions, including the current project-settings round trip and old
schema rejection (`app/build/p4-main-projectkit.log`). The local compiler and
HashLink runtime were aligned to the already-recorded main revisions, without
changing pins. The native app integration build and remaining executed P4
gates are pending; pre-merge execution results are not merged-main evidence.

The native app integration build also passes
(`app/build/p4-main-native-build.log`, exit 0). Focused contact registration
passes 20 search, 67 envelope, 24 sequence, 517 precision and 109 fitting
assertions; native contact-search motion passes 141 assertions under the new
CollisionClearance backend. ProjectKit's validated schema/profile change is
committed separately as `4c795c3fd824c82987c7e390a2969f0f328b0330`.
The merged-main derated MuJoCo mission is executing; it has completed its
first station and five dock/charge/return cycles, but that intermediate state
is not a complete mission gate. Local main remains unchanged.

The complete merged-main derated MuJoCo gate passes
(`app/build/p4-main-dock-resume-mujoco.log`, exit 0): two stations, ten seams,
3,191.1 simulated seconds, 4.9–5.0 mm legs, complete 40/180 mm bead extents,
no gaps and checked stow. It performs seven dock/charge/return cycles,
charging 798.231311451 Wh over 1,080.98 seconds. Fresh registration succeeds
at both stations and welding resumes after each charging excursion. Executed
bus demand is 243.511185536 Wh, resistance loss 28.952430337 Wh, welding AC
120.720073458 Wh, arm mechanical work 0.214407627 Wh and drive mechanical
work 0.006879061 Wh; stored energy ends at 1,033.312217460 Wh. The test's
reduced-capacity 1,800 Wh pack starts at 25% charge. Its deterministic peer
and the remaining milestone checks are still pending.

The deterministic derated peer also passes
(`app/build/p4-main-dock-resume-deterministic.log`, exit 0): two stations,
ten seams, 3,313.5 simulated seconds, seven charging trips, 802.044435336 Wh
charged over 1,086.15 seconds, 4.9–5.0 mm legs, complete bead lengths, no gaps
and checked stow. Bus demand is 247.480660555 Wh, resistance loss
29.051145760 Wh, welding AC 120.720748062 Wh and final stored energy
1,033.336943684 Wh. The ideal backend again supplies zero arm/drive effort.
Both backend gates now prove docking, aligned charging, return handoffs,
fresh second-station registration and whole-weldment completion on merged
main. Remaining affected focused suites and full-pack/cutoff/app milestone
checks still precede P4 synchronization and required P5 implementation.

Remaining merged-main kit checks completed: MachineKit power 25 checks,
MotionKit bootstrap 1,224,714 assertions plus candidate seeds 23, RobotKit
world 5,449, ProcessKit stations 727, CAD probes 5,415 over 468 exposed
samples, and ProcessKit weld planning 609/welder 66 (with its rate, weave,
pass and bead checks also passing). Logs are the `p4-main-*` files under
`app/build`. Their validated changes are committed in separate kit commits;
main has not been updated.

The milestone MachineKit smoke initially failed compilation because its
manifest did not declare machinekit-process while importing the mobile
welder example. Add that existing dependency; the dedicated CAD station
suite also needs main's explicit collisionkit-native dependency. The smoke
retry is running; neither the smoke nor remaining app gates is yet claimed
complete.

The corrected MachineKit milestone smoke passes
(`app/build/p4-main-machinekit-smoke.log`, exit 0), including the declared-mass
router acceleration baseline and fixed/mobile welder checks. Its slower
portion was OCCT face-intersection tolerance calculation, confirmed with a
single stack sample; it advanced and was not restarted. The smoke dependency
fix is committed as `3f8385233`; the router physical-model test correction is
`8a6eca8b3`. The dedicated CAD station check is running next, followed by the
remaining app gates. This is still an incomplete P4 closeout.

Dedicated CAD station verification passes
(`app/build/p4-main-cad-stations.log`, exit 0): two stations, ten unique CAD
seams, an 8.915212309579 m directed route and checked registration returns.
The CAD schedule/power integration is committed as `1766e95a4`.

The nested NativeKit checkout was then aligned to the revision already
recorded by main's Haxeon (`ad6541dda093c1402b86004a429a9f70c8c354d1`);
no gitlink pin was changed. Its delta covers platform event handling,
transport and GPU uploads rather than the tested contact/station algorithms
or physics models. The pinned native app rebuild passes
(`app/build/p4-main-pinned-native-build.log`, exit 0). The final full-pack app
gate is running against those pinned libraries. Previous numerical gates
remain recorded separately rather than relabelled as results of this rebuild.

The final pinned-library full-pack gate passes on both backends
(`app/build/p4-main-full-pack.log`, exit 0): two stations, ten seams, complete
40/180 mm bead extents, 4.9–5.0 mm legs, no gaps, checked stow and no docking.
The deterministic run retains its pre-merge 1,003.9 s duration and energy
totals: 166.462091275 Wh bus plus 7.145366345 Wh resistance, leaving
24,826.392542380 Wh. MuJoCo retains 911.7 s, with 163.579001229 Wh bus plus
7.145235949 Wh resistance, leaving 24,829.275762823 Wh. Its welding AC energy
is 120.760478403 Wh; measured positive arm/drive work is 0.222787034 Wh and
0.000594441 Wh. Both independent stored-loss balances meet 0.002 Wh.

The map-anchored registration repair is committed separately as `b1eda90e9`;
it accepts a fresh valid map pose with bounded covariance, retains the clamped
work frame while the base moves, and transforms the weld through the same
map localization. The app's measured power/charging feature and executed
regression checks remain separate pending commits. Voltage-cutoff and the
required welder/arm/mobile milestone app checks remain pending.

The final pinned-library voltage-cutoff gate passes on both backends
(`app/build/p4-main-voltage-cutoff.log`, exit 0). The fault leaves
1,712.328767123 Wh stored at 40.938289660 V; supply and arc are off,
and the expected three-restart failure is observed.

Draft review found that the ordinary parking-registration injection had
been reduced from 12/-9 mm and 0.025 rad to 6/-7 mm and 0.75 degrees.
The ordinary regression now restores the original displacement. The
voltage-fault fixture retains its separate smaller displacement; the
20/-20 mm, two-degree boundary fixture remains unchanged. The app
compiler passes after this test-only repair; the restored ordinary
registration gate is running and no result is claimed yet.

The restored ordinary parking-registration gate passes on both backends
(`app/build/p4-main-restored-registration.log`, exit 0). Both execute twelve
touch episodes and pass the first weld. Deterministic seam-frame/tip errors
are 0.000886206/0.000886204 mm; MuJoCo errors are
0.000922916/0.026848437 mm. This verifies the original 12/-9 mm,
0.025 rad displacement rather than the reduced draft fixture. Redundant
app contact-margin forwarding was removed: the collision planner already
defaults to the same 0.5 mm margin. Final compilation and the merged-main
20/-20 mm, two-degree boundary check follow serially.

The merged-main parking-boundary gate passes on both backends
(`app/build/p4-main-boundary-registration.log`, exit 0), after the final
compiler-only build passes all 2,079 sources. Both execute twelve touch
episodes and pass the first weld. Deterministic seam-frame/tip errors are
0.001627361/0.001627359 mm; MuJoCo errors are
0.002509396/0.020083007 mm. These retain the previous precision-gate
results under the merged collision backend.

The measured mobile power and internal dock/charge/return transfer feature
is committed as `b1f0339953431e520757b319e7f37a22b10d0878`; executed
power and registration regression checks are committed separately as
`f2aecdc53`. The required full welder app check is running, followed by
arm and mobile checks because shared app code changed. Local main has not
been advanced; P4 remains open until those checks pass.

The required `PROJECT_SOURCE_ONLY=welder` gate passes, exit 0
(`app/build/p4-main-welder.log`). Both backends weld all ten fixed-cell
seams in four runs, 99.9 s, with complete 40/180 mm beads, 4.9–5.0 mm
legs and no clearance violation. Single 180 mm seams remain 21.5 s,
5.0 mm mean leg, 4.8–5.1 mm range, no restart/gap. Arc-loss recovery
passes with one restart, 3 mm overlap, 5.0 mm mean leg and no gap in
24.9 s. The air seam fails with the required three-restart reason; crater
dropout completes in 21.5 s without restart; the 12.3 mm displaced
workpiece remains within the 0.1 mm tip bound. The four-side post completes
in 27.7 s with 4.9–5.0 mm legs. Woven 7 mm legs are 6.998213 mm;
three-pass 10 mm legs are 10.001961 mm (MuJoCo) and 9.999189 mm
(deterministic), with the requested strike counts and whole beads.

The motion-dependent cycle times differ from the P3 gate: whole-cell
99.9 s, recovery 24.9 s and post 27.7 s. The merged planner plus P4
local-first Cartesian target resolution select different joint paths for
air entry/departure and recovery from the observed stopped state. This
can change travel time even when the process recipe is unchanged; the
single-seam travel, dwell duration, deposited dimensions and gap checks
remain verified. Exact attribution between the merged planner and local
seed changes has not been isolated; do not describe these cycles as
unchanged baselines. The arm and mobile shared-app gates remain pending.

### P4 milestone closeout (2026-10-10)

The remaining shared app gates pass: `PROJECT_SOURCE_ONLY=arm`
(`app/build/p4-main-arm.log`, exit 0) finishes its mission at 23.4 s,
within the approximately 23.5 s baseline, and passes generated scene
collision checks. `PROJECT_SOURCE_ONLY=mobile`
(`app/build/p4-main-mobile.log`, exit 0) verifies both-backend 400 mm
translation and 0.5 rad rotation, a 57.3 s MuJoCo handling mission, and
obstacle stop/replan/resume with 418 mm minimum gap, one replan and
61 s completion. The overlay edge check also passes.

P4 is complete: the probe pre-contact margin and geometry-dependent
measurement precision are proved; map-frame registration survives
docking; full-pack, voltage-cutoff and dock/charge/resume gates pass on
both backends; the focused kit checks, MachineKit smoke and required
welder/arm/mobile app checks pass. The full pack performs no charge trips;
the derated fixture performs seven successful transfers and completes
all ten seams with no gaps. Main sync uses an old-value-guarded update
after this closeout commit. No submodule pins or remote refs change.

P5 remains wholly required and unimplemented. Next: merge local main
before P5, expose generic rendered depth at SceneKit's C/Haxe boundary,
then implement SensorKit calibrated/stamped laser profiles, ProcessKit
measured seam alignment and bounded live correction, and single-owner
MotionKit servo execution. Prove real rendered-depth geometry,
pre-weld alignment, displacement during welding, and controlled
arc-off stops for stale, missing, noisy or ambiguous observations.

P4 is synced to local main at
`249ebcea262591fad66e93815ab5671939a82ab1`. Milestone commits:

- `27866c5a540a09c30831433fe2d11749b0efdd52` ProjectKit: preserve declared assembly mass and inertia
- `2100b62762fdf034cece70f0e7b79d6647836cb7` Merge branch 'main' into mobile-welder
- `1878168c11887b11356939c56fb0cef7b57f93ce` Merge main into mobile-welder
- `4c795c3fd824c82987c7e390a2969f0f328b0330` ProjectKit: encode mobile energy profiles in scene schema 20
- `1444d80af0a4f350caa07706ee7a3ac915f47bd0` MachineKit: model loaded battery voltage and dock charging
- `d349ab4b57d43beab145801d45c727d96199b4ff` MotionKit: preserve local IK branches before global discovery
- `8cea9e49b0d153242d1cfb63993392b642e7bdd4` RobotKit: retain covariance when rebasing wheel localization
- `b21f1ddebf354bba23bd830ac5e6ff9db83381e8` ProcessKit: prepare contact registration from measured stage poses
- `8071cdd159ff72860d037e4c721bdeb01955db6d` ProcessKit: verify complete station schedules before accepting coverage
- `188c35e171c034dadc7f081c741fa670cb58d83e` MachineKit: select contact probes within the measured uncertainty envelope
- `a0ef99403bcb080e96bbdace546fa0d848b07f01` ProcessKit: bound weld entry discovery to distinct IK branches
- `8a6eca8b3dc41b18f5cc3ebc479717ba17979132` MachineKit: align router acceleration checks with declared CAD mass
- `3f8385233aba32ac0befce5889ae18ba33695836` MachineKit: declare the process dependency in smoke tests
- `1766e95a4a45b53a5b0fc04949341bb2fd14dc5e` MachineKit: derive powered mobile weld schedules and charging docks
- `b1eda90e90e64bb1082a9abbb3dc8c098d16c127` App: anchor contact-registered work in the map frame
- `b1f0339953431e520757b319e7f37a22b10d0878` App: reserve seam energy and execute dock charging transfers
- `f2aecdc532dfd6739060d4561c3d0f7b670a724a` App: verify powered mobile welding and charge resume gates
- `249ebcea262591fad66e93815ab5671939a82ab1` MachineKit: record validated P4 energy and registration milestone

### P5 generic depth capture begins (2026-10-10)

Merged local main before P5 (already up to date). Added a generic
normalized R32F depth capture to SceneKit's public C/Haxe renderer boundary,
using the existing GPU depth pass. SensorKit will own metric conversion
and laser calibration; this API knows no weld or CAD seam coordinates.
Regenerated the canonical HXI through the four-target portable ABI audit,
which passes. Native build is running; actual rendered-depth and wrapper
tests are still required before committing this P5 feature.

The P5 SceneKit native depth API build passes
(`app/build/p5-depth-native-build.log`, exit 0), using only the existing
app native build and prebuilt OCCT. The focused C API suite passes
(`app/build/p5-depth-c-api.log`, exit 0), including dimensions, byte length,
null buffer and rejection of a command-only executor without a GPU.
Added real-GPU Haxe wrapper coverage for two triangle pixels at depth 0.5
and background at depth 1; that executed wrapper check is still pending.

### P5 rendered laser-profile foundation passes (2026-10-10)

`8d1362c0c` exposes normalized R32F depth through the existing SceneKit
GPU pass and its C/Haxe boundary. Four-target portable ABI regeneration,
the native SceneKit build, focused C API validation and real-GPU Haxe
capture all pass. The GPU fixture measures triangle depth 0.5, background
1 and depth 0.7 after geometry displacement; it does not substitute CAD
coordinates for a rendered measurement.

`c4ab4f5fe` adds a backend-independent SensorKit Haxe package with immutable
laser points/observations and pinhole/sheet calibration. Capture and delivery
seconds, sequence, frame and clock remain explicit. The profiler unprojects
normalized depth in camera +X-forward/+Z-up coordinates and intersects the
measured surface edges with the calibrated sheet. It rejects interpolation
across excessive surface gaps and excludes background/invalid pixels.
SensorKit's optional rendering adapter owns SceneKit projection construction
and the metre/scene-unit conversion, with rigid capture-time camera poses.
The caller must retain that exact pose with the observation for later
ProcessKit alignment; the latest pose is not a substitute.

Focused laser unit checks pass 201 assertions (`app/build/p5-laser-unit.log`).
The real GPU fixture passes (`app/build/p5-laser-render.log`) with 64
measured plane points at 0.2 m in both metre and millimetre scenes; moving
the camera back 10 mm yields 0.21 m. Rotated camera coverage also passes,
and reflected camera matrices are rejected. The initial rendered-profile
failure was a fixture ownership error: one renderer was reused across
separate scenes whose resource IDs overlapped. Each scene now owns its
renderer; no synthetic sensor fallback or tolerance change was introduced.

This is a foundation, not P5 completion. Still required: declare the physical
profiler mount/calibration in CAD and the scene schema; estimate and match
two measured face traces to the intended CAD seam in ProcessKit; retain
capture-time poses through delayed delivery; perform pre-weld alignment and
bounded transverse correction through one MotionKit servo owner; execute
controlled arc-off stops for stale/missing/ambiguous observations. Add real
rendered corner and noise checks, then execute displacement during welding
and all affected milestone gates before syncing P5 to main.

### P5 measured two-face correspondence passes (2026-10-10)

ProcessKit now owns `LaserSeamEstimator`, with a SensorKit core dependency
rather than a rendering dependency. It fits two measured profile traces by
total least squares, matches their directions to the intended CAD faces and
intersects the fitted lines. CAD supplies nominal correspondence directions;
the measured line offsets determine the intersection. The explicit
capture-to-work transform maps the observation into the task frame. The
correction discards along-seam displacement, leaving travel progress with
the motion owner. Limits bound residual, face angle, transverse displacement,
ambiguity and extrapolation from observed face samples; an obscured joint
cannot be reconstructed from arbitrarily distant traces.

The focused ProcessKit laser suite passes 38 checks
(`app/build/p5-laser-seam-unit.log`), covering displacement/rotation,
20 micrometre noise, transformed camera captures, transverse-only correction,
missing/single-face sections, excessive noise/correction, parallel faces,
ambiguity and hidden-joint rejection. The rendered corner fixture passes
(`app/build/p5-laser-corner-render.log`): 104 actual GPU-derived sheet points
recover a 2 mm/1 mm displacement as 2.000084245/0.999945269 mm, with
0.000284109 mm maximum residual. This proves rendered measurement and
correspondence, not executed weld tracking. CAD mount/schema integration,
capture-pose retention through delivery, pre-alignment, single-owner servo
execution and controlled arc-off fault gates remain required.

### P5 synchronized captures and CAD sensor publication (2026-10-10)

`af99c08ad5e422116441bf408f84f6fbd0fe7d5c` adds a ProcessKit
`LaserProfileCapture` that retains the work-frame transform at capture and
requires its pose timestamp/clock to match the profile. `LaserSeamTracker`
accepts delivered observations on one source clock, preserves sequence
high-water marks across runs, and fails missing/stale observations. It
rejects future delivery, mismatched frames/clocks and backwards clock
updates; replay cannot refresh an observation. The focused laser suite now
passes 52 checks (`app/build/p5-laser-tracker-unit.log`), including delayed
pose retention and reset/replay behavior. These failures are ready to drive
controlled stops; executed welding integration is still pending.

`c5c877c3ff3b4121694b9e4201f4f9395893c8c1` publishes schema 21. Sensors
share id/mount/rate metadata and carry exactly one kind-specific lidar or
laser payload. This removes the requirement to fabricate lidar rays/range
for an optical profiler. Laser calibration explicitly records camera
+X-forward/+Z-up axes, metric projection/sheet data and delivery latency.
Tracked welds bind a declared laser sensor by id. All earlier scene versions
are rejected. ProjectKit passes 194 assertions
(`app/build/p5-schema-unit.log`), including both sensor round trips,
calibration/mount/payload validation and tracked-weld sensor bindings.
The shared app compiles 2,086 sources
(`app/build/p5-schema-app-compile.log`). All CAD sensor mounts remain robot
model frames; lidar stays in the joint runtime while rendered profiles stay
in SensorKit above it. A tracked mission currently fails explicitly until
its motion owner is wired; it cannot silently execute an untracked weld.

`24bb6f5a4e173b3455087b57fafd4aaf1d48a658` adds the physical profiler,
its optical facet and a tracking variant of `ArmWeldingTool`. The standard
arm/tool interface is unchanged and RobotArm is untouched. The housing is
25 x 25 x 40 mm, mass 0.15 kg, behind its +X optical window. CAD mates place
the camera 40 mm beside the torch and 80 mm behind the nominal wire tip,
aiming toward that tip; camera +Z, the sheet normal, follows the authored
TCP travel (+X) axis. Export reads the actual component's camera connector
and facet. The focused CAD suite passes nine checks
(`app/build/p5-laser-cad-unit.log`), covering geometry, mass, calibration
immutability, mounted poses and ordinary-tool separation. A following fix
uses box alignment directly, avoiding an intermediate retained CAD shape;
the same nine checks pass after it.

P5 remains open. Next implement the rendered observation source with queued
delivery and retained capture poses, then pre-weld alignment and live
correction through one arm motion owner. Selected torch roll must preserve
laser-sheet observability rather than relying on the untracked planner's
free roll. Keep common welding process/fault/restart policy in ProcessKit;
never layer a servo correction stream over an active queued weld program.
Actual tracking, stale/missing/noise/ambiguity arc-off stops and affected
milestone gates remain required before P5 main sync.

### P5 queued delivery and capture-time plant poses (2026-10-10)

SensorKit now has a bounded source-clock delivery queue. Each profile travels
with its immutable capture context; delivery jitter may reorder packets without
recomputing their poses. Replay, overflow and backwards delivery clocks fail
explicitly. Clearing pending data retains sequence high-water marks. The focused
profile/delivery suite passes 211 checks (`p5-laser-delivery-unit.log`).

The optional rendered adapter accepts a host-prepared SceneView, retaining its
capture-time plant pose overrides while applying the calibrated sensor camera.
This keeps application plant publication outside SensorKit and prevents captures
from falling back to authored geometry when the physical workpiece moves.
The focused GPU fixture passes with a 12 mm plane displacement in both metres
and millimetres (`p5-laser-plant-render.log`), alongside the existing rendered
corner measurement (2/1 mm correction, 0.284 micrometre fit residual).

P5 remains open: the application observation producer, pre-weld alignment,
single-owner live motion correction, executed fault/displacement cases and
milestone gates still need implementation and validation. Main remains at P4.

The rendered source now owns capture pacing and queued latency for a sensor
epoch (`SceneLaserSource`). At 50 Hz and 20 ms latency the GPU fixture proves
rate limiting, delayed delivery, retained camera context, clearing on departure
and backwards-clock rejection. Missed ticks skip observations rather than
manufacturing historical captures from the current plant. A rendered corner
also travels through the source and ProcessKit tracker with a translated
capture-time camera, recovering the same 2/1 mm work-frame correction; it is
rejected as stale after 100 ms. `p5-laser-source-render.log` passes. These are
observation-pipeline checks, not proof of executed alignment or live welding.

The mobile welding robot and cell now accept a tracking configuration that
carries the CAD profiler on the torch. The tracked preview derives the sensor
binding from exported CAD facets and attaches its ID to every generated weld;
`materia.tracking.project.json` selects this preview. Ordinary previews retain
their original configuration. The focused CAD suite passes 11 checks including
the mobile profiler occurrence and the separate base lidar
(`p5-laser-mobile-cad-unit.log`). Runtime tracking is still explicitly guarded
until the application producer and single motion owner are connected. The
tracked preview's complete station planning and executed mission gates remain
to be run; the focused CAD test proves device construction/export only.

### P5 application rendered source lifecycle passes (2026-10-10)

`SimulatedLaserProfiles` now hosts the CAD-declared profilers in the application
session. Each capture renders actual body/object poses, including current bead
geometry. Its immutable camera context comes independently from encoder FK and
the wheel localization estimate stamped at the same source instant. Workpiece
plant truth is never returned as a registered work frame. Delivery retains that
camera context, and consumers supply their registered map-to-work estimate.

The source runs after mission localization and bead accumulation in the session
feed order. Sensor captures publish dirty bead geometry independently of the
UI refresh interval. A reset replaces the source epoch and clears pending/latest
observations; rebuild/clear releases its scene renderer. Capture errors clear
observations and become explicit source failures for the controller to handle.
The application host provides a live GPU renderer; command-only/headless depth
fallback is not accepted. The current mobile source requires a synchronized
mission wheel estimate and waits through homing until one exists.

The focused `PROJECT_SOURCE_ONLY=laser-source` GPU test generates and opens the
tracked mobile mission, builds its application session, receives 130 measured
profile points with configured latency, proves sequence/capture-time advancement,
and verifies a fresh source epoch after reset. The final source compile passes
(`p5-app-laser-source-compile.log`, 2091 sources); the focused runtime passes
(`p5-app-laser-source-runtime-final.log`). The first run generated a 2,862,220-byte
CAD artifact; the final check reused it. Application entrypoint manifests now
declare the optional rendered SensorKit package.

This proves application observation production and lifecycle, not seam alignment
or welding. The tracked mission still has its explicit execution guard. Next
implement pre-weld measured alignment and a single motion owner for live Lane D
correction, sharing the existing ignition/crater/burnback/fault/restart policies.
Rendered displacement during a live weld, noisy/missing/stale execution cases,
and all affected milestone gates remain required before P5 main sync.

### P5 shared process engagement policy (2026-10-10)

`WeldEngagementPolicy` now owns preparation output ordering, ignition wait and
pooling dwell, minimum-feed recovery ignition without another pooling dwell,
and crater fill followed by wire stop. Both the selected `WeldPathProgram` and
the `ProcessRun` recipe used by `WeldingPlanRunner` consume this same policy.
This removes their duplicate process sequences before introducing a tracked
motion owner; geometry and motion-specific burnback lift remain with the owner.
The values and operation ordering are preserved, including ignition/progress
indices. Focused planning checks pass: 609 planning assertions, 19 pass-path
assertions and the complete shared motion factory check
(`p5-weld-engagement-planning.log`).

The next motion integration must also respect channel ownership: robot process
outputs are execution-plan events, not independent host writes. Lane D's short
plan chunks must carry those generic events on the same stream as arm motion.
Use an observed-rest handoff between checked approach/retreat plans and the
servo stream, never simultaneous arm owners. This interface work and the
tracked controller are still required; no executed alignment/tracking gate has
passed yet, and main remains at P4.

### P5 process events in the servo stream (2026-10-10)

MotionKit's `ServoPlan` chunks now accept generic typed process events, and
`ServoSession.queueEvents` schedules bounded batches on the next accepted chunk.
Event times are relative to that control period; equal-time events retain owner
ordering. Validation rejects the whole batch before queuing any member. Accepted
events are removed from the host queue exactly once; stop/command expiry drops
unsubmitted events. ExecutionPlanSubmission already derives the required event
capability from the payload, so the device protocol remains generic.

The focused `MOTIONKIT_SERVO_ONLY=1` check passes 1,953 assertions
(`p5-servo-events-runtime.log`). It exercises plan runtime and virtual device
streaming, digital and analog outputs, caller-array ownership, invalid-batch
rejection, stopping before submission, and the existing servo acceleration,
joint-stop, underflow and braking checks. The runtime's applied event records
prove single emission and equal-time wire-stop-before-arc-off ordering. For the
virtual board, the test uses its numeric peripheral feedback to prove physical
output execution; the host runtime's stored channel values are not board
feedback. No native or OCCT rebuild was needed.

This enables the tracked controller to carry welding outputs with its own Lane D
motion. Already accepted events cannot be retracted by clearing the host queue:
on a tracking failure the owner must abort the native motion, applying the
tool's stop policy, and observe braking/rest before changing motion owners.
Pre-weld alignment, observed live correction, orientation/clearance constraints,
executed displacement and perception-fault gates remain required. P5 is open.

### P5 executed observed-motion component (2026-10-10)

`WeldTrackingMotion` now consumes retained laser captures and drives a single
ServoSession with intended feed plus bounded positional/full-orientation
feedback. Zero feed performs pre-alignment. The component requires an
observed-rest acquisition, waits only a bounded interval for a capture made
after acquisition, and never replaces missing/stale measurements with nominal
corrections. Failure discards unsubmitted servo events and requests native
abort; safe outputs apply on the first native control cycle, before braking.
The component does not append further servo chunks during that abort brake.

A focused real-GPU/native-runtime Cartesian fixture now executes the component,
rather than testing only fitted coordinates. With 20 micrometre profile noise it
aligns an initial 2/1 mm rendered displacement to 0.044561 mm, then follows another
1 mm displacement during executed 5 mm/s travel with 0.050003 mm total position
error. Along-seam progress remains authored. Both missing observations and
repeatedly polled stale observations cut the executed output on the first owner
cycle and reach observed rest. The fresh-acquisition check also passes after
abort. `p5-tracking-motion-runtime.log` passes; no native/OCCT build was needed.

This fixture uses a Cartesian arm and a generic arc output; it does not prove
welder ignition, deposition, restart or the real six-axis mission. Next integrate
the component into the welding phase coordinator using the shared engagement
policy, checked approach/retreat and logical-owner release plus observed-rest
handoffs. The real controller still needs CAD-face correspondence, observable
torch orientation, online clearance/drive constraints and complete application
execution gates. The mission's explicit tracking guard remains until those
connections are made. P5 and its milestone main sync remain open.


### P5 continuous servo clearance and braking reserve (2026-10-10)

MotionKit now optionally certifies each quadratic servo chunk against its CAD
clearance world before submission. Exact joint interval extrema feed the world's
per-body displacement bounds; unresolved intervals subdivide and ultimately
reject with named bodies and required distance. Group joint order must match the
motion owner. Clearance requires plan streaming, so direct velocity mode cannot
silently bypass it.

Checking only the motion chunk proved insufficient in the executed wall test:
native abort braking crossed the requested margin. The certificate therefore
also reserves a control period of reaction travel and the synchronized stopping
ramp used by the runtime (at least two periods, or the slowest joint's speed over
acceleration limit). Every accepted chunk retains this stopping envelope.
This is conservative rejection, with no lowered margins or sampled substitutes.

The real-GPU Cartesian tracking fixture now includes a native convex head/wall
clearance world. Driving toward the wall rejects the unsafe chunk, cuts arc on
the first native cycle, and reaches observed rest with a minimum gap of
3.100053 mm against a 3 mm requirement (`p5-clearance-runtime.log`). Existing
alignment remains 0.044561 mm and live displacement tracking 0.050003 mm with
20 micrometre noise. The focused MotionKit servo regression passes 1,953
assertions (`p5-servo-clearance-runtime.log`). No native or OCCT rebuild.

This proves the ideal Cartesian fixture's chunk and stopping clearance. Actual
six-axis integration must configure the CAD world, drive checks, observable
orientation and appropriate physical tracking allowances. The phase coordinator,
real welding/deposition/fault gates and P5 milestone sync remain open.


### P5 shared process recovery across motion owners (2026-10-10)

`ProcessRun` now takes an explicit `ProcessMotionState` readiness provider instead
of directly depending on a MotionSession. Planned motion supplies its real
held/idle session predicate; tracked motion supplies observed rest plus release
of its logical owner. Tracking does not manufacture a dummy planned session or
copy the process interruption/backoff machine. Recovery activation rechecks the
provider, so a state that changed since preparation cannot begin another motion.
`WeldTrackingMotion.stop` releases ownership and requests native cutoff/braking;
abort uses that same release while retaining its failure reason.

All in-tree constructor callers now provide their actual motion state. Focused
process checks pass: 28 generic lifecycle assertions and 66 welder assertions
(`p5-process-motion-runtime.log`). The existing native virtual-arm process
recovery test passes 19 assertions (`p5-process-recovery-runtime.log`). The
GPU tracking fixture verifies that acquisition blocks recovery even while
physically stationary, and abort/rest releases it; alignment, live displacement,
missing/stale stops and the 3.100053 mm clearance gate still pass
(`p5-owner-state-runtime.log`). No native rebuild and no application execution
check at this prerequisite step.

Next use this boundary in the tracked welding phase coordinator, consuming the
shared engagement operations and actual output execution/feedback. Checked
approach/retreat handoffs, observable orientation, actual CAD face correspondence
and full six-axis welding/deposition/fault gates still remain. P5 is open; main
remains at the completed P4 SHA.


### P5 shared engagement executed on the servo stream (2026-10-10)

`WeldServoSequence` executes the existing shared engagement operations through
the active ServoSession: consecutive outputs become an ordered event batch;
input waits and dwells follow acknowledged execution. It accepts only outputs,
finite dwells and bounded input waits. Geometry stays with the motion owner.
The caller drains old records before acquisition and supplies newly drained,
exclusive-owner event batches; overflow and missing acknowledgments fail the
sequence and propagate to the coordinator for native abort.

Clock choice is explicit: applied runtime owner timestamps can differ from the
robot/device source clock. The barrier starts conservatively on the source
snapshot that observes the output acknowledgment; it never compares those two
clocks or subtracts queued lead time from the pooling dwell. Normal ignition,
minimum-feed recovery without pooling, and crater dwell/wire-stop all consume
`WeldEngagementPolicy`, rather than duplicating its constants or operations.

The real-GPU/native-runtime tracking fixture executes preparation voltage with
arc off, wire/arc ignition and the full pooling dwell after output execution,
input timeout, lost acknowledgment rejection, crater wire-stop while arc remains
up, and recovery minimum feed without another pooling dwell. Its input reader
uses the fixture's executed digital arc channel as the established-input stand-in;
this is engagement/stream evidence, not actual welder sensor or deposition proof.
`p5-servo-engagement-runtime.log` passes. Tracking still aligns to 0.044561 mm
and follows live displacement to 0.050003 mm; missing/stale stops pass. With the
added engagement dwells, the executed wall trial now bottoms at 3.050058 mm,
above its unchanged 3 mm margin. No native rebuild.

Next combine these checked components in the actual tracked welding runner:
approach/retreat owner handoffs, measured alignment, distance/derivative feed,
crater/burnback and ProcessRun interruption/restart. Then connect the application
mission and prove real six-axis rendered welding/deposition and perception fault
gates. P5 remains open and main is not advanced.


### P5 servo planning caps and bounded contact permission (2026-10-10)

ServoPlanOptions can carry explicit group-order velocity and acceleration caps.
The stream uses their minimum with the hardware bounds, retains the rounding
margin for acceleration, owns copies of caller arrays, and rejects invalid
values/counts. Online clearance now uses those conservative braking caps and
can require contact permission over the complete TCP displacement envelope,
including reaction/braking travel. The tracked owner supplies the CAD problem's
contact-neighborhood predicate; permission is not a blanket contact phase flag.
The focused servo suite passes 1,959 assertions (`p5-tracked-servo-runtime.log`).
The executed tracked-runner collision gate also exercises the callback and
preserves 3.100054 mm through braking against a 3 mm requirement
(`p5-tracked-runner-runtime.log`). No native rebuild.


### P5 CAD joint priors and observable orientation (2026-10-10)

WeldSegment optionally retains a WeldJointGeometry: the original CAD root line
and its two face normals, separate from the pass's torch path. Saved scene
interpretation derives it from the existing endpoints/normals; pass offsets,
roll choices, frame transforms and reversed travel preserve the corresponding
prior. Parallel faces leave no observable two-face prior and tracked execution
rejects them explicitly. The current saved schema remains version 21; no saved
field or compatibility handling is added.

Tracked selection uses the complete authored torch orientation, including the
travel axis on which the calibrated profiler's transverse sheet depends. The
policy survives direction, air-route, corner and recovery alternatives through
the same global selection/refinement/checking path. Untracked selection retains
its existing free roll. The shared planning helpers now expose selection of an
explicit remaining problem and construction from supplied PlanningLimits for
the tracked coordinator.

Focused planning passes 627 assertions and the complete shared motion-factory
check (`p5-tracked-planning-runtime.log`). Pass/root metadata checks pass 29
assertions (`p5-tracked-pass-path-runtime.log`), including transformed saved CAD
interpretation with its torch offset kept separate from the root. The planning
entrypoint accepts PROCESSKIT_PASS_PATH_ONLY=1 for that focused subset. No
application execution or six-axis tracking claim follows from these checks.


### P5 native-idle tracking handoff repair (2026-10-10)

The executed arc-loss recovery trial exposed a gap in the tracking component's
rest check: joint velocity can be zero while the native stop ramp still owns
the arm. Beginning the checked recovery then failed with RK_ERROR_INVALID_STATE
(-2). Tracking handoffs now also require an empty trajectory queue and the
native RK_SESSION_IDLE observation. There is no guessed delay or retry of a
rejected plan. The existing tracking component gates and the complete tracked
phase/recovery fixture pass with this readiness rule
(`p5-tracked-runner-runtime.log`).


### P5 executed tracked welding phase coordinator (2026-10-10)

TrackedWeldingRunner now implements the existing WeldRunner boundary. Its full
CAD route is selected and checked before device preparation; the retained
selection compiles an approach-only program ending at rest before ignition.
After logical and native owner release, measured alignment acquires the servo.
The shared engagement sequence supplies ignition/pooling; exact path derivatives
supply linear/angular feed while measured correction uses the independent CAD
root prior. Intentional weave and pass offsets are not interpreted as errors.

Crater fill ignores supply faults after the deposited path, as the planned
runner does. After acknowledged wire stop, normal certified servo braking ends
at native idle without issuing an abort that would cut the burnback arc early.
A checked program then burns back, schedules arc-off at the actual lifted path's
end and retreats from the observed state. Any controller, perception, clearance
or record failure instead requests native abort immediately. Process faults
reuse ProcessRun's stopped-state recovery boundary/backoff and shared gentle
re-ignition; three allowed restarts bound persistent ignition failure.
There are no simultaneous queued-weld and servo owners.

The focused real-GPU/native-runtime Cartesian fixture executes every phase with
20 micrometre profile noise and a WeldArcModel supply stand-in. Live rendered
work displacement is tracked to 0.020522 mm. Arc loss completes through one
restart at the shared backoff boundary; crater dropout finishes with no restart.
Missing/stale profiles, persistent supply failure and a wall entering the future
path fail safely. Perception/failure output cutoff is checked on the first native
control cycle, and all cases reach observed rest. The moving-wall gate retains
3.100054 mm through braking against 3 mm. Pass-offset error is 0.000131 mm;
the authored 1 mm-amplitude weave remains present (2.194930 mm peak-to-peak).
Normal release keeps the native arc up for checked burnback. Every tick checks
that the two motion owners do not overlap. `p5-tracked-runner-runtime.log` passes.

This fixture proves process phases and measured motion, not six-axis CAD welding
or deposited leg/length quality: the supply stand-in uses a fixed arc-distance
input. Next wire the runner to MissionPlayer's rendered observations and actual
welder reading, resolve measured face correspondence on real CAD/bead profiles,
and execute the six-axis displacement/noise/missing/stale and deposition gates.
The application's explicit tracking guard remains in place until that wiring.
All affected milestone application/MachineKit gates and the P5 main sync remain
open. P4 remains complete on main; this is P5 progress, not milestone closeout.


### P5 tracked application integration (2026-10-10, in progress)

MissionPlayer selects the ProcessKit tracked runner for a weld's declared laser
sensor and retains the existing planned runner for other welds. Both implement
WeldRunner; ProcessKit still owns welding phases and motion-owner handoffs.
Tracked WeldSeam transforms its map-frame plan with wheel localization, and the
capture adapter transforms retained encoder/wheel capture context into the same
arm-base frame using the synchronized wheel estimate. No plant workpiece pose
is used to supply measured correction. The producer alone uses plant geometry
to render depth.

A configured laser can return no packet during acquisition through
`latestObservation`; unknown sensors and producer errors remain failures.
Reset, pass replacement, scene replacement and disposal release the native
servo resources before their robot closes. Planned-runner diagnostics retain
their current behavior; the tracked report names its executed phase.

The compiler-only application build passes (2,098 sources). The focused real-GPU
source check passes with 130 profile points, delayed advancing captures and a
fresh source epoch after reset. It generated the 2,862,220-byte tracked CAD
artifact for subsequent checks to reuse. The new `laser-weld` focused selector
executes through the first CAD weld and checks its real deposited length, leg
and gaps; `LASER_WELD_BACKEND=mujoco` selects the second backend. Its execution
and the displacement/noise/perception-fault gates are still pending. P5 remains
open and main remains at the completed P4 commit.


### P5 tracked station orientation repair (2026-10-10)

The first real CAD application run failed before ignition at 411.29 simulation
seconds: step 2's closed weld chain could not select either full-orientation
travel direction. The station cover had been proven under the ordinary
free-about-tool policy, while the mounted laser's transverse sheet requires
retaining authored orientation. Changing only runtime execution would preserve
a false offline reach proof.

WeldPlanning.checked now accepts the orientation policy, and tracked station
verification uses TrackedWeldingRunner.ORIENTATION_POLICY for both individual
seams and the actual ordered/closed runs. Ordinary stations retain their prior
policy. This keeps one geometric/timed reach and clearance proof across CAD
selection and execution rather than relaxing tracking observability to make an
old station pass. The focused offline-orientation check passes 101 assertions,
including forward-kinematics orientation checks of every retained curve sample.
Regeneration and actual tracked execution remain required; the failed first
application attempt is not a completed weld gate.


### P5 CAD-derived optical viewing alternatives (2026-10-10)

The stricter station-cover generation failed on the individual seam
`work/beam:side(seg.2)@0|work/postLeft:side(seg.1)@0`, before ordered-chain
verification. Full diagnostics are retained in the ignored
`app/build/p5-station-generator-full.log`: usable stations reject the authored
full pose at distance zero; one reversed approach collides with the profiler
and the neighboring post. This does not justify removing observability or
clearance constraints.

The authored roll had selected only one camera side. WeldLaserView derives
allowed sides from the actual CAD mount and calibrated sheet equation. A sheet
through the wire axis with its normal perpendicular to that axis is invariant
under a half-turn about the wire; that alternate physical camera side therefore
preserves the same observed plane. Offset sheets and sheets normal to the wire
do not gain this alternative. WeldPlan.rolled preserves positions, wire axis,
pass/weave parameters and independent root/face priors.

WeldPlanning.checked checks each permitted viewing alternative with complete
full-orientation selection, timed drive checks and clearance before accepting
it. Tracked execution now uses that same checked entry point, retaining the
chosen authored orientation through alignment, deposition and recovery. CAD
station verification and the app derive the alternatives from the same saved
mount/calibration, rather than assuming arbitrary free torch roll or weakening
margins. This is a geometric viewing choice; visibility and actual observed
face correspondence still must pass at runtime.

Focused offline orientation/view checks pass 107 assertions, including actual
half-turn IK/compiled selection and FK orientation at retained curve samples.
The rendered native phase-coordinator regression also passes: 20 micrometre
noise, 0.020522 mm displacement error, one arc-loss restart, no crater restart,
missing/stale and moving-clearance arc-off/rest, preserved pass offset and
2.194930 mm weave peak-to-peak. These Cartesian controller fixtures are not the
six-axis CAD welding/deposition gate. Application regeneration and execution
with both physical viewing alternatives remain pending; P5 is open. The latest
compiler-only application build passes with 2,099 sources.


The application retry with CAD-derived viewing alternatives also fails station
cover generation before ignition (`p5-optical-views-app-runtime.log`). The
opposite view additionally proves
`work/beam:side(seg.2)@0|work/postRight:side(seg.1)@0` at station `9:2:3`, but that
individual improvement is not complete coverage. A direct run of the matching
compiled generator is recording its untruncated rejection in
`app/build/p5-optical-views-generator-full.log`; the failing constraint must be
resolved before the real six-axis welding/deposition gates can proceed. No
clearance margin or sheet observability threshold has been relaxed, no seam is
skipped, and main has not advanced.


### P5 generator diagnostics and physical optical mount repair (2026-10-10)

The second untruncated station-cover rejection still names
`work/beam:side(seg.2)@0|work/postLeft:side(seg.1)@0`. At usable station `9:2:3`
the opposite camera view collides with `work/postRight` during approach at
multiple refined samples. These are CAD profiler/nozzle clearances, before
ignition, rather than controller or welder failures. The other available
stations reject the fixed full pose or their contact registration.

The old camera placement also fails a direct optical geometry check. Its
40/80 lateral/axial ratio puts the central ray 9 mm off the wire axis at the
nozzle front (15 mm wire stickout plus 3 mm contact-tip protrusion), inside the
10 mm gas-nozzle radius. A rendered root observation cannot be assumed from
that mount.

The CAD installation now locates the optical window beside the midpoint of
the gas nozzle: 45.5 mm behind the TCP, derived from wire reach and nozzle
length. Its lateral position is 32.861111 mm, chosen so the central ray clears
the nozzle front by the profiler's declared 3 mm optical installation margin.
The direction still aims at the TCP and preserves the transverse sheet normal.
This shortens the physical head's approach envelope without changing the head
housing, collision margins, work geometry or saved schema. Both permitted
camera-side alternatives are still checked for complete reach/clearance.

Focused CAD profiler checks pass 13 assertions, including independent rim and
contact-tip optical clearances and the mounted sheet orientation. A new real
CAD application generation/run is pending in
`app/build/p5-compact-profiler-app-runtime.log`; station coverage and actual
six-axis bead gates remain unproven.

The application helper's old bounded report discarded stderr when verbose
stdout followed it. MateriaProjectRunner now reserves error heading/stack
space before adding bounded progress. A real failing child with both streams
larger than the report limit passes the focused `project-command` check: exit
19, primary constraint, final stack and bounded stdout all survive. This
allows subsequent generator failures to name their real rejection without
replaying the entire generator solely to recover its error heading. The
compiler-only application build passes with 2,100 sources. P5 remains open;
main is still the completed P4 commit.


### P5 optical window and full housing clearance (2026-10-10)

The compact mount exposed the next actual station-cover rejection: the
basePlate +Z / upright +Y fillet. An isolated CAD station fixture at `9:2:3`
checked the complete approach, deposit and exit with native IK, drive limits
and collision geometry. All six diagnostic roll trials failed with the centred
housing; adding oblique roll choices did not repair the physical installation.

The profiler now models a window 3 mm inside the housing edge. Its full
25 x 25 x 40 mm body lies toward camera +Y, away from the nearer fillet face.
The optical connector, calibrated sheet, installation ray, mass, hull size and
collision margins stay fixed. The declared centre of mass follows the translated
CAD body. This is an explicit physical window location, rather than a reduced
collision envelope. Focused CAD checks pass 15 assertions, including actual
bounds, matching mass centre and nozzle/contact-tip optical ray clearances.

With this geometry, both production views (0 and pi) pass the complete checked
fillet route, with sheet transversality 0.984808. The retained station regression
requires both CAD-calibrated production views; exploratory oblique trials are
not production policy. Whole-cell station cover and real six-axis deposition
remain pending. P5 is open and main has not advanced.


The whole-cell retry (`p5-window-profiler-app-runtime.log`) is terminal: exit 1
before ignition, with no cover for the post-left segment-2 seam. Isolating that
seam at `9:2:3` proves both production viewing orientations. Checking the actual
ordered schedule instead reveals the four-side post-left perimeter run fails
full-orientation IK at intermediate path distances (including approximately
76–162 mm). A diagnostic replay of all four cyclic starts also fails: changing
the closed run's entry corner alone does not repair it. These results are in
`p5-post-left-view-runtime.log`, `p5-station-schedule-runtime.log` and
`p5-cyclic-schedule-runtime.log`. No arc or physical bead has yet been produced
by this six-axis tracked mission.

The station fixture now accepts explicit station/seam arguments and an optional
`schedule` diagnostic that checks the complete actual station group. Its default
remains the strict two-view fillet regression. Next work must preserve the
distinction between individually reachable seams and a continuously reachable
joined run. Rejecting a joined run currently removes its member coverage edges,
so the reported uncovered seam does not establish that the individual seam is
unreachable. P5 remains open; all rendered six-axis execution/deposition and
final milestone gates are still required.


### P5 checked run partitioning without changing saved CAD paths (2026-10-10)

Correction to the previous diagnostic scope: `schedule` assigned all ten seams
to station `9:2:3`, unlike the actual cover, which can distribute seams between
stations. Its failed four-sided run and the failed cyclic-start trials therefore
do not by themselves prove the real cover's assigned ordered group is impossible.
The new `reachable-schedule` diagnostic first proves registration and individual
seam access, then checks only that station's reachable group.

ProcessKit now owns `WeldRunPlanner`: check the complete continuous run first,
then search contiguous partitions in increasing ignition count. Each candidate
includes its checked approach, deposition and retreat, and each successor starts
from the preceding candidate's checked exit joints. A dead-end successor triggers
backtracking; an individually unreachable segment still rejects the complete
pass. This minimum is relative to the supplied deterministic motion checker,
not an exhaustive claim over every IK branch or optical installation.

Partitioning saved CAD paths would recompute face-offset mitres at the cuts.
Instead, `WeldPlan.portion` partitions the already derived pass geometry and
retains the original root/face priors. Whole-pass weave coordinates survive cuts,
viewing rolls, transforms and reversal. The saved scene remains version 21 with
the same CAD paths and recipes. Continuous runs remain intact when they pass.
The tracked runner preflights every portion before the first ignition, retains
one servo owner, and releases arc and motion at native idle between portions.
It then rechecks the next run from observed joints and aligns from fresh
measurements. Planned ignitions do not consume the fault-restart budget.

Focused checks pass 21 run-planning assertions, 29 pass-path assertions and
106 weave assertions, including actual phase-preserving forward/reversed
geometry. The rendered native coordinator executes two physically reachable
viewing portions of a run whose continuous roll is unavailable to its Cartesian
arm: two ignitions, zero restarts, exclusive ownership and native arc-off/rest at
the handoff. Existing rendered 20 micrometre noise, live displacement, arc-loss,
crater dropout, missing/stale, offset, weave and moving-clearance checks pass.
These remain Cartesian phase/controller evidence, not six-axis CAD deposition.

The real CAD `reachable-schedule` at `9:2:3` proves seven individually reachable
seams and their complete schedule/stow. The two near post-side joins each need
two checked deposition runs. The far-side segment-0 seams are not reachable
from that station, including all six exploratory oblique roll trials for
post-left segment 0; no new oblique production policy is justified by this
evidence. Whole-cell cover and rendered six-axis execution still require a
new application gate. P5 is open and main has not advanced.


### P5 actual six-axis cover and rejected optical capture (2026-10-10)

The application rebuilt successfully with 2,096 sources. Whole-cell generation
now succeeds with checked run partitioning and returns a 2,862,195-byte binary
geometry artifact (`p5-partition-app-runtime.log`). Real six-axis execution
reaches the first tracked weld, run 1 of 2, and completes its approach. At
414.71 simulated seconds, before ignition, alignment correctly fails with
`Measured laser faces do not match the CAD seam`. This is coverage progress,
not successful tracked deposition.

The application integration uses the common WeldRunner interface, builds the
tracked ProcessKit runner from declared CAD calibration, supplies synchronized
capture-time encoder/wheel context, and releases native resources before reset
or robot replacement. Energy reservation includes the worst-case per-segment
ignition count for a tracked pass; ordinary welding keeps its previous reserve.
Planning diagnostics now show the checked run index/count.

A diagnostic-only replay reused the generated artifact and preserved the exact
rejected packet and intended root/face priors in
`app/build/p5-cad-laser-failure.json` (`p5-profile-diagnostic-app-runtime.log`).
The delivered capture has 256 measured points at 414.67 seconds. Its intended
post-left segment-2 root is approximately 56.125775 mm from the camera. Only
ten distinct samples lie within 0.15 mm of one intended face (excluding samples
near both nominal planes); only one lies on the other. The nearest sample is
0.180006 mm from the nominal root, but the large traces have directions differing
from the intended faces and include the torch envelope. This is not a complete
two-face observation. The estimator must continue rejecting it rather than fit
clutter or infer the missing face from CAD.

Next repair: change the physical viewing geometry so the camera observes both
fillet faces without its nozzle/contact wire occluding the weaker face. The
current cross-section camera direction is nearly grazing that face. Investigate
an aft-of-travel installation and its oblique sheet, derived from torch geometry
and checked against the same transversality/face-observability requirements.
Any change must retain the full physical housing, its matching mass centre,
calibration, complete station coverage and native drive/clearance checks. Real
six-axis bead, displacement/noise/fault, full-mission and final milestone gates
remain open; main stays at the completed P4 commit.

### P5 travel-side profiler and measured trace selection (work in progress)

The physical prototype moves the unchanged profiler housing to the travel side
of the torch. Its sheet passes through the TCP but clears the entire nozzle
cross-section by the declared 3 mm margin. The actual sheet normal gives 0.90003
transversality at the focused post-left view. Eighteen CAD checks pass; the real
native route and six-touch registration pass. Whole-cell station coverage does
not yet pass with this installation, so it remains an uncommitted prototype.

A focused diagnostic generates one checked station/seam with registration and
stow, using the actual six-axis CAD cell and rendered laser source. It does not
replace the production whole-weldment mission. Its first capture contains 22
and 127 distinct samples supporting the intended faces, respectively, but the
whole-profile two-line fit rejects surrounding geometry before ignition.

ProcessKit now explores contiguous measured face traces instead of requiring
all returns to belong to the joint. CAD still supplies correspondence normals;
line offsets and the intersection come from measured points. Candidate
intersections must satisfy the existing transverse correction bound before
ambiguity selection, so distant structures with matching directions cannot
compete as local seam observations. Residual, minimum support, face angle,
extrapolation and ambiguity limits stay unchanged. The focused estimator suite
passes 55 checks, including clutter, missing-face rejection and two competing
local intersections. Real rendered execution of this repair remains pending;
P5 remains open and main has not advanced.

The compiler-only capture replay accepts the exact new-mount packet with a
0.056467 mm transverse correction and 0.067564 mm maximum residual, while the
old cross-section packet still fails two-face correspondence. The replay takes
an explicit diagnostic file and does not supply a nominal observation to the
runner. A new full focused rendered execution is still required after this
estimator change.

The rebuilt focused six-axis application now accepts the measurement and reaches
the first live alignment servo chunk at 415.65 simulated seconds. Before
ignition, the existing rejecting PlanCheck stops it: j2 asks for 41.644 N m
against 1.91 N m available (0.637 N m continuous); j3 asks for 11.852 against
1.91 N m, and j4–j6 also exceed their drive limits. This is a new drive-feasibility
failure, not successful deposition. The tracked runner already supplies the
PlanningLimits velocity/acceleration caps to ServoPlanOptions and uses the
model-derived PlanCheck. Investigate the streamed chunk's actual acceleration
and reflected drive loads; do not disable rejection, enlarge motor ratings or
edit RobotArm to make the gate pass. Complete physical station coverage and all
P5 milestone gates remain open.

### P5 external drive-load blocker (2026-10-10)

Read-only investigation locates a shared RobotKit accounting error:
`DriveLoads.axisLoad` sets MotorLoad.rotorInertia to
`model.turningInertia(reached[index])`. For the CAD arm's geared actuator whose
transmission target is the output joint itself, this is the output link inertia
plus joint armature, not the rotor inertia. The same output quantity is also
used as AxisLoad.mass. `motorTorqueWithoutDrag` then adds
`motor.rotorInertia * motor.ratio * acceleration` to the output load reflected
back through that ratio. AssemblySimulationBridge already reflects the declared
rotor inertia into joint armature as rotorInertia * gear^2. These quantities
must not be treated as a separate physical rotor turning at motor speed.

The new rejecting servo gate exposes this shared accounting problem before
ignition. The observed first chunk fails j2 at 41.644 N m against 1.91 N m
peak, and 41.644 N m RMS against 0.637 N m continuous. Investigating the actual
chunk and verifying corrected physical accounting remain necessary; no claim
is made that a corrected model will complete the weld. The brief requires
stopping for problems outside welding scope. RobotKit, CAD bridge, RobotArm,
ratings and rejection policy have not been changed. P5 remains active/incomplete
pending repair of the shared load model or explicit authorization to repair it.

### Rebase onto current local main (2026-10-11)

The user explicitly requested rebasing rather than the earlier merge-only
workflow. All 37 P5 commits were replayed onto local main
`e6fc61d58db50e066ef3ff7c4fb4af354db80d83`. Conflicts preserve main's controller
ownership, joint collision interfaces, enlarged arm power converter and output
shutdown, together with the welding sensor frames and tracked runner lifecycle.
Main's scene schema 27 and the typed laser payload combine as schema 28; only
that version is accepted. Earlier schema-21 entries above describe history.

The six-file welding draft was saved with a unique stash and restored by SHA
`6a9859e7685e4bb69388d2deabfca2bd2b633957`; the stash remains available.
The clean Haxeon and nested NativeKit checkouts were synchronized to main's
already-recorded pins, without changing any pin. A gantry test explicitly uses
its concrete planned welding runner when reading the motion/compiler internals.
The official app project-source manifest compiles 2,167 sources successfully;
ProjectKit passes 201 assertions, including 18 contact-work assertions.

The focused rendered laser-source check using the restored single-station
optical diagnostic fails before application lifecycle assertions: its generator
reports `Array index out of bounds` at MobileWeldStations.verify, after successful
six-contact registration preflight. The hardcoded diagnostic seam selection
needs investigation against the rebased CAD; runtime integration is not yet
proven. No native libraries or OCCT were rebuilt. The uncommitted physical
prototype is preserved. No milestone is claimed complete, main has not been
advanced and nothing has been pushed. The shared drive-load blocker remains.

### P5 authorized drive-inertia prerequisite repair (2026-10-11)

The user authorized completing all remaining P5 items, including the shared
load-model prerequisite. DriveLoads now distinguishes the output axis from a
separately coupled motor shaft. The output link and reflected armature already
belong to AxisLoad.mass, so a motor driving that same joint adds no duplicate
rotor term. A separately coupled shaft remains additional inertia, converted
from shaft coordinates to actuator coordinates by transmissionRatio squared.
This retains Joint.armature's existing physical meaning and saved schema;
ratings, rejection and RobotArm are unchanged.

The new focused regression fails on the previous model (0.25003 kg m^2 wrongly
assigned as a separate rotor) and passes 15 checks after repair. Cases include
unity/100:1/reversed gears, once-counted reflected armature and separate shaft
gearing. The existing MotionKit plan-check focus passes 3,294 assertions,
including direct and streamed rejecting drive checks. Actual six-axis alignment
and deposition remain unproven until the CAD diagnostic is repaired and run.

### P5 rebased CAD optical diagnostic repair (2026-10-11)

The current CAD seam names include the tube's `outer` surface qualifier. The
old diagnostic's segment-label string therefore matched no seam and indexed
an empty result. The diagnostic now selects the actual beam/post-left fillet
by member identities and its positive-Y post face, then uses that measured
CAD seam's canonical name. Station verification requires one match and reports
missing/ambiguous identities before registration rather than indexing blindly.
A lightweight `list` diagnostic exposes CAD seam names and endpoints.

The focused generator now completes registration, seam schedule and stow
preflight and produces a 2,830,905-byte artifact. The rendered application gate
then exposes a shared adapter mismatch: unowned stationary cell assemblies were
passed to CAD bridge as dynamic free parts, so a joined workpiece was rejected.
The adapter now separates stationary robot-external membership from genuinely
dynamic parts. Compilation passes; execution reaches robot creation but reports
backend status -8 with the pre-rebase host libraries. A worktree-local native
runtime refresh is underway with 47 GB available; no OCCT or shared CadKit
build is touched. Actual tracked deposition is still unproven.

### P5 first real six-axis tracked deposition (2026-10-11)

After refreshing the affected worktree-local native host libraries (81 build
steps, no OCCT/CadKit rebuild), robot creation succeeds. The focused six-axis
application executes approach, measured alignment, ignition and deposition.
The previous motor feasibility failure is gone with checks still rejecting
infeasible chunks. At 420.83 simulated seconds, 39.424223 mm into the actual
40 mm CAD seam, tracking stops before the endpoint because two-face
correspondence is lost. The exact rejected packet has 19 distinct samples on
one intended face but only two on the other; nearest root return is 1.537 mm
away. This is real deposition progress, not a completed bead or P5 gate.

The adapter ownership fix is now exercised through live tracked deposition:
stationary external weldment members keep their fixed mates and only genuinely
dynamic parts are passed as free occurrences to CAD bridge. Optical endpoint
visibility remains the next physical problem. Investigate a triangulating
camera/projector installation with a transverse sheet and separate CAD optical
frames, rather than extrapolating the absent face or weakening support limits.
Complete station coverage, both-backend deposition, displacement/noise/fault
and full-mission gates remain open.

### P5 separate optical windows (work in progress, 2026-10-11)

The camera and laser projector now have separate CAD windows and full-size
25 × 25 × 40 mm housings, each with 0.15 kg declared mass. The camera retains
the travel-side view of both faces. The projector carries no duplicate sensor;
its emitter frame defines the camera's measured sheet normal, offset and
transverse axis. The camera therefore has a nonzero triangulation baseline.
Window placement derives from nozzle length/radius, exposed wire and the
declared 3 mm optical clearance. Full collision hulls are retained.

A first transverse-to-wire prototype passed both checked diagnostic viewing
routes but failed rendered initial alignment: two admissible intersections
were about 0.56 mm apart. The exact capture is retained in the build directory.
The current installation instead makes the sheet perpendicular to travel at
the CAD recipe's nominal push angle. Its emitter position and orthonormal
frame follow that plane; the generic viewing policy consequently permits only
the authored roll, while checked planning still considers reversed travel.
The initial 21 CAD laser checks passed, including exact cross-section orientation,
distinct optical windows, nozzle clearance, full housing and exported sensor
calibration. Rendered execution and complete station coverage are pending.

The application test now supports `LASER_WELD_FULL=1` to run every authored
tracked weld through checked final stow, require a bead for each weld step,
and check every resulting bead's leg, extent and gaps. This supplements the
focused diagnostic rather than treating one completed seam as the P5 gate.
P5 remains open and main has not advanced.

### P5 measured root beneath deposited metal (work in progress, 2026-10-11)

The perpendicular-sheet diagnostic now aligns successfully, but ignition
deposits metal over the original corner. Its rejected capture has original
face returns starting 3.5–3.9 mm from the root; the ordinary 3 mm proximity
limit cannot describe a requested 5 mm fillet. The camera's root-only nozzle
clearance also leaves too little visible original face beyond the bead toe.

The optical installation now reserves clearance for the complete recipe-sized
section. The lateral window position includes the worst-case ray displacement
at the nozzle rim for the recipe's 12 mm maximum leg. Both complete housings
and their physical masses remain included in checked motion. The recipe's
maximum is a named constant with its existing numeric value.

ProcessKit owns the deposited-root correspondence policy: `forFillet` derives
the permitted toe-to-root distance from the requested metric leg plus a
face-fit allowance. Both original faces still require six measured samples;
normal-angle, correction, ambiguity and freshness limits remain unchanged.
The 0.1 mm root-fit budget assigns 0.05 mm to each face's residual, stopping
region growth before it includes poorly fitting corner/deposit samples.
Longer hidden-root fits additionally require a 0.1 mm
residual-amplification metric at the intersection, accounting for the measured
support span and line-intersection conditioning. This is a fit-quality gate,
not a certified statistical uncertainty bound or a replacement for measured
bead/tip validation. The ordinary estimator keeps its 3 mm proximity limit.
The app supplies the saved requested leg when constructing its tracked runner;
no CAD root offsets are supplied as measured intersections.

Focused validation passes: 61 laser estimation/clock checks, including bounded
noise across a deposited-root footprint, missing faces, unrelated distant
traces and insufficient noisy support; 22 CAD checks, including nozzle
clearance across the complete observation section; and the application
compiler build. Actual diagnostic execution, full station coverage, bead
quality and remaining P5 milestone gates are pending.

The endpoint depth silhouette also exposes raster sampling error: at 256×64,
the ordinary replay accepts a 0.126 mm correction with 0.098 mm residual,
while the tighter deposited-root fit correctly rejects it. At 512×128 the
actual diagnostic aligns, but the intersection quality gate rejects a profile
during ignition. It contains 49 samples on one original face and 14 on the
other, so the issue is fit quality rather than missing support. The current
camera is declared as 1024×256 in CAD calibration and its component designation
follows that calibration. All 23 current CAD checks pass. Acceptance limits
have not been relaxed to accommodate the raster edge.

Optical acquisition now has explicit consumers in the application. A tracked
runner acquires a source subscription, retaining it through process shutdown
and releasing it with its native motion owner. Viewer subscriptions are
independent and idempotent. With no subscribers the source skips capture;
it clears queued/delivered observations at the final release and resumes with
new captures rather than presenting the previous consumer's packet. Clock
reset still constructs a new source epoch. The focused runtime checks exercise
concurrent consumers and release; the rejected 512×128 ignition packet is
sequence 187 at 414.71 s, instead of more than 20,000 unused navigation captures.
Reset and completed-bead validation remain part of the pending diagnostic.

### P5 depth silhouettes belong to SensorKit (2026-10-11)

The 1024×256 ignition capture still fails the root-quality gate: its best
amplified residual is 0.108567 mm. Increasing sampling alone is insufficient.
The underlying depth reconstruction interpolates between pixels on distinct
surfaces whenever their separation is below the declared 10 mm step limit.
At a silhouette this invents profile points between the visible faces; higher
resolution makes the error smaller without removing it. Fitting those points
more permissively would conceal a sensor modelling error.

SensorKit now reconstructs each pixel's local surface patch using the nearest
valid one-sided horizontal/vertical tangents. It intersects that measured
patch with the calibrated sheet, accepting only crossings projected inside
the pixel footprint. A coplanar illuminated patch does not manufacture a
one-dimensional stripe. The reconstruction has no CAD seam, welding process
or nominal-root input. Small discontinuities retain their independently
measured surfaces and silhouette pixels retain one-sided surface support.

Validation: 405 SensorKit profile/delivery checks pass, including a 4 mm depth
gap below the step limit and a sheet exactly on a silhouette. The GPU depth
suite passes with both scene-unit scales, measured corner displacement,
20 micrometre noisy servo tracking (0.020670 mm live error), arc-loss restart,
crater dropout, controlled missing/stale/no-arc failures, face offsets, weave,
clearance (3.100054 mm minimum), and two fully checked run handoffs. Real
six-axis bead completion and the full P5 milestone gates remain pending.

The first real diagnostic with local patches exposes a second endpoint issue:
its sheet is parallel to the post's adjacent end face (cross-normal magnitude
1.35e-14). Nearly coplanar illumination is a patch rather than a well-conditioned
stripe; finite depth-normal error can otherwise emit false line samples there.
SensorKit now limits surface-normal amplification to five, rejecting those
patches. The intended seam faces remain observable: for a transverse sheet
with normal dot tangent at least 0.7, normals perpendicular to that tangent
give sheet/surface cross magnitude at least 0.7, comfortably inside this limit.
The focused SensorKit suite passes 406 checks, including nearly coplanar
illumination. Actual diagnostic execution with the conditioning gate remains
pending.

### P5 profile ordering follows the torch cross-section (2026-10-11)

The conditioning gate does not resolve the real diagnostic's ambiguity: it
retains the same 638 points. Inspection in the capture frame shows both original
faces at sub-micrometre offsets, but the projector-window transverse axis is
almost normal to one face trace. Sorting on that axis interleaves measured
points from different surfaces, splitting correct contiguous support into
short fragments. The two accepted false roots lie 0.216 and 0.984 mm away.
This capture does not establish a renderer culling or seam-endpoint defect.

The physical calibration now derives its ordering axis from the torch's lateral
axis expressed in the camera frame. That axis lies in the projector sheet and
orders the two fillet traces across the corner independently of the projector
window's roll. It changes neither rendered depths nor measured surface offsets.
Replaying the exact saved point cloud with that axis gives one root with
0.001021 mm correction and 0.0000065 mm residual. All 24 CAD laser checks pass,
including the mounted lateral-axis declaration. Real execution is pending.

The live lateral-axis run aligns and reaches ignition, then safely stops at
414.79 simulated seconds. The stationary pool hides the original faces to
5.35 mm, exceeding the requested travelling leg's 5.05 mm observation radius.
Replaying those measured faces with a sufficient footprint recovers the root
within 0.00311 mm. Requested mean bead size is not an upper bound on a stationary
ignition or crater pool, so increasing camera resolution cannot fix this.

ProcessKit now declares a separate finite transient pool-area allowance in
`forFillet`: four times the travelling cross-section by default, configurable
by the caller. Equal-leg area is proportional to leg squared, giving twice
the requested leg as the observation footprint. This is an explicit conservative
process budget, not a prediction of actual pool size. Both measured original
faces, finite extrapolation, freshness, correction/ambiguity limits and the
same 0.1 mm root-fit gate remain required. Completed mean bead size retains its
own quality checks. A pool beyond the declared budget still stops tracking.
All 64 focused estimation/clock checks pass, including bounded larger pools,
a stricter caller-supplied pool budget and rejection of unbounded allowances.
Actual completed-bead and milestone validation remain pending.

The finite-pool retry safely stops two ticks later at 414.81 seconds with a
0.100443 mm root-fit metric. Its original faces still support an accurate
root, but maximal line-region growth includes a bead-edge return within the
per-face residual allowance, degrading the extrapolated intersection.
ProcessKit now stops region growth when an already qualified associated-root
fit would lose its per-face quality budget. Initially short/noisy support may
still grow until it becomes qualified. CAD supplies the association point for
this support-selection check, while offsets remain measured and the final
intersection still passes its independent unchanged quality/ambiguity gates.

A focused boundary-return regression fails before this repair at 0.138798 mm
and passes afterwards. All 65 estimation/clock checks pass. Haxe replay of the
exact rejected CAD packet recovers one root with 0.001154 mm correction and
0.0000078 mm residual. The application diagnostic now also measures the tip
against the plant's real seam as a test witness and has explicit missing,
stale, arc-loss and crater-dropout scenarios. Their live validation is pending.

### P5 measured spatial support at finite endpoints (2026-10-11)

The quality-preserving run deposits the full 40 mm path, then safely rejects
its endpoint observation at 418.35 seconds (0.317453 mm root-fit metric).
The 990-point capture still contains both original faces. Other visible
surfaces interleave with them under any single global profile-order assumption,
fragmenting the correct post-face support into fewer than six consecutive
samples. Changing the mount's ordering axis alone cannot solve this generally.

ProcessKit now extracts spatial face support before line-region fitting.
Measured point-pair directions supply evidence for the two CAD direction
families. Each sample belongs to at most one family; nearby direction-supported
neighbours connect local components, keeping parallel surrounding surfaces
separate. Each component is ordered along its own face tangent for bounded
line fitting. This uses measured geometry and CAD directions, never nominal
offsets as measured roots. The same final fit-quality, proximity, correction,
ambiguity and freshness gates remain in force.

All 70 estimation/clock checks pass. The new interleaved-parallel-clutter
regression fails with the old global ordering and passes with spatial support
under five ordering axes. Exact Haxe replay of the real endpoint capture
accepts one root with 0.038497 mm correction and 0.042843 mm residual. The app
compiles all 2,168 sources and the actual six-axis diagnostic is rerunning.
Its fault harness also includes a 1 mm work-assembly shift after registration
and 20 micrometre in-sheet measurement noise. Noise may either preserve the
tip/bead quality gate or produce an observed-rest, arc-off quality rejection;
insufficient measurement quality is not accepted by relaxing the fit limit.
These actual-motion gates and complete-mission validation remain pending.

### P5 local depth derivatives need same-surface evidence (2026-10-11)

The spatial-support live retry reaches 39.65 mm, then rejects competing roots
at 418.29 seconds. Replay diagnostics now report their measured support:
the first root is 0.0294 mm off the beam face (7/199 samples), while another is
0.7391 mm off that face (6/20 samples). The estimator continues to reject this
ambiguity rather than choosing a root by sample count.

SensorKit's nearest-pixel tangents can still cross a very narrow depth island:
neither immediate vertical neighbour need belong to the centre pixel's
surface. A one-pixel-island regression reproduces an invented tilted patch.
Each tangent now requires a second adjacent step whose direction agrees
within five degrees, with both steps inside the declared surface-step limit.
Either one-sided direction may provide this evidence. Unsupported edge patches
produce no stripe; smoothly changing surfaces remain observable. The angular
continuity rule bounds this local reconstruction assumption and has no CAD or
welding inputs.

All 536 SensorKit profile/delivery checks pass, including the failing narrow
island regression and bounded reconstruction on a smooth curved surface.
All 70 ProcessKit estimation/clock checks pass. The rendered-depth integration
suite passes after both repairs: measured alignment 0.046546 mm, 20 micrometre
noisy live correction error 0.049999 mm, tracked-phase live error 0.020623 mm,
one arc-loss restart, no crater-dropout restart, controlled missing/stale/no-arc
and clearance failures ending at observed native rest with the arc off,
3.100055 mm minimum clearance, and two checked runs with two ignitions.
Real six-axis completion and the remaining milestone gates are pending.

### P5 measured support cannot bridge unobserved gaps (2026-10-11)

The same-surface derivative retry reaches 39.883 mm, then safely rejects a
1.110 mm competing root. The diagnostic now preserves the exact R32F depth
bytes, camera pose, calibration and delivered stripe packet. The replay tool
accepts only diagnostic format version 1 and verifies that those depth bytes
reproduce every recorded stripe sample before estimating the root.

The raw replay isolates the cause in ProcessKit, rather than depth extraction:
one legitimate bead-surface return was connected to five beam-face returns
more than 40 mm away. Their near-collinear directions manufactured a six-sample
face with a 43 mm span. Spatial connectivity must require both direction and
bounded distance. Face-support edges now obey the sensor calibration's declared
surface-step bound; distant returns cannot establish local measured support.
The correction, ambiguity, residual and hidden-root limits remain unchanged.

A small pure regression reproduces the 1.110 mm false root before the repair
and passes afterward. All 71 ProcessKit estimation/clock checks pass, including
genuine competing-root rejection. Exact replay of the 758-point live packet
now returns one root with 0.009761 mm correction and 0.001113 mm residual.
The next six-axis completion retry and the remaining P5 gates are pending.

### P5 endpoint timing and queued-state feedback (2026-10-11)

With bounded spatial support, the six-axis retry deposits the full 40 mm.
At 418.37 seconds it rejects missing original faces: the exact delivered depth
capture places its sheet 40.227 mm along a seam ending at 40 mm. This is a
motion endpoint failure, not grounds for weaker measured face acceptance.

The old controller advanced a constant-speed reference until the endpoint,
then dropped feed abruptly. It also appended feedback derived from the current
posture to a stream already queued two periods ahead. MotionKit now offers a
generic state-aware servo command: each chunk evaluates its controller with
that chunk's arm posture, execution lead and control period. Constant twists,
deadlines, certified braking, drive checks and exclusive output ownership retain
their existing contracts.

ProcessKit retains MotionKit timing of the already checked weld sections,
including exact stops and authored speed caps, joint and coupled motor limits.
Distance uses that time law; queued references and their feed come from its
lowered joint trajectory and encoder kinematics. The feedback includes the
observed joint following error. Because each streamed chunk ramps to its target
velocity, feed is evaluated at the interval end, while position feedback uses
the interval-start reference. Transverse root correction still comes exclusively
from fresh measured laser profiles. Recovery retimes its checked remaining path;
retained native timing maps and trajectories are disposed with their owner.

Validation: the focused MotionKit servo suite passes 1,981 assertions on runtime
and virtual-device streams. Rendered-depth integration passes all tracking,
fault, clearance and checked-run handoff cases. Endpoint overshoot is 0.002499 mm
(previous start-of-interval feed sampling produced 0.048737 mm). Live 20 micrometre
noise error is 0.027242 mm, offset error 0.000309 mm, weave peak-to-peak 2.003120 mm,
and minimum clearance 3.062565 mm. Arc loss has one restart; crater dropout has
none. This changes tracked acceleration/deceleration timing by design rather
than imposing a constant-speed endpoint step. The next actual six-axis retry
and the remaining P5 milestone gates are pending.

### P5 first actual six-axis bead and stow completion (2026-10-11)

The timed-controller diagnostic passes on the deterministic backend against the
full CAD cell: checked navigation, six-contact registration, measured alignment,
ignition, the complete 40 mm seam, crater, wire-off release, checked burnback/
retract and final stow. Completion is at 421.88 simulation seconds, with one
40 mm bead, mean leg 5.005407 mm, no gap and no restart. An independent plant-tip
witness reports maximum transverse error 0.014353 mm over 383 arc-on samples;
plant truth is used only by that test, never by the estimator/controller.

Application optical acquisition now belongs to explicit disposable consumer
subscriptions. The welding owner acquires after its motion owner is constructed
and releases after weld completion, on failure, reset or disposal. A viewer can
remain subscribed independently; releasing one consumer does not cancel another,
and final release clears queued and delivered captures. This avoids rendering
unused profiles during navigation and stow while preserving source epochs.
The real application gate passes shared-consumer isolation, advancing delayed
captures, completion-time release and reset to sequence 1 in a new clock epoch.

The application diagnostic also supplies full-mission and actual-cell offset,
noise, missing/stale capture, arc-loss and crater-dropout scenarios. They are
compiled; execution on both backends and complete production station coverage
are still pending. The one-seam diagnostic is not a full-weldment P5 closeout.

### P5 registration hands off measured rest (2026-10-11)

The first actual-cell MuJoCo retry rejects welding before ignition at 349.49
seconds. Added handoff diagnostics confirm session idle, no active trajectory
and an empty queue, but encoder velocities remain about +/-0.0086 rad/s.
Registration published its frame at the return program's setpoint completion;
that is not proof of physical rest. Contact probing already waits for encoder
settling before each sensing handoff.

ContactRegistrationRunner now retains its owner after return completion until
a fresh source-clock sample confirms native idle and measured joint speeds
below the existing contact-rest threshold (1e-5). It then checks the restored
posture before publishing the accepted frame. The same guarantee applies when
the posture already equals the saved start and no return program is needed.
A source-clock deadline allows the observed braking time plus the contact
owner's existing two-second settling allowance; failure publishes no frame.
No tracking rest threshold, actuator rating or welding acceptance limit changes.

Validation: 429 native contact-motion assertions pass. A focused regression
fails with the prior registration owner because it publishes while measured
velocity remains nonzero. Tests cover three transient velocity observations,
an explicit checked return, and a return that never settles and fails within
its bound. The next actual-cell MuJoCo retry is pending; P5 remains incomplete.

### P5 finite-joint observation margin (2026-10-11)

The observed-rest repair reaches measured alignment on MuJoCo. Its first
laser sheet lies 0.000121 mm before the finite joint boundary, however, so
one joint face is absent. An exact boundary has no observation margin;
accepting a nominal root or relaxing face validation would hide that absence.

ProcessKit now prepares each tracked run with its wire centres half a
projected contact radius inside the original endpoints. The radius comes
from the CAD wire diameter and actual wire inclination to travel. A 1.2 mm
wire at ten degrees gives a 0.295442 mm centre inset. Original CAD roots,
intermediate corners and full-pass weave coordinates remain intact. Both
station preflight and runtime partitioning check these prepared paths and
their handoffs before ignition. No saved geometry or schema changes.

Focused validation passes 28 run-planning, 29 pass-path and 106 weave
assertions. Rendered-depth integration passes with 0.026795 mm live error
under 20 micrometre noise, 0.000288 mm offset error, one arc-loss restart and
no crater-dropout restart. Full material coverage still requires the actual
cell bead checks; projected wire footprint alone is not that proof. The
actual-cell retry and the remaining P5 gates are pending.

The deterministic actual-cell retry passes: 40 mm extent, mean leg 4.987256 mm,
no gap or restart, maximum transverse plant-tip error 0.014410 mm over 378
arc-on samples, and checked stow completion at 421.84 seconds. MuJoCo still
rejects alignment before ignition. Its recorded sheet is 0.295322 mm inside
the registered joint, confirming the prepared path is used. Mapping the
recorded prior back through the rendered camera places its start about 6.66 mm
before the visible post wall. Registration currently anchors its measured
arm-root frame through simulation-truth localization, while tracked welding
and capture context use wheel odometry. That inconsistent map anchor must be
repaired; optical fitting must not conceal it. P5 remains incomplete.

### P5 registration and welding share their map gauge (2026-10-11)

The application anchored a contact-measured arm-root work frame through
SimulationTruthLocalization, then transformed that map frame into the tracked
arm through WheelOdometryLocalization. MuJoCo's wheel estimate differs from
the plant, so this inserted the difference into otherwise measured geometry.
Registration now anchors through the same synchronized wheel estimate used
by registered welding and optical capture context. Untracked registered
welds also use that estimate, preserving one coordinate contract.

The anchor requires matching source sequence, timestamp and clock, valid
reference/body frames and non-invalid localization quality. The contact
sequence still bounds its local search and validates measured fit residuals
and correction. Absolute wheel-map covariance is not compared with that local
contact envelope: the map gauge is common to the work frame and arm transform.
An intermediate retry exposed this misplaced comparison (0.517 m global
three-sigma uncertainty against a 0.02 m local search bound). Neither contact
fit limits nor optical quality thresholds are widened.

The injected-parking test compares accepted geometry in the arm-root frame
with independently observed plant geometry, retaining its 0.1 mm acceptance
and independent plant-tip witness. Comparing wheel-map coordinates directly
with simulation-world coordinates would repeat the same gauge mistake.
Compilation passes; actual-cell and injected-parking retries are pending.

### P5 wire delivery follows checked seam progress (2026-10-11)

With the common map gauge, MuJoCo passes alignment, ignition and traversal.
A late packet near the stop still rejects face support: the sheet remains
0.235668 mm inside the registered joint, but only three nearby samples of one
original face survive the deposited pool. The estimator correctly refuses
to fit that face from fewer than its six required samples.

Tracked deposition previously retained full recipe wire feed while the checked
distance law decelerated to zero and the physical endpoint settled. ProcessKit
now derives wire delivery from the exact distance increment of each future
servo interval. Events are attached to that same accepted motion chunk, rather
than sampled at the application's present time. Feed remains at least the
existing arc-sustaining minimum; recovery overlap retains that minimum. The
explicit crater sequence restores recipe feed for its bounded dwell, then
turns wire off. This corrects the deposited-area policy during acceleration
and settling without changing optical acceptance or motion tolerances.

The focused pure suite passes 33 run-planning, 29 pass-path and 106 weave
assertions, including nominal/half-speed deposition, endpoint minimum feed,
recovery overlap and rejected reversed progress. Rendered-depth tracking and
fault integration passes; an added native output witness and actual-cell
retries remain pending. P5 is still incomplete.

The native output witness passes, including reduced deposition feed and recipe
feed restored in crater. Overshoot measured against the prepared centre stop
is 0.002419 mm; live noise error is 0.026795 mm, offset error 0.000490 mm,
weave peak-to-peak 2.003337 mm and minimum clearance 3.058852 mm. Arc loss has
one restart; crater dropout has none; all controlled faults finish arc-off
and at observed rest.

The actual MuJoCo diagnostic now completes all phases and checked stow at
361.05 simulation seconds: full 40 mm bead, mean leg 4.987256 mm, no gap or
restart, and maximum transverse plant-tip error 0.011513 mm over 410 arc-on
samples. Optical acquisition release and reset epoch checks pass. This proves
the one-seam repair, not the production ten-seam cover. The injected-parking
regression, current deterministic retry, actual-cell fault scenarios and
remaining milestone gates are pending.

The 20 mm/2-degree injected-parking regression passes on both backends with
all 12 coarse/fine touch episodes and a complete first weld. Deterministic
arm-root seam-frame error is 0.002588 mm and plant-tip error 0.002565 mm;
MuJoCo errors are 0.001746 mm and 0.026925 mm respectively. The independent
plant comparisons retain their existing thresholds. The coordinate repair
also preserves untracked registered welding.

### P5 latest-main integration blocker (2026-10-11)

Local main 0650f8ee4b022c46ab28a0daca336db8a082f0b5 is merged in
398e8ee419d67f2a8e2decd0c87ff298b3a73568. Its clearance refactors replace
the old body arrays with CollisionDescription, move motion bounds to
KinematicsKit and select native broadphase from a measured pair threshold.
The affected native collision library builds successfully. The two welding
GPU fixtures are migrated in c3e70167afd0b0bc8b14c9e7e9379c7d45a1138b;
the complete rendered-depth suite passes with unchanged clearance and fault
outcomes, wire-feed witness and 0.002419 mm centre-stop overshoot.

The app compiler then fails in an unrelated machine-tending payload fixture:
`app/tests/src/app/ProjectSourceTests.hx:3290:21: E1007: Unknown instance method
"collisionkit.CollisionDescription.iterator"`. checkTendingPayloadCarriers
still iterates cellCollisionBodies as an array and reads each item's link;
main now returns CollisionDescription. The unchanged fixture originates in
81f5563f7f. Under the user's explicit rule for unrelated main build failures,
stop here rather than modify the tending fixture. The failing log is
`app/build/p5-current-clearance-app-compile.log`.

The full production ten-seam tracking mission, current deterministic retry,
actual-cell fault matrix and final milestone suites remain pending. P5 is
not complete and main has not been advanced to the welding branch.
