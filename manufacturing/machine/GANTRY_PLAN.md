# Gantries plan

**Goal.** Gantries become first-class machines, not only "the CNC router". This covers three kinds, each
building on the one before:

1. **Cartesian pick-and-place gantry.** X, Y and Z, a dual-drive Y, and a tool that always points
   down. It runs the same missions as the arm, at the speeds its motors allow, and homes against
   switches the way a real machine does.
2. **Process gantry with a rotary head.** It adds C (spin about Z) and A (tilt) axes, so a torch or
   gripper can be oriented. Processes say which parts of the tool orientation they need, and the
   planner leaves the rest free.
3. **Arm on a gantry or track.** A 6R arm rides on gantry or track axes. The track joints are
   external axes that the planner moves cheaply and coordinates with the arm.

The machines are built from parts as the router and CoreXY plotter are. Their limits come from their
drives, and nothing is written twice. See [TRANSMISSION_PLAN.md](TRANSMISSION_PLAN.md) for the drive
model this builds on.

Branch `gantries`, worktree `/home/joao/dev/materia-worktrees/gantries`. It is based on local main
`712019dbc`:
- transmissions X1–X9 complete, with X9's full-suite gate passed;
- the robot welder W0–W3 and the first part of W4: torch tools, `weld` steps, `WeldingPlanRunner`,
  `ArmClearance`;
- transmissions X10 (belt reductions and loops between shafts, its gate passed) and the X9e review
  fixes;
- the RobotKit restructuring plan, `robot/RESTRUCTURE_PLAN.md`.

The merge commit says it was not built or tested after the merge.

The survey below was taken at `aaa2b911a` (X7 T1). X7–X9 renamed `Drive`→`Transmission`, split the
motor and driver, put the drive-derived limits into the compiled `RobotModel`, and removed
saved-data compatibility.

## What exists (survey 2026-10-03, at aaa2b911a)

**Machines.**
- `CncRouter` (`machinekit/examples/cnc-router/CncRouter.hx`) is already a gantry.
  - Joints `x`, `y` and `z` are prismatic, in mm.
  - Dual Y: one screw and motor per side, both coupled to the single `y` joint. The right Y block is
    attached rigidly to the gantry.
  - Belts option, overtravel from the rail room, motors as actuators. Speed and acceleration come
    only from `RobotModel.coupledLimits` (`slide()` passes `velocity: null`).
- `CoreXyPlotter` (`machinekit/examples/corexy/`) uses two-leader couplings. It is not on the Start
  page.
- Both duplicate the same private builder helpers: `place`, `attach`, `hang`, `slide` (overtravel
  from rail room), `connect` (world-aligned `to-<child>`/`attach-<child>` connectors), `zeroPose`,
  `orient`, `driveScrew`, `mountNut`, `turnWithBelt`, `beltX`, `beltY`.
  - Router: `CncRouter.hx:637-837`. CoreXY: `CoreXyPlotter.hx:247-330`.
- `materia.machine.assembly.LinearAxis`: a screw axis with round rods or a profile rail, built along +Z
  with the motor at the origin. It has no `addMotor` and no example uses it.
  - Only the motionkit test path uses it: `MachineKitRobotCompiler.compileAssemblyAxes`,
    `compileLinearAxis` and `compileXYZGantry`.
  - That compiler builds its own `"xyz-gantry"` `RobotModel` from three `LinearAxis`, a second model
    path beside the app's `AssemblySimulationBridge`.

**Robots and missions.**
- Any `MachineAssembly` becomes the scene's single implicit robot (`app/src/AssemblyRobotBuilder.hx`).
- `MissionPlayer` builds `new Manipulator(model, model.links[0].id, tcp)` from the root to the tool
  contact, so nothing there requires an arm.
- Pick/place keeps the home orientation (`HandlingPlanRunner.hx:89-101`), so a fixed-orientation XYZ
  gantry can probably run it today. This has not been tried.

**IK.**
- materia-kinematics already has partial tasks:
  - `FrameTask(…, positionAxes = AXIS_X|AXIS_Y|AXIS_Z, orientation:FrameOrientation)`, with
    `FrameOrientation {Full; Axis(x,y,z); Free}`.
  - All solvers size by `rowCount()`, so they handle the reduced rows.
  - Tested in `KinematicsKitTests.testMaskedPositionAndAxisTasks`.
- RobotKit never uses them:
  - `KinematicGroup.toolTask` (`robotkit/haxe/robotkit/manipulation/KinematicGroup.hx:448-455`) and
    `solveWithBase` (419-441) always build all axes plus `Full`.
  - `IkOptions` has no orientation field.
- MotionKit's `OrientationPolicy {Fixed; Interpolated; Cone; FreeAboutTool}` only relaxes the
  after-the-fact task-space check (`ProgramCompiler.orientationError`, ~812-831).
  - IK still gets the full slerped pose, and `solveDifferential` gets the full angular twist.
  - `ManipulatorKinematics.solveDifferential` with n ≤ 6 silently takes a least-squares step
    (`:167`).

**External axes.**
- `KinematicGroup(…, externalAxes, externalWeight)` exists, as do `ExternalAxesParameterization`,
  `RedundancyResolver` and `DofDampingTask`.
  - MotionKit `testCoordinatedExternalAxes` covers a rail under a 6R arm plus a turntable, building
    the `KinematicGroup` by hand.
- `Manipulator` passes no external axes, so a 6R arm on one track joint counts 7 arm joints.
  `KinematicGroup:151` then builds a wrong swivel through the track joint.
- The plan runners (`HandlingPlanRunner`, `SurfacePlanRunner`, `ToolpathPlanRunner`, and on
  mobile-welder `WeldingPlanRunner`) accept only a `Manipulator`.

**Limits.**
- All plan runners take `group.limitsOf(j).velocity`, falling back to 2.0 (10.0 in `ToolpathPlanRunner`),
  and one scalar acceleration (`MissionPlayer.ARM_ACCELERATION = 2.0`).
- `RobotModel.coupledLimits(id, ?steady)` is used only by `RobotRuntimeCompiler` and
  `CncProgramPlayer`.
- The result: missions plan above what the runtime enforces, and a router-like gantry would be
  planned at 2 m/s.

**CNC route.**
- It is XYZ only throughout:
  - cnckit rejects A/B/C words (`CncInterpreter.hx:57-66`).
  - `Point3`/`PathGeometry` carry no tool axis.
  - `MachineBinding` and `AxisKinematics` require three axes. `AxisKinematics` rejects rotation
    (`:52-53`, `:105-106`).
  - `CncProgramPlayer` requires exactly three prismatic axes.
  - SceneArtifact `machining.axes` must have three entries.
- camkit is 2.5D.

**Homing and switches.** There are none.
- `MotionSystem.home()` moves to authored coordinates.
- No switch part, sensor kind, runtime "referenced" state, RKD6 input message, or `Board` input read.
- The simulated end stop is the MuJoCo joint limit, at the soft limit plus overtravel.
- Hooks a switch can use:
  - host-side thresholding as `EncoderReading` does;
  - a `SimulationStepObserver` publishing a digital external sensor frame, as `tool_contact` and
    `EndEffectorVacuumFeedback` do;
  - `Simulation.setJointSlip` for unknown power-up offsets;
  - `EncoderMonitor.reset` and `StepperSlip.reset`, which already say "as homing does".

**Dual-drive skew.**
- RKD6 and the device have a `DUAL_DRIVE_SKEW` fault, but skew groups form only between actuators
  with the same `actuator_joint` (`device_virtual/src/lib.rs:143-155`).
- The host sends each motor's own shaft joint (`DeviceBinding.hx:85-101`), so the router's two Y
  motors do **not** form a skew group.
- `DeviceLayout.forActuators` sets no `skew_bound`.

**Tools.**
- `EndEffector.mount(instance, connector)` is generic.
- `EndEffectorPlate` needs a `RobotFlange`, and the arm's `ArmTool` interface takes a `RobotFlange`
  and returns six ready joint values.
- On `mobile-welder` (not merged, W4 uncommitted):
  - torch tools (`robotTools` kind `torch`) and `weld` mission steps;
  - `WeldingPlanRunner`, which treats the last three joints as the wrist (`:156-161`) and solves
    full 6-D poses;
  - `ArmClearance`, which is generic over any `KinematicGroup`.

**Related in-flight work.**
- **X7** (Codex, worktree `x7-transmissions`):
  - T2 renames `Drive`→`Transmission`, `addDrive`→`addTransmission`, `DriveRecord`→`TransmissionRecord`,
    and adds `Sense` and a wire `ScrewSupport`.
  - T3–T5 derive stiffness, backlash and allowances, delete `LeadScrewTransmission`, and add
    provenance.
- **X8** splits motor, driver, supply and controller: `addMotor(id, joint, motor, driver, margin,
  ?gearbox)`, with microsteps in the actuator.
- **Machine tending** (worktree `machine-tending`):
  - MT1 adds ball screws and HGR rails.
  - MT3 moves `ArmTool` into `machinekit.robotics` and adds `CobotArm`.
  - MT6 adds scene `controllers` (several robots from one assembly).

## What is missing

1. Missions plan with arm defaults instead of the drives' limits.
2. IK and path planning can't leave part of the orientation free. A 4- or 5-axis machine can't
   follow a full 6-D pose.
3. External axes are not derived, the 7-joint swivel misfires on arm + track, and the runners can't
   take a `KinematicGroup`.
4. There is no reusable gantry assembly. The axis builder helpers are copied between machines.
5. There is no homing, no switches, no referenced state, and no dual-drive squaring. The router's
   dual Y isn't skew-guarded on the device.
6. There are no rotary heads, no gantry tool flange, and no tool interface that isn't arm-shaped.
7. There are no examples of any of the three kinds.

## Decisions

**G-D1. The process states its tool freedom; the robot does not.**
- A step or path says which orientation it needs:
  - **pick**: tool Z down, spin free unless the part's yaw matters;
  - **weld**: torch axis along the work and travel angles, spin free;
  - **CNC**: tool axis fixed.
- Freedom maps to one materia-kinematics `FrameOrientation` plus position mask per IK call.
- A robot that can't provide some freedom simply fails IK for poses that need it, with a clear
  diagnostic: "tool axis unreachable: machine has no tilt axis".
- **Rejected:** per-robot "orientation capability" flags. They duplicate what the kinematics
  already know.

**G-D2. One mapping from path policy to IK task, in one place.**
- MotionKit's `OrientationPolicy` gains `Free` (position only). The others map as follows:
  - `Fixed`/`Interpolated` → `Full`;
  - `FreeAboutTool` → `Axis(tool Z)`;
  - `Cone(axis, half)` → `Axis` with `orientationTolerance = half`.
- The mapping is used by `solvePose`, `solvePath` and `solveDifferential` (reduced twist rows),
  and by the task-space check, so IK and check can never disagree.

**G-D3. Planning limits come from the drives everywhere.**
- One helper, `PlanningLimits.of(model, jointIds, ?steady)`, built on `RobotModel.coupledLimits`,
  gives per-joint velocity, acceleration and jerk. It is used by `CncProgramPlayer`, every plan
  runner and `MissionPlayer`.
- Joints whose drives give no acceleration (revolute arm joints today) fall back to their own
  `maxAcceleration`, then to the runner's stated default, which is reported as assumed.
- **Rejected:** keeping scalar `maxAcceleration` arguments on the runners.

**G-D4. External axes are derived from the assembly.**
- The arm is the include that owns the `RobotFlange` member on the root-to-tool path. Joints on
  that path outside it are external.
- `Manipulator` derives this, so swivel detection counts only arm joints.
- The scene never lists external axes.

**G-D5. A gantry ends in a standard tool flange.**
- The Z carriage carries the same `RobotFlange` part (ISO 9409-1 pattern) as the arm, so every end
  effector (`EndEffectorPlate`, suction, gripper, torch) fits both.
- The arm-specific parts of `ArmTool` (`ready()` with six values) stay with the arm. Gantry tools
  use the generic interface MT3 introduces in `machinekit.robotics`; if MT3 hasn't landed, put the
  shared interface there yourself and note it for MT3.
- **Rejected:** a gantry-specific tool mount.

**G-D6. A gantry is one `MachineAssembly` built from shared axis-builder pieces; machines differ
only in their frame and spec.**
- `materia.machine.gantry.Gantry` is built from a `GantrySpec`:
  - travel per axis, and the drive per axis: screw, belt or rack-and-pinion;
  - single or dual Y;
  - rail profile, motor, and head: none, C, or C+A;
  - beam and frame size.
- The router and the CoreXY plotter keep their own frames but use the same builder.
- Their baseline numbers must not move when they migrate.

**G-D7. Dual-drive axes are guarded and squared per axis, not per motor shaft.**
- A skew group is the set of actuators whose shafts follow the same leader joint.
- The skew bound is derived from a stated racking tolerance on the gantry spec: default 0.5 mm,
  marked assumed until X7 T5 provenance can carry it.
- Squaring homes each side against its own switch.

**G-D8. Switches are parts; homing is a motion program; "referenced" is runtime state.**
- `LimitSwitch`/`HomeSwitch` parts (mechanical micro-switch, inductive proximity) mount on the
  machine. Each declares:
  - the joint it watches;
  - a trip point (from where the trigger and target meet in the geometry, not typed in);
  - a side;
  - hysteresis;
  - repeatability;
  - a `Signal` port.
- The simulation reports trips from joint positions.
- An unreferenced axis accepts only jog and homing moves.
- `MotionSystem.home()` runs the homing cycle when the machine has switches, and keeps the current
  software home when it doesn't.
- The board input that reads a switch is deployment data, like encoder wiring (X8 keeps the
  controller out of the model).

**G-D9. CNC stays three-axis.**
- Rotary heads are for missions and process paths (welding, picking).
- **Rejected for now:** 4/5-axis G-code (A/B/C words), tool-axis toolpaths and 5-axis CAM. That is
  a separate CAM project ("Later").

**G-D10. One robot per assembly until MT6.**
- A gantry with an arm on it is one robot with one controller.
- A scene that has both `machining` and `mission` is rejected at validation. Today they would drive
  the same robot from two players.
- Cells with several independent robots wait for MT6 `controllers`.

## Coordination with the RobotKit restructuring (R0–R6)

`robot/RESTRUCTURE_PLAN.md` was planned on 2026-10-03, to start after X9e, which is now on main.
It moves and renames code this plan touches. Rules:

- **Placement (R2).** New robot *kinds* are a `RobotProfile`, never a new `RobotModel` field.
  - G3's derived external axes belong in the `Manipulator(…)` profile once R2 has landed. Until
    then, derive them in `Manipulator`, in one function that R2 can move as is.
  - Switches (G10) are physical sensors, so they belong on the model, as encoders are.
  - "Referenced" (G11) is runtime state, so it belongs in the runtime.
- **Process code (R3).** `SurfacePlanRunner`, `ToolpathPlanRunner`, `WeldPlan`/`WeldRunner`/`WeldSeam`
  and `SimulatedWelder` move to ProcessKit. Keep G1's and G15's changes to them small and
  self-contained, so they merge across that move. If R3 has landed, edit them in ProcessKit.
- **Packages (R5).**
  - Generic gantry mechanisms go in RobotKit core or autonomy: `HomingCycle` in MotionKit,
    `PlanningLimits` in motionkit-robot.
  - Simulation-only pieces (`SwitchReading`'s simulated trips) go where `robotkit-sim` will be.
  - Nothing new may make RobotKit core depend on SimKit or VisionKit.
- **Device protocol (R0).**
  - G8 and G13 change RKD. If R0's renaming is in flight, do G13 after it lands, and use the new
    naming and versioning scheme.
  - G8's grouping fix is small; do it under the current names if R0 hasn't started.
- **Merging.** Restructuring phases arrive through local main (G4). Their moves are mechanical
  commits, so merge them as soon as they land rather than letting the branch drift.


### Phase A — planning (no machinekit assembly changes; can start now)

**G0. Baseline.**
- Run the full suite on this branch's merged base `712019dbc` in this worktree. Record the numbers
  this plan must hold, or must explain when they move:
  - router plate times (screw and belt) and belt deviation;
  - the CoreXY summary;
  - robot-arm pick/place mission time;
  - mobile-base numbers;
  - MotionKit redundancy tests.
- Put them in the Progress section.

**G1. Planning limits from the drives** (G-D3).
- X9a (in this branch's base) already writes `coupledLimits` into the compiled `RobotModel` joint
  limits, keeps missing limits as `Null`, and makes the mission planner and jogging use them. Start
  from that. What is left: per-joint acceleration and jerk instead of one scalar, `PlanCheck` in
  missions, and `SteadyLoads`. Drop anything X9 already did.
- Add `PlanningLimits` (motionkit-robot, next to `PlanCheck`) and replace the scalar-acceleration
  arguments of `HandlingPlanRunner.create`, `SurfacePlanRunner.create` and
  `ToolpathPlanRunner.create` with it.
- `MissionPlayer` passes the model's coupled limits with `SteadyLoads` and attaches `PlanCheck` as
  `CncProgramPlayer` does.
- `CncProgramPlayer.planningModel` uses the same helper.
- Tests:
  - a router-like XYZ model through `HandlingPlanRunner` plans at the coupled speed, not 2 m/s, and
    the runtime accepts every segment;
  - arm mission numbers either hold or are recorded with the reason (the arm got servo + gearbox
    drives in X6).

**G2. Tool freedom through IK and planning** (G-D1, G-D2).
- **RobotKit:**
  - `IkOptions` gains `positionAxes` and `orientation:FrameOrientation`, with a fluent setter.
  - `KinematicGroup.toolTask` and `solveWithBase` pass them through.
  - `tcpJacobian`-based differential paths drop the free rows.
- **MotionKit:**
  - add `OrientationPolicy.Free`;
  - add the mapping helper;
  - `PathRequest` carries each sample's policy;
  - `KinematicsSolver.solvePose` and `solveDifferential` take an optional freedom;
  - `ManipulatorKinematics` builds reduced rows instead of a silent least-squares fit for n < 6;
  - when a requested freedom is impossible, it fails with the residual named;
  - `ProgramCompiler.checkTaskSpace` uses the same mapping.
- Pick/place passes `Axis(tool Z)` plus all position axes. The home orientation stays the
  preference, not a hard row.
- Tests:
  - XYZ+C test model follows a `FreeAboutTool` path whose interpolated spin it could not follow,
    with zero orientation error about the free axis;
  - XYZ model rejects a tilted `Fixed` target with the new diagnostic;
  - 6R arm results for `Fixed`/`Interpolated` are bit-identical to G0 (redundancy suite, robot-arm
    mission);
  - materia-kinematics masked-task tests extended to `KinematicGroup`.

**G3. External axes derived** (G-D4).
- `Manipulator` derives external joints from the include that owns the flange. The bridge must
  carry each joint's include path; check what `AssemblySimulationBridge` already keeps.
- The swivel default counts arm joints only.
- The plan runners accept a `KinematicGroup` (a `Manipulator` is one).
- `IkOptions.posture` keeps working with externals.
- Tests:
  - a 6R arm on one prismatic track built by assembly gets no swivel, `ExternalAxesParameterization`,
    and the external damping;
  - `testCoordinatedExternalAxes` passes with the group built by derivation instead of by hand;
  - a plain arm and the mobile base are unchanged.

### Phase B — the gantry assembly (needs X7 T2 committed)

**G4. Keep up with main.**
- X7–X9 are already in the base (main `4b952231f`).
- At step boundaries, merge local `main` when it gains work this plan uses:
  - X10, belt reductions and loops between shafts, from `x7-transmissions`. It matters for belt
    axes in G5–G7.
  - Machine-tending MT1–MT3: ball screws, HGR rails, `CobotArm`, the shared tool interface.
  - The rest of the welder's W4–W6.
- Never merge those branches directly: only what has reached `main`.

**G5. Shared axis builder** (G-D6).
- Extract the duplicated helpers from `CncRouter` and `CoreXyPlotter` into
  `materia.machine.assembly.AxisBuilder`, or a base class if that reads better:
  - `place`, `attach`, `hang`, `connect`, `zeroPose`, `orient`, and `slide` with rail-room
    overtravel;
  - `driveScrew`/`mountNut` (screw, nut member, `supportScrew`, `addMotor`);
  - `turnWithBelt`, and a generic two-pulley belt axis replacing `beltX`/`beltY`;
  - rack-and-pinion (`RackAndPinion` exists as a transmission source; it needs a `Rack` member and a
    pinion on the motor).
- The router and CoreXY use the builder. Every router and CoreXY number is unchanged, and the
  MachineKit smoke output is identical apart from ordering.
- Decide what happens to `LinearAxis`: rebuild it on the builder, or keep it as the test fixture
  for `compileAssemblyAxes` until G9. Record the decision.

**G6. `Gantry` assembly** (G-D5, G-D6).
- `materia.machine.gantry.Gantry` + `GantrySpec`:
  - frame (posts + beams from `TSlotExtrusion`, or a table-mounted variant);
  - dual-side Y by default;
  - X carriage on the beam, Z slide;
  - `RobotFlange` at the bottom of Z, exposed as connector `toolFlange`;
  - drive per axis (screw / belt / rack-and-pinion);
  - optional head slot (G13).
- `racking` tolerance and the stated fields are marked assumed.
- `GantryChecks` in the MachineKit smoke cover:
  - FK of the flange at the eight travel corners;
  - no OCCT interference at the ends of travel;
  - ratios per drive kind;
  - derived axis speeds and accelerations, printed;
  - BOM;
  - one dual-Y spec with two motors on one joint.

**G7. Gantry picker example** (kind 1).
- `machinekit/examples/gantry-picker/`: a ~1.5 × 1.0 × 0.5 m belt-driven gantry (rack-and-pinion Y
  optional) with a suction tool on the flange. It moves boxes from an infeed table to a pallet
  pattern using the existing pick/place mission and scene objects.
- Scene validation rejects `machining` plus `mission` (G-D10). Validation now allows both when
  they name distinct controller owners (`SceneArtifact`).
- Start-page entry. MachineKit smoke `GantryPickerChecks`.
- `ProjectSourceTests.checkGantryPicker`, mirroring `checkRobotArm`:
  - every box lands within 2 mm / 2° of its slot;
  - planned speeds ≤ coupled limits;
  - `PlanCheck` reports no stall;
  - no collisions;
  - allocation budget;
  - cycle time recorded.

**G8. Dual-drive skew on the device** (G-D7).
- `DeviceLayout` groups actuators whose shafts follow the same leader joint and sets `skew_bound`
  from the spec's racking tolerance in steps.
- The RKD6 grouping uses the leader (decide whether the host sends the leader as `actuator_joint`
  with a composed ratio, or the protocol gains a group field, and bump the protocol if needed).
- Tests:
  - the virtual device with `miss_next_steps` on one router Y motor faults `DUAL_DRIVE_SKEW` within
    the bound;
  - the X axis (single motor) never groups;
  - the Nucleo firmware is compile-checked with `cargo check --offline`.

**G9. One gantry model path.**
- X9a already compiles `compileLinearAxisModel`/`compileXYZGantry` through the axis's
  `MachineAssembly` and `compileAssemblyAxes`. Start from that.
- Retire `MachineKitRobotCompiler.compileXYZGantry` and `compileAssemblyAxes`.
- MotionKit tests that used them build a small `Gantry` (or `LinearAxis` on the builder) and go
  through `AssemblySimulationBridge`, as the app does.
- Numbers that move (the old model had no couplings or drives) are recorded with the reason.
- Keep `tools/humanoid` `MixedScene` working.

### Phase C — homing and switches (G-D8)

**G10. Switch parts and simulated readings.**
- `materia.machine.motion.LimitSwitch` (roller micro-switch) and `ProximitySwitch` (inductive M8/M12)
  parts with BOM lines and a `Signal` port. Generic catalog entries are marked assumed.
- `MachineAssembly.addSwitch(id, joint, part, trigger, side)`: the trip position is derived from
  where the trigger member meets the switch along the joint.
- Saved as `AssemblySwitch` in the materia-project format (optional, written only when present).
- Bridge to `RobotModel.switches`. A host-side `SwitchReading` with hysteresis and repeatability
  (deterministic seed) is published each tick as a digital external sensor frame (pattern:
  `tool_contact`).
- `Gantry` places home switches at the negative end of each axis, one per Y side, plus limit
  switches inside the overtravel.
- Checks: trip points lie strictly between the soft limit and the end stop.

**G11. Referenced state and the homing cycle.**
- **Runtime:**
  - per-joint "referenced" state;
  - an unreferenced joint accepts only jog/homing segments; plans are rejected with a named error;
  - a limit-switch trip faults like an observed overtravel.
- **Simulation:** a power-up offset per axis via `setJointSlip` (stated in the scene for tests,
  zero by default), so the machine wakes up not knowing where it is.
- **MotionKit `HomingCycle`:** per axis, seek at the drive-derived seek speed, back off, re-approach
  slowly, latch the trip position, set the offset, and mark the axis referenced. Order: Z first,
  then X/Y.
- `MotionSystem.home()` runs it when switches exist. `EncoderMonitor.reset` and `StepperSlip.reset`
  are called at the latch.
- The router and the gantry home before their program or mission.
- Tests:
  - with random power-up offsets, the homed position equals the true zero within the switch
    repeatability;
  - a program before homing is refused;
  - router plate times unchanged apart from the homing time, which is reported separately.

**G12. Dual-drive squaring.**
- Each Y side has its own switch. During homing the two Y motors run on the same command until the
  first side trips. Then that side holds and the other continues (per-motor offsets through the
  motor followers' slip) until it trips, and both latch.
- Test: a 1 mm racking offset at power-up is removed to within repeatability, and the skew fault
  never fires during squaring. The skew bound is relaxed only for the squaring move, and explicitly.

**G13. Switches and homing on the device.**
- RKD6 gains input channels. `State6` carries input bits, and the device latches the step count at
  a switch edge (capture, for repeatability). A `home` command or a homing segment flag; pick one
  and record it.
- The `Board` trait gains input reads. The virtual board simulates switches from its step counts.
- The deployment layout maps switch ids to board inputs (aligned with X8: controller wiring is
  deployment data).
- Bump the protocol and regenerate with
  `python3 -B -m tools.wire generate --config robotkit/wire6.json`.
- Tests:
  - router homes through the virtual device;
  - Nucleo `cargo check --offline`;
  - pin assignment written down for the bench but not verified (no hardware).

### Phase D — rotary heads and the process gantry

**G14. Rotary heads.**
- `materia.machine.gantry.RotaryHead` assemblies:
  - `CHead` (spin about Z);
  - `CaHead` (spin plus tilt, fork or knuckle layout).
- Each is driven by a servo + gearbox (X6 drives) or a stepper + belt reduction, ending in a
  `RobotFlange`. `GantrySpec.head` selects one.
- Checks: FK, joint limits from cable wrap and hard stops, derived speeds, and the tool flange
  offset.
- Picker variant with a C head turning boxes to their pallet yaw. The pick step states yaw as
  needed (G-D1).

**G15. Gantry welder example** (kind 2).
- The welding stack is on main: torch tools, `weld` steps and `WeldingPlanRunner`. W4–W6 (whole
  weldment, weave and multipass, real I/O) are being finished by another session. Use what is on
  main, and pick up more via G4 when it lands.
- `machinekit/examples/gantry-welder/`: a `CaHead` gantry with the welding torch on the flange,
  welding the robot-welder weldment (plate T-joint + tube frame) on a table.
- `WeldingPlanRunner`:
  - derive the wrist from the rotary joints nearest the tool instead of "last three joints";
  - pass the weld's freedom (torch axis, spin free).
- `ProjectSourceTests.checkGantryWelder`:
  - every seam welded;
  - leg size within the robot-welder tolerance;
  - torch work and travel angles within the process window;
  - no collisions (ArmClearance on the gantry group);
  - cycle time recorded.

### Phase E — arm on a gantry or track (kind 3)

**G16. Linear track.**
- `materia.machine.gantry.LinearTrack`: a floor track with rack-and-pinion drive, a carriage plate with a
  `RobotFlange`-style arm mount, and cable chain room. It is built on the axis builder.
- Arm include on the carriage. External axes are derived (G3).
- Checks: FK, ends of travel clear, derived track speed.

**G17. Track arm example.**
- `machinekit/examples/track-arm/`: `RobotArm` (or `CobotArm` if MT3 has landed) on a ~3 m track
  that picks from one end of a long table and places at the other (positioning mode: the track
  moves, the arm works).
- Coordinated mode: a straight `FollowPath` longer than twice the arm's reach (a weld if Phase D
  has landed, otherwise a dispensing path with `SurfacePlanRunner`).
- `ProjectSourceTests.checkTrackArm`:
  - path error within tolerance;
  - the track carries most of the travel;
  - arm joints stay within a stated posture margin;
  - no swivel or IK-branch flips.

**G18. Inverted arm on an overhead gantry.**
- Variant of G17: the arm hangs from a `Gantry` Z carriage (or directly from the X carriage), with
  three external axes.
- Same checks, plus reach over a full table area. Do this last; skip it if time runs out.

## Order

**Updated 2026-10-03:**
- The branch is based on main with X7–X9 and the welder merged, so every phase can go ahead now.
- G4 is just keeping up with main.
- Saved data follows X9's policy: one schema version per format, no migration or compatibility code.

```
G0 → G1 → G2 → G3 ─────────────────────────────┐
                 G0 → G5 → G6 → G7 → G8 → G9
                                  G6 → G14 → G15
            (main gains X10 / MT1–MT3 / W4–W6) → G4 at the next step boundary
                                    G6 → G10 → G11 → G12 → G13
                              G3 + G6 → G16 → G17 → G18
```

- Phase D's gantry welder uses the welding stack already on main. Whole-weldment features come with
  W4–W6 through G4. If they haven't landed by the end, weld the seams main supports and report
  the rest.

## Later

- 4/5-axis CNC: A/B/C words, tool-axis IR, 5-axis CAM.
- CoreXY on the device (one motor per joint today).
- Gantry racking dynamics: a flexible beam, not a rigid right block.
- Several robots per cell (MT6).
- Encoder index homing on hardware.

## Progress

| Step | State | Commits |
|------|-------|---------|
| G0 | done; full gate passed | `a8349cdea`, `29b9da11b` |
| G1 | done | `e0b50b5ec` |
| G2 | Complete; full gate passed | `c73877872`, `566ad9ec4` |
| G3 | Complete; full gate passed | `d9d6de8f7` |
| G4 | R0–R6/W4/W5 gates passed; X9e implemented, final gate stopped at user request | `05271b08d`, `bd2ccec83`, `0ec408c0d`; `c75e5d1a3`; source boundaries `bce647683`, `af673c4f4`, `757127cf0`, `b25366059` |
| G5 | complete; full gate passed | `13e993340`; shared axis builder and physical rack regression |
| G6 | complete; validated by the G12 build checkpoint and the Phase C gate | `d11e4dacb` |
| G7 | complete; picker validated by the G12 checkpoint and the Phase C gate | `11e9bc82b` |
| G8 | complete; validated with G13's device work and the Phase C gate | `823de3191`, `6ac44c34e` |
| G9 | complete; validated by the Phase C gate | `cd7853a82` |
| G10 | complete; validated by the G12 checkpoint and the Phase C gate | see progress notes |
| G11 | complete; homing validated by the G12 checkpoint and the Phase C gate | see progress notes |
| G12 | implemented; requested compiler/runtime/picker/homing checkpoint passed | see progress notes |
| G13 | complete; restructure and Phase C gate passed | `38f15b995`, `ad5211f04`, `acb1ab460`; see progress notes |
| G14 | complete; Phase D build/runtime gate passed | `7822171b5`, `58075ec63`; see progress notes |
| G15 | complete; four-run/ten-seam MuJoCo mission and Phase D gate passed | see progress notes |
| G16 | complete; focused FK, solid/runtime clearance, drive and ownership checks passed | see progress notes |
| G17 | complete | Two-station handling, 2.6 m FollowPath and CAD fillet pass; full Phase E gate passes. |
| G18 | complete | Inverted XYZ gantry arm, full-table reach, handling and coordinated MuJoCo acceptance pass; full app integration passes. Full RobotKit Haxe gate also passes after fixture-path and observation-race fixes. |

### G0 — merged-base baseline (2026-10-04)

**Gate:** `/home/joao/dev/materia-cache/claude-scratch/gantries-suite.sh g0-final`
passed all twelve kit suites, CadKit, MachineKit, the app build and the full
project-source suite. The summary is `gantries-suite-g0-final.txt`; logs are
`g-s-*.log` beside it. The initial branch HEAD was `35a0fe879`, based on
`712019dbc`; `a8349cdea` adds test-fixture reuse only, with no machine or planner
behavior change. OCCT was prebuilt 8.0.1 from the specified cache directory.

The G0 target was corrected from the old survey commit `aaa2b911a` to the
merged base `712019dbc`, as required by the handoff. These are the numbers
subsequent steps must preserve or explain when they move.

| Suite | Baseline result |
|-------|-----------------|
| KinematicsKit | 210 assertions |
| RobotKit | 4935 world assertions, including the excavator scenarios |
| MotionKit | 9865 assertions, including redundancy and coordinated external axes |
| ToolpathKit | 2921 scenario assertions |
| CadBridge | 157 assertions |
| CncKit | 317 assertions |
| StockKit | 100673 assertions, 17494 reference rays |
| CamKit | 12308 assertions |
| ProcessKit | 52 welder assertions, 23 core assertions |
| ProjectKit | 131 assertions |
| HumanKit, AnimKit, CadKit, MachineKit | exit 0 |
| App build and full project-source suite | exit 0 |

**Router motor plate:** same controller, feeds and stock.

| Figure | Screw | Belt |
|--------|-------|------|
| Machining time | 220.2 s | 201.6 s |
| Planned Y/X/Z speed | 22.3 / 25 / 25 mm/s | 500 / 500 / 25 mm/s |
| Planned Y/X/Z acceleration | 5.21 / 5.37 / 5.65 m/s² | 12.35 / 14.17 / 5.65 m/s² |
| Free Y/X/Z speed | 22.3 / 34.6 / 43.7 mm/s | 873.1 / 873.1 / 43.7 mm/s |
| Free Y/X/Z acceleration | 5.4 / 5.58 / 6.12 m/s² | 12.79 / 15.08 / 6.12 m/s² |
| Checked / flagged plans | 126 / 0 | 126 / 57 |
| Stepper stalls / accuracy findings | 0 / 0 | 0 / 64 |
| Worst torque / predicted deviation | 56.7% / 0.05 mm | 56.5% / 1.76 mm |
| Ticks of rapid-label cutting | 0 | 6 |

Both removed 9914.9 mm³ from 9996.5 mm³ planned material, with 63.5 mm³
leftover and 0.6 mm³ gouge. The old 1.89/1.90 mm belt-deviation figures in
transmission milestone notes are not this merged branch's baseline. Screw
router assembly: 33 definitions, 61 occurrences, 32 BOM lines and 36.9 kg.

**CoreXY:** 17 definitions, 38 occurrences, 17 BOM lines, 4.6 kg, pulley radius
6.366 mm; motors 204.1 rad/s, axes 649.6 mm/s, free accelerations 71.5 / 34 m/s²
(the app reports X as 71.549 m/s²). MotionKit steady-load accelerations are
57.409 / 27.415 m/s²; the square takes 79 ticks, with motors at most
96.2 / 131.9 rad/s. Worst predicted belt deviation at planned limits: 0.133 mm.

**Arm:** 32 definitions, 38 occurrences, 20.3 kg above the base flange and
150.1 kg total. Suction contact (35, -524, 444) mm points down; ready-pose tool
(35, -524, 563) mm. MuJoCo mission cumulative completions: pick 5.8 s, place
12.0 s, pick 17.2 s, place 23.5 s.

**Mobile:** both deterministic and MuJoCo base checks travel 400 mm in 1 s,
turn 0.5 rad and report 400 mm odometry. MuJoCo mission cumulative completions:
goTo 9.6 s, pick 15.1 s, goTo 25.2 s, place 30.6 s, pick 36.1 s, goTo 47.8 s,
place 53.2 s, goTo 61.0 s. Obstacle round: cruise 0.4 m/s, slowest 0 m/s,
closest approach 416 mm, one replan, completed at 65 s.

**Other baselines:** Cartesian blend times: exact stop 2.523507353 s,
0.5 mm 2.543744738 s, 2 mm 2.456784326 s. Robot welder: 36 definitions,
42 occurrences, 41 BOM lines, 315.2 kg; normal seam run 20.2 s, restart run
21.6 s on both backends. CNC controls held at line 6, restarted at line 30,
and restarted at line 243 with tool 2.

**Baseline preparation decision:** session hold/replacement/jog/path sweeps
repeatedly compiled identical CAD gantries. Test support now lazily compiles
one unchanging blueprint per test instance, while each trial still creates
fresh runtime, simulation, endpoint and motion-system state. Both original
and reused-fixture full MotionKit runs passed 9865 assertions with identical
CoreXY and Cartesian blend figures. No sweep points or assertions were
removed; commit `a8349cdea` keeps this preparation separate from features.
An interrupted initial MotionKit run and a shell-driver parse error were
superseded by the complete clean gate. Original logs are preserved in
`gantries-g0-original-logs/`; temporary test-name logging was removed. No
haxeon issue or pre-existing test failure was found.

### G1 — drive-derived planning limits (2026-10-04)

**Gate:** `gantries-suite.sh g1-complete` passes all twelve kit suites, CadKit,
MachineKit, the app build and the full project-source suite. Focused PlanCheck
tests pass 3261 assertions; full MotionKit passes 13059, an increase of 3194
regression assertions over G0. RobotKit remains at 4935 assertions.

`PlanningLimits` snapshots coupled speed and acceleration in group order with
shared steady-load assumptions, per-joint jerk, validation limits and a physical
`PlanCheck`. Handling, surface, toolpath and welding runners use it; mission
factories and the CNC planning model share the helper. Missing speed is an error
naming the joint. Missing acceleration uses a reported assumed default without
rewriting the physical model; unstated jerk is likewise reported as assumed.
The compiler retains these assumptions when forked for a worker.

The three-screw XYZ handling regression plans at 25/12.5/20 mm/s with per-joint
jerk caps of 2/4/6, accepts every segment in the native runtime, observes no
speed beyond its drive cap and reports no stepper stalls. Its model materializes
coupled limits before runtime compilation, matching the assembly bridge.

**Numbers:** all G0 machine, CNC, CoreXY, arm, mobile and welder results hold.
In particular, arm mission completions remain 5.8/12.0/17.2/23.5 s; welder
normal/restart runs remain 20.2/21.6 s on both backends; CNC screw/belt machining
remains 220.2/201.6 s and predicted deviation 0.05/1.76 mm. No machine or mission
baseline number changed intentionally.

**Fixture decisions and interrupted gates:** the synthetic wall-finishing arm
had no velocity, so its former implicit 2 rad/s runner assumption is now explicit
in the fixture. The synthetic excavator likewise states its former 10 rad/s
assumption. These are test assumptions, not new physical drive ratings. The new
screw fixture also supplies unbounded shaft travel rather than the default
zero-width bounds. The first gate's app and the second gate's MachineKit run
ended on SIGTERM (143), without a source exception. Their logs are preserved in
`gantries-g1-first-gate-logs/` and `gantries-g1-second-gate-logs/`; the journal did
not identify the sender. The complete gate ran with signal tracing, passed in
full and received no SIGTERM. No haxeon issue was found.

The pre-R0 MotionKit native libraries and G0 reference binary are preserved in
scratch for G2 comparisons. Local main now contains restructuring R0; G4 takes
that committed work at the next boundary.

### G4 — R0/R1 source integration complete (2026-10-04)

Take the committed R0/R1 changes from local main's merge commits `7db70f2cf`
and `bce647683`, using their first-parent source diffs. R0 extracts planner-free
trajectory core, separates protocol naming/versioning and injects runtime
endpoints; R1 publishes bounded endpoint capabilities and execution-plan
contracts. The surface-patch reaching-IK fix is included. G0 fixture reuse and
G1 shared limits are preserved.

**Integration decision:** a whole-main merge also brought unrelated UI changes
that require newer Skribidi APIs, and four dependency pin updates. Retaining the
pins made the app build fail on missing Skribidi functions. To honor the
handoff's explicit prohibition on pin changes and preserve future merge behavior,
G4 integrates the R0/R1 source commits from main without taking unrelated UI
changes or adding main ancestry. The existing UI and submodule revisions remain
unchanged; no other sessions' uncommitted files or feature branches were used.
This is a deliberate adjustment to G4's whole-main merge workflow.

The app runtime target list adds `trajectory_core` while retaining the existing
CadKit target required by the pinned build layout. TransportInterop retains its
explicit byte-count arguments required by the pinned NativeKit FFI.

A clean RobotKit rebuild exposed a pinned-haxeon enum membership issue:
`Array<JointTargetMode>.contains(Servo)` and `Type.enumEq` returned false for
`Position,Velocity,Effort,Servo`, before mutation of a defensive copy. Native
capability values were correct. `RobotCapabilities.accepts` uses an explicit
loop with statically typed enum equality; the original capability regression
passes, with richer failure values. No haxeon source was changed. Focused
RobotKit passes 4946 assertions, 11 more than G0/G1 from R0/R1's new endpoint
and contract tests.

All fourteen suites passed the whole-main integration attempt, but its app
build failed; its stale app run was stopped and is not validation evidence.
The source-only app build passed, followed by the clean `g4-source-complete`
full gate: all fourteen suites, app build and project-source suite exited 0.
The traced gate received no SIGTERM. The configured CadKit uses prebuilt
OCCT 8.0.1. G0 mechanical, planning, cutting and mission numbers remain
unchanged; RobotKit alone adds the eleven R0/R1 assertions noted above.
MotionKit remains at 13059 assertions, including G1 coverage. Submodule pins
and the two unstaged vendor symlinks are unchanged.


### G2 — tool freedom through IK and planning complete (2026-10-04)

`IkOptions` carries the position mask and `FrameOrientation` through ordinary
and moving-base tool tasks. Its immutable orientation preference is a separate
soft task, optimized with the prioritized solver after the hard rows. A frame
task can be marked as a preference without changing its residuals or Jacobian.

`ToolFreedom` is the shared mapping in MotionKit's RobotKit adapter layer;
MotionKit core still has no native kinematics dependency. Free spin holds local
tool Z, `Free` drops orientation, and cones align tool Z with their path-frame
axis and use the aperture as the orientation tolerance. Pose IK, candidate
sampling, differential row projection, redundant lattice/refinement and the
path check use this mapping. `PathRequest` carries aligned sample policies;
`MoveL`/`MoveC` have an optional policy, defaulting to the existing interpolated
full orientation. The existing planar full-orientation blender remains exact;
reduced-task MoveL blends currently follow the existing exact-stop fallback.

Handling moves request tool Z with spin free, preferring home orientation. If
that orientation is feasible, its zero-error solution preserves the original
full solve. Otherwise the prioritized solver improves the soft orientation
within joint bounds without compromising hard rows. Worker solvers retain the
immutable preference. Reduced differential IK checks its hard residuals;
underactuated full tasks no longer silently accept an impossible twist. Failed
numeric IK reports separate position and orientation residuals to the compiler.

Focused tool-freedom coverage passes 281 assertions: a limited-C XYZ machine
follows an otherwise unreachable spinning path, a soft orientation reaches C's
nearest limit, fixed XYZ tilt and angular velocity fail with named residuals,
cones use a path-frame axis, and external-axis lattice/refinement propagates
per-sample freedom. Full 6R and swivel-preserving solves are compared bit for
bit with the pre-G2 algorithms. Redundant searches also retain the soft
orientation preference. A `Fixed` MoveL/MoveC rejects inconsistent endpoint
orientations instead of silently discarding them. The saved G0 executable and current code both
pass the same 193-assertion redundancy suite. RobotKit passes 4955 assertions, including moving-base and copied-preference
checks. The first gate was deliberately stopped after RobotKit to extend soft
orientation preference through redundant lattice/refinement; the new regression
then passed. The `g2-final` core gate passed all fourteen suites, app build and the full
project-source suite (all exit 0): MotionKit 13340, RobotKit 4955. All recorded
G0 physical and mission numbers hold, including the 6R mission at
5.8/12/17.2/23.5 seconds. Review found that path-junction angular comparison
still includes free spin; a regression and projection fix remain before the
final G2 commit. This checkpoint is preparation, not step completion.

Pinned-haxeon workaround: an omitted optional argument on an interface call
produced E1008 (`KinematicsSolver.sampleCandidates` expected four arguments,
got three). Calls through that contract pass an explicit null for the default
full policy. `ModuleCanonicalizer.canonicalInterface` reconstructs method arguments with
name, type and span but drops their optional/default metadata.
`CallResolver.typeDeclaredCallArguments` consequently treats all interface
arguments as required; concrete calls retain their flags. A fresh one-source
project, with the compiler server disabled, reproduces E1008 for an omitted
optional integer argument. No compiler
source or dependency pin was changed.


**G2 junction follow-up:** the core gate is committed as `c73877872`.
A two-line path with continuous translation but differing free-spin rates
exposed an unnecessary exact stop: corner splitting compared the raw angular
rates and produced two plans. Both splitting and in-plan junction validation
now use `ToolFreedom.requiredAngular`, projecting onto the hard task. Full
policies return the original angular array, preserving their comparisons.
The free-spin regression now produces one continuous plan; the full-orientation
control still produces two plans for its genuine angular-rate discontinuity.
Focused coverage passes 283 assertions. The `g2-junction-complete` full gate passed all fourteen suites, app build
and full project-source tests (all exit 0). MotionKit passes 13342 assertions
(+283 G2 coverage), RobotKit 4955 (+9 masked-task/preference coverage).
All recorded G0 mechanical, drive, cutting and mission numbers hold. This
follow-up completes G2. The next G4 boundary will take committed main through
R6 and the whole-weldment W4 work before G3 adopts the package layout.

### G4 — R2–R6 and W4 source integration complete (2026-10-04)

The source boundary is committed local main `af673c4f4`. A three-way squash
integration preserves the earlier decision to import sources without main ancestry.
Unrelated UI changes, CAD build tooling and dependency pins remain at the gantries
versions. Conflicting earlier R0/R1 copies follow main's package layout; G1's
drive-derived planning limits and G2's tool freedom remain in the moved sources.
W4's wrist acceleration uses the minimum planning acceleration of its wrist joints,
instead of reintroducing the old scalar acceleration. Main's tighter welding IK
position tolerance (50 micrometres) is retained for the W4 path-clearance gate.
The existing typed capability comparison and three-argument NativeKit send
workarounds are retained. New interface calls pass explicit null for optional
freedom, matching the pinned compiler workaround documented under G2.
Integration checks found old surface-runner callers and one lost synthetic fixture
velocity cap in conflicting test files; these retain G1's explicit limits. New W4
solver fixtures implement G2's freedom arguments. The app retains the previously
validated aggregate CadKit configuration: the main configuration assumed a CadKit
package migration that this source integration excludes. Configuration confirms
prebuilt OCCT 8.0.1. A missing `haxe.Int64` import in the new weld compilation path
is explicit now. Focused RobotKit passes 4,981 assertions, MotionKit freedom passes
283, ProcessKit passes its 52 welder, 44 planning, 11 schedule and 23 general
assertions, and the app compiles. The package-boundary checker passes. Two early
full runs were deliberately stopped after diagnosed integration failures; they
were not unexplained terminations. The final `g4-r6-final` gate passed all 14 library suites, app build and full
project-source validation; the runner exited zero. RobotKit has 4,981 assertions
(+26 from the R6 integration), MotionKit 13,342 (unchanged), and ProcessKit adds
44 weld-planning and 11 rate-schedule assertions to its existing 52/23 checks.
This step commit imports the source boundary `af673c4f4`; no submodule pin changed.

Arm, router and CoreXY assembly counts/masses/poses are exact matches to the G2
gate. Arm mission, both mobile missions, obstacle navigation, CNC plan checks and
controls match exactly. Screw/belt machining remains 220.2/201.6 seconds, with
unchanged volumes, gouge, rapid-cut ticks, speeds, accelerations and accuracy.
CPU timings and allocation/GC counts vary with execution.

The intentional W4 numerical changes are:
- Welder 36/42/41 definitions/occurrences/BOM lines becomes 38/44/43: neck and
  nozzle are separate collision bodies. Mass stays 315.2 kg.
- Ready wire tip moves from (132, -620, 254) to (132, -584, 330) mm: the cell's
  ready pose lifts the torch clear of the table; the wire direction is unchanged.
- Single-seam normal time is 20.6 s on both backends (was 20.2); restart is
  22.0 s MuJoCo and 22.1 s test backend (was 21.6): W4's revised geometry and
  clearance-safe entry/retreat change the travel. MuJoCo's rounded tip error
  improves from 0.1 to 0 mm; seam length, arc ticks, current, leg measurements,
  overlap, restart count and stray metal remain unchanged.
- The newly tested whole weldment has 10 seams, 680 mm in four runs, with
  386 mm air travel and 176 degrees turning versus 846/290 in discovery order.
  Both backends complete in 106.5 s, runs at 31.3/65.7/85.9/106.5 s, with
  no clearance violation and tip error at most 0.1 mm. This expands the former
  single-seam mission rather than changing its deposition requirements.

Logs are retained in `gantries-g4-r6-final-gate-logs` in the handoff scratch area.
The next implementation step is G3, against the new package/profile layout.

### G3 — assembly ownership and external derivation complete

RobotFlange declares its face as a physical capability. Mechanical definitions
preserve that connector, and flattened occurrences and joints carry their owning
include paths. The bridge emits a physical flange frame with that ownership,
even when fixed parts share a simulated link. KinematicGroup derives externals
when no explicit list is supplied, so Manipulator gets the same derivation.
The nearest marked flange on the tool chain owns the arm; joints in other
includes are external, while child includes of the arm remain arm joints.
Ambiguous ownership or a missing joint scope fails explicitly. Non-assembly
models with no marked flange retain their existing behavior. The RobotModel
codec preserves this metadata, including an empty root include.
Handling, surface, toolpath and welding runners now accept KinematicGroup.
The coordinated workcell fixture derives its rail instead of listing it, with
checks for no swivel, external-axis parameterization and posture preference.
The existing 283 tool-freedom assertions and 196 redundancy assertions pass.
CadBridge passes 172 assertions (+15): a real six-joint arm with base and tool
RobotFlanges sits on a prismatic track below two include levels, while other
flanges sit on the track and root. The nearest tool flange selects the arm, the
track is external, no swivel is fabricated, the parameterization is external,
and posture retains seven coordinates. Frozen descriptions and RobotModel
round trips preserve ownership, including the empty root scope. A flange
referencing an absent connector is rejected.
A one-iteration tracking comparison against the same model with an explicit
empty external list confirms that the derived track receives external damping:
it moves toward the target, but less than the undamped control.

The nested fixture exposed a pre-existing shared-definition compaction bug:
a root occurrence could share a definition first named inside an include,
leaving a child-path definition ID in a local subdefinition. Compaction now
reassigns such retained definitions to deterministic local IDs and updates
their occurrences. It preserves sharing and definition counts. The deeper
assembly regression fails without this correction and passes with it.
Pinned Haxeon requires an explicit class value after the nullable flange
selection; the test uses a typed cast after checking the selection.
The first full gate passed the twelve kit suites, then CadKit's exact nested
versus hand-built flat comparison failed because the expected flat fixture
lacked the new ownership fields. The expected root/member/joint include paths
are now explicit; the full equality assertion remains intact. The focused
CadKit suite passes. That gate was deliberately terminated before completing
MachineKit and application checks; its logs are archived separately.
The `g3-final` full gate passes all fourteen library suites, the application
build (1,745 sources), and the project-source runtime suite, with terminal exit
0. MotionKit passes 13,345 assertions (+3); CadBridge passes 172 (+15).
The 64 MachineKit physical/reachability lines match G4 exactly. All 34 application
physical result lines also match G4 after excluding CPU timing: arm mission
5.8/12/17.2/23.5 s; both whole weldments 106.5 s with no clearance violation;
single welds 20.6 s and restart 22.0/22.1 s; CNC screw/belt 220.2/201.6 s,
unchanged cuts, limits and plan checks; mobile mission 61 s and obstacle 65 s
with 416 mm clearance. No physical baseline changed. Logs are archived in
`gantries-g3-final-gate-logs`; the deliberately stopped first gate has its own
archive. No dependency pins or publication state changed.

### G4 — W5 source integration complete

At the G3 boundary local main is `757127cf0`. Its committed changes since
`af673c4f4` add seam-progress weaving, CAD-derived multipass recipes, interpass
cooling, deposited-bead grounding and clearance, scene schema 16, saved woven
and multipass examples, and smaller restart humps. These support the G15
process gantry. The existing source-only integration decision remains: apply
the committed main delta with a three-way merge, without changing dependency
pins or importing another branch or worktree's uncommitted content.
The sole conflict is weld-runner construction in MissionPlayer. W5 rebuilds
clearance whenever it creates a runner; the resolution retains that behavior
and G1's drive-derived PlanningLimits. G3's KinematicGroup runner signatures
and G2's tool-freedom changes remain present.
The focused ProcessKit suite passes: 55 welder, 44 planning, 16 rate-schedule,
106 weave, 13 pass-sequencing, 12 bead-work, 19 pass-path, and 23 general
assertions. Standalone MotionKit weave passes 738 assertions and MachineKit
welding recipes pass 33. The full-gate helper now includes both standalone
suites in addition to the original fourteen, followed by the application build
and project-source runtime checks. The `g4-w5-final` gate passed all sixteen
suites, the application build and project-source checks, with terminal exit 0.
Logs are archived in `gantries-g4-w5-final-gate-logs` in the handoff scratch directory.
W5 intentionally reduces restart backoff from 10 to 2 mm, uses minimum stable
wire feed for the recovery overlap, and omits its pooling dwell. The gate verifies
21.1 s recovery on both backends, 3 mm overlap, and a 5.4 mm peak instead of
9.4 mm; the ordinary seam remains 20.6 s. Recovery has 1623 arc ticks instead
of 1706 and mean leg 5.0 mm instead of 5.2 mm. Both whole-weldment runs remain
106.5 s. The 64 MachineKit physical/reachability lines match G3 exactly; router,
CoreXY, arm and mobile application physical results retain their baselines.

New quality checks pass on both backends: woven 7 mm target gives
6.9982130667 mm leg in 27.17 s with one strike; three-pass 10 mm target gives
9.9993558074 mm (MuJoCo) and 9.9991930154 mm (deterministic) in 65.55 s with
three strikes. ProjectKit passes 138 assertions, seven more for schema 16.
CPU planning and simulation timings vary and are not physical invariants.

### G5 — shared axis builder complete

G4 W5 is committed as `0ec408c0d`. The shared `AxisBuilder` base now owns
placement, connector attachment, slide/overtravel, screw/nut support, belt
couplings, two-pulley axes and physical rack-and-pinion construction. Router
and CoreXY inherit it; platform-specific mounting plates remain in their
examples. Construction order, identifiers and geometry formulas are preserved.
A new physical rack fixture checks transmission ratio, motor drive, initial
position, endpoint FK and rail overtravel. All ten regression checks pass.

Decision: retain `LinearAxis` as the `compileAssemblyAxes` fixture until G9,
when that compilation route is retired. G5 does not change its behavior.

G5 validation notes: the initial rack regression accessed optional coupling
and actuator arrays directly, causing pinned haxeon E1005. Explicit local
null checks fix the typing. Its first runtime attempt used the mechanical
description, which deliberately excludes compiled actuators; the fixture now
uses `addTo(AssemblyModel)` and the resulting definition, as the existing
motor-drive tests do. The second corrected build compiles all 1011 sources
and passes the smoke suite. No compiler or dependency changes were needed.

The corrected focused MachineKit run passes with terminal exit 0. Its 64
selected physical/reachability lines match G4 W5 exactly, and the CoreXY drive
summary remains 204.1 rad/s motors, 649.6 mm/s axes, 71.5/34 m/s² acceleration.
The required full G5 gate completed with terminal exit 0: all sixteen suites,
application build and project-source runtime pass. Physical results remain at
the G4 W5 baseline: screw/belt machining 220.2/201.6 s, unchanged drive limits
and deviations, both weldment runs 106.5 s, normal/recovery welds 20.6/21.1 s,
7 mm woven fillets 27.17 s and 10 mm three-pass fillets 65.55 s on both backends.
CPU timings vary. Logs are archived in `gantries-g5-final-gate-logs` under the
handoff scratch directory.

Local main advanced to `b25366059` during validation. The next G4 boundary will
integrate its committed X9e source repairs before G6; dependency pins remain
unchanged. Its expected folded-Z backlash change is 0.0505 to 0.051 mm because
both pulley contacts contribute clearance.

### G4 — X9e source integration implemented; full validation deferred

Integrate committed local main `b25366059` (X9e `e5eb445f0`) from the previous
source boundary `757127cf0`. This retains the established source-only decision,
excludes the transmission owner's plan and changes no dependency pins. The
repairs retain requested stopping acceleration through plans, runtime and
recordings, validate elastic networks structurally, project shared-axis
compliance correctly and diagnose editable belt components. Both pulley
contacts now contribute tooth clearance; folded-Z backlash becomes 0.051 mm.

The SessionTests conflict retains G0's immutable blueprint with fresh runtime
per trial and takes X9e's assertions against requested acceleration, removing
the obsolete physical-ceiling helper. Full validation remains required.

The first focused MotionKit run compiled successfully but failed the weak-motor
program with an array bounds error. X9e's new `controlAcceleration` defaults
and count validation used segment count instead of joint count. Correcting
both to the start-state joint count preserves unstated physical caps and
explicit requested caps. Regression checks use two joints and one segment,
verify default size and copy preservation, and reject a one-element cap array.
No compiler or dependency changes are needed.

The corrected focused MotionKit suite passes with terminal exit 0 and 13,375
assertions. Requested stopping caps also have recording round-trip coverage.
The full integration gate is running against this source before G4 completion.

The first full X9e gate passed fifteen suites and the application build, but
MachineKit received SIGTERM (exit 143) after printing the welder chain reach
poses. It reported no assertion failure. The signal source is unproven; the
inspected journal gives no explanation. Logs are preserved under
`gantries-g4-x9e-first-machinekit-terminated`. Application runtime checks are
still running. This attempt cannot establish a passing full gate; validation
must be retried, with signal metadata captured if needed.

The first gate ended with overall exit 1: application runtime also received
SIGTERM (143). Neither terminated process reported an assertion failure. The
complete attempt is archived under `gantries-g4-x9e-first-gate-logs`. The full
retry captures SIGTERM metadata for both processes using strace signal tracing
with syscall tracing disabled. Test source and commands remain unchanged.

The signal-traced retry ended with overall exit 1. Fifteen suites, the
application build and the complete project-source suite passed (exit 0).
Physical router, CoreXY, mobile and welder results match the recorded baseline;
folded-Z backlash has the intended 0.051 mm value. MachineKit alone received
SIGTERM (143). Its trace proves an external current-user sender
(`SI_USER`, uid 1000, pid 2642068), whose executable was not captured before it
exited. This is not evidence of a test assertion failure or kernel OOM. The
complete retry is archived under `gantries-g4-x9e-retry-gate-logs`. A passive
process metadata monitor is active for the next full gate; it records process
identity and parentage without command arguments. G4 completion still requires
a passing full gate.

The third gate passed all sixteen kit suites (including MachineKit) and the
application build. Both application whole-weldment backends passed at 106.5 s
with no clearance violation; their physical summaries match the G5 archive
exactly. Normal welding and recovery also match on both backends. The user then
instructed: "lets stop testing, lets just continue on the gantry plan". The
remaining application checks were stopped deliberately, with terminal exit
143. Logs are archived under `gantries-g4-x9e-third-user-stopped-gate-logs`.
This deliberate stop is separate from the earlier unexplained SIGTERMs.
Implementation proceeds without further test runs under this instruction;
remaining validation is deferred and must not be described as passed.

### G6 — physical gantry assembly implementation

Add `Gantry` and `GantrySpec` on the shared axis builder. The mechanical tree
contains extruded posts and beams, a table-mounted option, two Y guides with one
translational leader, X and downward Z slides, and a physical ISO-style flange
exposed as `toolFlange`. Screw, belt and rack choices construct their real
parts, mounts, drivers and power wiring; dual Y uses two motors on one joint.
Authored spec fields and the 0.5 mm racking tolerance are explicitly assumed.
The rotary head selection is reserved for G14; G6 creates the mounting slot.

Bored pinions retain their bore in recipe reconstruction and use distinct
geometry/BOM identities. Existing zero-bore gear recipes keep their defaults.
Preview export preserves flange ownership and included assembly paths.
Prepared smoke coverage checks all eight travel corners, flange orientation,
part-derived ratios, positive coupled speeds/accelerations, BOM, dual-Y
ownership, shaft seating and OCCT interference between moving bodies. Actual
speeds, accelerations and clearance results remain unverified: no test runs
are made after the user instruction to stop testing.

Mounting plate identity includes its motor and cutout frame, and belt clamp
identity includes band thickness, so preview sharing cannot substitute a
different bore or belt slot. Temporary OCCT allocations are owned through
`Solids.building`, including failed mount-cutout creation. This source has not
yet been compiled or exercised; the printed limit numbers remain pending.

### G7 — Cartesian gantry picker implementation

Add a 1500 × 1000 × 500 mm belt-driven picker with six 70 × 70 × 50 mm
cartons, an infeed and a two-row pallet pattern. Both tables have a stated
200 mm top height, chosen to leave the default gantry Z column above the
cartons during horizontal travel. Table height, carton sizes, layout and
materials are authored assumptions; their clearance has not been measured.
The mission has six pick/place pairs, uses the existing handling runner and
vacuum sensor, and ends after placing the sixth carton.

Extract the existing arm suction assembly into library `SuctionTool`. The arm
wrapper constructs the same parts and mates through this class; the picker
shares the catalog parts without depending on another example's source.
Register the project in the Start page, example build script, MachineKit source
roots/smoke and the application project-source checks (`PROJECT_SOURCE_ONLY=gantry`).
Scene artifact validation now rejects simultaneous machining and mission data.

The prepared application check uses the real mission and MuJoCo, verifies
three controllable coordinates, six final placements within 2 mm / 2°,
coupled speed/acceleration ceilings, sampled plan speeds and PlanCheck stalls,
robot contacts, and an assumed 200 KB budget per ordinary execution tick.
Intended compliant cup contacts allow 4 mm penetration on object contacts;
other contacts exceeding 0.5 mm fail. It prints the actual cycle time and
allocation rate when run. These results, the low-rank IK path, and source
compilation remain unverified because the user stopped testing. No measured
cycle time or passing clearance result is claimed.

### G8 — leader-based device grouping in progress

RKD6 already groups actuators by `actuator_joint`. Resolve one-leader chains
on the host and send the independent leader with the fully composed signed
ratio and joint-coordinate zero. Wiring direction changes the ratio only. A multiple-input coupling
(such as a CoreXY shaft) keeps its original shaft coordinate, so the native
compiler still evaluates the coupling sum and cannot form a false skew group.
No protocol field or version change is required for this mapping decision.

The existing step generator converts actual pulse counts through steps per
actuator unit and the signed actuator ratio before comparing skew in leader
units. Preserve that existing convention: a stated 0.5 mm racking tolerance
is transmitted as 0.0005 m, rather than raw steps. The assembly stores this
optional metadata at wire field 8 without changing existing field IDs; the
bridge converts it to SI and the robot codec/coupled limits retain it. Automatic
layouts apply the bound only to multiple single-leader drives. Multi-input
transmissions cannot request RKD6 skew monitoring.

Correct composition follows `actuator = ratio * (joint - offset)` and
`follower = couplingRatio * leader + couplingOffset`: each chain step changes
the zero to `(offset - couplingOffset) / couplingRatio`. RKD6's pulse comparison
has no per-channel zero field, so guarded pairs with different composed zeros
are rejected explicitly. G12/G13 must extend this when independent homing
introduces distinct side references.

Prepared Haxe checks cover signed dual-Y grouping, lone-axis bounds, codec
retention and transmission zeros. A native router-shaped five-joint fixture
includes both Y shafts and a separate X shaft, checks normal motion and X
missed-pulse isolation, then injects 1000 missed Y pulses against the assumed
0.5 mm bound (800 microsteps on a 2 mm lead at 16 microsteps). These checks have
not been run. Native follower coefficients are authored consistently with
the physical couplings, as required by the device compiler.

Firmware review: Nucleo remains a stub board with no pulse counter/GPIO step
implementation; its fault enum supports skew but the board does not yet run
the step generator. Hardware integration belongs to G13. Firmware compile,
runtime timing and hardware fault proof remain deferred; no build or test
was run after the user's stop-testing instruction.


### G9 — one physical gantry compilation path

Retire the public `compileXYZGantry` and `compileAssemblyAxes` APIs. All
MotionKit/ToolpathKit XYZ callers and humanoid MixedScene now construct the
actual `Gantry` and call `compileGantry`, which passes its saved mechanical
assembly, actuator metadata and component mass/inertia through
`AssemblySimulationBridge`. There is no post-bridge drive attachment for a
gantry. The old private drive attachment remains limited to the existing
single `LinearAxis` adapter; its fixture and API are retained.

The logical motion view orders X, Y and Z first while retaining all motor
shafts and passive belt idlers. It maps each leader's one-input follower chain
and caps job speeds/accelerations by the model's coupled drive limits. Job
ceilings do not overwrite motor ratings. Fixture dimensions are preserved;
their old three-Tr10-axis mechanism is replaced with the authored GantrySpec
defaults (belt X/Y, screw Z, dual Y). Existing single-axis IDs are retained.
Gantry encoder/slip checks use the real `x` leader.

Update mechanical assertions for downward Z, physical flange zero, authored
leader IDs and the extra idler/dual-drive topology. The Toolpath physical
fixture still checks upstream hull conversion independently of motion mapping.
MixedScene sends targets for all joints, derives shaft/idler targets through
couplings, derives trace dimensions from the compiled topology, and bounds
its sinusoidal amplitude by the physical rate/acceleration. Its G1 bed/base
collision setup remains in place.

Changed speed, acceleration, stall, cycle and trace numbers cannot be measured
while testing is stopped. Compilation, MixedScene execution and all migrated
fixture results remain deferred; source review does not prove those outcomes.
No build or test was run for G9.


### G10 — switch model and readings in progress

Add immutable `JointSwitch` metadata to RobotModel with monitored joint,
physical frame, home/limit role, increasing/decreasing trip side, SI trip
coordinate, hysteresis, bounded repeatability and deterministic seed. The
robot codec writes optional `switches` only when present and validates joint,
frame, duplicate ID and integer references. Models without switches retain
their existing encoded shape; no robot schema version bump is required for
this optional metadata.

`SwitchReading` uses a seeded closing-position variation per approach and a
separate opening threshold. It changes the variation only after leaving the
full uncertainty band, avoiding random stationary chatter. It records edge
coordinates and closing-edge count for later homing. `joint_switch` is an
external digital sensor kind, validated like tool contact. The simulation
adapter implements the existing step observer contract and publishes each
reading against its authored sensor mount using an explicit actual-position
reader and clock. It has not yet been installed into application simulation.

Remaining G10 work: physical roller/inductive switch parts and BOM/provenance,
optional AssemblySwitch wire metadata with flatten/freeze/codec support,
geometry-derived MachineAssembly.addSwitch, bridge lowering, physical Gantry
home/limit placement and observer installation. No compilation or test runs
have been made; this is preparatory implementation, not a completed G10.


### G10 — physical switch parts and assembly records

Add recipe/catalog-backed `LimitSwitch` and `ProximitySwitch` components and
register both in MachineKitComponents. The roller part has a housing, lever,
roller, mount holes, a pretravel-adjusted trip connector and Signal port. The
inductive M8/M12 parts expose mount, sensing face, sensing-gap trip connector,
Signal and power ports. Housing, gap, hysteresis and repeatability values are
authored generic assumptions; catalog metadata marks them Unverified and
GenericApproximation with no verified fields or vendor rating claims. Their
designations generate ordinary component BOM lines. Physical threading and
vendor-specific mounting certification are not claimed for these envelopes.

Add optional AssemblySwitch wire field 14 at the root and 11 in nested
subdefinitions. Frozen switch fields retain the same wire IDs. Flattening
resolves both switch and trigger connector endpoints, prefixes switch/joint
IDs and keeps trip coordinates unchanged under nested placement. The assembly
codec validates endpoints, roles, sides, finite thresholds and duplicate IDs.
CadKit AssemblyModel can retain these records. The simulation bridge creates
a frame on the actual switch part's collapsed rigid link, subtracts the saved
joint placement from the trip coordinate, converts distances to SI and creates
the JointSwitch plus external digital Sensor together.

These are preparatory changes. MachineAssembly geometry-derived addSwitch,
its include/rebuild/export paths, Gantry placement and application observer
installation remain pending. No builds or tests were run; recipe geometry,
wire compatibility and bridge lowering remain unverified at runtime.


### G10 — geometry-derived MachineAssembly switch bindings

Implement `MachineAssembly.addSwitch(id, joint, part, trigger, side)` with
optional role and deterministic seed. Registration requires a SwitchPart,
a fixed switch relative to the monitored prismatic joint, and a trigger
carried by that joint. Project connector separation onto the normalized
world joint direction to derive trip travel. Reject a trigger path that
misses the trip connector; reject a trip/repeatability band touching either
the soft limit or physical end stop. The part supplies hysteresis and
repeatability rather than independent copied constants.

Refresh these values when describing/exporting the current assembly so
part or connector edits change the derived trip. Copy, include, saved
rebuild, included-module reconstruction and export retain switch records
and scope their IDs and member references. Canonical sorting includes
switches. The flattener also resolves concrete member paths in builder side
records below reusable nested definitions, while retaining exposed-connector
resolution for ordinary nested endpoints. `check()` reports switch geometry
errors with the `assembly.switch-geometry` diagnostic.

Gantry switch mounting/trigger parts, placement and simulation observer
installation remain pending. No builds or tests ran; the geometry projection,
round-trip paths and end-stop checks are unverified at runtime.


### G10 — gantry home and limit switch placement

Place generic M8 inductive home switches on X/Z and independently on each
Y side when dual Y is selected. Each track also has negative/positive limit
switches. Steel trigger plates attach to the moving carriage/beam foot and
extend 3 mm beyond its longitudinal edges; their transverse extension carries
the sensing track outboard of the carriage. Fixed mounting blocks connect
each sensor's rear mount to the actual supporting beam/frame/column. Supports
at frame ends stop at the frame face rather than extending into carriage
travel. All these mounts and triggers are stated geometric design assumptions.

Home sensing planes sit one quarter of the derived guide overtravel beyond
the negative soft limit; limit sensing planes sit three quarters beyond each
soft limit. These are placement fractions, not copied trip coordinates:
MachineAssembly derives each trip again from the sensor gap connector and
trigger edge. Registration checks the repeatability band fits before the end
stop. Opposite Y home switches have distinct IDs and deterministic seeds.
Single Y omits the right-side track.

No GPIO assignments or verified electrical operation are claimed. Mounted
sensor retention, actual corner clearances, sensor trip outcomes and geometry
compilation remain unverified. Simulation observer installation and G10 checks
remain pending; no build or test was run.


### G10 — simulation switch observations installed

Carry detached immutable JointSwitch definitions in the runtime blueprint.
Compiler diagnostics require a unique switch ID, known monitored joint/frame
and the matching mounted external `joint_switch` sensor. The simulation adapter
now binds against compiled identity and sensor mounts rather than a mutable
RobotModel. Simulation validates these bindings before creating its native
robot and installs the adapter as a tick observer for ordinary simulation.
Observers are removed with Simulation disposal.

The source reader takes `runtime.snapshot().q` after each physics tick.
Native `SimulationRobot.sample` reads `source.position` from the SimKit latest
joint snapshot; `SimulationRobot.apply` adds configured joint slip to positional
targets. Thus the adapter observes resulting physics positions instead of
reconstructing requested coordinates. It publishes fresh zero-or-one digital
frames with the simulation source clock and each authored sensor mount.

Virtual-device simulations do not synthesize host switch inputs from device
feedback: G13 must supply input reads and edge capture from its device/board
path. Switch referencing, fault enforcement, power-up offsets and homing remain
G11/G12 work. G10 source implementation now includes parts, assembly records,
geometry-derived trips, bridge lowering, Gantry placement and ordinary simulation
publication. All compilation, geometry, codec round trips, end-stop checks and
simulation outcomes remain unverified because tests/builds are stopped.


G10 source review also found an existing native-slot limit applied to all
RobotModel sensors. Count only native sensor kinds for RK_MAX_SENSORS: external
switch/tool frames do not occupy that eight-slot native array. Blueprint native
lowering already filters external kinds, so this aligns compiler validation
with the actual boundary. The dual-Y gantry's twelve switch frames can coexist
with native defaults and tool feedback without changing the native ABI. This
correction has not been compiled or tested.


### G11 — joint reference state in progress

Add JointReferenceState for a compiled runtime: home-switch joints start
unreferenced, while joints without home switches retain their existing
reference convention. Every home switch on a joint must latch; one Y side
cannot establish the whole dual-drive reference. The first authored home
is the leader zero reference, and other side offsets remain separate for
G12 squaring rather than being averaged. A named RK_JOINT_UNREFERENCED error
identifies an ordinary-motion admission failure.

A physical latch records nominal trip minus observed counter coordinate.
Logical position/target conversion uses this established zero. Reference
status and coordinate offsets propagate through complete follower chains
and multiple-input coupling sums. Power-cycle invalidation removes all
home-derived references; individual-joint invalidation clears its home
latches and dependent readiness.

This is the state foundation only. Runtime/native admission, controlled
jog/homing classification, limit-switch faults, calibration application,
seek/backoff/slowlatch HomingCycle, simulation power-up offsets and automatic
router/picker homing remain G11 work. No tests or builds were run and no
reference enforcement or homing result is claimed yet.


### G11 — sensor-driven HomingCycle foundation

Add HomingAxis, HomingDriver and HomingCycle. HomingAxis takes real drive
velocity/acceleration, coordinate travel/overtravel, authored home switches
and fixed sampling interval. Seek speed is capped by one quarter of drive
speed and half the braking-distance speed before the end stop. Latch speed
is capped by seek speed and a quarter of repeatability per tick; release
travel clears hysteresis and both sides of the repeatability band. With
zero authored repeatability, latch requires an edge capture; the numerical
return-position tolerance uses an explicit 1 µm floor when no positive
repeatability is available.

The cycle orders Z before X/Y (including qualified axis IDs), starts only
at rest, seeks to the first switch, stops under acceleration control, backs
off until every switch is released with margin, stops, approaches slowly,
captures every home edge, stops, establishes references, then returns to
the authored home. Initially active switches start with backoff. Stops
must finish before reversing or applying coordinate zeros. Return uses
an observation after calibration, so the raw-to-logical coordinate change
cannot be mistaken for excessive travel. Missing signals, excessive
travel/time, late sampling without edge capture and invalid observations
fault and request a controlled stop. Cancellation stops the current axis.

HomingDriver is the explicit execution boundary: observation, homing-classified
velocity/stop/return commands, and latch that establishes runtime zeros and
resets encoder/slip monitors. Its runtime implementation is still pending.
The state machine is not yet connected to MotionSystem.home(), runtime
admission or application startup. No homing result is claimed and no tests
or builds have been run.


### G11 — native reference admission foundation

Add native per-joint reference requirements/latches and C APIs to configure,
latch and query them. Readiness propagates through every coupling leader,
including chains and multi-input followers. Configuration/latch changes require
an empty mailbox, no trajectory/stop ramp, observed rest and no nonzero active
velocity target. Joints without a configured requirement retain existing
behavior. Native ordinary position/servo/effort targets, unclassified segment
batches and ordinary plans reject unreferenced coordinates with
RK_ERROR_UNREFERENCED; velocity targets remain available for controlled jog.

Add exclusive RK_PLAN_JOG/RK_PLAN_HOMING purpose flags. They may coexist with
jerk-unchecked metadata but cannot coexist with each other or carry timed
process events. They retain existing polynomial, coupling and drive-limit
validation. Plan submission performs the reference admission check under the
queue lock before any sequence or queue mutation. Runtime API version becomes
25; there is no native struct-layout change in this stage.

This remains foundational: generated FFI bindings must be regenerated for API
25 and the new functions/constants; Haxe runtime must configure requirements
from compiled homes, apply latch/calibration and identify jog/homing plans.
Homing travel into overtravel, native coordinate-zero application and
limit-switch fault enforcement also remain pending. Thus existing application
machines do not yet configure this native gate automatically. No build/test
ran; native admission behavior is unverified at runtime.


### G11 — execution purposes and generated bindings

Native admission foundation: `0fb59f54d`. Regenerate runtime FFI bindings from
its API 25 header using the existing portable ABI source generator. Add
immutable Program/Jog/Homing purpose metadata to ExecutionPlanSubmission,
preserve it in copies and array factories, and reject process events on jog
or homing submissions. RobotRuntime maps purpose to the native plan flags.
MotionSystem tags initial, deferred and smoothly replaced jog trajectories;
TrajectoryStream carries the tag through every submitted chunk. Ordinary
programs retain Program as the default. Purpose belongs to each trajectory,
so a later ordinary move cannot inherit the jog admission category.

This is source integration only. No tests or project builds ran. Runtime
reference configuration, calibration, homing-driver execution, overtravel and
limit enforcement remain pending; G11 remains in progress.


### G11 — configure native reference requirements on runtime creation

Execution-purpose integration: `b75c926e3`. RuntimeEndpoint now exposes native
reference requirement configuration. RobotRuntime creates its per-machine
JointReferenceState and configures each directly home-monitored joint before
returning the runtime to its caller. Coupled follower readiness remains native
fixed-point propagation, without redundant follower requirements. A failed
initialization closes the endpoint instead of leaving its handle owned by an
unconstructed runtime. Models with no home switches retain their existing
reference convention.

Machines with authored homes now reject ordinary plans and positional targets
until real homing establishes references. No synthetic startup latch is added.
The runtime latch/calibration and HomingDriver connection still need work, so
router/picker startup remains incomplete. No tests or builds ran; this source
change and its effects on application startup are unverified.


### G11 — validate homing polynomials through authored overtravel

Reference configuration: `e7a3e94fa`. The native polynomial admission check
widens position bounds by each joint's authored overtravel only for plans
explicitly flagged RK_PLAN_HOMING. Jog, ordinary plans and legacy segment
batches keep soft-limit bounds. Velocity/acceleration claims and continuity
checks retain their existing limits; observed stop/fault bounds are unchanged.
Missing versioned overtravel means zero, and nonfinite widened endpoints are
rejected before admission.

This is one part of homing execution. Straight velocity-target homing and its
stop ramp still use the existing soft-limit handling, and must be integrated
with purpose-aware control before the homing driver can use them. Coordinate
calibration and application home startup remain pending. No tests or builds
ran; no homing travel or stopping behavior is claimed as verified.


### G11 — preserve homing bounds when a queued path stops

Homing polynomial admission: `a2724349e`. Native trajectory knots now retain
plan flags, including end markers. When a path stop falls back to a straight
ramp, it captures the interrupted chunk's homing purpose before clearing the
queue. Braking room and emitted ramp targets then use the same authored
overtravel bounds as that homing plan. Ordinary interrupted chunks retain
soft limits, even when a later queued chunk has another purpose. Existing
acceleration-duration and limit-hit fault handling remain in place.

Direct velocity targets have no homing-purpose transport yet and retain soft
bounds. Native coordinate calibration, latch, driver and startup integration
remain pending. No tests or builds ran; stopping behavior is unverified.


### G11 — carry closing-edge captures in switch sensor frames

Purpose-aware queued stop ramps: `950cfb8a6`. SwitchReading now retains its
latest closing edge separately from the latest edge, which may be a release.
Simulation publishes digital state, capture-valid bit, closing-edge position
and closing-edge count in immutable joint_switch SensorFrames. Their existing
sequence/timestamp/source-clock metadata remains available to the homing
observation driver. JointSwitchFrame validates and decodes that payload;
legacy one-value digital frames remain supported without an edge capture.
Capture positions use the source joint coordinate and require the eventual
counter/calibration transformation in the driver. This is simulated capture
metadata, not proof of firmware input capture (G13 remains pending).

Homing observation freshness and edge-count advancement must still be enforced
by the runtime driver. No tests or builds ran; runtime behavior is unverified.


### G11 — enforce homing observation freshness and edge identity

Switch capture transport: `90e7c8e72`. Homing observations now require source
timestamps/clocks, and each home signal carries its sequence plus optional
closing-edge count. Reject missing/duplicate signals, nonpositive sequences,
invalid capture identity and clock changes. HomingCycle requires position and
switch observations to advance on each control update; switch timestamps must
share the position clock, never lie in its future, and stay within one authored
sampling period. Freshness rejection requests the existing controlled stop.

At slow-approach entry, record closing-edge counts. A captured latch must have
a larger count; a count reset or an old seek capture faults. Digital-only
sources retain the existing sampled-position repeatability budget. Post-latch
coordinate rereads may share the same physics sample and are not a new control
update. Actual driver construction and counter transformations remain pending.
No tests or builds ran; no freshness or homing behavior is runtime-verified.


### G11 — preserve simulation source-clock identity

Freshness enforcement: `da46ecf94`. Native ordinary simulation samples use
simulation time (simulation_robot.cpp), while RuntimeRobotAdapter previously
labeled every position snapshot "unspecified". RobotRuntime now retains an
explicit source clock supplied at creation; the adapter carries it into its
transport-independent snapshot. Ordinary Simulation runtimes declare
"robotkit.simulation", matching their switch sensor frames. Virtual-device and
other existing factories retain "unspecified" until their actual source domain
is explicitly configured; no device clock conversion is inferred.

This fixes the source-clock mismatch needed by the homing freshness checks.
The concrete observation/motion driver and calibration remain pending. No
tests or builds ran; the source integration remains unverified at runtime.


### G11 — concrete runtime homing observations

Source-clock propagation: `4b92c3784`. RuntimeHomingObserver reads joint state
and switches from one Robot snapshot. It resolves each authored home sensor by
ID and mounted frame, decodes digital/captured payloads, and forwards sequence,
timestamp, clock and edge-count metadata to HomingCycle. Reject unknown joints,
missing/wrong mounts, duplicate/null frames, malformed payloads and runtime
safety faults. Legacy digital frames explicitly carry no captured-edge count.

An explicit coordinate-translation callback converts both observed positions
and captured edges; velocity is unchanged because this boundary supports only
coordinate translation. The eventual calibration driver must supply counter
coordinates before latch and logical coordinates after it. This observer is a
concrete read path; command execution, native calibration and MotionSystem
startup wiring are still pending. No tests or builds ran.


### G11 — native limit-switch fault enforcement

Runtime observation path: `cd8995640`. Add native limit-input reporting per
joint, RK_FAULT_LIMIT_SWITCH and API 26 generated bindings. An active input
clears pending commands and invokes the same native fault/stop path used by
observed overtravel. Safety reset is rejected while any reported input remains
active. Runtime external switch publication aggregates all authored limit
signals on the same joint under its publication mutex before reporting native
state, so releasing one switch cannot clear another active input. Home signals
do not use this path. RuntimeRobotAdapter exposes the named limit_switch fault.

The existing simulation switch observer now reaches this native path through
its frame publications. Releasing inputs permits an explicit reset but does
not automatically clear the latched fault. Device input reporting remains G13
work. No tests or project builds ran; only FFI source generation was performed.
Calibration, homing commands and application startup remain pending.


### G11 — native coordinate translation at the endpoint boundary

Limit fault enforcement: `fc03334aa`. Add native atomic coordinate calibration
for owner-driven endpoints: logical position = endpoint position + per-joint
zero. Require an empty mailbox/trajectory, no stop ramp, observed rest and
positional held targets; reject safety faults, nonfinite rebases and zeros
inconsistent with every coupling's linear terms. Rebase observed/commanded
positions, held targets and controller references together under owner, queue
and state locks. Plan coefficients and limits stay in logical coordinates.
Before endpoint apply, translate positional outputs back into endpoint
coordinates; translate sampled observations into logical coordinates before
limit/following-error checks. Reset loses coordinate zeros and home latches.

This C++ operation is not yet exposed through C/Haxe or invoked by the homing
driver. Device-owned polynomial queues explicitly return unsupported pending
G13 transport calibration. Simulation switch sensing must keep reading actual
endpoint coordinates after calibration rather than calibrated logical values;
that wiring remains pending alongside latch and startup integration. No tests
or builds ran; coordinate behavior is unverified.


### G11 — expose calibration and preserve physical switch coordinates

Native translation: `1f3834340`. API 27 adds borrowed-array coordinate
calibration and a snapshot in endpoint coordinates. The latter converts both
positions and held setpoints under the native owner/state locks, keeping a
single coherent coordinate zero. RuntimeEndpoint exposes calibration and
endpoint observation. RobotRuntime.physicalPositions() reads that snapshot;
the simulation switch observer now uses it, so logical calibration cannot
shift physical trip locations or their captured edges. Ordinary robot
snapshots remain logical.

Regenerate FFI bindings from the C header; no manual generated edits. The
actual homing latch transaction, monitor reset and motion driver remain
pending. No tests or project builds ran, and behavior is unverified.


### G11 — atomic calibration and reference admission

Calibration exposure: `2ed56edfa`. API 28 adds calibrate_home: install a full
coupling-consistent coordinate-zero array and latch the explicitly completed
home joints in the same native transaction. Reject unknown, duplicate or
non-required reference indices before any coordinate mutation. Existing
at-rest, mailbox, queue, safety and finite-value checks apply to the whole
operation; failures leave both zeros and admission state unchanged. Empty
reference lists permit intermediate side captures without prematurely admitting
a multi-switch joint. RuntimeEndpoint exposes this operation for the driver.

Regenerate bindings from the header. Haxe reference-state proposals and monitor
reset still need to invoke it. Device queues remain unsupported until G13
calibration transport. No tests or project builds ran.


### G11 — transact runtime home latches from Haxe

Atomic native admission: `f7df755a7`. JointReferenceState now makes detached
candidate copies and exposes a copied full zero array. RobotRuntime.latchHome
applies an actual captured endpoint/counter coordinate to a candidate, invokes
the atomic native calibrate_home operation, then commits Haxe state only on
success. All home signals on the joint must be latched before its reference
index is included. Serialize candidates and reference queries with a mutex.
Expose reference readiness and zero for driver observation conversion.

Simulation.resetRobot synchronizes Haxe invalidation after the native reset
and clears old external frames, preventing reuse of pre-reset switch data or
host-side references. Mechanical switch-reader reset/reseed and monitor reset
at latch still need integration, as do homing commands and startup. No tests
or project builds ran; latch behavior is unverified.


### G11 — reset mechanical switch history and distinguish capture coordinates

Haxe latch transaction: `c23a126da`. Simulation retains each installed switch
observer by robot index and reseeds its SwitchReadings after robot reset.
Closing/release history and captures restart from the authored deterministic
seed; publication sequence remains monotonic for existing sensor consumers.
Native reset also discards old limit-input state; the next physics sample
republishes the restored physical state. Disposal clears observer ownership.

Correct RuntimeHomingObserver's conversion contract: runtime positions are
logical after calibration, while physical switch captures remain in endpoint
coordinates. Use separate mandatory position and edge translation callbacks.
Applying the same translation to both would double-apply the zero to one source.
No driver constructor calls existed to migrate. Homing motion, encoder/slip
monitor resets and application startup remain pending. No tests or builds ran.


### G11 — concrete runtime homing motion driver

Reset/coordinate corrections: `9a0532072`. RuntimeHomingDriver implements
HomingDriver with bounded, explicitly Homing-classified plans. Clone logical
axis mappings with authored physical overtravel bounds for homed coordinates;
retain follower scales/offsets. Seek/backoff/approach choose the endpoint in
the requested direction and use drive-derived speed/acceleration. Generate
coupling-consistent jerk-limited plans through AxisPlanner, anchor them on
runtime held setpoints and submit immutable full polynomial payloads. Native
controlled stop interrupts those paths at a switch observation. Return uses
the authored home coordinate through the same homing admission category.

Latch calls the atomic runtime operation, then a required caller-owned monitor
reset callback. RuntimeHomingObserver supplies logical joint observations and
physical captured edges without double translation. Reject missing physical
mappings or primary coordinates not expressed directly in SI. HomingAxis now
retains physical travel bounds. MotionSystem/home startup and actual monitor
ownership must still connect this driver; simulation power-up offsets and G12
independent side control remain pending. No tests or builds ran.


### G11 — MotionSystem sensor-home lifecycle

Runtime driver: `84de3e407`. MotionSystem derives physical HomingAxes from
compiled home-switch metadata and independent logical-axis mappings, requiring
physical velocity/acceleration and an authored overtravel window. Reject home
switches without a mapped independent axis. configureRuntimeHoming binds the
runtime and a required monitor-reset callback. With home switches, home()
starts HomingCycle and update() advances it; isMoving reports active homing.
Abort cancels via controlled stop (emergency requests remain available).
Reject ordinary immediate/queued motion while the cycle is active. Expose
homingStatus for startup progress. Unswitched robots retain coordinate home.

Application owners still need to configure their monitor callback and home
before program/mission startup; this wiring is not yet present. Hold/resume
semantics during homing, simulation power-up offsets, monitor/slip physical
reset effects and G12 side control remain pending. No tests or builds ran.


### G11 — preserve authored axis placement during homing

MotionSystem integration: `1ec505a7e`. Router MotionAxis mappings use a placement
intercept (native joint position = authored position minus initial placement).
Convert authored home to native joint coordinates when building HomingAxis.
RuntimeHomingDriver retains that intercept: express expanded physical bounds
and every requested physical seek/return coordinate in the mapped axis's
logical coordinates before planning. Continue requiring unit SI scale for the
independent homing joint, while retaining all follower mappings. This avoids
rejecting the router's existing placement convention or returning it to the
wrong native home coordinate.

Router/picker startup and monitor ownership still need wiring. No tests or
builds ran; coordinate mapping and homing remain runtime-unverified.


### G11 — expand switched motion axes through physical followers

Placement mapping correction: `a91b86795`. MotionAxisCouplings expands task
axes through the compiled coupling graph, composing scales and affine offsets
across chains and same-axis multiple terms. Retain authored order/primary
joints; append physical followers and reject contradictory existing mappings
or joint sharing. MotionSystem applies this expansion when home switches exist,
so homing plans include motor followers as well as carriage coordinates.

Reject followers with terms from several independent task axes, or a partially
mapped moving follower: these need coordinated polynomial planning rather than
one independent-axis profile. Existing unswitched planning stays unchanged.
Router startup now has a reusable full-model mapping path, but application
configuration and monitor resets still need wiring. No tests or builds ran.


### G11 — home router machines before machining startup

Follower expansion: `faa6304b1`. CncProgramPlayer now creates a full-machine
homing MotionSystem when the runtime has home switches, using the existing
axis placement and drive caps. Its latch callback invokes StepperSlip.reset
and EncoderMonitor.reset with the calibrated observed joint positions.
Feed waits for the first home sensor frames, starts the physical cycle, and
advances it before any machining program is submitted. After completion,
recompile the initial program from the homed machine pose. Homing errors stop
startup and report a machine-homing failure. Reset recreates the home view and
requires homing again.

Expose homingSeconds separately from existing machining run/motion CPU timing.
Picker mission startup remains pending. Homing after previously accumulated
physical slip, nonzero power-up offsets, collision/clearance and cycle timing
are unverified; no tests or builds ran. G11 is not complete.


### G11 — home switched machines before mission startup

Router startup: `a539f37f2`. MissionPlayer builds a full-machine homing view
from home-monitored independent joints and compiled physical limits. Native
origin zero is the saved assembly pose; clamp the return coordinate to its
soft travel. Configure coupled follower expansion and caller-owned EncoderMonitor
and StepperSlip resets at latch. Feed waits for actual home frames and finishes
the cycle before starting any mission skill, including picker handling.
Report homing failure and duration separately. Reset recreates the homing state;
beforeReset cancels active homing through its controlled-stop path.

Machines without home switches keep their existing mission startup. Power-up
nonzero offsets, previously accumulated slip, independent Y squaring and all
physical/mission timing checks remain pending or unverified. No tests or
builds ran, so G11 is not proven complete.


### G11 — separate simulated counter origin from lost-step slip

Mission startup: `86da82a74`. Simulation endpoints now keep a distinct
power-up counter-origin vector, initialized/reset to zero. Positional commands
convert counter targets to physical coordinates through that origin; sampled
counter positions subtract it. Existing lost-step slip remains a separate
command effect, so observing counters still detects newly lost steps.
Physical sensor snapshots convert counters back through the endpoint's
physical_position contract. Simulation switch readers sense physical trips
but publish closing-edge captures converted into counter coordinates.

No nonzero origins are configured yet: the scene/API setter and startup pose
handling remain pending. This separation enables proper calibration rather
than latching a physical edge as if it were an unknown counter. Native/Haxe
concurrent reset/calibration and nonzero-offset behavior remain unverified.
No tests or builds ran.


### G11 — stopped-world power-up offset API

Counter-origin separation: `75b6b6540`. Add Simulation.setPowerUpOffsets and
its native borrowed-array API. Validate a full finite coupling-consistent SI
vector, unchanged cold/reset origins, no existing lost-step slip, and physical
poses within soft travel before changing the world. Require runtime sequence
zero and a stopped world; virtual-device endpoints return unsupported until
G13. Place one-DOF joints with SimKit's initial-state API and retain those offsets
as counter origins. Replace startup holds with holds at the physical offset
pose, so counters retain their initial readings while the actual machine is
shifted. Attempt to restore prior joint states if a backend placement fails.

Regenerate SimKit FFI sources. Typed scene authoring, coupling propagation from
named axes and reset reapplication remain pending. Existing setJointSlip stays
available for later lost steps; combining unknown startup counter origin with
that later physical fault would hide monitor errors. This refines the plan's
original setJointSlip-only sketch. No tests or builds ran.


### G11 — typed scene power-up offsets

Stopped-world simulation API: `726449a72`. Add optional powerUpOffsets to
machining and mission JSON sections, with typed entries {joint, offset} in SI
units relative to the saved physical pose. Decode field by field; reject
unknown entry fields, nonnumbers, null entries, duplicate names, nonfinite
values and layouts beyond the runtime joint bound. Validate joint references
against the flattened assembly and require home-monitored prismatic axes.
The existing JSON sections carry the optional data without a binary layout
change; absent fields remain absent and retain zero startup offsets.

Application projection into full coupling-consistent vectors and stopped-world
configuration/reset reapplication remain pending. No tests or builds ran;
serialization and semantic validation are source-reviewed only.


### G11 — apply authored power-up offsets and retain them across reset

Typed scene data: `43f1a1dc5`. Preserve machining powerUpOffsets through CncJob
projection. AssemblyRobot selects its machining/mission offsets while creating
the runtime, resolves names through compiled identity and applies the complete
vector before the first sample. PowerUpOffsets resolves independent home axes
and propagates displacements through every coupling term, including chains and
same-/multi-input sums. Do not add affine intercepts to a displacement. Reject
unknown/dependent named axes, missing homes, nonfinite values and unresolved
graphs. Native stopped-world placement performs physical travel checks.

Simulation copies the successful vector and reapplies it after robot reset,
then invalidates host references and resets sensor history. Default absent
scene offsets stay zero. Nonzero startup poses, homing repeatability, reset
geometry and follower placement remain unverified; no tests or builds ran.
G11 source now covers startup offset authoring through application creation,
but full G11/G12 behavior is not proven complete.


### G12 — explicit switch-side drive observation

G11 startup-offset wiring: `e45258fe8`. JointSwitch gains optional driveJoint,
retained by model codec and runtime copies with known-joint validation. Absent
bindings preserve leader observation. SwitchDriveBinding resolves a specified
motor shaft through its single-input coupling chain to the monitored axis,
composing ratios and affine zeros; reject unrelated, cyclic or multi-input
side mappings. Simulation switch preflight resolves the binding before robot
creation. Observe that physical drive and convert shaft position into the
axis SI coordinate before applying the switch trip model. Captured edges are
converted into the same axis's counter coordinate.

Gantry assembly authoring must still identify each side's motor, and the
squaring controller must hold sides independently after their edges. This is
side-observation support, not completed squaring. Skew relaxation, motor zeros
and the 1 mm result remain pending/unverified. No tests or builds ran.

### G12 — author drive bindings through assembly metadata

Core drive observation: `8ab0616c3`. Add optional switch wire field 13
driveJoint to mutable and frozen assembly records. Preserve and namespace it
through copy, flattening, inclusion and export; validate that it names a movable
joint. The simulation bridge forwards the binding to JointSwitch. Gantry home
and limit switches now name their actual screw, driven pulley or pinion shaft,
including distinct YLeft and YRight drives. Source inspection confirms these
IDs match AxisBuilder's authored motor joints. Model encoding also checks the
optional reference before writing it.

This completes assembly wiring for side observation. Independent side holds,
motor reference offsets and explicit squaring-only skew relaxation remain
pending. No tests or builds ran; compilation and physical behavior are
unverified.

### G12 — simulation shaft-hold foundation

Assembly side-drive wiring: `504c84dd2`. Add an internal simulation operation
to hold an actuated, nonpassive shaft at an explicit physical position. While
the leader's positional targets continue, update that follower's slip to keep
the shaft target fixed. Held servo velocity is zero. Releasing retains the
accumulated follower displacement; reset clears all hold flags and slip.
Reject nonpositional commands on held shafts before staging any targets.

This operation is not yet exposed through the C/Haxe boundary or connected to
the homing cycle. The controller must supply a fresh physical shaft position,
release holds on all exit paths, establish independent motor reference offsets
and manage squaring-only skew relaxation. Mechanical coupling behavior remains
unverified. No tests or builds ran.

### G12 — expose simulation holds and stage follower displacement

Native hold foundation: `6b771a626`. Expose set_squaring_hold through the C
API and Simulation.setSquaringHold through Haxe. The C boundary accepts only
active values 0/1; Haxe rejects nonfinite positions. Regenerate canonical FFI
declarations from the header for the four portable ABI targets (source
generation only). Stage hold-induced slip with positional targets and commit
it with accepted pending commands, so discarded staging leaves retained slip
unchanged.

No project build or test ran. Controller wiring, release on exit paths,
independent calibration, squaring-only skew relaxation and physical coupling
behavior remain pending/unverified.

### G12 — simulation side-control adapter

Hold API: `3b9397949`. Add method-only HomingSideControl and a simulation
adapter resolving explicit home-switch drive bindings. Simulation.homingSides
uses the blueprint and runtime retained at the same robot index, preventing
caller-supplied identity mismatches. Hold a shaft at its current physical
snapshot coordinate; repeated holds on the same shaft are idempotent. Release
attempts every held shaft, retains failed releases for retry and reports the
first failure. Successful releases preserve native follower displacement.

HomingCycle and application owners still need to use this capability; reset
reconciliation, independent motor calibration and skew relaxation remain.
No tests or builds ran; the adapter is uncompiled and behavior unverified.

### G12 — connect side holds to slow homing approach

Side adapter: `8ecef17c0`. MotionSystem accepts a HomingSideControl and passes
it into HomingCycle; router and mission players supply their simulation-owned
adapter. Multi-switch axes require distinct explicit drive bindings and a side
controller. Each new slow-approach capture holds its motor while uncaptured
sides continue. Release all holds after the controlled stop before latching;
start/update faults and cancellation attempt release even if stopping fails.

Independent motor calibration and monitor-reset preservation of the resulting
slip remain unresolved; this wiring alone does not prove squaring. Fast seek
still stops the whole axis at its first switch. Skew relaxation and the 1 mm
result remain pending. No tests or builds ran; source remains uncompiled.

### G12 — preserve side alignment and physical slip during monitor rebase

Controller wiring: `4a4026210`. Refine simulation offset storage: alignment
created by a side hold is its own additive squaring_offset, alongside lost-step
slip and the power-up counter origin. Stage alignment transactionally and retain
it on release; reset clears it. Hold compensation subtracts current lost-step
slip, so existing losses do not change the held physical target. Cold power-up
placement refuses an existing alignment offset.

StepperSlip.rebaseAfterHoming clears loss history without writing endpoint
offsets. Retain previously applied offsets as a baseline, then add subsequent
plan losses on top after coupling propagation. Router and mission latch
callbacks use this rebase instead of reset; session reset still clears physical
slip. This also avoids moving an already slipped machine merely to clear its
monitor history.

Independent motor coordinate calibration, skew relaxation and the physical
1 mm squaring result remain pending. No tests or builds ran; all source and
behavior remain unverified.

### G12 — retain independent shaft zeros and bound simulation ownership

Alignment preservation: `a0f8ee79c`. JointReferenceState resolves each home
switch drive and retains that mapping across transactional copies. Expose the
individual shaft translation as ratio times captured axis-coordinate zero;
affine coupling intercepts do not enter translations. Validate finite shaft
zeros before accepting a latch, and expose a mutex-protected runtime accessor.
These zeros are not yet installed in native motor coordinates: native
calibration currently requires coupling-consistent propagated zeros, so that
contract needs an explicit independent-side extension.

Reject simulation shaft holds on virtual-device bindings. Router beforeReset
now aborts active homing so side-release cleanup runs before native reset, as
in mission playback. No tests or builds ran; behavior remains unverified.

### G12 — native independent counter-rebase foundation

Retained side zeros: `f5a752c6c`. Keep the planner/native coordinate-offset
coupling contract intact by rebasing the individual simulation motor counter
origin. Internal calibrate_home_drive computes delta = propagated zero minus
that motor's captured side zero. Require referenced, stationary joints and no
pending commands, trajectory or stop ramp. The endpoint shifts counter_origin
by delta and alignment by minus delta, preserving their sum and physical
targets. Adjust the cached measured logical position by minus delta; commanded
logical targets remain coupled. Preflight finite results before endpoint writes.

The default endpoint rejects this operation; SimulationRobot accepts only
actuated nonpassive shafts with no hold or staged targets. C/Haxe exposure,
controller invocation exactly once per side per latch cycle, atomic multi-side
handling and device support remain pending. No tests or builds ran. This source
foundation does not establish verified independent calibration or squaring.

### G12 — atomic multi-side counter rebasing

Counter-rebase foundation: `61a3a5a08`. Replace the internal single-shaft
operation with a complete batch. Runtime and simulation endpoint reject empty,
null, duplicate, unknown or nonfinite batches before changing state. Validate
every side's readiness, measured result and endpoint origin/alignment results,
then commit all counter origins and cached measurements together. The endpoint
contract explicitly requires all-or-none behavior. Preserve existing stationary,
no-hold/no-staging and physical-target invariants.

Successful side calibration advances the calibration revision, refusing
overflow before mutation. Plan revision admission moves under the owner/queue
locks so a plan prepared before rebasing cannot race the calibration commit.
C/Haxe exposure and once-per-cycle controller invocation remain pending. Other
coordinate-calibration revision paths still need auditing. No tests or builds
ran; atomic behavior and compilation remain unverified.

### G12 — expose atomic motor-counter calibration

Atomic native batch: `3bf133ebb`. Runtime API 29 adds
rk_robot_runtime_calibrate_home_drives with borrowed equal-length joint/zero
arrays. Add matching RuntimeEndpoint and NativeRuntimeEndpoint methods; reject
null, empty or mismatched Haxe arrays before borrowing. The native method
validates all motors and commits the batch while preserving physical targets.

Regenerate runtime and simulation FFI declarations for four portable ABI
targets (source generation only); simulation imports the updated runtime
declarations without a local generated diff. RobotRuntime switch-ID projection,
once-per-latch tracking and HomingCycle invocation remain pending. No tests or
project builds ran; compilation and behavior remain unverified.

### G12 — apply each captured motor calibration once

Public calibration API: `b0ecac1ea`. Track motor-calibration consumption per
home latch in JointReferenceState, preserving it in transactional copies and
clearing it on fresh latch or invalidation. RobotRuntime projects switch IDs
to distinct drive indices and captured shaft zeros under its reference mutex,
requires all leader-side latches and commits consumption only after successful
atomic native calibration. HomingSideControl exposes calibration; the simulation
adapter refuses it while any shaft hold remains. HomingCycle invokes it after
releasing holds and latching all sides, before return motion.

No tests or builds ran in this step. Explicit squaring-only skew handling,
1 mm startup racking authoring/coverage and physical calibration behavior remain
pending. Do not claim G12 complete.

### Updated validation cadence — user instruction

Finish G12 before proceeding to G13. Then stop implementation for a build pass:
compile every kit and the app (use --compiler-only), build the native runtime
and run ctest, then run G7 picker and homing tests once. Resolve failures before
continuing. After that checkpoint, full test runs occur only at phase boundaries.
This replaces the earlier stop-testing instruction; avoid starting the checkpoint
until G12 implementation is ready.

### G12 — resolve explicit startup side displacement

Homing calibration wiring: `edc64c50a`. PowerUpSideOffsets resolves a named
home switch to its explicit motor follower. Input displacement is in the
monitored axis SI units: a 1 mm side offset is 0.001, converted through that
side's composed ratio, without an affine intercept. Add it to a copied full
base offset vector and return the explicitly affected drive indices. Reject
unknown/nonhome switches, absent bindings, leader bindings, duplicate shafts
and nonfinite/overflowing offsets.

Native cold placement currently requires coupling-consistent offsets. It must
accept the returned explicit side-drive list through a separate checked
placement API, preserve reset behavior, and reject nonactuated/passive shafts.
Scene authoring and the 1 mm regression must then use that API. This resolver
alone does not place or square the machine. No tests or builds ran; the post-G12
checkpoint is still pending G12 implementation.

### G12 — place independent startup motor sides

Startup resolver: `968c74ecd`. Add rk_simulation_set_power_up_sides and the
Haxe setPowerUpSides wrapper. Cold placement accepts a full offset vector plus
an explicit side-drive list; validate unique known actuated nonpassive shafts
with exactly one incoming coupling. Only those followers may deviate from
shared-axis displacement propagation. Existing finite/travel checks, cold
state requirements, virtual-device rejection and backend rollback remain.
The original power-up API retains its coupling-consistent contract.

Haxe retains copied offsets and side identities, reapplies them through the
same side-placement API on robot reset, and clears caches on disposal.
Regenerate simulation FFI declarations for four portable ABI targets (source
generation only). Scene authoring, 1 mm coverage and skew scope remain pending.
No project builds or tests ran; physical placement remains unverified.

### G12 — author and apply startup racking in scenes

Native side placement: `b746b422f`. Add typed optional powerUpSideOffsets
entries {homeSwitch, offset} to mission and machining data. Decode fields
strictly and validate finite SI displacement, bounded arrays, physical home
switches on prismatic axes and distinct explicit motor drives. Preserve data
through CncJob projection. AssemblyRobot combines ordinary propagated offsets
with resolved side offsets, then performs one cold placement before samples.
Absent fields preserve default startup.

The picker scene now authors a +0.001 m right-Y startup side offset using
switchYRighthome, exercising the requested 1 mm racking case when played.
This is input authoring, not proof of successful physical squaring. Explicit
skew scope and homing coverage still remain before the post-G12 compile/runtime
checkpoint. No builds or tests ran; all new behavior remains unverified.

### G12 — explicit squaring scope and bounded device skew override

Startup scene wiring: `623de1e3f`. HomingSideControl now opens/closes an
explicit squaring group. The simulation adapter validates distinct known drives,
refuses holds outside that group and requires calibration of its complete
identity set. HomingCycle opens the group for a multi-side homing move, releases
holds for latching, calibrates, then closes before return. Fault/cancel cleanup
closes the scope; failed releases retain it for retry.

StepGenerator gains an explicit finite bounded override for one configured
skew pair. Reject unknown/ambiguous pairs, repeated activation and bounds below
the normal bound. Other pairs retain their limits, and end_squaring restores
all normal bounds. This does not disable skew checks. G13 must carry homing
scope and independent counter zeros through the device protocol and call these
operations on every lifecycle exit; simulation holds remain unsupported on
virtual-device endpoints until that transport work. No builds or tests ran.
Physical homing regression coverage and the post-G12 checkpoint remain pending.

### G12 — compensate leader zero for first-side hold displacement

Squaring scope: `d6eb92737`. Source tracing of the intended physical regression
revealed that using the first held motor's original edge directly as the leader
zero leaves the leader's subsequent travel unaccounted for. Retain two zeros:
the individual motor zero from its original captured counter, and the leader
zero from a compensated capture. At rest, convert current motor counter to
axis coordinates and subtract its difference from the current leader counter
from the original capture. This includes the displacement accumulated while
the motor held. Runtime positions are reduced by their existing coordinate
zeros before computing the counter difference.

Pass the compensated leader capture through HomingDriver and RobotRuntime,
retain/copy/invalidate it separately in JointReferenceState, and continue using
the original side zero for the atomic motor calibration. For 1 mm subsequent
leader travel, this corrects the missing 1 mm leader translation instead of
leaving both aligned motors displaced from true zero on return. This is source
reasoning, not runtime evidence. Physical regression and the requested build
checkpoint remain pending; no builds or tests ran.

### G12 — native physical one-millimetre regression

Leader capture correction: `8e98924bb`. Add a native simulation regression
with one prismatic leader and two 1000 rad/m motor followers. Place a 1 mm
right-side startup offset, advance to the first edge, hold the left motor,
continue the leader by 1 mm until both motors align, release and install the
compensated leader and original motor zeros. Check that duplicate motor batches
are rejected, calibration preserves all physical positions, and return targets
put both shafts at true zero within 20 micrometres, including relative skew.
The fixture uses actual simulation stepping and physical snapshots; it does
not emulate or cover Haxe sensor freshness and cycle sequencing. Register it
in the existing native simkit test executable.

The regression has not run. Add cycle sequencing coverage, then execute the
requested post-G12 kit/app compiler-only and native build/ctest checkpoint, plus
picker and homing runs once. G13 remains unstarted.

### G12 — cycle sequencing coverage and checkpoint start

Native physical regression: `d4a61a7c5`. Add standalone HomingTests and
MOTIONKIT_HOMING_ONLY selection in the existing MotionKit test entrypoint.
Cover release/backoff/slow-approach ordering, first-side holds, stop/release/all
latches/calibration/scope close before return, compensated leader capture,
stale closing-edge rejection and cancellation cleanup when stopping throws.
The fixture covers controller sequencing; native simkit covers physical
placement/calibration separately. Both remain unrun at this commit.

Begin the requested post-G12 compiler-only checkpoint. G13 is unstarted.
Do not mark G12 verified until native ctest, picker and homing runs establish
the required physical and controller behavior.

### G12 checkpoint — first compiler error

MotionKit test compilation terminated with E1009 at CoreXyPlotter slide:
its local PlotterAxisSpec omitted the optional rackingTolerance now present in
the shared AxisSpec. Replace the local shape with the shared AxisSpec alias.
Restart the compiler-only pass after that source fix; no runtime tests have
run yet. This is a compilation checkpoint, not evidence of completed G12.

### G12 checkpoint — native build and first ctest results

Enable ROBOTD_BUILD_TESTS in the existing RobotKit native build configuration.
Native runtime and all enabled test targets built successfully. ctest ran all
18 tests: 17 passed; robotkit_simkit failed at the new 1 mm startup assertion
for the right shaft before holding. Physical coupling/origin behavior needs
investigation; do not weaken the assertion. The other native results do not
prove G12 squaring.

MotionKit compile retries exposed SwitchPart narrowing hiding the component
connector method, then nullable edge-count numeric comparison. Use a fresh
component lookup for connector validation and explicit integer sentinels for
optional counts, preserving capture freshness checks. A new compiler-only retry
is started. Other kits, app, picker and Haxe homing execution remain pending.

### G12 checkpoint — physical coupling conflict confirmed

Measured startup after the first move: leader -0.005 m, left -5 rad, right
-5 rad instead of -4 rad. The backend unconditionally overwrote follower
positions with physical coupling equations. Install hard constraints only for
coupling groups connected to a servo; commanded kinematic followers must retain
the independent slip/origin targets. Servo-connected groups are identified by
fixed-point propagation through the coupling graph.

Make the physical homing regression submit full joint targets, matching actual
homing plan payloads. Rebuilt native simkit and reran its ctest: passed, including
1 mm placement, first-side hold, calibration and true-zero return within 20 um.
Removing backend kinematic constraints also exposes the old reliance of sparse
direct leader commands on physical propagation; preserve that behavior through
explicit target projection before considering the native change complete.

MotionKit compile found conditional nullable count typing; replace ternaries
with guarded casts to the known integer type. The compiler pass still needs
retry, other kits/app and focused picker/Haxe homing runs remain pending.

### G12 checkpoint — sparse targets preserved, native ctest green

Kinematic follower fix: `5a9636faf`. Retain skipped single-input kinematic
coupling terms on the simulation endpoint. When a direct command omits a
follower, project its position/velocity through those terms, including chains,
before applying follower slip/origin/alignment. Explicit follower targets remain
authoritative. Full payloads avoid the expansion allocation. Reject unsupported
effort projection and nonfinite results. Multi-input coupling groups retain
physical constraints along with servo-connected groups.

Extend the physical 1 mm regression to run full and sparse target variants.
Native rebuild passed. Full enabled ctest rerun passed 18/18 in 9.13 s, including
both variants, device protocol Rust, virtual endpoints and serial PTY tests.
This establishes the native checkpoint for this source state. MotionKit
compiler-only retry remains running; other kits/app and focused picker/Haxe
homing execution remain pending before G13.

### G12 checkpoint — nullable latch interface and compile batch

Sparse native projection: `5acc78e6a`, native ctest remains 18/18 green.
MotionKit compile failed at HomingDriver.latch argument 3: an optional Float
parameter did not accept Null<Float> under the pinned compiler. Declare the
driver interface/implementations with an explicit required Null<Float> argument
(all call sites pass it), and retain explicit nullable defaults on standalone
RobotRuntime and JointReferenceState methods. Retry MotionKit compiler-only.

Start a serial compiler-only batch for the available top-level kit test
entrypoints, additional established nested kit entrypoints, app and app
project-source. Record individual logs/statuses in external scratch. This batch
does not run tests; focused picker and homing execution remains pending. CadKit
uses its separate compiler entrypoint and still needs a compiler-only invocation.
G13 remains unstarted until the checkpoint succeeds.

### G12 checkpoint — endpoint snapshot FFI direction and CadKit compile

Nullable latch correction: `b283c8bd8`. MotionKit compile reached
NativeRuntimeEndpoint.observeEndpoint and failed because snapshot_endpoint
lacked the INOUT annotation used by snapshot_full. Annotate its borrowed
snapshot correctly and regenerate runtime and simulation canonical FFI sources
for four portable ABI targets. Native ABI layout/signature is unchanged; the
Haxe projection now includes the intended status/result shape. Retry MotionKit
compiler-only with the corrected declaration.

CadKit HaxeonSmoke compilation through the compiler-only portion of its script
passed (exit 0); no CadKit test execution. AnimKit and AutomationKit batch
compiler checks passed. Remaining kit/app batch is live. Focused picker is
PROJECT_SOURCE_ONLY=gantry in app.ProjectSourceTests; Haxe homing selector is
MOTIONKIT_HOMING_ONLY=1. Neither focused test has run yet.

### G12 checkpoint — MotionKit compile and focused homing passed

Snapshot annotation: `149af187e`. MotionKit compiler-only retry finished
exit 0, compiling 1119 sources. Execute the resulting module directly with
MOTIONKIT_HOMING_ONLY=1 and native library paths prioritizing the newly built
RobotKit runtime: exit 0. Reported checks cover side hold order, compensated
capture, stale closing-edge rejection and cancellation cleanup; no full
MotionKit suite ran. Native physical homing remains covered by 18/18 ctest.

The serial batch now records AnimKit, AutomationKit, CamKit and CncKit compile
exit 0; CadKit previously passed separately. Start app project-source compiler
preflight to its dedicated output for the focused picker run while remaining
kit compiles continue. The picker has not run and the full compile checkpoint
is still incomplete. G13 remains unstarted.

### G12 checkpoint — app startup-offset typing and clearance metadata

The compiler-only batch passed HumanKit, KinematicsKit, ManufacturingKit and
ProcessKit in addition to the earlier successes. MachineKit failed because
GantryClearanceChecks read transmissions and belt paths directly from the
assembly description rather than its machine metadata. Corrected that access.
The app project-source compiler also required explicit nullable array types
for the two optional startup-offset lists; added those declarations. Both
failed compiles are being retried. These changes do not alter native code or
homing sequencing, so the green native ctest and focused homing run stand.
The picker and complete compiler checkpoint remain pending; G13 is unstarted.

### G12 checkpoint — picker compilation follow-up

The app project-source compiler passed after explicit offset-array typing.
MachineKit's retry found a missing import for the secondary GantryPickerChecks
type; imported it from GantryPickerPreview. The first focused picker attempt
stopped during generated project compilation because its scene conflict check
assigned an empty object to the machining schema. Replaced that fixture with
a structurally complete machining object; the simultaneous-mission rejection
remains the assertion. Retried the failed picker, with the newly built native
RobotKit runtime first on the library path. ProjectKit and RobotKit compiler
checks passed. Remaining compiler checks and picker execution are pending.

### G12 checkpoint — generated picker assembly corrections

The focused picker reached actual assembly construction and exposed three
errors hidden by compiler-only checks. The Z belt idler was 40 mm below the
column end, leaving no common supporting plane; belt endpoints now span the
column length, with their clamp on the upper part of the Z carriage. Switch
registration now checks trigger connectors on the assembly member definition
(including added member connectors), rather than only its component. Finally,
the belt clamp connector names the lower belt face used by the planar path,
while its jaw remains centred across the belt width. The picker is being
retried against these corrections. Native runtime and homing tests remain
unchanged. The compiler batch has passed StockKit, ToolpathKit and VisionKit.

### G12 checkpoint — picker reaches simulation, collision unresolved

The corrected picker generates a 1,992,238-byte scene with 127 component
records and enters MuJoCo simulation. Its strict contact check fails at
0.01 seconds, before completing a mission step. This is unresolved and must
not be treated as a successful picker or G12 checkpoint. Added explicit
contact indices, penetration and world position to the assertion (the pinned
compiler's anonymous-object string only listed field types). The app compiler
is being rerun for that diagnostic. CadBridge, MotionKit weave and the welding
recipe compiler-only checks passed; app root compilation is underway.

### G12 checkpoint — compiler pass complete, intended carton supports

All 21 batch manifests completed: 15 top-level kit manifests, four nested
manifest checks, and both app entries. The sole initial MachineKit failure
passed its final retry after the attachment fixes. Separate MotionKit and
CadKit compilers also passed, completing the requested per-kit/app compiler
checkpoint. Native build/18-of-18 ctest and focused homing remain green.

The picker diagnostic identified a fixed-root contact with carton body 1 at
(0.185, 0.115, 0.20951) metres, penetration 0.981 mm: the carton settling on
its authored infeed pad, rather than a moving gantry collision. Its assertion
now allows shallow (at most 4 mm), vertical support only for each carton's
own infeed/target pad footprint and height. Other fixed-root contacts, moving
link contacts and deeper penetration still fail. Recompiling the app test
entry for the justified picker retry. G12 is not verified and G13 is unstarted
until the picker completes.

### G12 checkpoint — switch and joint source timestamps

The carton-support assertion compiled and the picker advanced into homing,
where switchZhome failed freshness validation. Simulation publishes joint
snapshots using a floating-point session-time conversion, but the Haxe step
observer had stamped switches from its separately accumulated integer clock.
A rounding difference can place a switch in the future relative to its joint
observation, which the strict validator correctly rejects. Switch publication
now uses the timestamp of the same runtime joint snapshot used for its counter
conversion. Sequence checks and clock compatibility remain strict. Recompiling
the app entry for a picker retry; this is not yet a verified homing integration.

### G12 checkpoint — wait for endpoint calibration readiness

The timestamp correction compiled and the picker passed switch freshness,
then reached native latch calibration, which rejected the endpoint as busy
(status -2). The cycle's selected-axis speed budget did not guarantee native
calibration readiness: the whole endpoint must finish stopping, drain its
trajectory and have every joint below the native 1e-6 velocity threshold.
RuntimeHomingObserver now reports that readiness from the same snapshot;
StopAfterLatch waits for it before releasing holds and calibrating. The focused
homing fixture now checks that both holds remain while readiness is false.
App and MotionKit compiler retries are running. A focused homing rerun is
justified by this controller change; the unchanged native tests need no repeat.

### G12 checkpoint — bounded terminal clock rounding

MotionKit and app compilers passed the endpoint-readiness change; the focused
homing regression passed again with the new wait-before-release assertion.
The picker then reached Z's return plan, rejected with status -1. Native
debugging confirmed all start states and polynomial coupling coefficients
were consistent. Its terminal acceleration was 2.420116e-6 m/s² after
nanosecond phase rounding (and 0.000380151 rad/s² on belt followers), exceeding
the unscaled/scaled 1e-6 rest threshold despite essentially zero terminal speed.

Native terminal admission now accepts at most half a nanosecond of terminal
jerk as acceleration rounding, capped by 1e-6 of the physical acceleration
scale, alongside the existing rest tolerance. Terminal speed remains strict.
The new runtime regression accepts a 4e-6 acceleration gap for 10,000-unit
jerk and rejects 1e-4. Its first fixture accidentally failed start-anchor
validation (-2); the fixture now explicitly budgets its initial acceleration
to isolate the terminal check. Final native build passed. The full ctest run
passed the other 17 tests; the corrected runtime test passed its targeted retry
(1/1), restoring green results for all 18 without repeating the unchanged
17 tests. The picker is being retried against this runtime. G13 is unstarted.

### G12 checkpoint — homing-to-program anchor handoff

The terminal-rounding fix let the picker finish homing and reach its first
pick, where the program planner rejected a start position at a joint limit.
Homing previously declared the return complete from a small measured speed
and repeatability band alone; it now also waits for the drained, stationary
endpoint, preventing a still-running return from becoming a program start.
The focused fixture checks that an apparently at-home position does not finish
the cycle while the return remains active. ManipulatorMotion and PlanExecutor
now use snapshot.setpointPositions for the initial program/held-joint anchor,
matching native admission's commanded-coordinate contract and avoiding measured
following error outside a boundary becoming the planned seed. Snapshot's
existing measured fallback remains available for adapters without setpoints.
MotionKit and app compiler retries are running before the justified focused
homing/picker reruns. No native source changed after its passing results.

### G12 checkpoint — return handoff verified, picker duration unresolved

Both compilers passed the return-drain/commanded-anchor change. The focused
homing test passed with delayed return completion covered. The picker now
passes homing and enters its mission without the prior limit/start rejection,
but reaches the 600-second simulation cap without satisfying all-six-carton
completion. No mission or contact fault was reported. Added completed-step,
placement, plan-count, homing-duration and endpoint-state details to the
completion assertion to distinguish slow execution from planning wait. The
app test compiler is running before a diagnostic picker retry. G12 checkpoint
remains incomplete, and G13 is unstarted.

### G12 checkpoint — use execution session readiness

The diagnostic picker retry reported zero mission plans/steps and about
600 seconds in homing, with the Z return already at zero. The new readiness
check had used the legacy robot mode, which remains Tracking after a drained
trajectory. Native execution sessionState is derived from current activity
and does become Idle. RuntimeHomingObserver now uses RK_SESSION_IDLE with
the unchanged empty-trajectory and all-joint stationary checks. This corrects
the readiness condition rather than extending the picker time bound. App
and MotionKit compiler retries are running; G13 is unstarted.

### G12 checkpoint — refresh mission planners after calibration

Both compilers passed the execution-session readiness fix. The picker now
finishes homing and submits its first checked mission plan, rejected with
RK_ERROR_MODEL_MISMATCH (-12): dual-drive calibration increments the native
calibration revision while the mission planner retained its pre-home revision.
PlanningLimits now carries optional captured model/calibration revisions through
validation instead of always defaulting to 1/0. Mission planner factories
capture the live runtime revisions, and handling/welding planners are renewed
once homing completes, before any mission work begins. Stale-plan rejection
remains enforced. The picker test follows the renewed handling motion instance
when collecting plan/allocation statistics. App and MotionKit compilers are
running before the integration retry. G13 is unstarted.

### G12 checkpoint — renewed runner nullability

MotionKit compiled the captured-revision changes. App compilation required
an explicit nullable local and guard when following the renewed handling
runner inside the picker loop; added that guard and restarted only the failed
app compiler. No native/controller source changed in this follow-up.

### G12 checkpoint — clear the picker's front crossbar

The revision changes compiled (including the renewed-runner guard). The
picker now admits its first mission motion, then reports a real root-to-Z-body
contact at (-0.00778, -0.09975, 0.84076) metres, at 77.95 seconds: the suction
tool meets the front frame crossbar while lowering near Y=0. GantrySpec now
authors a finite, non-negative frontExtension dimension, default zero, with
assumed provenance. It extends the actual side rails/frame/post layout ahead
of Y travel. The picker explicitly uses a 200 mm extension to keep the
crossbar beyond the tool's vertical sweep and homing overtravel; nominal travel
and contact assertions are unchanged. MachineKit compiler and focused picker
retries are running. No native/controller source changed in this correction.

### G12 checkpoint — lateral and fixed-column work clearance

The extended front frame compiled. Its picker retry exposed a left-side
frame contact during home overtravel, at (-0.06031, -0.113, 0.830) metres.
Added a separately authored sideExtension, default zero; the picker uses
100 mm per side, moving the actual Y frames/guides and extending the beam.
The next retry cleared that frame contact and identified a fixed X-body
Z-column assembly contact with carton 1 near its 260 mm top. Added a
separately authored frameLift, default zero; the picker raises the frame
50 mm so the fixed column/idler mounting assembly clears the work while
the moving Z slide retains its 500 mm stroke and reach. Both quantities
are finite, non-negative design assumptions. Contact assertions remain
strict. Final MachineKit compiler and picker retries are running.

### G12 checkpoint — intended support compression during grasp

MachineKit compiled the final frame-clearance fields. The picker now clears
the frame and fixed-column collisions and reaches cup pressing. Its own-pad
contact penetrated 4.0175 mm during the configured 3 mm suction press, just
beyond the fixed 4 mm support budget. The pad-only assertion now derives its
budget from the active handling runner's pressDepth plus a stated 2 mm contact
settling allowance. Matching carton handle, own-pad footprint/height and
vertical normal remain mandatory; other body and cup contact assertions remain
unchanged. The app compiler is running for the failed-picker retry.


### G12 checkpoint — clear the carton lift path and picker passed

The final pad-budget retry exposed contact with `switchZpositiveLimitMount`,
then the column itself as the first carton lifted. Contact diagnostics now
identify candidate part bounds on the reported rigid-body link. Moving the Z
switch line alongside the column, with an extended outboard trigger, clears
the carton while avoiding the beam. A new nonnegative assumed `toolReach`
(default zero) extends the physical Z carriage plate and moves its flange
forward. The picker uses 60 mm reach; its frame lift remains 50 mm. Raising the
frame another 10 mm only delayed the contact and was reverted.

The focused G7 picker passed against the rebuilt native runtime: all six
cartons placed within the existing 2 mm / 2 degree checks, 48 checked plans,
no stalls, 180.38 seconds simulated time, and 78,005 bytes per execution tick.
No collision assertions were disabled. Log:
`/home/joao/dev/materia-cache/claude-scratch/gantries-g12-picker.log`.

The complete compiler-only batch, separate CadKit/MotionKit compiles, native
build and all 18 native tests, and focused homing test have passing results
recorded above. Compiler-only checks for the final MachineKit geometry (1,036 sources) and app
module (1,782 sources) also passed. The requested G12 checkpoint is complete. Unchanged green
native and homing tests were not repeated. G13 remains unstarted at this checkpoint; subsequent full tests run at phase
boundaries. Final compiler logs are `gantries-g12-machinekit-final.log` and
`gantries-g12-app-final.log` in the same scratch directory.


### G13 — board input boundary and virtual physical switches

`Board.read_input` is a required hardware-boundary method. The virtual board
now has 64 input channels independent of process outputs, manual input levels,
and switch mappings to actual actuator step counts with declared threshold,
direction and electrical polarity. Missed steps therefore affect switch trips;
commanded setpoints do not substitute for physical counts. Invalid channels or
actuators are rejected. The test board and existing Nucleo stub implement the
new method; the latter still returns low and is not hardware input support.

A virtual-board regression covers independent actuators, missed pulses,
threshold crossing in both directions, active-low wiring and invalid mappings.
It is queued for the Phase C test boundary, not run now. Protocol input state,
edge step-count capture, deployment wiring, host observation, homing purpose,
side holds/calibration and squaring-scope transport remain G13 work. No protocol
version bump or hardware claim is made by this foundation commit.

### G13 — device-clock edge capture foundation

Added a fixed-capacity, allocation-free input capture bank to the step generator.
Inputs bind to actuator indices and electrical polarity. Binding seeds the level
without inventing a closure. Sampling before a tick observes external changes;
sampling immediately after an associated pulse records physical step-count
threshold changes before subsequent pulses. Closing and opening counters are
independent, and the latest closure retains its actual step count and device
timestamp through later motion and opening. Counter overflow returns a step
fault instead of wrapping. This is polling at the step-clock boundary, not a
claim of hardware interrupt capture or verified Nucleo GPIO.

New regression fixtures cover active-low closure, retained capture after motion,
repeated edges, invalid bindings and initially closed inputs. These are queued
for the Phase C gate; no tests or builds ran in this step. Wire state/configuration,
deployment mapping, virtual-device integration, host observations and homing
control transport remain pending. G13 is not complete.

### G13 — revision 13 input state transport

Bumped RKD6 wire revision 12 to 13 and regenerated the packed C++ and Rust
records with the specified wire command. The generator's compatibility lock
rejects changed constants/records; the previous lock was preserved externally
as `gantries-rkd6-v12.lock.json`, then the lock was regenerated for the explicit
planned incompatible revision. No generator/compiler code changed.

Session configuration now declares input count, actuator bindings and electrical
polarity. State carries raw input bits and one closure/opening/captured-step/
captured-timestamp row per configured input after the actuator rows. Both frame
validators bound counts, validate actuator bindings and require exact state
length. The virtual device binds inputs when accepting a session and publishes
captured observations. The host endpoint decodes and retains input rows; wiring
configuration and publication to homing observers remain pending. The Nucleo
stub currently rejects nonzero input configurations rather than pretending to
support them. Virtual switch configuration through deployment, real board GPIO,
homing purpose/holds/calibration/squaring transport and verification still remain.
No build or test ran; Phase C gate is pending.

### G13 — deployment switch wiring model

DeviceLayout accepts optional input wiring records (index, switch ID, actuator
ID, electrical polarity, optional pin label) and preserves them on JSON round
trip. Input indices are ordered and bounded, switch IDs and nonempty pins must
be unique, and polarity is explicit. Thresholds remain model data. Layouts with
no inputs remain valid for machines with no switches.

DeviceBinding joins each input to its wired actuator channel. It rejects unknown
switches, unwired actuators, different leader axes and the wrong shaft for an
explicit physical switch side. Every model switch requires deployment input
wiring; nothing infers a controller pin. New regression assertions cover the
join, polarity, pin round trip and missing/unknown switch wiring. No tests or
builds ran; verification waits for the Phase C boundary. Native ABI population,
virtual input options, host switch-frame publication and device homing control
remain pending, so these Haxe bindings do not yet enable device homing.

### G13 — serial native input wiring hookup

Extended the serial-device descriptor with input count, physical actuator indices,
electrical polarity and switch IDs; API version is now 30 for this descriptor
change. SerialRuntimeEndpoint fills the descriptor from DeviceBinding. The C API
validates bounds/polarity/terminated IDs, and the serial transport forwards input
mappings into the RKD6 session with duplicate-switch validation. The endpoint
retains the mapping and exposes a switch-ID query returning active state, current
device timestamp and captured edge data. A query without matching configured
state returns no observation. Capture timestamps remain device ticks here;
conversion/publication into runtime switch frames still needs implementation.

No native/Haxe build or test ran; generated FFI bindings are refreshed through
the normal package build at the Phase C gate. Virtual-device input configuration,
runtime switch publication, homing segment purpose and physical side hold/zero/
squaring control remain pending. This is not evidence of device homing completion.

### G13 — runtime-owned device input query

Added a copied device-input observation ABI and endpoint query under the runtime
owner mutex, avoiding races with serial state ingestion. RKD6 observations carry
active level, closure/opening counters, raw captured steps and source/capture
timestamps in the same endpoint clock used by joint snapshots. Captured steps
are also converted through the declared actuator steps-per-unit and transmission
into leader SI coordinates; future captures are rejected. NativeRuntimeEndpoint
exposes the copied reading to Haxe without inventing an observation when state
is missing. Generic endpoints return unsupported.

No builds/tests ran. FFI generation and compilation remain for the Phase C gate.
This query is a publication prerequisite, not publication itself: a device switch
sensor adapter must still retain sequence/freshness and account for reference
rebasing before publishing JointSwitchFrame. Virtual wrapper forwarding/config,
device homing controls and hardware GPIO remain pending.

### G13 — publish device switch frames during serial observation

Added DeviceSwitchSensorAdapter to read copied native captures and publish the
existing extended JointSwitchFrame payload. It skips duplicate/older device
samples, defers samples newer than the copied joint snapshot, rejects regressing
or unrepresentable closure counters and future captures, and subtracts the
runtime leader reference offset from captured SI positions. Closure counts remain
device counts; host polling does not invent edges. Published source timestamps
and clock IDs match the serial runtime's device clock.

RobotRuntime can install one sensor poller; snapshot serializes polling after
copying native joint state and before combining external sensor frames. A new
serial runtime factory installs the adapter, and SerialRobot/RobotHost serial
paths use it. This also routes limit frames through existing limit aggregation.
No builds/tests ran; the Phase C gate must verify FFI calls and pinned-compiler
compatibility. Virtual-device wrapping/configuration, physical side hold/counter
rebasing, homing-purpose transport, GPIO and the virtual-router homing fixture
remain G13 work. Device homing is not yet complete.

### G13 — configure physical switches on the virtual endpoint

The virtual-device C ABI can install switch thresholds and polarity before a
session opens, rejecting invalid indices/booleans, reconfiguration after setup,
and the minimal profile (which produces no physical steps). VirtualDeviceConfig6
now carries input wiring and actual-step thresholds. Its link configures those
switches before handshake, passes the wiring into the RKD6 session and forwards
copied runtime input observations through the virtual endpoint wrapper.

A native virtual-endpoint regression now runs a moving axis through an active-low
switch, checks closure count, retained captured steps and converted SI position,
and verifies that the final physical position moved beyond the captured edge.
It is queued for the Phase C gate; no build/test ran here. Haxe simulation input
options and model-to-threshold mapping remain pending, as do homing-purpose,
side holds, counter rebasing and squaring transport. G13 is not complete.

### G13 — Haxe virtual input options and model thresholds

VirtualDeviceOptions now carries physical switch inputs. Simulation.addRobot
passes bounded, unique IDs, actuator channels, polarity, threshold direction and
64-bit actual-step thresholds through an optional descriptor tail to the native
virtual endpoint. DeviceBinding.virtualInputs derives each ideal switch threshold
from its model trip, composed transmission/zero, driver direction and steps per
unit. It rounds upward for increasing-count closure and downward for decreasing
closure, never tripping before the declared threshold, and rejects values outside
exact floating-point integer precision. These ideal virtual switches currently
have no hysteresis/repeatability model; hardware claims remain absent.

No builds/tests ran. Wiring these options and the device switch adapter into the
router fixture remains pending, as do homing segment purpose, side holds, counter
rebasing, bounded squaring control and real board input reads. The simulation
ABI descriptor and new FFI setters must be verified at the Phase C gate.

### G13 — choose homing segment purpose on RKD6

Chosen transport: immutable segment purpose, rather than a separate home-motion
command. Revision 13 Segment6Header's formerly reserved byte is now purpose:
0 program, 1 jog, 2 homing. Host compilation copies the accepted plan flags to
every transmitted segment; both wire validators reject other values. Device
scheduled segments preserve purpose, expose the currently executing purpose,
and validate it again at queue admission. Virtual and Nucleo receivers carry
it into their scheduled cores. This flag does not itself relax travel/skew or
enable holds; those controls still need explicit scope and lifecycle transport.

Regenerated the schema lock and artifacts as part of the still-in-development
revision 13; preserved its earlier input-only lock in scratch. A purpose retention
and invalid-purpose regression is queued for the Phase C gate. No tests/builds
ran. Scope begin/end, side holds/zeros, hardware inputs and virtual-router homing
verification remain pending; G13 is not complete.

### G13 — scoped device-side independent holds

StepGenerator can begin one explicit configured homing pair with a finite
bounded skew override, hold only its two actuator channels and release them
without snapping to the shared target. While held, each side retains its actual
step count and updates an alignment displacement relative to the nominal target;
release preserves that displacement. Purpose-aware stepping rejects an active
scope on ordinary/jog segments. Purpose mismatch, input counter overflow and
skew faults clear holds/scope and restore normal bounds. Explicit scope end also
preserves physical alignment. Legacy unscoped stepping remains program-purpose.

A queued regression verifies first-side hold, second-side continuation, no jump
on release, rejection of an unrelated actuator and duplicate scope, homing-purpose
requirement and restoration of normal skew bounds. No tests/builds ran. This is
step-generator support only: control messages, physical independent counter zeros,
feedback correction and cancellation/reset/link-loss ownership still require
integration before a virtual-router homing run can prove G13 complete.

### G13 — acknowledged homing scope and side-control records

Revision 13 now adds HomingScope6 (begin/end pair plus bounded skew), HomingSide6
(hold/release actuator) and HomingControlAck6. Commands carry session, monotonic
control sequence and scope ID. Rust/C++ framing validates lengths and fields.
The virtual device requires the live session, rejects reused control sequences,
checks pair scope and initial stationary velocity, applies scoped controls and
acknowledges acceptance/rejection. Purpose-aware stepping retains scope while
idle between homing segments; ordinary-purpose execution faults an active scope.
Stops and step faults clear holds/scope and restore normal bounds in the tick
loop. New session initialization clears scope/control sequence.

No build/test ran. Host command/ack transport, immediate lifecycle cleanup audit,
side counter-zero batches, physical feedback correction and Nucleo handlers remain
pending. The revision is still under development and not proven by device homing.

### G13 — host control acknowledgment and immediate scope cleanup

Rkd6Endpoint can send scope and side-control requests with monotonic sequence,
explicit scope and bounded fields. It permits one outstanding request and tracks
only matching-session/sequence/scope acknowledgments. Status distinguishes waiting,
accepted, rejected and link-timeout; a sent frame is not reported as device
acceptance. Stop/abort/emergency/reset invalidates a pending host acknowledgment.
The virtual device now clears side holds and skew scope immediately on receipt
of abort/stop/emergency commands, in addition to tick-time fault/link-loss cleanup.

No tests/builds ran. Runtime ABI exposure, asynchronous HomingCycle readiness,
virtual wrapper forwarding, counter-zero batches and Nucleo controls still remain.
A timed-out control requires stop/recovery before issuing another; this is not a
claim that control lifecycle is fully integrated or that G13 passes its gate.

### G13 — expose acknowledged controls through runtime endpoints

Added a typed device-homing control descriptor and C API request/status entry
points. The runtime serializes them under its owner mutex; unsupported endpoints
reject them. RKD6 translates scope begin/end and side hold/release actions into
the acknowledged wire requests, and VirtualDeviceEndpoint forwards the same
contract. NativeRuntimeEndpoint exposes request and status calls without blocking
or equating send success to device acceptance.

No builds/tests ran. HomingCycle and its side-control adapter still need explicit
pending acknowledgment readiness before advancing. Counter-zero batches and
feedback offsets, virtual-router integration, Nucleo handlers and Phase C tests
remain incomplete. These additive API calls stay within the under-development
API 30/RKD6 revision 13 change, awaiting generated-binding/compiler verification.

### G13 — acknowledgment-aware HomingCycle sequencing

Added an optional HomingControlReadiness contract for asynchronous side controls.
HomingCycle waits for scope acceptance before seek, all side holds before the
latch stop, releases before consuming/latching captures, calibration before scope
end and scope end before Return. Operations are issued once; later observations
poll readiness rather than reissuing them. Synchronous adapters retain immediate
transitions through the same helper paths. Wait phases retain normal freshness,
travel/time limits and fault/cancellation cleanup.

No tests/builds ran. The device adapter still needs to implement queued controls
and readiness, with delayed/rejected-ack regression coverage at the Phase C gate.
Important pending integration: an intentional controlled latch stop must preserve
the homing scope, while cancellation/ordinary stop must clear it. The current
device stop cleanup does not yet distinguish those purposes. Counter batches,
router integration, board GPIO and full Phase C verification remain unfinished.

### G13 — distinguish controlled homing stop from cancellation

Added acknowledged scope action 2 (runtime control action 4): stop the device
queue while preserving the matching homing scope and independent side holds.
The virtual device marks that intentional stop so tick cleanup does not destroy
its scope; ordinary abort/stop/emergency commands still clear it immediately.
End-scope and faults clear the marker. A commanded normal Stop is reported as
ready, rather than a device fault, permitting the stationary latch/calibration
handoff and later Return. Host acknowledgment semantics remain explicit.

Also corrected the earlier virtual input publisher edit: input count/bits had
been inserted into QueueStatus6 initialization instead of State6Header. They
now appear only in State6 as specified. No builds/tests ran. The host runtime's
trajectory bookkeeping and RuntimeHomingDriver still need to use the new stop
path together; simply sending the device control is not yet a complete stop.
Counter rebasing, queued side adapter, router gate and Nucleo input/control work
remain pending. G13 is incomplete.

### G13 — atomic independent device counter origins

StepGenerator now separates physical emitted steps, logical counter origins and
held-side alignment displacement. A homing pair can rebase exactly its two
released actuators in one validated transaction. Duplicate/unrelated actuators,
held sides, non-finite shifts and origins/alignment beyond exact integer precision
are rejected before any mutation. Origin changes are compensated in alignment
so physical targets and emitted step counts stay unchanged. Counter reads and
skew comparison use the rebased origins.

A queued regression checks held-side rejection, invalid second-side rollback,
duplicate rejection, independent zeros, restored normal skew checks and unchanged
physical steps after scope end. No builds/tests ran. The device owner must still
verify drained stationary motion before invoking the primitive; acknowledged
counter-batch wire transport and host feedback/target-zero composition remain
pending. Do not infer completed physical homing from this foundation.

### G13 — acknowledged atomic counter-batch record and stationary admission

Added HomingCounterBatch6 to revision 13: session, monotonic sequence, scope,
two actuator indices and double-precision origin deltas in actuator units. Both
wire validators reject invalid IDs, duplicate/out-of-range sides and non-finite
values. The virtual device checks the active scope, explicit controlled-homing
stop, fully drained queue, stopped core and all velocities at rest before asking
the atomic step-generator primitive to apply the batch (which also requires
released sides). Acceptance/rejection uses HomingControlAck6; accepted batches
publish fresh state. Actuator positions in State6 now use rebased logical
counters, while physical step counts and captured steps remain raw.

No tests/builds ran. Host batch submission/ack tracking must retain acknowledged
origin shifts for captured-position conversion and handle uncertain delivery
without pretending calibration completed. Existing native calibrate_home_drives
must integrate that asynchronous transaction before revision commit. Router and
Nucleo controls/GPIO and Phase C verification remain pending; G13 is incomplete.

### G13 — host counter-batch acknowledgment and state handoff

Rkd6Endpoint can submit one atomic two-side counter batch. It retains its deltas
until a matching acknowledgment, changes local origins only on acceptance and
then waits for State6 with that control sequence before reporting completion.
The virtual publisher now stamps accepted_sequence with its latest processed
control sequence. Pending batches/state handoffs reject later controls and plan
submission; switch observations are withheld while their origin conversion is
unresolved. Captured positions subtract acknowledged actuator origins before
transmission conversion. Stop no longer discards a pending counter-batch ack:
physical origin changes cannot be assumed undone by cancellation.

No builds/tests ran. An unacknowledged timed-out batch remains blocked pending
session recovery; it must not be retried/committed blindly. Runtime calibration
must still stage its revision/coordinate mutation around this request/status
contract, and State6 freshness/uncertain-delivery regression coverage remains
for Phase C. Queued device side adapter, homing stop bookkeeping, router test and
Nucleo GPIO/control support remain unfinished.

### G13 — preserve physical shaft feedback alongside planner mapping

Calibration integration exposed a missing distinction: DeviceBinding's composed
leader mapping is suitable for planning/grouping, but using it for feedback loses
independent motor counters when two actuators share a leader. BoundChannel now
retains the original SimpleTransmission shaft index, ratio and zero in addition
to the composed leader mapping. VirtualActuatorOptions carries the same physical
feedback metadata, with a legacy sentinel for manually authored configurations.
Reversed driver wiring applies to both mappings. Queued binding assertions check
that screw shaft feedback remains distinct from the carriage leader.

No builds/tests ran. Native serial/simulation descriptors, endpoint feedback
reconstruction and counter-delta conversion must now carry this metadata before
runtime calibrate_home_drives can safely commit acknowledged device batches.
This prerequisite does not complete calibration, router homing or G13. Full
verification remains at the Phase C boundary.

### G13 — native physical shaft feedback mappings

Serial and simulation descriptors now carry optional original shaft indices,
ratios and offsets. A zero metadata count retains legacy planner mappings;
virtual per-channel sentinel 255 supports manually authored configurations.
Rkd6 validates the resolved mappings and reconstructs leader feedback from
physical shaft measurements, preserving independently measured follower shafts
instead of overwriting a shared leader. Explicit duplicate shaft measurements
are rejected. Virtual diagnostic joint positions use the same mapping. Simulation
size guards retain access to older profile/input tails after the ABI extension.

No builds/tests ran. FFI generation and native compilation remain queued for the
Phase C boundary. Asynchronous runtime counter calibration, side adapter,
controlled-stop bookkeeping, router homing and hardware support remain pending;
G13 is still incomplete.

### G13 — endpoint counter-rebase transaction retention

Rkd6 now implements the two-shaft rebase_counters contract by resolving each
physical joint to exactly one actuator and converting the requested joint delta
through its original shaft ratio. It submits one acknowledged atomic batch and
returns pending until the acknowledgment and fresh State6 handoff complete.
Repeated polling must carry exactly the original joints/deltas; different batches
and intervening controls are rejected. Timeouts and uncertain deliveries retain
the transaction rather than resubmitting. VirtualDeviceEndpoint forwards the
same contract. Explicit rejection or acknowledged completion resolves retention.

No builds/tests ran. RobotRuntime still rejects queued-endpoint calibration: it
must stage reference/revision/state changes without subtracting an already
rebased fresh sample twice before enabling this endpoint contract. Device side
adapter, controlled-stop integration, router/hardware support and Phase C gate
remain pending; G13 is not complete.

### G13 — staged runtime drive calibration commit

RobotRuntime now retains queued-endpoint drive calibration inputs and original
deltas while the endpoint awaits acknowledgment and fresh state. Motion targets,
plans and coordinate calibration are rejected during that transaction. After
acceptance it refreshes measured state from the endpoint instead of subtracting
origin shifts twice, then increments calibration_revision exactly at commit. A
failed refresh retains acknowledged staging without resubmitting the batch.
Haxe tryCalibrateHomeDrives reports pending without publishing its candidate
reference state; the synchronous wrapper remains available for existing callers.

No builds/tests ran. Native/Haxe compilation and transaction regressions remain
queued for Phase C. Queued coordinate-reference calibration, side adapter and
controlled-stop integration still require implementation before router device
homing works. Timeout recovery and cancellation interactions need the phase
audit; G13 remains incomplete.

### G13 — queued coordinate references and translated device plans

Stationary, drained queued endpoints now accept coordinate-reference calibration.
Runtime plans remain in referenced coordinates for validation/anchoring; device
submission translates polynomial constants, expected start positions and native
position bounds back to endpoint coordinates. Derivatives and coupling ratios
remain unchanged. Coordinate calibration now increments calibration_revision,
closing the earlier G11 stale-plan admission gap. Pending counter calibration
still blocks coordinate changes. A queued regression checks old-revision rejection
and transmitted start/constants/limit translation after a nonzero reference.

No builds/tests ran; the new regression awaits Phase C. Homing side adapter,
controlled-stop lifecycle, router fixture and hardware implementation remain
unfinished, and G13 is not complete.

### G13 — acknowledged device homing side adapter

Added DeviceHomingSides implementing HomingSideControl and its asynchronous
readiness contract. It resolves deployed switch inputs to distinct physical
shafts on one leader, requires an explicit finite squaring skew budget at least
the normal bound, serializes begin/hold/release/end commands and waits for each
acknowledgment. Leader capture compensation uses independent measured shaft
feedback. Complete released pairs poll staged runtime calibration before
reporting readiness; the adapter accounts for its native batch sequence.

No builds/tests ran. This adapter is not connected to router execution yet.
Controlled homing stop must preserve device scope and host queue bookkeeping;
fault/cancellation cleanup must discard inappropriate pending operations and
resolve uncertain batches. Hardware controls/GPIO and Phase C verification also
remain pending. G13 remains incomplete.

### G13 — progress first-side holds during the slow approach

The asynchronous adapter exposed a HomingCycle sequencing gap: queued holds
were only polled once every switch had closed, so the first side could continue
stepping while waiting for the second side. Approach now progresses control
acknowledgments every update, including while a switch remains open. Seek and
backoff stop transitions also require drained stationary observation and settled
controls before issuing the next motion.

No builds/tests ran. Delayed-ack first-side coverage remains queued for Phase C.
Controlled device stop still needs host queue integration before router hookup;
cancellation cleanup and hardware controls also remain unfinished. G13 is not
complete.

### G13 — acknowledged scoped stop and host queue cleanup

Scoped homing stop now suspends native segment pumping while its acknowledgment
is pending. Acceptance clears endpoint segment/event/timing bookkeeping without
issuing the ordinary scope-clearing stop. Runtime retains the stop sequence,
blocks new motion and, on accepted status, clears its queue/control state and
records safe process outputs. Unknown delivery remains pending.
RuntimeHomingDriver accepts an optional scoped device-stop callback, and
DeviceHomingSides exposes that operation for active pairs. HomingCycle polls
controls on every update, so stop commands progress even while observed velocity
is nonzero. Ordinary stops remain the fallback outside a pair scope.

No builds/tests ran. Cancellation/fault cleanup, stop rejection/timeout behavior
and fresh stationary handoff need phase regression/audit. Router fixture wiring
and Nucleo support remain pending; G13 is incomplete.

### G13 — immediate terminal homing cancellation

Added optional HomingCancellation so fault/cancel cleanup does not depend on
further cycle polling. DeviceHomingSides discards unsent side commands and uses
control action 5 to send the existing immediate emergency-stop frame through the
native owner. Runtime clears motion/control bookkeeping and pending scoped-stop
state, records safe process outputs and enters emergency-stop safety. Ordinary
stop/abort/reset also discard endpoint queued segment/event/timing metadata so
stopped motion is not pumped again. Pending counter-origin transactions are
retained because their physical application cannot be assumed undone.

No builds/tests ran. Transport-failure recovery and uncertain-batch/session
recovery require Phase C coverage. Cancellation requires normal safety recovery
before new homing; router fixture and Nucleo controls/GPIO remain unfinished.
G13 is still incomplete.

### G13 — generic scoped-stop hookup and virtual sensor installation

MotionSystem.configureRuntimeHoming now discovers the optional core
HomingStopControl interface on its side controller and passes that callback to
RuntimeHomingDriver. DeviceHomingSides implements the interface and provides
an install factory that attaches protocol-backed switch polling and side controls
to either serial or virtual native runtimes. Virtual simulation runtimes now
name their source clock robotkit.device, matching physical device observations.
The hookup keeps core/motion/simulation free of a dependency on serial classes;
the deployment fixture explicitly installs its device bindings.

No builds/tests ran. The router virtual-device fixture still needs to invoke this
factory with explicit wiring and skew budget. Hardware controls/GPIO, uncertain
transaction recovery and Phase C validation remain pending; G13 is incomplete.

### G13 — delayed first-side acknowledgment regression

Added a homing fixture with deliberately delayed side hold acknowledgments.
It checks that control polling advances while the second switch remains open,
that the cycle does not issue its latch stop while holds are pending, and that
acceptance permits that stop. Located the actual router model fixture in
app/tests/src/app/ProjectSourceTests.hx (checkCncRouter) for the upcoming
protocol-backed router variant.

No builds/tests ran. The new regression is queued for Phase C alongside native
transaction coverage. Router virtual-device execution and Nucleo/bench support
remain pending; G13 is not complete.

### G13 — physical router virtual-device homing fixture

Added checkVirtualRouterHoming to the app project-source suite and a focused
router-device-home selector. The fixture loads the authored screw router,
requires its four home switches, explicitly binds each to its original motor
shaft with active-low virtual inputs, and installs protocol-backed side controls.
It runs MotionSystem homing through the virtual RKD6 endpoint, requires all
linear axes referenced and checks return to each home within 50 micrometres.
The fixture is included in the full project-source phase suite.

No builds/tests ran. This new fixture is unverified and may expose integration
issues at Phase C; it is not evidence that device router homing already passes.
Nucleo input/control support and bench pin documentation remain pending.

### G13 — Nucleo bench GPIO inputs and captured State6 observations

The minimal Nucleo bench target now configures PB0/PB1 as pull-up GPIO inputs,
accepts up to two explicitly bound session inputs and seeds capture state without
fabricated edges. Its main loop samples inputs in the DWT clock and publishes
input bits plus closing/opening counts and captured ticks/steps in State6. Input
counter exhaustion triggers emergency stop. Controlled ordinary stop no longer
publishes a spurious generic fault. Board and deployment READMEs document the
PB0/PB1 assignments as hardware unverified, with no assumed connector numbering.

No builds/tests ran. Nucleo cargo check --offline is queued for Phase C. The
board retains its honest minimal profile: no physical motor outputs, captured
step counts zero, no scoped motor holds/calibration. Router homing verification
uses the full virtual device fixture and remains unverified. G13 is incomplete.

### Phase C — first G13 build/test integration pass

Native runtime build passed and Nucleo cargo check --offline passed. Initial
ctest: 14/18 passed; failures were Rust protocol test compilation, stale v12 wire
vector, new runtime translation fixture and serial PTY identification. Updated
Rust session fixtures for input fields/version, enabled std tests in CTest so
physical virtual-board regressions actually run, and updated the wire vector to
v13 with fresh framing CRC. Corrected the translation fixture's shifted limit
and heap-allocated the translated blueprint to avoid a 291 KB owner stack frame.
Wire-vector and runtime tests passed on focused rerun.

The app compiler-only pass failed on a wrong SimulatedRobot package in the new
router fixture; corrected to robotkit.simulation and restarted compilation
(session 59317, live at this note). Rust tests need rerun after their missing
PROTOCOL_VERSION import was corrected; serial PTY identification is unresolved.
Phase C gate is not green, router homing has not run, and G13 is incomplete.

### Phase C — native gate green and homing FFI regenerated

All 18 native CTest targets passed after repairing the PTY fixture's obsolete
5000-byte payload cap: revision 13's session record exceeded it. The fixture now
uses the protocol MAX_FRAME_SIZE. Rust protocol tests run with std enabled, so
virtual-board input/hold regressions are included. Native rebuild passed; the
earlier Nucleo cargo check --offline remains green.

App compilation exposed stale generated FFI interfaces. Regenerated runtime and
simulation HXI from their native headers using the repository audit scripts;
both passed portable-abi64 audits across Linux, Windows and both macOS targets.
The app compiler-only pass has been restarted with these bindings. App/Haxe
homing execution, router-device-home and the remaining Phase C suites are still
pending. G13 is not complete; G14 has not started.

### Phase C — MotionKit compile and focused homing regressions green

MotionKit compiler-only build passed (1127 sources). The focused
MOTIONKIT_HOMING_ONLY run passed, including the new delayed-first-side
acknowledgment fixture, hold ordering, compensated capture, stale-edge rejection
and cancellation cleanup. App compilation progressed past regenerated FFI but
found an untyped switch-expression comprehension in the router fixture; replaced
it with an explicitly typed Actuator array and loop. App compilation restarted
(session 37554, live at this note).

Native 18/18 CTest and Nucleo offline check remain green; no native code changed
since those checks. App compile, router-device-home execution and remaining
Phase C suites remain pending. G13 is not complete and G14 is not started.

### Phase C — app compile green; scoped stop fresh-state handoff

App project-source compiler-only build passed (1790 sources). The physical
router device-homing fixture is running (session 12009, compiling the authored
project entrypoint at this note). The full MotionKit suite stopped at
PlanCheckTests.testEncoderSeesStepperSlip: gantryRun submits an ordinary program
on the now home-equipped gantry before establishing references (status -14).
That fixture must home before the program; do not weaken reference admission.

Auditing stop readiness found acceptance could precede stationary feedback.
Rkd6 scoped stop now waits for State6 carrying the accepted control sequence,
and accepted virtual scope/side controls publish fresh state. Scope admission
also requires an empty device queue. Native rebuild and focused endpoint,
virtual endpoint and serial PTY tests passed (3/3). The earlier full 18/18 gate
passed before this small stop-handshake change.

Router execution and full Phase C suites remain incomplete; G13 is not complete
and G14 has not started.

### Phase C — router fixture exposes missing authored home switches

The app compiler-only build passed, then router-device-home loaded the actual
61-component screw router and failed its four-home-switch assertion. The authored
router exports no home switch declarations; the earlier assumption that G12 had
already supplied those was incorrect. Add physical switch/trigger assembly
members and declarations to CncRouter before claiming G13 router homing. Keep
the fixture assertion; do not substitute the generic gantry for the router.

The full MotionKit slip fixture now performs physical sensor homing with its
simulation side controller before constructing ordinary program validation
limits. It uses the committed post-home calibration revision and keeps the
simulation clock advancing across home/program execution. This preserves
reference admission rather than bypassing it. MotionKit compilation restarted
(session 41414, live at this note); the updated fixture has not executed yet.

G13 and Phase C remain incomplete; G14 is not started.

### G13 — authored router home contacts and physical targets

CncRouter now builds steel home triggers, proximity sensors and fixed supported
mounts for X, Z and both Y sides. Contacts name their original screw/pulley shafts
(including folded Z's motor shaft), and trip geometry is derived from guide
overtravel and initial axis positions. Z closes at the upward end; the virtual
fixture returns Z to its upper home and X/Y to their lower homes. Router example
compiler-only build is running (32171); app fixture rebuild is running (55203).
These new members intentionally change router assembly mass/counts; physical
clearances and baseline assertions must be audited at Phase C.

The updated slip fixture compiled, but its full-suite retry reached homing before
the first simulated switch frames existed. Added one initial simulation tick
before home; recompile/retry remains pending. No successful router homing or
full MotionKit pass is claimed. G13/Phase C remain incomplete.

### Phase C — router trip geometry correction and explicit test wiring

Router example compiler-only build passed. Its standalone execution rejected
homeYLeft trip placement: switch construction subtracted axis.initial even
though AxisBuilder.zeroPoses already denotes coordinate zero. Removed that
subtraction so physical trips use the same coordinates as guide limits. Router
example recompilation is running (61641). Existing app router checks now share
an explicit test deployment helper for their new switch inputs instead of using
motor-only DeviceLayout.forActuators directly.

App and MotionKit recompiles passed. Full MotionKit retry (83787) progressed
past the earlier slip-fixture failure into CoreXY checks; still running. The
router-device-home retry (72026) is compiling the updated project entrypoint.
No successful router homing or full phase pass is claimed yet. G13 remains
incomplete and G14 is not started.

### Phase C — fit Z home uncertainty to actual guide room

Router device retry reached physical assembly generation and rejected Z's
0.5 mm overtravel under a copied 1 mm minimum. Replaced that arbitrary minimum
with the actual quarter-room trip uncertainty check: room must exceed four
times the sensor repeatability. Z's 0.125 mm trip leaves the declared 0.02 mm
band inside its physical end stop; addSwitch still validates both sides of that
band. Router example rebuild is running (15530); execution remains pending.

The full MotionKit retry passed slip/CoreXY checks then reached another
unreferenced gantry fixture in testProgramStartTolerances. Added reusable actual
sensor homing setup to MotionKitTestSupport and used it before building this
test's compiler/validation limits, stamped with the post-home revision. Its
start-position mismatch assertion remains unchanged. MotionKit recompilation is
running (23979); no full-suite pass is claimed. G13/Phase C remain incomplete.

### Phase C — device compiler honors physical homing overtravel

Router assembly generation now succeeds with 73 components after distinct home
trigger definitions preserve their axis-specific trip connector frames. The
virtual-device run then exposed device compiler validation against ordinary soft
limits even for homing plans. RKD6 now passes immutable plan purpose to converted
trajectory validation, allowing only declared overtravel for homing. Added
regressions for ordinary-plan rejection, home acceptance inside guide room, and
home rejection past the physical stop. Native rebuild and full CTest passed
18/18; focused device compiler/endpoint/virtual/PTY checks also passed 4/4.

The next router retry qualified its short four-motor ramps at about 1.12 Mbaud,
above the default 921600 baud. The test deployment now explicitly uses 2 Mbaud,
with no bench UART claim. App compiler-only passed (1790 sources). Execution
advanced into homing but reached a runtime safety fault; the fault diagnosis and
successful router home are still pending.

MotionKit start-tolerance validation passed after preserving its adapter command
sequence across home. The full suite next reached an unreferenced circular-path
fixture. Its queued gantry rig now homes with the same adapter and MotionSystem.
That exposed MotionSystem retaining its pre-home calibration revision; a fix to
refresh revision/path planning at latches and final dual-side calibration is in
progress. Full MotionKit and remaining Phase C suites are not green. G13 remains
incomplete and G14 has not started.

### Phase C — preserve plan identity after complete sensor homing

MotionSystem now refreshes its calibration revision and recreates its path
planner when runtime homing is bound and when the complete cycle finishes. This
includes the final dual-side counter transaction, which commits after individual
switch latches. Monitor reset callbacks still run at each latch. Queued gantry
fixtures retain the same adapter and MotionSystem through home/program execution;
the program start-tolerance fixture also keeps its adapter command sequence and
rethrows unrelated errors rather than hiding them behind a tolerance assertion.

MotionKit compiler-only passed (1127 sources; 28027), app compiler-only passed
(1790 sources; 68964). Full MotionKit retry 28245 and router-device-home retry
61562 are running at this note. Runtime homing errors now identify their safety
fault code and joint. Native 18/18 remains green with no implementation change
since that gate. Router homing, geometry/baseline audits and the full Phase C gate
remain pending. G13 is not complete; G14 is not started.

### Phase C — first router queue revision remains unaccepted

Router retry 61562 reported safety fault 6 on joint 6. Added one diagnostic at
the onset of RKD6 queue revision mismatch, preserving the admission/fault rule.
Native rebuild and focused endpoint/virtual/PTY checks passed 3/3. The diagnostic
router retry 26965 showed expected revision 1, observed 0, path tick 370000 past
boundary 367543, no executing plan and all 128 queue slots free. This occurs on
the first home plan, not a later stop-to-next-plan handoff. Investigate why the
virtual device rejects or fails to receive QueueBegin before that boundary;
do not suppress revision mismatch or assume successful motion.

Full MotionKit retry 28245 passed the circular-path fixtures after the calibration
refresh fix, then found testMoveLinearUsesPlannerLimits also submitting an
ordinary gantry plan before home (status -14). Added its actual sensor homing
setup on the same adapter/MotionSystem. Compiler-only passed (1127 sources;
33733). Full-suite retry has been started; its result remains pending.
G13/Phase C remain incomplete; G14 is not started.

### Phase C — boot queued-device anchors from actual counter feedback

Virtual QueueBegin diagnostics identified BadExpectedState on revision 1:
X/Y targets expected 471.2389 radians from centred model placement, but actual
boot motor counters were zero. Runtime now initializes queued-device held
anchors once from its first fresh valid counter feedback, retaining the usual
commanded-anchor semantics thereafter. A nonzero transmission-offset regression
checks the logical observed/held start, successful first plan and unchanged
physical motor counter. Native rebuild and full CTest passed 18/18 (10002).

Router retry 62867 now starts revision 1. Revision 2 fails after Z stop:
host expects 0.5834607 radians, device holds 1.5707964. Inspecting runtime stop
handling found a host-generated stop ramp suppresses endpoint output when the
device executes queued plans, so the device keeps its original path. This needs
a proper device-owned stop and fresh stationary-feedback anchor handoff; do not
relax QueueBegin's expected-state check. Router homing remains incomplete.

MotionKit runMotion now advances the session clock before polling homing and
uses the automatic fixed-step timestamp across repeated calls. Actual homing
uses its existing 60000-tick budget; ordinary trajectory budget stays 2000.
Compiler-only passed (1127 sources; 17614). Full retry 32623 passed the linear
planner fixture and reached testCompiledXYZGantryRunsThroughSimulation, which
indexes an empty flangeIncludePath frame selection (ProcessTests line 341).
Audit physical gantry flange metadata and update that fixture correctly.
G13/Phase C remain incomplete; G14 is not started.


### Phase C — stop queued motion on its device owner

Queued endpoints now receive the normal Stop record instead of an unsent host
position ramp. Admissions remain blocked until fresh stationary device feedback
supplies the held anchor; acknowledged paired homing stops use that same rest
barrier. A normal stopped queue may restart at its physical counters and a fresh
clock, while emergency/fault stops remain rejected. Restart clears the discarded
commit horizon and stopped event state. Step generation preserves an integer
capture boundary through f32 conversion without rounding ordinary half-step
commands.

The native regression moves, stops, rejects immediate restart, and then accepts a
stationary queue without changing held physical counters. Rust checks cover the
stopped interval, emergency rejection, and captured-counter precision. CMake now
tracks all Rust protocol and virtual-device sources for its Cargo artifacts.
Native build and full CTest passed **18/18** after these changes.
Nucleo `cargo check --offline` passed with the stopped-queue preparation and the
no_std-safe boundary calculation; physical pins remain unverified.

The C++ frame encoder and decoder still capped RKD6 records at type 16 despite
existing validators for homing types 17–20. Their cap now includes type 20, with
round-trip tests for scope, side, acknowledgment, and counter-batch frames.
The router reaches Y backoff through these controls. A previous run then rejected
its restart because its held anchor predated the paired stop. The fresh-rest
barrier is implemented; the router retry is running, so no successful router
homing or complete Phase C gate is claimed here. G13 remains in progress.


### Phase C — keep paired-stop readiness behind fresh feedback

The homing status API now returns pending after Stop acceptance until fresh
stationary feedback has refreshed the anchor. This prevents the caller acting on
its snapshot from before acknowledgment in the same update. A native regression
covers acceptance, subsequent moving feedback, and final stationary readiness.
Native rebuild and the focused runtime regression pass; the preceding full
native gate passed 18/18 with this readiness behavior before adding the regression.

Physical assembly compilation now preserves flange/include ownership using the
same helper as the scene path. The full MotionKit run passes the XYZ flange,
physical homing and Cartesian motion checks. Its virtual lead-screw fixture now
checks both normalized leader commands and retained physical shaft feedback, and
keeps its clock monotonic; that test also passes. The next full-run failure was
an unreferenced buffered gantry fixture. It now homes the same instrumented robot
and MotionSystem before counting job submissions, retaining the setup clock.
The latest full MotionKit retry is running; no full-suite pass is claimed.

Homing ramps are bounded to two owner periods even at slow latch speed so serial
qualification can represent them. App (1790 sources) and MotionKit (1127 sources)
compiler-only checks pass. Failed homing submissions now include the axis, target,
observed coordinates, held anchors and queue state.

The latest router retry passes Y backoff and latch/calibration, then rejects its
Y return plan with INVALID_STATE. Its held motor sides differ by 0.01570797 rad
(5 micrometres), while the axis planner reconstructs a common coupled position.
Audit stopped-anchor coupling projection and post-counter-calibration commanded
anchors before changing tolerances. The restart/counter-origin alignment also
needs a physical queued-handoff regression. Geometry/mass baselines and remaining
Phase C gates are still pending. G13 is incomplete and G14 is not started.


The latest buffered retry passed admission and hold/resume assertions, then hit
its absolute tick deadline because setup homing had advanced that same clock.
Count the unchanged 2000-tick job budget relative to job start, and start on the
next tick after homing. Compilation/retry of this fixture correction is pending.


### Phase C — hand off calibrated physical sides to a coupled queue

The router's Y return was rejected because independently held motor coordinates
were copied into nominal coupled command anchors. After stationary feedback and
counter calibration, native commands now reconstruct followers in dependency
order from the independent leader coordinates. Individual measured motor
positions remain available, including residual physical side disagreement.
Queued calibration refreshes the leader anchor from the acknowledged rebased
sample before reconstructing followers.

The virtual device now fits stopped counter positions to the independent axes
named by the deployment, using its actuator ratios. It validates the new queue
against that shared leader and anchors its pulse generator to the resulting
nominal targets without changing physical steps. This also prevents a restored
counter frame from applying an old squaring alignment a second time.

Coverage includes a native calibration regression with distinct measured and
commanded follower coordinates, a pulse-generator stop/rebase/handoff regression,
and a complete wire transaction with scope/side controls, Stop, restart,
counter batch, scope end, and a stationary ordinary queue. Every control ACK is
checked and both physical counters remain unchanged across handoff.
The virtual Rust library tests are now part of native CTest.

Validation: native build and **19/19 CTest** passed; all three virtual-device Rust
library tests passed; Nucleo `cargo check --offline` passed. The actual router
**homes through the virtual RKD6 device**, returns within the existing
50-micrometre assertions, and marks every prismatic axis referenced.

Full MotionKit advanced through buffered execution and the hold-deceleration
sweep, then reached another fixture that submitted an ordinary gantry plan
without homing. Session trials and the shared gantry trial now establish real
references using the same robot/MotionSystem; their sampling clock continues
through setup. The latest full retry is running, not yet claimed green.
MachineKit compilation passed, but its naming audit found ambiguous split roller
faces in the new limit switch. A geometry ownership fix is being checked.
Geometry/mass/acceleration audits and the remaining full Phase C gate still
remain. G13 is in progress; G14 has not started.


### Phase C — validate the counter-calibration feedback session

A native regression reproduced a counter-calibration acknowledgment barrier
being released by State6 feedback from another session. The endpoint now checks
session, actuator count, and configured input count before installing a state
header or releasing the barrier. The regression rejects wrong-session feedback,
a pre-calibration accepted sequence, and a truncated channel layout; it keeps
subsequent scope controls blocked until matching fresh feedback arrives.
The regression failed before the change and passes afterward. Native rebuild
and full CTest **19/19** pass with this fix.


### Phase C — full MotionKit gate with actual gantry references

Session fixtures now home the same runtime robot and MotionSystem before the
hold-deceleration sweep, late jog replacement, and square path hold test. The
shared gantry replacement trial also establishes actual switch references before
submitting its first ordinary plan. Sampling continues on the automatic owner
clock through setup; per-job event/deadline counters remain relative to motion.

MotionKit compiler-only (1127 sources) and the complete suite passed:
**13661 assertions**. The existing replacement, hold/resume, acceleration,
late-arrival, exact-stop and Cartesian blend assertions are retained.
This gate ran before the subsequent mechanical sensor relocation audit; a full
Phase C result is not yet claimed.


### Phase C — sensor packing and full-suite homing coverage

The limit-switch lever now ends at its roller axle instead of splitting the
roller's side faces through its whole diameter. The unchanged naming audit
passes; no naming allowlist was added.

The mechanical gate exposed an X home sensor intersecting its screw coupling.
X and Z switches now sit opposite their drive hardware. Home and negative-limit
M8 tubes use lanes with 10 mm centres and matching named trigger connectors;
trip positions along the guide remain unchanged. The clearance sweep now checks
distinct sensor bodies even when they share a fixed structural body.
The Z trigger's rear edge clears the beam and its feet by 3 mm while overlapping its carriage
by 3 mm. The sweep also exposed the trigger crossing the front frame at Y zero;
the front crossmember position is now derived from the full Z carriage envelope,
including the guide profile and tool reach, before adding frontExtension.

HomingTests now runs in the standard full MotionKit bootstrap as well as its
focused selector, covering hold acknowledgement, compensated capture, stale
edges and cancellation cleanup at future phase gates. Compiler-only builds
passed for the final frame layout (1044 sources) and MotionKit bootstrap
(1127 sources). The latest sweep cleared the front-frame collision, then found the Z trigger
intersecting the left beam foot by 1344 mm³. Its rear edge now uses the nearer
of the beam and beam-foot envelopes. Compiler-only passed after that correction;
the next sweep is running. No complete Phase C pass is claimed.


### Phase C — clear the Z trigger from the corner Y rail

The final beam-foot correction compiled, and the next sweep found the Z trigger
intersecting railYLeft by 1504 mm³ at the zero corner. The outboard Z tab is now
26 mm wide and centred 10 mm beyond the carriage edge: it retains 3 mm of
attachment and covers both sensor lanes without reaching the corner Y rails.
This correction is pending the mechanical gate; G13 remains in progress.

The 26 mm tab compiled and cleared railYLeft, then intersected frameLeft by
8466 mm³. The tab now uses 20 mm width at 7 mm outboard, covering the 10 mm
sensor spacing plus M8 diameter and retaining 3 mm attachment. The guide margin
also accounts for half the frame profile width plus the tab envelope and
clearance, so wider profiles retain the same space. Validation is pending.


### Phase C — derive the minimum flange reach

The final 20 mm Z tab compiled and passed the corner rail/frame contacts. The
sweep then found flange/zColumn interference (4884.44 mm³) in the default zero
toolReach layout. The physical flange outer diameter now sets a minimum reach
that clears the column by 3 mm; larger requested reaches remain respected.
The carriage depth and front-frame envelope use that same derived reach.
This layout correction and the remainder of the mechanical gate are pending.

Source geometry audit adds the rail height to that minimum reach: railZ extends
forward of the column face, so clearance uses the guide block height minus
rail height, plus the carriage spacing. Both players' latch hooks were also
checked: they reset EncoderMonitor to calibrated q and clear StepperSlip loss
history with rebaseAfterHoming, preserving the endpoint's calibrated offsets.
Compiler-only passed before the rail-height adjustment; its retry is running.


### Phase C — report router homing outside machining time

The app plate-program gate used total simulation time as its machining cycle
time. It now subtracts the player's measured homing duration, requires both
phases to have run, and reports machining, homing and total time separately.
The screw/belt comparison uses machining duration; loop scheduling continues
to use the full simulation clock. This reporting change awaits the full app
phase gate. The final flange/rail reach compiler-only build passed (1044 sources);
the mechanical sweep is running.

The next mechanical sweep cleared the flange contacts, then found the Y-left
trigger intersecting its screw (1480.91 mm³). Y switches and triggers now use the
inboard side of their feet, opposite the outboard drive. Existing corner checks
retain all tolerances and exclusions but collect pair clashes and exercise each
drive before reporting failures, avoiding a rebuild cycle per first clash.
The updated mechanical gate is pending.

The batched sweep found the same three Z-tab/Y-sensor contacts in screw and belt
layouts, plus rack pinion/support and right motor/frame/rail contacts. The Z tab
now ends below the beam foot and its Y mounts. Rack supports use clearance
bores sized from the pinion outside diameter plus 2 mm, preserving material
around the gear rather than exempting its collision. The right rack motor and
rack plane are mirrored together to keep the motor body outboard.
App compiler-only passed (1790 sources), including the separate homing timing
report. The latest mechanical changes await compilation and the next sweep.

Compiler-only passed after the rack support, mirrored motor and shortened Z-tab
changes (1044 sources). The batched mechanical gate is now running on that
compiled layout. No full Phase C pass is claimed.

The next sweep cleared every rack-specific clash and the Y sensor tube contact.
It still found the long Z tab crossing the Y mounts' vertical support stems
(1560 mm³ each). The Z target is now a 6 mm plate near the carriage's lower edge,
and Z sensors sit in the gap between the actual Y home/limit support envelopes.
The carriage's upper edge is derived from the guide block mounting-row spacing
with a 3 mm web. Frame front and side clearance also include the guide's full
homing overtravel. The existing FK/shaft/volume gate now checks both ordinary
and overtravel corners. These mechanical changes are pending validation.
The full app phase gate is running independently; no complete gate is claimed.

Compiler-only passed for the overtravel frame, mounting-row carriage placement
and compact Z target (1044 sources). The expanded mechanical sweep is running.
The independent full app gate has reached the welder execution checks.

The expanded gate reached the positive Z travel corner: all drives still had a
Z positive-limit support crossing the trigger, and the belt idler bracket crossed
the carriage (1440 mm³). The Z drive offset now includes the motor/idler plate
half-width, corner bracket arm and 3 mm carriage clearance instead of a fixed
70 mm offset. This edit is pending compilation.

The positive-limit support exposes an architectural issue with end-facing
inductive sensors: their support runs through the trigger's axial sweep, and
the target would overrun the sensor face before the guide end. The next fix must
orient sensing sideways and route its bracket outside the swept target,
retaining the derived trip points and full overtravel checks. Merely exempting
the mount or dropping the overtravel gate would not complete G10/G13.


### Phase C — sense across the target and route bored brackets outside its sweep

Gantry proximity sensors now face perpendicular to axis travel. X/Z read the
target's forward face; Y reads its underside. Their named leading-edge
connectors still derive the same scalar trip coordinates. Y targets sit outboard
of the feet and their sensor housings end below the moving drive supports.
X brackets route over the full carriage/rack-motor envelope; Z brackets route
over the target's full homing sweep and descend in front of it. A shared bored
section-bracket primitive provides actual mounting holes for sensors and motors.
Side/front frame spacing includes these fixture envelopes. All parts retain
generic assumption provenance. This redesign awaits compilation and the full
normal/overtravel clearance gate. The independent app gate remains active.

Compiler-only passed for the sideways sensors and bored bracket routes (1044
sources). The normal/overtravel geometry gate is running on the redesigned
layout. App fault-recovery fixtures remain in progress.

The sideways-layout sweep reached the positive X corner. Screw/belt X fixtures
cleared the carriage but crossed the taller Z motor; their route now includes
the actual Z motor and mounting-plate envelope. Rack passed the ordinary corners
then hit CAD state's soft-limit guard. The geometry fixture now deep-copies the
definition and expands only its bounds by declared overtravel, so FK can reach
those guide ends without altering exported/runtime soft limits. Compilation and
the next sweep are pending.


### Phase C — consume the full physical moving and controller envelopes

The private CAD fixture compiled and reached guide-overtravel corners. It found
flange/front-frame contact, right belt motor/beam-foot contacts, and X fixtures
crossing belt clamps or rack motor plates. Frame clearance now includes the
flange rim. Right belt planes mirror with their motors, keeping local travel
direction unchanged. X fixture routing uses all carried descendants (including
Z guide allowance) and fixed X motor/plate bounds, rather than a hand-picked
carriage subset. Compilation and the next mechanical sweep are pending.

The full app gate completed its welder fixtures and device router home, then
failed the ordinary MuJoCo router rebuild: controller rate planning called full
DeviceBinding without deployment inputs. Controller planning now uses the same
actuator-rate binding core but returns a model copy without claiming GPIO wiring.
Full device binding still requires every switch input explicitly. The CNC player
retains the model's switches for host-simulated homing. This fix awaits app and
RobotKit compilation and the remaining phase gate.

The latest geometry compiled (1044 sources). All three drives reached the
physical-model check after their ordinary and declared-overtravel corner sweeps
without interference. Side frame spacing now includes the outboard Z drive,
belt idler spacing includes the clamp jaw, and X fixture anchors pass below
the rack motor plate. The physical-model fixture had passed an unresolved
preview directly to the bridge; it now uses the normal scene artifact encode/
decode boundary to resolve material density and inertia. This fixture update
awaits compilation and the remaining gate.

RobotKit (1150 sources) and app (1790 sources) compiled. The router now passes
controller planning and enters machining, but its screw/axis rotation assertion
still fails. Restore physical simulation constraints for single-output
transmissions while retaining independent parallel-drive targets for squaring;
native rebuild and CTest passed 19/19, including the independent calibration
regressions. RobotKit then passed the earlier slip assertion and exposed a
switch fixture with no declared frame. That frame is now explicit; its corrected
suite is running. Phase C/G13 remains incomplete, with router rotation and the
remaining physical-model, mass/limits, and phase checks outstanding.

The scene round-trip fixture and corrected switch fixture compiled. The direct
RobotKit runner initially used the repository root; one existing process-channel
fixture requires the tests directory. The scratch runner now starts RobotKit
there, and its suite has reached the remaining scenario checks. The normalized
MachineKit physical-model sweep is running. No phase completion is claimed.

Full RobotKit passed (5004 assertions). The normalized MachineKit scene now
passes geometry, physical-model validation, flange ownership and positive
derived axis limits for screw, belt and rack. It then failed the BOM assertion:
the fixture queried display designations instead of recipe BOM part numbers.
The two quantity checks now use the component's actual BOM key, keeping the
expected one flange and four motors. This final fixture correction awaits
compilation. Native CTest remains 19/19; router screw rotation remains unresolved.


### G4/G13 — port onto the MachineKit restructure (2026-10-05)

Rebased gantries onto local main `8a209d9ff`, including the requested
`a5d1e7e40` restructure and machine tending. The original branch is preserved
as `gantries-before-restructure-4441c7a4e`.

Geometry-derived bindings are now `addTripSwitch`; main's window-based
`addSwitch` remains available. Trip records belong to each level's DriveSystem,
are mapped into FlatAssembly, derived and diagnosed there, and saved/read by
MachineAssemblyCodec's v13 level records. RobotFlangeFacet replaces the old
capability. Flattened definitions carry flange and include ownership metadata;
RobotScene provides robot tool/sensor records. Recipe registration uses the
package registries. There is no saved-schema compatibility path.

The native protocol merge keeps Sensor6 at kind 17 and places homing records at
21–24; Rust/C++ bindings and vectors were regenerated. Homing now tolerates the
last coherent measurement between an asynchronous acknowledgement and its
confirming State6 frame without consuming stale captures, and missing state
confirmation still times out. Established clock refreshes wait for queued UART
traffic to drain; the virtual router's clock-loss failure is resolved. A passive
belt idler no longer makes a single motor look like independently squared drives.

Routed bracket geometry now carries CollisionHullFacet's individual convex
sections through flattened and saved component definitions. The bridge consumes
these pieces instead of filling a bent bracket's gap with one envelope hull.
The picker completed all six cartons in 177.1 simulated seconds, with 48 plans
and no stalls. CadBridge passed 173 assertions, and native CTest passed 19/19.
Toolpath's final runtime passed its core, accuracy, machining and 3008 scenario
assertions. Full MachineKit, MotionKit and app phase gates are still running;
G13 is not yet marked complete and G14 has not started.

The full `machinekit/scripts/test-haxeon` gate now passes, including nested
collision-piece preservation, gantry geometry/overtravel, scene export, BOM,
derived limits and the corrected folded-Z mass baselines. RobotKit passed
5021 assertions. Nucleo `cargo check --offline` and both four-platform runtime
ABI audits passed. Compiler-only app (1847 sources), CadBridge (1234), MotionKit
(1195), Toolpath (1268) and project-source app fixtures (1874) passed. MotionKit
and the full app runtime remain in progress at this checkpoint.

MotionKit's full runtime now passes 71299 assertions, including homing and
dual-drive squaring. The four requested compiler-only projects also passed on
the final source. The app's full runtime has completed the arm/cobot variants,
picker and its first whole-weldment run; the remaining welding and router
fixtures are still running. This is a port checkpoint, not Phase C completion.


### G14 — standalone C and CA head mechanics

Added `materia.machine.gantry.RotaryHead.CHead` and `CaHead`: generic 50 W servos,
130:1 gearheads, supported rotary shafts, an ISO-style flange and a fork with
a tilt stem and stop bars. Cable allowances bound C and A; the A hard-stop
angle is derived from the flange rim, pivot reach and stop height. Conservative
radial/axial envelopes are available for the carrying gantry's frame clearance.
`bindDrives` connects these motor/gearhead parts to drivers in the carrying
machine's fixed cabinet; the head does not carry the cabinet.

The focused 473-source compiler and runtime check passed C/CA FK, powered
servo export and solid contact with both A stops beyond permitted travel.
GantrySpec integration and the C-head yaw picker remain pending. G14 is not
complete, and no full Phase D test pass has been started. The rebase/Phase C
app gate continues independently; both full weldment backends, seam restarts,
weave and the bench mill have passed so far.

The app phase pass completed both full weldments, restart/fault/quality fixtures,
the bench mill and enclosed mill, plus virtual-device router homing. The ordinary
MuJoCo screw router then rejected the first Z homing plan with lifecycle status
-2. That admission failure is under investigation; Phase C remains open and the
standalone G14 heads are not integrated into GantrySpec yet.

### Phase C gate — coherent initial held coordinates

The full app gate reached the ordinary MuJoCo router after the picker,
welder, mills and virtual-device homing checks passed. Its first homing plan
was rejected: independently settled screw-shaft feedback had been copied
into the held commands, while the logical-axis planner projects those shafts
from their linear leaders. The first generic runtime observation now projects
held commands through the coupling graph, as the device-origin path already
does. Raw feedback remains unchanged and admission tolerances remain strict.
A native regression checks both coordinate domains and accepts a coupled plan
from the projected origin. Native build and CTest passed 19/19. The app's native
runtime copy was also rebuilt.

The router now gets past homing admission. Remaining app validation is still
in progress; G13/Phase C is not yet complete. Temporary diagnostic prints were
removed. The already-passing welder checks are not being repeated.

### Phase C gate — physical homing, calibration and controls

The screw router's X proximity sensor projected into the swept Z carriage.
Its mount now fits between the X plate and the beam; a CAD clearance grid covers
both drive variants and the overtravel envelope. Mass fixtures reflect the
smaller mount. Machining recreates its planning binding after homing changes
the calibration revision. Placement/rotation measurements start after homing,
and the recess gouge-volume check uses the existing 20 µm stock tolerance times
the authored wall/floor area, retaining the removal, leftover and contact checks.

Both ordinary MuJoCo routers passed all 128 machining plans and physical homing:
screw 337.0 s including 104.8 s homing, belt 273.0 s including 57.8 s homing.
Neither stalled. CoreXY, mobile base/missions/obstacle/overlay checks passed.
The CNC controls and background launch now pass too. Holding while an owner
plan has finished but feedback is still settling stays local; sending Hold to
an empty native queue was rejected. A focused arm-session regression passes
14 assertions, including hold and resume at that boundary.

The final app compiler-only build passed. Native CTest passed 19/19, full
MachineKit, RobotKit (5021 assertions), picker (48 plans) and homing passed.
The full MotionKit suite is being rerun after the hold fix. Existing passing
welder and other phase checks have not been repeated. Phase C stays open until
that final MotionKit result; G14 integration and yaw handling are separate work.

### G14 — integrated head mechanics and clearance

GantrySpec now selects the included C or CA head, exposes its output flange,
wires its servo drivers in the fixed cabinet, and expands frame elevation and
side/front clearances from the head's conservative envelope. The nominal tool
Z envelope is preserved. The mounting and output flanges have distinct member
names, avoiding conflicting generated mount connectors when geometry is shared.

Focused head compiler/runtime checks passed derived servo export, FK at XYZ
corners, flange offsets, physical A stops, and solid clearance against the
carrying frame, beam, rails and carriages at the rotary cable limits. G14's
heading-constrained picker remains under validation; no Phase D full gate yet.

Phase C's final MotionKit rerun passed 71302 assertions. The refreshed
CADBridge/Toolpath compiler-only builds and their runtimes also passed:
CADBridge 173 assertions; Toolpath core 12, accuracy 2, machining 12, scenarios
3008. Together with the preceding full MachineKit/RobotKit/native/app results,
this completes the requested restructure gate and G13. Board pin assignments
remain documented assumptions, not a claim of hardware verification.

### G14 — requested part yaw and C-head picker

Pick/place steps can state an optional world-frame part yaw. RobotKit's handling
skill transports an optional tool quaternion into the localized base frame;
MotionKit interpolates the turn during approach and fixes it for descent/lift.
Without the request, tool spin remains free. Placement preserves the live
tool-to-part grasp rotation and rotates off-centre grasp offsets with the part.
The scene reader retains yaw, and validation rejects non-finite requests.

The C-head picker variant places all six cartons at alternating +90/-90 degrees.
The tool mount moves forward by the carton's extra diagonal reach to preserve
clearance to the Z switch mount while turning. The axis planner holds unmapped
stationary joints constant during XYZ homing; unmapped motion still requires
an explicit mapping. Focused MotionKit checks pass 3308 assertions, including
the stationary-C and moving-unmapped regressions and orientation policies.

MuJoCo completed all twelve pick/place steps in 184.36 simulated seconds,
48 physically checked plans, no stalls or unintended contacts, and 77 KB per
execution tick. Every carton is within 2 mm and 2 degrees of its requested seat
and heading. The regular and yaw picker plus head mechanics are included in the
next phase-boundary suites. G15 is next; full Phase D testing remains pending.


### G15 — process gantry implementation in progress

The new `gantry-welder` example reuses the robot-welder torch, plate/tube-frame
weldment, welding equipment and four-run/ten-seam mission on screw-driven XYZ
with a CA head. The example compiles and exports all ten CAD-derived seams.
Welding wrist limits now come from the rotary joints nearest the tool; weld
planning and motion carry the hard wire-axis task with spin free.

Focused validation exposed two integration issues. Screw/nut drive interfaces
were counted as self-collisions because their links are coupling siblings;
ArmClearance now exempts only the specific coupled body pairs that touch in the
reference pose, and still detects a fixed obstacle at the carriage. The process
run's final approach discarded the recipe's orientation policy; it now preserves
that policy, including on recovery. Welding explicitly prefers authored torch
roll softly while keeping the wire axis hard. Other motion callers keep their
existing free-spin behavior.

Focused checks passed: clearance 38 assertions, tool freedom 289 assertions,
and ProcessKit's welder/planning/rate/weave/pass/bead/path suites. The app's
whole-weldment MuJoCo check is still pending; G15 and the Phase D boundary gate
are not complete. No Phase E implementation has started.

The first weld now executes after preserving approach freedom. Reach analysis
then identified that a 500 mm table Y position put the rear-facing torch beyond
the carriage's upper Y limit; the example places the table and weldment at Y=400
mm instead. A remaining reachable entry near C=-pi was missed by the coarse IK
seed lattice. Supplemental near-limit probes now find it; a five-axis bent-torch
regression fails with the old sampling and passes with the probes. Full-weldment
validation, including direct comparison of the actual wire axis with the authored
path, remains pending.

With the Y placement corrected, the far plate seam's direct joint approach was
rejected for fixture clearance. A 500 mm frame lift gives the planner's existing
100 mm higher approach room to reach. Both plate seams now execute in MuJoCo,
including that higher approach; the two four-seam tube runs remain under
validation. The 3 mm air clearance margin is unchanged.

The connected tube-run search at Y=400 exposed a further workspace restriction:
the rear seam had only one CA wrist branch. The second branch needed more Y
travel. The table and weldment now sit at Y=200 mm; isolated FK/IK checks find
both branches for each of the four run starts, retaining the authored rotary
limits. The full MuJoCo validation is running on this layout. Earlier layout
runs are superseded; neither the gantry gate nor G15 is marked complete yet.

The Y=200 mm whole mission reached the first tube run but failed to hold the
arc after three restarts. Its cause remains under investigation. A focused tube
run also exposed excessive planning retries: a clearance failure in the compiled
initial MoveJ was repeated for downstream seam-roll choices that could not
change that entry. The planner now abandons that entry and checks another one,
while retaining complete compiled-trajectory validation and the 3 mm margin.
A two-seam regression verifies that each blocked entry is compiled only once
and every seam remains in the accepted run. ProcessKit passes with 50 planning
assertions. Reduced-task Jacobian rank detection avoids redundant external-axis
search for the fully constrained five-axis CA task; tool-freedom checks pass
334 assertions. G15 and the Phase D gate remain incomplete.

The arc failure was isolated to the timed wire rate, not tracking: XYZ must
counter the bent torch's long lever arm during corner turns. The original
24 V Tr16×4 drives slowed those turns until the quantity-preserving wire feed
fell below the welder's stable 1 m/min minimum. The example now uses generic
16 mm, 10 mm lead ball screws and a 48 V supply, within the existing DM542
and servo-amplifier voltage envelopes. No feed floor, bead tolerance or
clearance margin was changed. The focused first tube run completes in 85.1
simulated seconds: four 40 mm beads, 5 mm legs, tip within 0.1 mm, no restarts
or clearance violation. Temporary stage/fault logging has been removed.
The complete four-run/ten-seam mission and Phase D gate are next.

The complete mission now passes on the clean build: all four runs and ten
seams complete in 182.3 simulated seconds, with run completions at 46, 74.3,
124 and 182.3 seconds. All legs are 5 mm; lengths are 180/180 mm for the
plate and 40 mm for every tube seam. Tip error stays below 0.1 mm, wire-axis
error stays within the 2 degree process bound, and there are no restarts,
gaps or clearance violations. The shared entry retry fix covers both MoveJ
and approach MoveL; ProcessKit passes 53 planning assertions. G15 is
implemented; the Phase D full build/runtime gate remains pending.

### Phase D boundary — recovery timing regression

The boundary run passed MachineKit (including every example), RobotKit (5059 assertions),
MotionKit (71391), CadBridge (173), Toolpath Motion (12/2/12/3008), ProcessKit
(56/53/16/106/13/12/19/23), the app and dependent compiler-only builds, and native CTest
(19/19). The app passed both picker variants, the complete gantry-welder mission, and
RobotWelder whole-weldment and seam checks on both backends before the weld-in-air fault
case failed timing recovery op 3.

Tracing isolated a recovery MoveL with a 4.7e-16 m displacement and zero hard orientation
error. Compiling numerical-zero task moves as one controller tick preserves leading
outputs, joint holds and op completion. PoseLine uses angular length when a real rotation
has only numerical translation. A focused regression reproduced the timing failure before
the fix and now passes, including retained output events and constrained rotation.
The focused freedom suite passes 340 assertions; the air fault check now exhausts three
restarts after 8.4 simulated seconds, recording four NoArc faults without arc or deposited
metal. MotionKit and the remaining app checks are being rerun before Phase D is closed.

### Phase D complete

After the recovery timing fix, full MotionKit passes 71397 assertions. Final app,
CadBridge and Toolpath Motion compiler-only builds pass; CadBridge passes 173 and
Toolpath Motion passes 12/2/12/3008. The app gate resumed immediately after its already
passed whole-weldment and seam checks and exited successfully, covering the air/crater
faults, displaced workpiece, four-sided post, weave/multipass on both backends, mates,
bench/enclosed mills, virtual-device homing, screw/belt routers, CoreXY, mobile missions,
controls and background launch. The post planner remains expensive in wall time; its
execution and bead checks pass. Combined with the preceding kit/native and app-prefix
results, this closes G14/G15 and Phase D. Phase E is next, with focused checks per step
and full suites only at its boundary.

### G16 — linear track complete

`LinearTrack` uses AxisBuilder with one prismatic leader, four HGR15 guide blocks,
a module-2/20-tooth rack drive, a moving NEMA34 motor, a 48 V supply and a DM542
at 3 A. The 3 m track has a carriage flange and bored pedestal adapter, 50 mm
rail overtravel, and an explicit side strip reserved for the cable chain. Layout
and electrical choices retain assumption provenance. `includeArm` preserves the
whole arm and forwards its exposed service ports to the track boundary.

The focused check passes FK at both travel ends, initial shaft alignment, solid
clearance against the floor structure, runtime hull clearance, all seven drives,
whole-arm ownership, one derived external axis, no fabricated swivel, and derived
limits of 4 m/s and 0.829545 m/s² with the arm's moving mass.

Runtime hull clearance initially rejected the designed rack/pinion mesh. A minimal
moving-pinion regression reproduced it before the fix. A follower carried by the
leader body may now meet the fixed drive body; only individual hull pairs touching
at reference receive the existing interface exemption. The same fixed link's separate
obstacle remains checked. Focused RobotKit clearance passes 40 assertions, including
that obstacle regression. G17 follows; no full suites were run at this step.


### G17 — track arm and coordinated process mode

`examples/track-arm` includes the whole six-axis `RobotArm` on the 3 m
`LinearTrack`. The default project picks at the near station, carries the loaded
arm to the far station, and places the workpiece. A second project,
`materia.welder.project.json`, equips the arm with the existing welding tool and
welds one CAD-derived 2.6 m, 5 mm-leg fillet on a long T-joint. Service connections
and equipment limits use the same welding model as the Phase D cells.

The positioning test exposed a stale motion anchor when a joint-positioning step
handed control back to the handling runner. MissionPlayer now refreshes handling
after positioning and invalidates cached joint-move anchors after other actors
move the robot. Handling's home keeps external axes at their current station while
returning the arm to its saved posture.

Focused positioning completes all six steps in 15.68 simulated seconds, including
the loaded 3 m transfer. The plain coordinated 2.6 m FollowPath passes 2 mm path
and endpoint tolerance, with 2.59979 m supplied by the track, 0.7584 rad minimum
arm limit margin, and no elbow/wrist branch or winding changes. The process variant
checks actual arc-on travel, wire direction, clearance, arm margin and joint
continuity, deposited leg and full bead coverage. The process run passes with
2.599999 m of track travel, 0.7754 rad minimum arm limit margin and 0.00001774 rad
maximum joint step. Its 236.6-second simulated cycle deposits the entire 2600 mm
seam at the requested 5 mm leg, with no arc restart or clearance violation.
Planning remains expensive: 689.93 seconds and 224878 checked poses.

The first coordinated weld reached an arm joint limit despite a clear, accurate
path. `WeldingPlanRunner` now gives external-axis groups their current working
posture as a preference, and whole-path redundancy planning carries that preference
through both the held-parameter solve and its fallback. External axes supply the
remaining travel while the hard TCP position and wire direction remain enforced.
A focused regression fails when posture forwarding is removed and passes three
assertions with it restored. Ordinary groups retain their existing behavior when
no posture is requested.

The full MachineKit, RobotKit (5061), CadBridge (173), Toolpath Motion
(12/2/12/3008), ProcessKit and native CTest (19/19) gates pass. After the posture
fix, affected compiler-only builds pass and CadBridge/Toolpath Motion/ProcessKit
runtime suites pass again. The final MotionKit suite passes 71400 assertions,
including the posture regression. The full app gate exits successfully.


### Phase E boundary — mandatory G16/G17 complete

Compiler-only builds pass for app, RobotKit, MotionKit, CadBridge, Toolpath Motion
and ProcessKit. MachineKit's full `scripts/test-haxeon` passes, including the track
and track-arm examples. Native runtime builds are current and CTest passes 19/19.
Full runtime suites pass: RobotKit 5061, MotionKit 71400, CadBridge 173,
Toolpath Motion 12/2/12/3008, and ProcessKit 56/53/16/106/13/12/19/23.

The complete app ProjectSourceTests run exits 0. It covers ordinary arms/cobots,
both gantry pickers, the four-run/ten-seam gantry welder, both G17 modes, the whole
robot weldment and recovery runs on both backends, air/crater/displaced-workpiece
faults, four-sided post, weave/multipass, mates, mills, virtual homing, screw and
belt routers, CoreXY, mobile missions, controls and background launch. G17's weld
again supplies 2.599999 m through the track, keeps 0.7754 rad arm margin, and deposits
all 2600 mm at a 5 mm leg in 236.6 simulated seconds. The existing post planner
remains expensive but its motion and bead checks pass; inspection confirms that
cell has six owned arm joints and no external-axis posture preference.

Logs are in `/home/joao/dev/materia-cache/claude-scratch/`, with
`gantries-phase-e-*` and `gantries-g17-posture-*` prefixes. The final complete app
log is `gantries-phase-e-app-posture-runtime.log`. No diagnostic selectors or
traces from the topology inspection remain in source. G18 is the optional inverted
arm variant and remains unstarted; mandatory Phase E work is complete.

### Long-weld planning — clearance broad phase

Added lazy world-axis bounds to `ArmClearance.violation()` after the existing
sphere rejection, and compute each body's sphere centre once per configuration.
Bounds only reject a pair when their separation proves the required clearance;
remaining pairs still use the exact convex-hull distance. Sampling, margins, IK
preferences, candidate order and compiled-trajectory validation are unchanged.

The focused G17 2.6 m MuJoCo weld passed before and after the change. Planning
fell from 627.86 s to 385.36 s (38.6% reduction, about 1.63x faster) in these
runs; shared CPU load varied, so these are observed timings rather than a fixed
performance guarantee. Both runs made 161 attempts, attempted 50 candidate compilations,
and checked 224,878 poses. Sampled candidate checks fell from 338.73 s to
158.08 s; final compiled clearance verification fell from 70.42 s to 19.66 s.

Both produced the same -90 degree roll and entry/exit, 2.599998690 m track
travel, 0.775421815 rad minimum arm margin, 0.000017742 rad maximum joint step,
236.6 s simulated cycle, full 2600 mm seam coverage and 5 mm bead leg, with no
clearance violation. RobotKit's focused clearance suite passed 406 assertions,
including a new comparison against direct hull queries over rotated long thin
obstacles and both normal/contact margins. Temporary profiling prints were
removed. RobotKit and the app compiled with `--compiler-only`, including an
app build after removing the instrumentation. No full phase-boundary suites
were repeated.

The remaining search cost includes 49 rejected compiled candidates (the timing
counters do not distinguish compilation errors from subsequent clearance
rejections) and repeated IK along unsuccessful candidates; investigating those
failures is the next
performance follow-up. G18 remains optional and unstarted.

### Long-weld rejection profiling — entry validation experiment

Followed up the 49 rejected compiled candidates with temporary stage/error
tracing. All 49 were compiler failures in operation 1, the approach: 26
joint-limit overshoots, 17 IK-continuity failures and six task-space tolerance
failures. None was a rejection by compiled clearance validation. The original
planner with the clearance broad phase passed the focused G17 weld in 359.66 s
of planning during this investigation (shared CPU load varies).

Tested compiling and clearance-checking the identical entry prefix earlier,
while retaining complete-program compilation and clearance validation for all
accepted candidates. Three placements produced these observed planning times:

| Entry check placement | Planning seconds | Checked poses |
| --- | ---: | ---: |
| Existing full-candidate validation | 359.66 | 224878 |
| Before any seam samples | 358.85 | 140999 |
| After the first 16 seam samples | 348.00 | 142983 |
| Halfway through the first segment | 371.34 | 207854 |

Every completed physical weld passed with the same -90 degree roll, entry/exit,
2.599998690 m track travel, 0.775421815 rad arm margin, 0.000017742 rad maximum
joint step, 236.6 s simulated cycle, 2600 mm seam and 5 mm bead leg, and no
clearance violation. Experimental regressions passed 68 weld-planning
assertions, including prefix compiler/clearance rejection, complete validation
of later failures, and avoiding prefix compilation for quickly blocked seams.

The extra prefix compilations largely consumed the saved seam-check time;
a partial eager-prefix trace measured 31.16 s for just 29 completed prefixes.
The small best-case difference is within the variation seen between runs and
does not justify adding a second compilation path. All experimental runtime
and test changes and timing prints were removed. The committed clearance broad
phase remains the only performance implementation from this investigation.
No full cross-kit phase-boundary gate was repeated.

Further profiling should concentrate on the sampled IK chain and repeated
forward-kinematics evaluation, rather than moving entry compilation earlier.
`KinematicGroup.evaluate()` currently reevaluates a snapshot even when a TCP
query and a clearance query use exactly the same joint state; a future cache
must also account for root-pose changes and mutation of state DOF arrays.

### Long-weld planning — reuse unchanged kinematic snapshots

`KinematicSnapshot.evaluate()` now reuses its existing poses, joint origins and
axes when all state DOF values and immutable root transforms match the last
evaluation. The DOF key is read from the snapshot's already evaluated driving
joint values, so mutating a caller's `q` array cannot silently change the key
and a separate DOF-key copy is unnecessary. Root identity is conservative:
new equivalent transforms cause a recomputation. State/model and dimension
validation still runs before accepting a hit. Compiled models are immutable,
as required by the existing `KinematicModel` contract.

A controlled 128-body/seven-DOF benchmark of 20,000 identical-state evaluations
fell from 0.184 s to 0.0013 s. Changing-state evaluations were 0.180 s before
and after, with identical final poses. An initial separate-copy key added a
small miss-path cost; using the stored driving-joint values removed it.

The final focused G17 2.6 m MuJoCo weld passed and planned in 306.21 s, versus
359.66 s for the preceding uncached diagnostic baseline (14.9% less observed
planning time). An initial cached implementation also passed at 321.74 s.
Shared CPU load varies, so these are observed timings, not a fixed guarantee.
The final run retained all 224,878 checked poses and exactly the same -90 degree
roll, entry/exit, 2.599998690 m track travel, 0.775421815 rad arm margin,
0.000017742 rad maximum joint step, 236.6 s simulated cycle, 2600 mm seam and
5 mm bead leg, with no clearance violation. Planner search, sample spacing,
IK preferences, tolerances and compiled validation remain unchanged.

KinematicsKit passed 325 assertions, including fresh-snapshot comparisons after
in-place DOF mutation, copied states, independent root changes, restoring model
roots, and invalid state dimensions. Jacobians and multi-leader/downstream
couplings are covered, including changing DOFs while a combined joint's value
stays constant. RobotKit's focused clearance tests passed 406 assertions and
MotionKit's external-path posture regression passed three. KinematicsKit,
RobotKit, MotionKit and the app compiled with `--compiler-only`. No native
sources changed and no full cross-kit phase-boundary gate was repeated.


### G18 — inverted arm on an XYZ overhead gantry (2026-10-11)

Rebased `gantries` onto local main `9b0f5e935` before starting G18.
`examples/overhead-arm` suspends the complete Reach900 industrial arm from a
bored adapter on the gantry's Z carriage. The physical mount is inverted, not
just the preview camera. X/Y travel is 3000/1500 mm, Z travel is 300 mm, and the
800 mm tabletop extends 100 mm beyond each horizontal travel edge. The arm's
optional inverted ready pose changes only its initial wrist coordinate; the
floor-mounted examples retain their original pose and physical joint limits.
The example appears in the app's Start catalogue and the MachineKit build/smoke
suite. It exports the whole assembly, sensed suction tool and six-step mission.

Fifteen analytic reach witnesses cover the table corners, edges and interior,
including the border outside external-axis travel. Stations lower Z by 150 mm.
On MuJoCo the arm picks near one corner, carries the part to the opposite corner
and places it; all six steps complete in 24.9 simulated seconds. Like G17, this
physical handling acceptance uses MuJoCo: the deterministic backend does not
support the compound-body contacts needed by the assembly-owned table.

The coordinated diagonal FollowPath is 2.86749 m, more than twice the stated
1.2 m conservative arm reach. All three external axes supply over 80% of their
corresponding task displacement. Observed TCP error is 0.05752 mm (2 mm limit),
minimum arm limit margin 0.29440 rad (0.15 rad requirement), and maximum arm
joint step 0.00210 rad (0.05 rad limit). Geometric IK branch labels remain fixed;
the wrist winding is checked separately. Supported motion uses analytic IK.
The full arm, gantry, table and inventory participate in continuous clearance
certification and feedback checks. The stated planning margin is 2 mm: the
existing switch-trigger/pinion gap is nominally 3 mm, so this leaves positive
room for the continuous displacement bound without ignoring collision pairs.

The accepted path's certified duration is 36.776 s. Its initial time law needed
two constraint-tightening passes before satisfying acceleration limits. This is
functional G18 acceptance, not a no-retry or planning-time performance claim.
Measurements ran on the shared, non-quiet host.

The example exposed two real integration issues after automatic homing.
RRT-Connect now snaps only floating-point residue at joint stops, preserving the
caller's arrays and rejecting real overtravel; its endpoint regressions pass.
Mission joint-move planners now use the live model/calibration revisions and
recreate their cached compiler after a reference change, rather than stamping
all moves with calibration revision zero. G18's homing-to-positioning mission
covers that handoff.

The full MachineKit suite passes, including the new assembly check. MotionKit
passes 1,224,709 assertions and CadBridge 178. Toolpath passes Motion 18,
accuracy 2, machining 12 and scenarios 3,020 assertions. The app and all
three dependent test packages compile with `--compiler-only`. The app's complete
native runtime was rebuilt; standalone RobotKit and MotionKit native CTest each
pass 16 tests. RobotKit's test executable needs a 64 MB stack on this host (its
large test stack frame overflows the default 8 MB stack).
The full app integration run passes, including G18 and the existing floor arms,
pickers, welders, CNC, tending and mobile checks. G17 retains its established
232.5 s cycle for the 2,600 mm weld.

The additional full RobotKit Haxe gate passes from both the repository root and
`robot/tests` (5,461 assertions per run). Its two
failures were test defects: `testProcessChannelDeployment` assumed the working
directory was `robot/tests`, and `RuntimeEndpointTests` compared a snapshot
from a live owner with later reads after stopping it. The deployment lookup now
supports the repository root and test directory, matching the adjacent tests;
the endpoint check joins the owner before taking its reference observation.
Logs are in `/home/joao/dev/materia-cache/claude-scratch/g18-*`.
