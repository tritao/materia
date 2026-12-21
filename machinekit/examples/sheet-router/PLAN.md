# Full-sheet CNC router plan

**Goal.** A full-sheet CNC router for wood, wood panels and plastics, designed in materia from
real catalogue-class parts and **built for real**. It runs on our own control stack (MotionKit,
RobotKit runtime, RKD6, our board), not LinuxCNC. In the editor it cuts a nested sheet the way the
real machine would, with tool changes, hold-down and dust extraction modelled. On the shop floor
the same programs, limits and checks drive the physical machine.

1. A moving gantry rides on a welded steel frame. Y (the long axis) has two drives on helical
   racks; X uses the same rack; Z is a ball screw. All four axes are AC servos.
2. An ISO30 automatic tool-changer (ATC) spindle and a linear tool rack are fitted from the start,
   with a fixed tool-length setter. The tool change is a machine sequence with sensors and fault
   handling, not an operator handshake.
3. A zoned vacuum table holds a bleeder spoilboard. Extraction goes through a dust shoe that lowers
   for cutting and lifts for tool changes.
4. Sheet-goods CAM takes DXF or CadKit parts, nests them on the sheet and cuts them. Profiles get
   tabs or onion skins, leads and ordering, with feeds from a chip-load model. The simulation
   checks that every part freed by a cut is still held.
5. Our board generates step and direction pulse trains for the servo drives in hardware, reads
   their encoder outputs back and handles machine I/O. A hard-wired safety chain stops the machine
   independently of all software.
6. The machine is built from a fabrication pack (BOM, cut lists, plate DXFs, weld and alignment
   procedures) and commissioned against acceptance tests. Measured cycle times and following
   errors are compared with the simulation.

**Target work:**
- nested cabinet and furniture parts from 18 mm plywood and MDF;
- signs and pockets in solid wood;
- acrylic, HDPE and PVC foam sheet;
- spoilboard surfacing.

Aluminium is not a target. Occasional light cuts in aluminium composite panels and thin sheet are
allowed, but nothing is sized for them.

**Sheet sizes:** typical EU sheets fit the **work area** of 2600 × 1600 mm (Y × X):
- 2500 × 1250 plywood;
- 2440 × 1220 MDF and OSB;
- 1525 × 1525 birch plywood;
- 1525-wide sheets up to 2600 long.

The length is a parameter. 3050 × 1525 needs Y = 3150 mm, which changes only the frame, the racks,
the rails, the table segments and the cable chain (SR-D1).

The work spans kits:
- `machinekit/haxe/src/machinekit/routing/` (new): ATC spindle, tool rack and forks, tool
  setter, dust shoe, vacuum table, zones and spoilboard;
- `machinekit/.../motion`, `transmission`, `gantry`, `structural`, `power`, `control`: servo
  axes, helical racks, reducers, rail sizes, cable chains, steel gantry, electrical and safety
  parts;
- `machinekit/examples/sheet-router/`: the `SheetRouter` assembly, checks, preview, project,
  fabrication pack;
- `camkit` / `toolpathkit`: sheet operations, nesting, router tooling, feeds;
- `cadkit`: DXF import, plate drawings;
- `stockkit` and `app`: stock at sheet scale, freed-part hold-down check;
- `robotkit` device protocol, board firmware and runtime: hardware step and direction output,
  encoder feedback, drive I/O, spindle, ATC and vacuum channels, first hardware release of RKD6;
- `motionkit`: ATC sequence, probing and tool measurement.

## What exists

Surveyed 2026-10-19 on local main 37049c103.

**Machines and parts (main).**
- `gantry/Gantry.hx` (`Gantry(spec:GantrySpec) extends AxisBuilder`):
  - travel X/Y/Z, `dualY`, `racking`, a `head` (none, C or CA), `GantryDrive { Screw | Belt |
    Rack(moduleSize, pinionTeeth, width) }`;
  - it builds an aluminium T-slot frame, a beam on feet, MGN12/HGR15 rails and a `RobotFlange`;
  - **it is hard-wired to steppers.** Axis motors are `NemaStepper` (`AxisBuilder.hx:238` casts to
    it), drivers are TMC2209/DM542, brackets are aluminium boxes. There is no gearbox stage and no
    steel structure.
- `AxisBuilder`:
  - `slide`, `driveScrew`, `driveRack(axis, id, motor, pinion:SpurGear, pose, rackSide, rackId,
    rack, rackParent, driverForMotor)`, `rackPlacement` (phases the rack to a pinion tooth),
    `turnWithBelt`, `addHomeSwitch`.
  - `MachineAssembly`: `addMotor(…, ?gearbox, ?processVelocity)`, `addEncoder`,
    `bindMotorBrake`, `addCylinder`, `addTripSwitch`, `homeAfter`, `addAtSpeed`, `addPresence`,
    `addTransmission`, `addBomItem`, `billOfMaterials()`, `massProperties()`.
- `transmission/Rack.hx` and `SpurGear.hx` give straight involute teeth only. The rack has an
  assumed efficiency of 0.95 and is "rigid". `motion/Gearbox.hx` is a generic cylinder
  (ratio, efficiency) with no backlash or stiffness.
- Rails: MGN9C, MGN12C/H, HGR15 (`motion/LinearRailSystem.hx`, assumed). Screws: SFU1605 with
  BK12/BF12. Servos: `ServoMotor` GENERIC-SERVO-50 to 750 W (LV and HV windings). Drivers:
  `MotorDriver` AC-SERVO-AMP, 400V-SERVO-AMP and others, unverified. `ProximitySwitch`,
  `LimitSwitch`, `EncoderPart`, `ShaftBrakePart`.
- Spindles:
  - `milling/SpindleCartridge` + `Er20Holder`;
  - `Bt30Cartridge` (a packaging study), `Bt30SpindleMotor` (2.2 kW assumed);
  - `MillPowerDrawbarPart` and `MillDrawbarLayout.theoreticalPushForce`;
  - `MillSpindleHead` is "ATC-ready packaging"; its release joints are inspection motions only.
- Structure:
  - `structural/` `RectTube`, `RoundTube`, `Angle`, `Channel`, `FlatBar`, `TSlotExtrusion`;
  - `FrameAssembly` (`member(name, start, end, profile)`, `cutList()`);
  - `WeldedFrame` with weld seams through `welding/Weldment`, used by
    `examples/picking-station`;
  - `MillLevelingFoot` (concept, no load rating).
- FEM: `examples/bench-mill/fem` (Gmsh + CalculiX C3D10, static compliance budget, reactions,
  modes). **Mill-specific**: `MillFemExport.hx` hard-codes the mill's casting part ids.
- Pneumatic and vacuum: `AirSupply`, `PneumaticManifold`, `SolenoidValve`, `PneumaticCylinder`,
  `RoutedHose`, `VacuumGenerator` (ejector), `SuctionCup`, `VacuumControlValve`,
  `VacuumPressureSensor`.
- Power and control: `power/` (`AcMains`, `ThreePhaseRectifier`, `Inverter`, …),
  `control/CncController(axes=4, inputs=16, outputs=16, valves=8)` (a CAD/BOM cabinet with no
  wiring semantics), `RobotController`.
- Build outputs:
  - BOM: `component/Bom.hx`, `AssemblyInventory.billOfMaterials`;
  - STEP: `Shape.exportStep`;
  - drawings: `cadkit/drawing/Drawing2D.of(FlatPattern)` → `Dxf.write` (R12) and `Svg.write`,
    for flats and panels only;
  - cut lists: `FrameAssembly.cutList()`.
- Templates:
  - `examples/cnc-router/CncRouter.hx`: desktop, 300 × 300 × 80, 4040 frame, MGN12, NEMA 23,
    dual-Y screws, home switches, spoilboard plate, `EndMill`/`TwistDrill`;
  - `examples/gantry-picker`, `examples/gantry-welder`;
  - `examples/overhead-arm` uses `Rack(2, 20, 20)`.

**Homing and squaring (main, `GANTRY_PLAN.md`).** G10 switch parts and readings, G11 referenced
state and `HomingCycle`, G12 dual-drive squaring with a one-sided hold and a 1 mm racking
regression, and G13 device homing on RKD6 are all done, **in simulation and on the virtual device
only**.

**Programs and CAM (main).**
- `camkit` `CamJob(safeZ, spindleRpm, …)`:
  - one spindle speed per job, always M3, no coolant;
  - operations `profile` (outside, inside, on; step-down; vertical plunge), `profileFace` (holes
    first), `pocket` (offset rings or scanlines, ramped entry ≤ 10 %), `pocketFace` (islands),
    `drill` (single plunge);
  - arc fitting and G64 blending.
- Absent from CamKit: tabs, onion skin, leads, helical entry, ramps on profiles, climb or
  conventional choice (direction follows vertex order), surfacing, V-carve, chamfer, peck drilling,
  per-operation speed, tool selection. Input comes from sketches and horizontal CadKit faces;
  `CamSheetProfiles.fromPlan` handles rectangles only.
- **No nesting** anywhere. `manufacturingkit/.../sheet/SheetCutPlan` holds hand-authored
  guillotine plans (rectangles, kerf, 0/90°).
- **DXF and SVG are export only.**
- `toolpathkit`:
  - `ToolpathOp` (`Move`, `MachineMove`, `Spindle`, `Coolant`, `ToolChange`, `ToolLengthOffset`,
    `Dwell`, stops);
  - `MachineBinding` takes exactly three axes;
  - `Tool(number, length, diameter, ?cutter)`, `ToolLibrary` (a map), `CutterProfile` (flat, ball,
    bull nose, vee, tapered ball) with shank and holder zones;
  - no flute count, helix, up-cut or down-cut, chip load or feeds model.
- `cnckit`: a LinuxCNC dialect reader and writer (G0–G4, G17–19, G28/30, G40–43, G53–59, G61/64,
  G73/81/82/83, M0–M9, M30) and a `CncController` with work offsets and tool lengths. G38, G10 L,
  G92 and M64/65 are rejected or absent.
- Motion: `ToolpathLowering` joins moves into paths up to barriers; `ProgramPlanner` plans about 1 s
  ahead on a worker.
- `PlanCheck` checks:
  - drive torque against the stepper pull-out curve or servo peak/rated torque;
  - step slip;
  - compliance and backlash deviation;
  - a flat cutting-force allowance.
- `MachiningRun`: feed hold, restart at a line, continuation with tool reload. `CncPanel`:
  5–200 % override.
- Tool change: `ToolChange` lowers to `WaitInput("cnc.tool_change.N")`, answered by a simulated
  operator in `app/CncProgramPlayer.hx`.
- Channels (`ToolpathChannels.hx`): `spindle.direction/speed/at_speed`, `coolant.*`,
  `cnc.operator.resume`, `cnc.tool_change.N`.

**Stock and app (main).**
- StockKit is a tri-dexel on one uniform lattice in 16 × 16 ray tiles. It costs 48 B per interval
  plus 12 B per ray (`stockkit/docs/PLAN.md`); the largest measured case is 200 × 200 mm at
  0.1 mm, 244 MB.
- `app/MachiningStock` sweeps the tip each tick with spindle +Z, plus a target stock on the same
  lattice. `STOCK_SPACING = 0.0005` is hard-coded (`CncProgramPlayer.hx:109`).
- Estimate, not measured: a 2600 × 1600 sheet costs about 1 GB per stock at 0.5 mm Z-only and about
  250 MB at 1 mm, before the target and snapshots.
- `SceneArtifactMachining` (`projectkit/.../SceneArtifact.hx:697`): one G-code program, three
  prismatic axes, one work offset, one target. The machining JSON is **capped at 8 MB**
  (line 846).
- Materials: `plywood-birch` (look and density only). There is no MDF or acrylic, no cutting-force
  or spindle-power model, and no dust or chip model.

**Device and hardware (main).**
- RKD6 (`robotkit/runtime/DEVICE_PROTOCOL.md`, `schema/device_wire6.wire.idl`):
  - protocol 16, up to 64 actuators;
  - polynomial segments (degree ≤ 5) evaluated on the device, with commit and replace;
  - clock sync (`clock_estimator6.cpp`);
  - `State6` reports position, velocity, effort and step count. **There is no encoder count.**
  - up to 64 inputs with edge capture, 32 output channels with safe values and a stop policy,
    `Sensor6` slots, homing messages;
  - transport is **serial only** (`device_serial_endpoint.cpp`). The doc says the wire format
    freezes at the first hardware release, and none has shipped.
- Device-side safety (`src/scheduled_core.rs`): `StopReason { Underflow, LinkLost, Abort, Stop,
  EmergencyStop, DualDriveSkew, ProcessFault }`, a link-loss lease, safe values on stop. The
  dual-drive skew guard and squaring relaxation live in `StepGenerator`.
- Host-side safety: limit-switch faults, referenced gating, following error (`EncoderMonitor`) and
  `HomingCycle`.
- Board: `robotkit/device_protocol/boards/nucleo-g474re` is a **UART stub**:
  - 921600 baud, 2 joints, degree 1, 8-segment queue;
  - `step_pulse`, `step_count`, `set_digital` and `set_analog` are no-ops;
  - inputs are marked "hardware unverified".
- Step generation is a software tick at 40 kHz (`src/step_generator.rs`). Timer and DMA step output
  is planned in `TRANSMISSION_PLAN.md` X6, not done.
- Absent: quadrature input, CAN, EtherCAT, RS485/Modbus RTU, servo-drive interface (enable,
  alarm, ready), MCU watchdog, hardware e-stop input, STO.
- Modbus TCP exists host-side only (`processkit/.../modbus`). The EtherCAT stub is
  `machinekit/control/erob/ERobDriveInterface.hx`.
- **Nothing in the repo has driven a real motor.** Multi-board synchronisation does not exist.
- `robotkit/plans/TOOL_CHANGE.md` is about robot end-effector exchange (`ToolChangeTransaction`,
  `ChangerLockObservation`), not spindle ATC.

**Conventions.** Plan format and working rules as in `examples/lathe/PLAN.md`. Registration:
- `machinekit/scripts/build-examples`; `machinekit/tests/haxeon.json` source roots and
  `MachineKitSmoke.hx`;
- `app/src/editor/ExampleCatalog.hx`; `ExampleBrowser.categoryOf` ("Machining");
- `app/tests/src/tests/StartPageTests.hx:58` asserts **exactly 3 machining families**, so it must be
  updated;
- `app/haxeon.project-source.json`, `app/tests/project-source/haxeon.json`,
  `ProjectSourceTests.hx` (`suite`, the `router` group).

## What is missing

**Parts:**
- HGR20/25 rails and blocks; helical racks and pinions with a preloaded pinion mount;
- planetary reducers with backlash and stiffness; servo axes in `Gantry`/`AxisBuilder`;
- a steel gantry beam and side plates; cable chains;
- the ISO30 ATC spindle, tool holders, collets, tool forks, rack and rack cover; a tool-length
  setter;
- the dust shoe and its lift; the vacuum pump, plenum, zones and zone valves; the spoilboard;
- the VFD, safety relay, e-stop devices, contactors, STO wiring, cabinet hardware and levelling
  feet with load ratings.

**Control:**
- hardware step and direction pulse trains; encoder feedback; drive enable, alarm and ready;
- analog spindle speed; the ATC sequence; vacuum zones; dust-shoe and extractor interlocks;
- tool-length measurement; a hardware e-stop input and watchdog;
- the first frozen RKD6 release.

**CAM:**
- DXF import and nesting;
- tabs, onion skin, leads, cut direction, ordering for small parts, per-operation speed, peck
  drilling, surfacing;
- router bits with flutes and helix, a chip-load feeds model, cutting forces for wood and plastics.

**Simulation:** stock at sheet scale; freed-part hold-down; programs larger than 8 MB; more than
one work offset.

**Build:** plate drawings for outsourcing, weldment drawings and a jig layout, the rail alignment
procedure, the electrical schematic and wire list, the commissioning procedure.

## Decisions

**SR-D1. Envelope: work area 2600 × 1600 mm (Y × X), Z 250, length parametric.**
- Y is the long axis carried by both gantry sides, and X is along the beam. This matches
  `GantrySpec`.
- The gantry span is the expensive parameter, because the beam and side plates and their
  stiffness grow with it. The length only adds frame, rack, rail, table and cable chain, so Y is a
  `SheetRouterSpec` parameter: 2600 by default, 3150 for 3050 × 1525 sheets. Every check runs at
  both.
- Y travel = work area + the tool-rack zone at the rear (SR-D5), 2900 mm by default (3450 mm for the long bed).
- Z: 200 mm travel, with approximately 149 mm moving-plate clearance above the spoilboard
  at full Z. The eight rack poses fit; the real tool-length range remains provisional.
- **Rejected:**
  - a 1300 mm span (4 × 8 only): it cannot take 1525-wide sheets;
  - a moving table: it doubles the footprint at this size.

**SR-D2. A welded steel frame. Rail seats are set by replication against references, not
machined.**
- The base is rectangular steel tube welded in a jig (`WeldedFrame`), with levelling feet and
  integral table supports. Y rails sit on steel flat-bar pads welded to the long sides.
- We cannot machine 3 m surfaces, so we follow the bench mill's replication route (its README,
  "Precision interfaces"):
  - the pads are left low;
  - a thin epoxy layer is cast under each rail pad;
  - **height and twist** are set with a precision level and a straightedge;
  - **straightness and parallelism** come from a reference edge: the first rail is aligned to a
    tensioned wire or a laser line, and the second to the first with a gauge bar and a dial
    indicator on a block;
  - self-levelling epoxy gives flatness to gravity, not straightness, so straightness always comes
    from a reference.
  - the shared rail mount (side bar, push screws, assembly sequence, metrology) is planned in
    `machinekit/RAIL_MOUNTING.md`; the router adopts it after the bench mill (RM6).
- DIY route approved 2026-10-20: full tack/jig, balanced 5 mm stitch welds, interpass
  cooling/light peening under the WPS; commercial car-bottom thermal relief preferred,
  VSR fallback; rest and repeat surveys before continuous epoxy-levelled rail seats.
  No large machining centre for the base. Adjustable jack-screw/shim pads are the alternative.
  [DIY_ROUTE.md](fabrication/DIY_ROUTE.md) specifies pour, metrology and release gates.
- Fatigue duty approved 2026-10-20: **100 million full-load reversals**, using
  3 m/s² inertia plus the cutting allowance. Apply the EN 1993-1-9 FAT36
  variable-amplitude cut-off (12.669 MPa with γMf=1.15), not the provisional
  ten-million-cycle duty. Qualified reaction tables and required 6/8 mm local
  details are in [the weld packet](fabrication/WELD_QUALIFICATION.md).
- Filling the tubes for damping (sand or a polymer concrete) is decided by SR5 modal results, not
  up front.
- Gantry side plates, Z plate and bearing plates are laser-cut steel or aluminium plate with
  machined faces, **made by a service** from our plate DXFs (SR6).
- **Rejected:**
  - a mineral casting (3 m molds and tonnes of casting for a wood router);
  - an aluminium extrusion frame (flex and creep at the rail joints over 3 m);
  - a bolted steel frame without replication (rail straightness would follow the tube).

**SR-D3. The beam and Z come out of a stiffness budget, not a catalogue habit.**
- The default beam is a steel RHS 200 × 100 × 6.3.
- Bending is not the issue. A simply supported estimate gives about 11 µm at 300 N mid-span over
  1.9 m (I ≈ 1.87e7 mm⁴, E 210 GPa). We expect the side plates, torsion from the Z overhang, the
  rail blocks, the pinion preload and the Z stack to dominate. SR5 measures where the compliance
  sits, as the bench mill's FEM does.
- Steel and aluminium have nearly the same stiffness per mass. Steel is cheaper and weldable;
  aluminium arrives with machined faces. The beam material is decided in SR5 from the budget and
  the moving mass (acceleration), and both stay valid `SheetRouterSpec` options.
- Approved 2026-10-20: static tool-tip stiffness ≥ 2 N/µm in X and Y at full Z;
  motion-induced contour deviation ≤ 0.05 mm and rapid-to-cut residual ≤ 0.05 mm
  at the governing pose under the real planner limits (3 m/s², 20 m/min contour,
  40 m/min rapid, configured jerk). Use jerk-limited contour timing, with per-move
  ZVD input shaping as fallback. Modal frequencies are reported, not acceptance gates.
- Evidence: `1ba79b551`; the 0.05 mm motion allocation is user-approved, not a
  finished-part tolerance. Required planner dependency:
  [ONLINE_MOTION.md OM-R1](../../../motionkit/plans/ONLINE_MOTION.md)
  (`bb44eaf04`): jerk-limited path timing and optional ZV/ZVD stage.
- Before cutting acceptance, SR6-C measures built-frame and gantry modes and
  damping at governing poses; measured values replace the assumed 1% damping
  and model frequencies, tune the shaper, and re-check both 0.05 mm limits.

**SR-D4. Servo axes use planetary helical-rack XY drives and a direct ball-screw Z.**
- Rack: helical normal module 1.5, helix 19°31′42″, 20 pinion teeth: exactly
  100 mm per pinion turn. Y has 5:1 reduction (20 mm/motor turn); X has 7.5:1
  (13.333 mm/motor turn), selected by the SR4 torque screen.
- Y uses two 750 W servos, X one 750 W servo. Z uses a braked 750 W servo and
  the 1610 ball screw. Bought-part ratings/dimensions require supplier qualification.
- Planetaries have an assumed 3 arcmin backlash, 12,000 N m/rad output stiffness,
  95% efficiency, 80/160 N m rated/peak output torque and 1500/2000 N axial/radial
  bearing limits. The rack's separate 95% efficiency gives 90.25% through XY.
- **Pinions are preloaded into the racks.** The selected spring-stack reference has
  550 N initial spring force, 4000 N/mm rate and 0.5 mm working stroke. The 70/100 mm
  spring/pinion arms give 385 N at the pinion. Its equivalent tangential compliance,
  reducer torsion, rack mesh stiffness and both rack/pinion and reducer backlash reach
  the planner. These are required spring-stack properties, not a qualified supplier part.
- Helical thrust and the preload's opposing-flank tooth loads enter the SR4 bearing,
  Lewis bending and Hertz contact screens. No contact-ratio load-sharing credit is taken.
- The screen uses 3 m/s², 300 N cutting allowance, 30 N guide/seal drag and **1.5
  torque reserve**, with a 100 mm loaded out-and-back and one second powered dwell.
  It separately checks sustained cutting. SR13 replaces the cutting allowance.
- XY retains 40 m/min: 2000 motor rpm in Y and 3000 in X. Z rapid is 10 m/min
  at 1000 rpm with the 1610 screw and 390 mm fixed/free shaft. The revised SR4
  checks critical speed, torque, brake demand and the actual screw lead.
- The matched belt-reduction proposal has 300 mm free spans and assumed EA=100 kN.
  It has more elastic compliance than the planetary and requires 159/239 mm driven
  pitch diameters in place of the 80 mm housing. Its mount, tooth capacity and supplier
  belt data are unqualified, so the planetary remains selected. Belt tooth clearance
  is included; zero backlash is not assumed.
- The drives close their position loops in pulse-train mode; the board sends pulses
  and reads encoder output (SR-D7). SR4 does not qualify servo tuning or following error.
- **Rejected by the SR4 screen:** the original 400 W X at 5:1 and dual 400 W Y motors
  at 3 m/s². Insufficient preload is a separate named failure. Long screws on X/Y,
  long axis belts, straight racks and closed-loop steppers remain outside this concept.

**SR-D5. An ISO30 ATC spindle and a linear rack at the rear of the bed from v1.**
- Spindle (assumed):
  - air-cooled ISO30 ATC electrospindle, about 6 kW S1, 18–24k rpm, 400 V three-phase;
  - pneumatic tool release at 6 bar with cone purge;
  - three sensors: clamped, unclamped, no tool.
- It runs on a VFD with a braking resistor and STO. The spindle must not need key orientation for
  the tool change; we choose a spindle whose datasheet confirms that.
- Tool rack (assumed): 8 forks gripping the holder's V-groove, in the rack zone behind the work area
  (SR-D1), with a pneumatic dust cover.
- Holders: ISO30 with ER32 collets and retention knobs of the spindle's form.
- The tool setter is a fixed length-measuring switch beside the rack. A tool's length is measured
  when it is loaded into a pocket and checked on request. A broken-tool check after each tool is an
  option in the sequence.
- The tool table maps tool to pocket, length, diameter, cutter, holder and life count. Pocket
  occupancy is machine state, persisted on the machine and in the simulation. Returning a tool to
  an occupied pocket is refused.
- The change is a **machine sequence**, the same in the simulation and on the machine (SR7):
  1. check independent VFD zero-speed and spindle-stopped feedback, air pressure and axis lease; raise the dust shoe;
  2. open the rack cover;
  3. move above the current pocket and lower vertically into its top-loading fork;
  4. release, confirm unclamped, and lift Z clear;
  5. move over the new pocket, descend, and clamp with purge off;
  6. confirm clamped and tool present;
  7. lift vertically clear of the fork, measure at the setter, park and close the cover; keep the shoe raised until the cutting approach;
  8. persist ownership and measured length, apply H in SI, then acknowledge the matching change request.
- Every step has a timeout and a named fault: tool lost, pocket not empty, clamp not confirmed,
  cover not open.
- **Rejected:**
  - ER spindle with manual changes (you asked for ATC from the start);
  - a carousel on the gantry (moving mass on the carriage, harder to build);
  - HSK (more expensive and not needed for wood).

**SR-D6. A zoned vacuum table from v1. Every freed part is checked for hold-down.**
- The table is an MDF bleeder spoilboard over a grid plenum split into zones (6 assumed), each on a
  valve. A side-channel blower (5.5 kW and about 300 m³/h, assumed) suits bleeder boards, which
  leak a lot.
- A zone valve is an output channel; the vacuum level is a sensor with a fault threshold.
- Holding force is the vacuum level times the part's contact area, reduced by bleed losses through
  open kerfs. Lateral resistance is that force times a stated friction coefficient.
- As a program runs, the simulation finds parts that the cut has **freed** (connected pieces of
  stock no longer joined to the sheet). It compares each part's lateral hold with the cutting force
  on its last cut. A part that would slide is reported with its name, the program line and the
  remedy: onion skin, tabs, or cutting it earlier.
- Spoilboard surfacing is a standard job, and its measured height becomes the Z reference of the
  table.
- **Rejected:**
  - T-track and clamps only (no nested cutting);
  - pods (a nesting router does not use them).

**SR-D7. Our stack drives the hardware. The board generates pulses and reads encoders, the drives
close the loops, and EtherCAT comes later.**
- The board (STM32G474 on a carrier) evaluates RKD6 segments as now and emits step and direction
  pulses from **hardware timers** (output compare or DMA), differential, at ≥ 200 kHz per axis.
  - At a drive electronic gear of 5000 pulses per motor turn and 20 mm per turn, that is 4 µm per
    pulse and 167 kHz at 40 m/min.
- It reads each drive's A/B encoder output on hardware quadrature timers. Following error is
  measured **on the device** (commanded pulses against counted feedback), with a stated bound per
  axis as a `StopReason`. `State6` gains encoder counts.
- Per drive: enable output, alarm and ready inputs, alarm reset.
- Spindle: analog 0–10 V speed from the DAC plus run, direction, fault, at-speed and zero-speed
  signals, mapped to the existing `spindle.*` channels. VFD Modbus RTU is a later diagnostic, not
  the control path.
- Fast inputs stay on MCU pins with edge capture: homes, setter, probe. Slow I/O (ATC sensors,
  vacuum zones, valves, cover, shoe, extractor, lamp) goes through SPI I/O expanders on the
  carrier at 24 V.
- The pin and timer map for 5 step outputs (4 axes + 1 spare), 4–5 quadrature inputs, DAC, UART and
  SPI is checked against the G474 before the carrier is drawn (SR15). If it does not fit, a second
  MCU for I/O is the fallback.
- Link: isolated serial (RKD6 as now). The VFD and servos are noisy, so the link and I/O are
  galvanically isolated.
- This release **freezes the RKD6 wire format** (the protocol doc's own rule). Additions go in
  before SR16 closes.
- **Rejected for v1:**
  - EtherCAT CiA402 CSP drives with host cyclic setpoints (`LANE_A` LA-D1). That needs a real-time
    Ethernet master on PREEMPT_RT, a different device class and new homing, and would replace the
    tested device-evaluated trajectory path. It is planned as Phase F.
  - Analog ±10 V velocity drives: the position loop would sit on our board, which is more risk than
    pulse-train drives.
  - Software step generation: 40 kHz is far too slow.

**SR-D8. Safety is hard-wired and independent of software.**
- Dual-channel e-stop buttons (cabinet, gantry pendant, rack end) go to a safety relay that
  removes **STO** from all servo drives and the VFD and drops the main contactor.
- It is a stop category 1 (controlled stop, then STO) with a delayed release sized for the spindle
  braking time. Category 0 applies on relay fault. The Z brake engages with STO. The target
  architecture is ISO 13849 PL d (assumed), checked in SR17.
- **Tool release is interlocked in hardware:** the release valve's power passes through the VFD's
  zero-speed contact and the safety relay, so no software fault can release a tool at speed.
- Software is the second layer:
  - an MCU watchdog that drops enables and outputs;
  - the RKD6 link-loss lease (exists);
  - limit switches, referenced gating and soft limits;
  - the device-side following-error stop;
  - the dual-drive skew stop (exists).
- The board reads the safety relay's state. It never closes the safety chain.
- Guarding v1: e-stops, gantry trip bars at both ends, and a marked operator zone. Light curtains
  or pressure mats are a Phase F option with interfaces reserved in the cabinet.
- Dust is a fire and health hazard. The extractor is interlocked to run while the spindle runs,
  and the cabinet is sealed from dust.
- Wiring follows EN 60204-1 practice. The machine is for our own use; CE marking is out of scope.

**SR-D9. Sheet-scale stock: StockKit stores uniform tiles once.**
- A full sheet at 0.5 mm Z-only costs about 1 GB per stock, and the app also keeps a target.
- StockKit gains **uniform tiles**: a 16 × 16 ray tile whose rays all carry the same intervals (an
  untouched slab, or fully removed) is stored as one record, and becomes dense when first cut. Kerf
  lines of a nested sheet touch a small fraction of the tiles, so memory follows the cut length,
  not the sheet area.
- The target is held per part (a nested part's own region), not as a second full sheet.
- Contours are rebuilt per touched tile on the existing preview worker.
- The machining program moves out of the scene JSON into its own artifact file, removing the 8 MB
  ceiling. A job carries several work offsets.
- **Rejected:**
  - a coarse 2 mm lattice (tab and onion-skin thickness need ≤ 0.5 mm);
  - a separate 2.5D height field (a second stock type for one machine; uniform tiles help every
    large stock).

**SR-D10. Sheet-goods CAM is native CamKit. External G-code is accepted through the LinuxCNC
dialect.**
- Inputs:
  - DXF import in CadKit (lines, arcs, polylines with bulges, circles, layers mapped to
    operations);
  - CadKit parts (horizontal faces, sketches);
  - `SheetCutPlan` placements.
- **Nesting** (SR12): true-shape nesting of part outlines with holes, rotation steps, grain
  direction per part, part spacing from the tool diameter, and an edge margin.
  - Method: no-fit polygons with a placement heuristic, plus a search over the order. Parts placed
    inside other parts' holes come later.
  - Output: a `SheetCutPlan` with free-form placements, plus the offcut.
  - References for ideas, licences to check before reading code: SVGnest (MIT), Deepnest,
    libnest2d (LGPL).
- Sheet operations (SR11):
  - profiles with tabs (count, length, thickness, auto-placed on long straight edges) or an onion
    skin with a final skin pass;
  - lead-in and lead-out (arc or line) and ramped entry on profiles; climb or conventional per
    operation;
  - inside features before outlines, small parts before large ones, and a freed-part order that
    cuts small parts while their neighbours still hold them;
  - pockets with per-operation spindle speed; peck drilling; spoilboard surfacing.
  - V-carve and chamfer come later.
- Tooling: router bits with flutes, helix sense (up, down, compression), cutting length, holder and
  collet.
- Feeds: chip load per tooth by material and diameter (assumed tables, marked), so feed = rpm ×
  flutes × chip load. A cutting-force model gives spindle power and hold-down force. MDF,
  plywood, solid wood, acrylic, HDPE and PVC foam are added to `MaterialLibrary` with cutting data
  marked assumed.
- External G-code (VCarve or Fusion LinuxCNC posts) runs through `cnckit`. `M6` maps to our ATC
  sequence, and G-code that our machine cannot honour is rejected by name.
- `MachineBinding` stays three-axis; the rack zone and setter are machine state, not program axes.

**SR-D11. The physical build is a deliverable of the repo.**
- `SheetRouter` produces a fabrication pack:
  - a BOM with Buy, Make-by-service and Make-ourselves categories;
  - frame cut lists and weld seams (`WeldedFrame`);
  - plate DXFs with hole tables (the gantry side plates, Z and bearing plates are planar parts, so
    they go through `Drawing2D`);
  - STEP of every made part;
  - a frame jig layout; rail-pad replication and alignment procedures; an assembly order;
  - an electrical schematic and wire list (SR17);
  - a commissioning checklist (SR21–SR24).
- Every catalogue row we buy is checked against the vendor datasheet before ordering. Its
  `ValueBasis` moves from Assumed to Catalog, and the check stays in the repo.
- Dimensioned 3D-to-2D assembly drawings are not needed: STEP + plate DXFs + procedures cover it.

**SR-D12. Calibration is modelled and measured.**
- Each rack axis gets a pitch error table, measured with a calibrated steel rule or tape and a
  microscope or camera, and applied in the runtime like screw mapping.
- Gantry squareness is set by G12's per-side home offset, measured with the diagonal method and a
  test cut.
- The tool setter's height comes from the surfaced spoilboard.
- Acceptance (assumed): ±0.1 mm over the work area, ±0.02 mm repeatability, a 1500 × 1000
  rectangle square to 0.1 mm on the diagonal difference.
- Simulated and measured following error, cycle time and hold-down are compared and reported.

**SR-D13. Generic names in code.** No trade names in identifiers or catalogue rows; vendors appear
only as sources in docs. Standards (ISO30 / ISO 7388, ER collets, EN 60204-1, ISO 13849) are fine.

## Test jobs

- **Nested cabinet sheet:** 18 mm birch plywood 2500 × 1250. Carcass sides, shelves, a back panel
  and small drawer parts with 5 mm shelf-pin holes, dados and a pocket. Three tools: an 8 mm
  compression bit, a 5 mm drill and a 6 mm down-cut. Nested, onion skin plus skin pass on small
  parts. This is the acceptance job for SR14 and SR24.
- **Sign:** pockets and inside profiles in 30 mm solid oak with a 6 mm up-cut and a 60° V-bit
  (once V-carve exists).
- **Acrylic panel:** 6 mm cast acrylic with a single-flute O-flute, holes and outline, no melting
  (chip-load check).
- **Spoilboard surfacing:** the full table with a 50 mm surfacing cutter.
- **Calibration plate:** a 1500 × 1000 rectangle with corner holes in MDF, measured for
  squareness and scale.

## Reference numbers (assumed until checked against a datasheet or a measurement)

| Quantity | Value | Source |
|---|---|---|
| Work area Y × X | 2600 × 1600 mm (Y 3150 option) | decided (SR-D1) |
| Travel Y / X / Z | 2900 (3450 option) / 1600 / 200 mm, including 300 mm rack zone | SR3 layout |
| Beam underside / moving Z plate clearance to spoilboard | ≈ 268 / 149 mm at full Z | current CAD envelope |
| Rapid XY / Z | 40 / 10 m/min | revised SR4 screen |
| Cutting feed | up to 20 m/min | assumed |
| Acceleration XY / Z | 3 / 3 m/s² | assumed |
| Gantry moving mass | 196.533 kg (196.650 kg long bed), whole moving chain allowance included | revised SR4 CAD mass, assumed geometry/density |
| X / Z moving mass | 67.819 / 31.223 kg | revised SR4 CAD mass, assumed geometry/density |
| Rails | Y HGR25 blocks 280 mm apart; X/Z each two HGR20 rails/four blocks | guide-first candidate |
| Rack and pinion | helical mn 1.5, β 19°31′42″, 20 T → 100 mm/rev | derived |
| Reducers | Y 5:1; X 7.5:1; 3 arcmin planetary | SR4 selection, assumed ratings |
| Servos | Y 2 × 750 W, X 750 W, Z 750 W + brake | revised SR4; catalogue-class assumptions |
| Pulse resolution | 5000 pulses/rev: Y 4 µm / 167 kHz; X 2.667 µm / 250 kHz at 40 m/min | derived; board rate qualification pending |
| Z screw | Ø16 × 10 mm, 13 mm assumed race root, 390 mm fixed/free shaft | revised SR4 selection at 10 m/min |
| Beam | RHS 200 × 100 × 6.3 steel retained as baseline | geometry frozen; expanded J4/rack-support qualification and commissioning remain open |
| Static tool-tip stiffness | ≥ 2 N/µm X and Y at full Z | full raised-datum + extra-leg run: worst X 2.109, Y 2.044; both beds pass |
| Motion-induced error | ≤ 0.05 mm contour and rapid residual | full new-mode worst tested 0.01926/0.01232 mm; OM-R1 and measured-mode commissioning required |
| First gantry mode | Reported; no frequency gate | short/long global 27.001/24.239 Hz; gantry 27.434/26.986 Hz; reported |
| Spindle | ISO30 ATC, ≈ 6 kW S1, 18–24k rpm, 400 V 3~, air-cooled | assumed |
| VFD | 7.5 kW 400 V with braking resistor and STO | assumed |
| Tool rack | 8 forks, pneumatic cover, rear rack zone | assumed |
| Air | 6 bar, dry, oil-free (tool release, purge, shoe, cover) | assumed |
| Vacuum | 6 zones, side-channel blower ≈ 5.5 kW, ≈ 300 m³/h | assumed |
| Dust extraction | ≥ 20 m/s in a Ø100 hose (≈ 570 m³/h at the shoe), extractor ≈ 2.2–3 kW | estimate |
| Connected load | ≈ 17 kW (spindle 6, vacuum 5.5, extraction 3, servos 2.3) → ≈ 25 A at 400 V 3~ | estimate |
| Board I/O | 5 step/dir, 4–5 quadrature, ≈ 32 inputs, ≈ 20 outputs, 1 DAC | estimate |
| Accuracy / repeatability | ±0.1 / ±0.02 mm | target |

The connected load assumes a 400 V three-phase supply of at least 25–32 A. If the workshop has
single-phase only, SR0 changes the spindle (≤ 3.7 kW, 230 V three-phase from a single-phase VFD)
and the vacuum pump, and records the cost.

## Steps

### Phase A: parts, machine and sizing (simulation only, can start now)

**SR0. Baseline and requirements.**
- Run the gate on the starting commit and record failures that come from main.
- Record the workshop facts: supply (phases, amps), floor space and access for a 3 m frame, air
  supply, extraction route.
- Survey reference machines (industrial nesting routers and self-build ATC routers) for
  specifications and price, as the lathe plan does.
- Tests: the gate's numbers recorded in Progress.

**SR1. Catalogue parts.**
- `motion`: HGR20/25 rails and blocks; planetary reducers with ratio, backlash, torsional
  stiffness, axial and radial load ratings; servo rows with brake variants; cable chains with
  bend radius, fill and a moving-end model.
- `transmission`: a helical `Rack` and pinion (normal module, helix angle, hand, axial thrust,
  contact ratio, assumed mesh stiffness); a `PreloadedPinionMount` (hinge, spring force,
  stroke).
- `routing` (new package):
  - `AtcSpindle` (ISO30 taper, release cylinder, sensors, purge, power, speed range);
  - `ToolHolder` (ISO30 + ER32) and `Collet`;
  - `ToolFork`, `ToolRack` (pockets, cover cylinder), `ToolLengthSetter`;
  - `DustShoe` (lift cylinder, brush, hose);
  - `VacuumTable` (plenum grid, zones, valves), `Spoilboard`, `VacuumBlower`.
- `power` and `control`:
  - `Vfd`, `SafetyRelay`, `EmergencyStop` (machinekit.hmi), `Contactor`, `CircuitBreaker`, `BrakeResistor`;
  - `ControlCabinet` with DIN rows and an I/O count derived from the parts;
  - `LevellingFoot` with a load rating.
- All rows are marked Assumed until SR19 checks them against a datasheet.
- Tests:
  - geometry valid; BOM rows;
  - helical pitch per pinion turn equals π·mn·z / cos β;
  - axial thrust equals tangential force × tan β;
  - setter and fork positions as frames;
  - cable chain length follows the moving end.

**SR2. Servo and steel axes in the shared builders.**
- `AxisBuilder.driveRack` and `driveScrew` take any `AxisMotor` (stepper or servo) with an
  optional reducer stage and preloaded mount, replacing the `NemaStepper` cast.
- `GantrySpec` gains `motor` (stepper or servo family), `reducer`, `structure` (aluminium T-slot
  or steel), a helical `Rack` drive and cable chains.
- Existing examples (cnc-router, gantry-picker, gantry-welder, overhead-arm) keep their geometry
  and pass unchanged.
- Tests: existing gantry and router checks pass; a servo rack axis gives motor-derived limits
  through the reducer; skew grouping still groups the two Y motors by leader joint.

**SR3. The `SheetRouter` assembly.**
- `SheetRouter(spec:SheetRouterSpec) extends Gantry` or a sibling on the same builders:
  - welded base (`WeldedFrame`) with rail pads, table supports and feet;
  - steel or aluminium gantry beam with side plates; X carriage; Z with brake and ball screw;
  - ATC spindle; rack zone with forks, cover and setter;
  - dust shoe on its lift; vacuum table and zones;
  - cable chains on Y and X;
  - home and limit switches on all axes, homing order Z, X, then Y squared;
  - a cabinet from SR1.
- `SheetRouterChecks` in MachineKit smoke:
  - FK at the travel corners, and every rack pocket reachable along its fork opening;
  - the longest tool clears the gantry over a full-thickness sheet;
  - the shoe clears the rack when raised; no interference anywhere in travel;
  - cable chains within their bend radius and travel;
  - BOM and mass properties at Y = 2600 and Y = 3150.
- `materia.project.json`, a Start-page entry (update the machining-family count in
  `StartPageTests`), `ProjectSourceTests.checkSheetRouter` (loads, MuJoCo holds pose, homes).
- Tests: smoke checks; app check.

**SR4. Drive sizing and compliance (SR-D4).**
- Inputs: the moving masses from `massProperties`, cutting forces from SR13 (a stated 300 N
  allowance until then), accelerations.
- Per axis:
  - motor torque and speed against rated and peak;
  - inertia ratio (load to motor, reflected through reducer and pinion);
  - pinion bending and contact stress;
  - reducer output torque and axial load;
  - preload spring force against the separating force.
- Compliance: rack mesh, reducer torsion, preload hinge, belt (if chosen) and Z screw, plus
  backlash. This decides planetary or belt reduction and the Z screw size.
- `PlanCheck` learns the rack drive (it knows screws and steppers today).
- Tests:
  - reflected inertia hand-checked for one axis;
  - the chosen sizing passes at 3 m/s² with the stated margin;
  - a 400 W Y drive is rejected by name at 3 m/s²;
  - preload below the separating force at peak acceleration is rejected.

**SR5. Structural study (SR-D3).**
- Generalise the bench mill's FEM exporter from hard-coded casting ids to an assembly packet: the
  selected bodies, interfaces with stated stiffness (rail blocks, bolted joints, pinion mesh) and
  load cases. The mill keeps working through the same exporter.
- Run Gmsh + CalculiX on the gantry (beam, side plates, X carriage, Z) and the frame. Load cases:
  cutting load at the tool tip in X, Y and Z at the corners and mid-span, and gantry acceleration.
- Acceptance uses revised SR-D3: static X/Y ≥ 2 N/µm and both motion-error limits ≤ 0.05 mm; report modal frequency without a frequency gate. Re-check with measured modes in SR6-C.
- Outputs: tool-tip compliance and its budget per element, the first modes, support reactions and
  frame twist under its own weight on the feet.
- Decide the beam material and section, the side-plate thickness and whether the frame tubes are
  filled.
- Tests: the exporter reproduces the mill's reference packet; the router packet's analytic
  checks (beam bending against the formula, within a stated tolerance); targets met or the step
  names what limits them.

**Initial SR5 result (2026-10-20): original single-block structure rejected (historical).**
The shared assembly exporter reproduces all 220 mill component records and 36 STEP bodies
byte-for-byte, excluding changed source/build provenance. The router study runs both bed lengths
at nine full-Z poses each, with X/Y/Z cutting, gravity, X/Y acceleration and six modes. See
[`fem/README.md`](fem/README.md) for assumptions, commands, limits and evidence locations.

| Bed Y | Worst X stiffness | Worst Y stiffness | First mode | Maximum gravity frame twist |
|---|---:|---:|---:|---:|
| 2600 mm | 0.006106 N/µm | 0.005849 N/µm | 2.732 Hz | 0.00825 mm |
| 3150 mm | 0.006100 N/µm | 0.005849 N/µm | 2.732 Hz | 0.00902 mm |

These are rejection-screen results from a linear beam/plate-strip model with assumed finite
interfaces, not predictions of real cutting accuracy. The dominant limits are the open 12 mm X
carriage plate and the single X/Z guide blocks. The plate contribution alone misses SR-D3 even
with much stiffer guides. The first mode has substantial relative tool/bed motion. The 100/50 mm
mesh comparison changes static compliance by at most 0.61% and the first six modes by 0.31%.
Analytical beam and rotational-spring checks, energy/force balance, reciprocity, foundation
compression and the existing mill regressions pass.

**Guide-first revision (2026-10-20), superseding the initial SR5 recommendations.**
Retain the steel RHS 200 × 100 × 6.3 beam with 200 mm vertical. Use two X rails
150 mm apart and four blocks spaced 300 mm along X. Start with a flat 25 mm aluminium
X carriage, not a closed bridge. Z uses two rails on its moving 20 mm plate, four blocks
fixed to the X carriage, 160 mm rail spacing and 200 mm vertical block spacing.
Y blocks are now 280 mm apart per side. The guide-only trial identified the beam feet
as another limit; the candidate uses 20 mm steel feet. A direct two-level spindle saddle
replaces the long horizontal flange shelf. Keep the tubes empty.

The revised screen places each guide block's translational springs at its actual CAD
connector; tipping resistance follows from their spacing. Published radial rigidity is
used for the specified guide/preload class; lateral rigidity remains an explicit assumption.
No individual guide rotational spring is used. The model also distributes the table support
across six bed-stock seats and excludes independently floor-supported cabinet/blower mass.

The old 706.06 versus assumed 700 MPa rack result does not justify upsizing. Use the
manufacturer's permissible feed force for the specified hardened module-1.5 family,
with mounting derating and actual preload-flank demand. Standard nominal rack width is
19 mm; the CAD retains its conservative 20 mm envelope pending an exact supplier drawing.
No 25 mm rack is selected. Module 2 / 15 teeth remains a valid 100 mm/revolution fallback.
See [SOURCING.md](SOURCING.md) for the supplier basis and qualification conditions.

Z now uses a 1610 screw, 390 mm fixed/free shaft, 200 mm stroke and 10 m/min rapid.
The screw's actual lead drives the sizing calculations. X and braked Z servos are 750 W
to retain the duty reserve with the revised geometry; Y remains dual 750 W.
The eight rack pickup/approach poses fit the reduced stroke. The 200 mm selection remains
provisional for the authored 120 mm tool envelope; shorter-tool reach and a real tool-length
range must be qualified with the tool table before release. SR6 fabrication remains gated
by the revised assembly, eccentric-drive and structural results, recorded in `fem/README.md`.

The revised SR4 full-cycle planner/sizing gate passes 82 assertions. Nominal longer-bed
moving Y mass is 175.86 kg, with combined drive stiffness 17.065 MN/m. Its ideal
drive-only frequency is 49.58 Hz; halving hinge stiffness gives 38.61 Hz and adding
10% mass gives 47.27 Hz. The hinge contributes 64.9% of series drive compliance.
These estimates exclude frame, plate and guide compliance; they do not establish the
40 Hz whole-gantry target. The spindle gauge was lowered 60 mm from the first
close-coupled trial to clear moving rail/plate ends past the tool-rack forks.

The settled candidate passes 426 assembly/clearance assertions and all 36 structural
solves pass force, energy, reciprocity, support-compression and mesh checks. Nevertheless,
worst X/Y stiffness is only 1.005 / 0.480 N/µm; the lowest classified gantry-dominant
mode is 27.249 Hz, with global frame modes down to 5.177 Hz. The former frequency gate remained unmet; the approved motion-error requirement supersedes it below.
Z plate/rail compliance leads the worst Y case (about 56%); frame compliance leads X.
The X plate contributes about 13% of worst Y compliance. Investigate the Z load path
and frame supports/bracing next; no closed X box is selected and no fabrication files
are released. The worst reserved eccentric Y branch is 874.60 N and both drives pass
the supplier-based rack, reducer, preload and torque checks. See the FEM report for
classification limits, sourcing conditions and the evidence directory.

**Z/frame follow-up (f47ed13f4; anchored structural rerun complete).** The next geometry uses a
40 mm flat X carriage, 30 mm welded steel feet, closed Z side sections
25 × 120 × 6 mm and sixteen RHS 80 × 80 × 4 base braces. Moving Z rails are
180 mm apart. The beam profile and 100 mm side allowance remain; removing the
allowance makes the outboard Z screw intersect the base at X=0.
The structural model now connects welded interior stock intersections and resolves
beam-foot welds across their footprint. A native crossing fixture passes; old CAD
was re-screened separately to distinguish model correction from hardware gains.
Critical-pose diagnostics improve static stiffness but still fail the modal target.
The router compiles against HEAD in an isolated detached worktree and both beds
export fresh FEM packets. The two-bed assembly/clearance gate passes 426 assertions,
sizing/planner passes 82, and guide geometry/travel checks pass. The full two-mesh,
nine-pose, two-bed structural rerun now passes numerical gates and the reduced
static target: minima 2.044 X / 2.135 Y N/µm. The lowest global mode is 24.177 Hz
(X frame sway); the lowest gantry mode is 26.054 Hz (Y beam/head sway and beam roll).
The latter stores 31.3% of strain energy in the beam, 28.2% in frame tubes and
23.7% in the Y drive. The former 40 Hz target failed; it is superseded by the approved motion-error gate below. See the
[FEM follow-up record](fem/README.md). No fabrication release.

**Sensitivity decision.** Retain the 40 mm X plate and aluminium Z ram. A 25 mm
X plate removes 6.53 kg but gains only 0.390 Hz and fails static stiffness; a steel
Z adds 22.95 kg and loses 1.357 Hz. Y spacing 400 mm adds 5.20 kg for 0.172 Hz;
HGR30 adds 1.48 kg moving mass and lowers the mode by 0.261 Hz. Weld springs ×0.1
change the mode by less than 0.001 Hz. Free feet reduce it to 23.692 Hz, with
30.2% floor, 24.8% frame, 17.8% beam and 14.8% Y-drive strain energy: the cause
of the former 23.7 Hz result is resolved. Next CAD work recovers the 60 mm tool
lever through forks/risers and matching table/setter datums, and fixes front
loading access; the following modal iteration targets the frame/beam/Y-drive
load path, not extra Z mass. None of these results grants fabrication release.

**Dynamic requirement approved (2026-10-20, evidence `1ba79b551`).** SR-D3 now
requires ≤ 0.05 mm motion-induced contour deviation and rapid-to-cut residual, from the
review's engineering allocation, not an industry tolerance. Native TOPPRA timing
has acceleration steps and no certified jerk bound; default PlanningLimits jerk
20 m/s³ only applies when a jerk-limited backend is used. At the governing pose,
current TOPPRA gives 0.073 mm contour /0.085 mm residual; per-move ZVD gives
0.026/0.004 mm for 38.38 ms added per move. Native jerk-limited motion gives
0.011/0.008 mm unshaped. A hypothetical uniformly stiffened40 Hz structure gives
0.084/0.037 mm with the same TOPPRA contour: frequency alone is not the requirement.
Damping, frequency/pose variability, servo following, backlash and cutting force
remain qualification inputs. The user replaced the 40 Hz gate with these motion-error limits; OM-R1 implementation and commissioning remain required.

**Architecture screen complete; extra leg pair selected by user (2026-10-20).** Deep300×200×6 under-table
side girders add309 kg for−0.083 Hz. An extra leg pair directly under Y=1575 adds
25.4 kg fixed mass and gains 1.431 Hz; there is already a middle pair at Y=1411.375.
Lowering the beam10 mm with 20 mm feet gains 0.043 Hz while keeping the Z stack and
149 mm gap fixed; larger lowering conflicts with rail seating. Top/front X rails
and a flexible bridge add2.75 kg moving mass and lose0.217 Hz. The screen is paired
100/50 mm at one pose. Prefer motion-policy validation to these changes; keep the
independent fork/table/front-loading redesign moving. Recovering60 mm while
preserving the 149 mm gap requires raising the complete Z-guide/ram datum, not
just the spindle, with matching table and rack datums. Full details are in the
[FEM motion/architecture review](fem/README.md).

**Braced-frame review decisions.** Use anchored slab supports as the analysis
baseline and free-standing levelling feet as a sensitivity; state the finite
support stiffness, not a perfect clamp. The present front end braces obstruct
sheet loading, so the next access pass lowers their upper joints below the plenum
and verifies the resulting modes. Plenum service is from above, valves from the
sides, fixed vacuum plumbing stays outside brace crossings, and chains retain
external/overhead routing. Actual hose and valve-removal paths remain a CAD gate.
Select bolted/dowelled Z ribs and closing strips, machine the assembled rail face,
and qualify joint slip instead of crediting welded T6 parent strength. Stress-relieve
the welded steel beam/feet and machine Y-carriage and X-rail datums in one setup.
Recover the 60 mm spindle drop through fork/riser clearance changes, with matching
work-surface/setter height changes; rack height alone cannot fix relative pickup
clearance. The current pickup geometry stays until the coupled change is verified.
The detailed decisions and remaining qualification gates are in
[SOURCING.md](SOURCING.md#fabrication-and-access-decisions-after-the-braced-frame-screen).

**Raised-datum / front-loading CAD revision.** Raise the complete fixed-Z-block
and moving-rail pattern 60 mm on the X carriage. The X plate remains 40 mm thick
and grows 60 mm vertically to support that pattern. The spindle, table, setter,
rack and forks follow the new datum: beam-centre-to-longest-tool distance is
367.75 mm, while the full-Z ram-to-sheet gap remains 149 mm. Keep the complete
557.5 mm Z rails and existing block spacing; do not create an unsupported rail
skirt to achieve the clearance. Beam underside is 268 mm above the spoilboard.
Lower the front end-brace upper joints to Z430, below the loading plane; sixteen
braces remain. Native swept-volume checks pass a 1600× 40 mm sheet through the
front mouth on both beds, and the full assembly sweep passes 426 assertions.
Moving Y mass is 196.650 kg on the long bed; the 82 sizing/planner assertions and
guide travel/coverage gates pass. Four midpoint structural spot checks give
2.023 N/µm minimum Y, with long-bed centre global/gantry modes 23.764/25.867 Hz.
These historical spot checks were superseded by the full extra-leg rerun below;
shop release still requires SR6 fabrication detailing. The dynamic-error/architecture tables above analyse
the preceding f47ed13f4 geometry, not this clearance revision.

**Structural freeze (2026-10-20): revised SR-D3 model passes.** Freeze the raised
Z/table/rack geometry plus Y1575 extra leg pair (`71f330894`, `c71e0d17d`), with
original middle pair retained and no deep side girders. All 36 two-bed/nine-pose/
two-mesh full-Z solves pass convergence and numerical checks. Short-bed worst
X/Y is 2.165/2.051 N/µm; long-bed 2.109/2.044. Lowest global/gantry modes are
27.001/27.434 Hz and 24.239/26.986 Hz respectively, reported without a gate.
New-mode jerk-limited motion worst tested contour/residual is 0.01418/0.01232 mm
short and 0.01926/0.01206 mm long, including damping/frequency variation; ZVD
fallback is below 0.00151/0.000131 mm for 36.45/37.06 ms per move. Full assembly
clearance passes 426 assertions. See [rerun evidence](fem/sr-d3-results.json).
This freezes overall layout/sections for SR6; supplier assumptions, actual
OM-R1 execution, measured-mode commissioning and cutting acceptance remain open.

**Qualification extension, 2026-10-22: brace study; frozen CAD unchanged.**
The populated SR7 mass (+30.72 kg fixed) and all nine poses are now replayed
against the pinned J4 contour/override/hold histories, including rapid-entry
modal history. Static stiffness still clears 2 N/µm. The finer-mesh observed
contour peaks are 0.06320 mm (2600, X0/Y1300, 75% feed request at t=3 s (offline J4 suffix)) and 0.04397 mm
(3150, X0/Y0, hold/resume at t=3 s (offline J4 stop)). The short bed exceeds SR-D3's 0.05 mm budget;
both miss the requested 0.04 mm study reserve. These histories and poses extend
the older freeze and focused SR7 evidence; the fixed J4 policies are not a
full-envelope cutting acceptance. The long-bed baseline also reaches 13.03 MPa
in the simultaneous-vector dynamic weld screen against the 12.67 MPa
100-million-reversal cut-off. Life and detail categories are unchanged.

No screened brace reduction qualifies for adoption. Retain the existing layout
while rack seats/bolts are added to the drive load-path model and the joint
rerun and planner-policy qualification are completed. Do not treat the old
focused passes as covering the expanded histories. See
[brace study, modes, group stresses and access comparison](fem/BRACE_STUDY.md).
SR-D3 remains unchanged; measured-mode commissioning is still required.

**SR6-C. Structural commissioning before cutting acceptance (SR-D3).**
- Tap/impact or sine-sweep the built frame and gantry at the governing poses.
- Measure first modes, tool participation and damping; replace model frequencies
  and assumed 1% damping with measurements, tune ZVD, and re-run the real-limit
  contour and rapid-transition error checks against both 0.05 mm allocations.
- Record instrumentation, excitation/sensor locations, fitted modes/damping,
  shaper settings and repeatability. This gates SR13 cutting acceptance and SR16 release.

**SR6. Frame, fabrication drawings and alignment procedures (SR-D2, SR-D11).**
- Freeze the raised-datum structure plus Y1575 leg pair only after the full two-bed/two-mesh/all-pose static rerun and new-mode motion-error check pass. Keep deep side girders out.
- Weldment: tube layout, weld seams and sequence, jig layout (frame points as jig stops), cut
  list.
- Plate DXFs and hole tables for the side plates, Z plate, bearing plates and motor plates,
  through `Drawing2D` from planar parts.
- Procedures in `machinekit/examples/sheet-router/build/`: rail-pad replication, first-rail
  alignment to a reference line, second-rail parallelism, rack setting (pitch across rack joints
  with a joining gauge), gantry squaring, Z perpendicularity (tramming).
- Tests:
  - cut list matches member lengths;
  - every made part has STEP and, if planar, a DXF;
  - plate holes match their mating parts' bolt patterns (an assembly check);
  - rack joints fall at whole teeth.

**DIY fabrication route (2026-10-20).** Use full jig/tack, balanced nominal 5 mm
stitches, thermal relief (qualified VSR fallback), rest/survey, epoxy-levelled
rail seats (adjustable pads alternative), then measured rail parallelism and
squaring. Do not machine the whole base. Separate beam/feet machining requires
shop-confirmed travel or controlled indexed datum transfer. Retain welded feet:
the screened four-quadrant machined bolted joint gives only 1.909 N/µm long-bed
Y and fails SR-D3. See [joint screen](fem/diy-feet-results.json) and
[DIY procedure/checklist](fabrication/DIY_ROUTE.md). Prepared tube contacts now
produce real seams on both beds. Actual reaction qualification passes all
**132 weld groups per bed** at the approved 100-million-reversal duty: all nine
full-Z static poses, three critical coarse-mesh poses, and governing-pose
dynamic histories with 20/40 modes and 0.5/0.25 ms time steps. The original
38/36 open groups become 28 reaction-qualified groups per bed plus 10/8
deliberate non-weld cope clearances. No life or fatigue category is relaxed.

**SR6 release remains gated**, rather than marked complete: qualified WPS/access
and tabbed-end/parent-metal detail acceptance; steel identity and relief route;
supplier approval/witness for the 2–6 mm epoxy rail seats; and shop confirmation
of whole-unit beam/feet machining and datum-transfer capability. The signed
checklist must cover the relieved **2550.5 × 364 × 230 mm, 88.28 kg** welded
unit and the A/B faces/tolerances in the DIY procedure. Measured build witnesses
and SR6-C still follow fabrication. Continue SR7/SR8 while these shop facts are
open; do not release fabrication files by replacing them with simulated sign-offs.

### Phase B: machine behaviour in simulation

**SR7. The ATC sequence and tool table (SR-D5).**

Native implementation and evidence: [ATC packet](atc/README.md). The populated
rack requires 220 mm pitch and vertical docking; the fixed Y-chain arm is lowered
below the preload unit swept envelope and its post moved outboard of the motor.
The rack moves 20 mm rearward; the cover moves another 20 mm relative
to the rack to preserve rear-edge cutting clearance. Cross-pocket moves fully
retract Z and retreat to the front approach lane before changing X, because
the screw stays fixed to the carriage. The setter is also on that lane, outside
the widened rack case. The 55 mm lift is only local taper clearance. The sequence runs against existing
assembly joints with all eight physical tools. Fresh confirmations, ownership,
axis-lease/motion tokens, setter-edge latching, persisted inventory and CNC H
rehydration are tested. Robot transaction runtime bindings are not shared.
Native T1 -> T3 -> T1 passes on both beds, with 48.56–50.23 s simulated changes
and <0.43% timing error. The fixed-mass update (+30.72 kg, no moving-mass change)
passes the focused governing-pose SR-D3 and weld recheck; see the packet hashes.
The native runner is implemented here; app dispatch and physical RKD6 bindings
remain SR16 work. Do not mark the in-app acceptance or hardware release complete
from the native runner. The cover guide/support hardware and purchased cylinder
flow/cushions remain explicit release requirements.

- A `ToolChangeSequence` in MotionKit answers `cnc.tool_change.N`:
  - pocket approach frames come from the assembly;
  - each step waits on its sensor with a timeout and names its fault;
  - pocket occupancy and the tool table are machine state, persisted;
  - length is measured on the setter.
- The simulated operator handshake stays for machines without an ATC.
- Decide whether the robot `ToolChangeTransaction` and lock observations can be shared (the same
  lock and confirm pattern), and record the answer.
- The simulated spindle has release, clamp and tool-present behaviour; a tool is a body that
  transfers between pocket and spindle.
- Tests:
  - a full change T1 → T3 → T1 in the app: right pockets, sensors in order, length applied;
  - a missing tool, an occupied return pocket, a clamp timeout and an at-speed release request each
    stop with their named fault and leave the machine in a stated safe state;
  - change time from the axis limits within 10 % of the run.

**SR8. Vacuum hold-down and freed parts (SR-D6).**

[Vacuum packet](vacuum/README.md): core StockKit component detection and the
six-zone hydraulic/holding screen pass 16 core and 30 router assertions.
Native through-cuts free the 50 mm part and report slipping at line 43; 0.5 mm
onion skin and a full-height tab retain connectivity but remain flagged for web
strength qualification. Zone closure, friction and permeability sensitivities
are checked. Defaults follow the 25 mm CAD spoilboard; 18 mm is a separate
hydraulic sensitivity. The blower curve and material/friction parameters remain
assumptions to replace with measured values. SR11 consumes the checkpoint report;
SR13 supplies actual last-pass forces and tab/skin strength.

Cutting reach is still an acceptance gate: the present 120 mm reference tool
reaches the new board plane at full Z, with no declared sacrificial overcut or
surfacing reserve. Resolve actual holder/tool gauge lengths and the resurfaced
work datum in SR13. The StockKit through-cut fixture proves separation and
holding detection, not below-board axis reach. This records an open requirement
without changing the frozen frame.

- Vacuum table with zones, a pressure model with bleed through open kerf length, and zone
  selection from the sheet size.
- StockKit gains connected-component detection on the sheet stock (pieces no longer joined to
  the sheet).
- Each freed piece's lateral hold is compared with the cutting force of its last pass.
- Tests:
  - a 50 × 50 mm part cut through in one pass at full feed is reported as freed and slipping, with
    its program line;
  - with an onion skin it is not;
  - closing a zone over an empty area raises the vacuum level for the rest.

**SR9. Sheet-scale stock and program artifacts (SR-D9).**
Implementation and reproducible checks: [sheet-scale/README.md](sheet-scale/README.md).
Both full-sheet backend peaks pass the 300 MB assumed budget (184/214 MB RSS);
this budget does not qualify whole-editor/GPU memory. External hashed program files,
G55–G59, configurable pitch and placed per-part targets feed the CNC preview.

- StockKit uniform tiles (stored once, dense on first cut) in the core, with snapshots and
  bit-identical results across thread counts.
- Per-part targets; per-tile contours on the preview worker.
- `SceneArtifactMachining`: program in its own file; several work offsets; a configurable stock
  spacing.
- Tests:
  - the full test sheet at 0.5 mm uses less than 300 MB (assumed budget) after the cabinet job;
  - uniform tiles give results identical to dense tiles on an existing StockKit fixture;
  - a 20 MB program loads.

### Phase C: CAM

**SR10. DXF import.**
Implemented planar centreline reader and exact contour nesting: [dxf/README.md](dxf/README.md).
42 import + 653 existing drawing assertions pass; 0.01 mm spline tolerance and explicit unit/gap diagnostics.

- CadKit DXF reader: LINE, ARC, CIRCLE, LWPOLYLINE with bulges, POLYLINE, SPLINE sampled to a
  stated tolerance, INSERT expanded, layers and units.
- Closed-contour assembly with a gap tolerance; inside and outside nesting of contours into parts
  with holes.
- Tests:
  - round trip with our writer;
  - a bulge polyline gives exact arcs;
  - an open contour within the gap tolerance closes, and a larger gap is reported with its
    location;
  - layer-to-operation mapping.

**SR11. Sheet operations (SR-D10).**
Implemented and checked: [sheet-operations/README.md](sheet-operations/README.md).
46 core + 293 legacy + 10 both-bed cabinet assertions pass. Tabs retain the small parts;
SR8 connected-component holding passes, with web strength and physical overcut/tool reach still
explicit SR13/commissioning gates.

- In `camkit`:
  - profile tabs (auto and manual), onion skin and skin pass;
  - leads and profile ramps; climb or conventional;
  - per-operation spindle speed; peck drilling; surfacing;
  - inside-before-outside and small-before-large ordering, and freed-part-aware ordering using
    SR8.
- Tests:
  - tabs at the stated count, length and thickness, avoiding corners;
  - the skin pass removes the skin and nothing else;
  - lead arcs tangent; cut direction correct for climb inside and outside;
  - small parts ordered so that SR8 reports no slipping part on the cabinet sheet;
  - removed volume matches stock minus targets.

**SR12. Nesting.**
Implemented polygon no-fit nesting with holes, independent geometry validation and version-2 free-form
`SheetCutPlan` output: [nesting/README.md](nesting/README.md). 37 nesting + 54 legacy assertions pass.
Both cabinet sets fit one sheet (76.08%/83.63% material utilisation, about 41/54 ms on this host).
This is layout acceptance; actual retained-link cutting, inventory execution and SR13/SR16 remain gated.

- True-shape nesting with no-fit polygons over part outlines with holes:
  - rotation steps (0/90/180/270 by default, free angle optional) and grain locks;
  - spacing from tool diameter plus a gap; an edge margin;
  - several sheets; a remnant output.
- Output: `SheetCutPlan` with free-form placements.
- Tests:
  - rectangles nest at least as densely as the guillotine baseline;
  - no overlaps or margin violations (exact check);
  - grain-locked parts keep orientation;
  - the result is deterministic for a seed;
  - utilisation and time on the cabinet set recorded.

**SR13. Router tooling, feeds and forces.**
- Non-motion implementation: router bit/holder profiles, assumed material chip-load/energy
  data, feed clamps, named spindle power/torque and process-force admission. See
  [cutting inputs and checks](cutting/README.md). The qualified planning recipe is
  6 mm axial passes, not an 18 mm full-depth acrylic slot: the latter failed SR4
  (687.549 N assumed envelope). The admitted worst envelope is 229.183 N and feeds
  the SR4 sizing and SR8/SR11 hold-down checks; the frozen 300 N structural screen bounds it.
- Only jerk-limited cutting acceptance is held for OM-R1 and SR6-C. That acceptance
  includes measured tool/H/overcut reach, spindle curve and retained-link strength,
  replacing the planning assumptions; no virtual separation test approves physical cutting.
- Depends on required MotionKit OM-R1 jerk-limited path timing (optional ZV/ZVD),
  and SR6-C measured modal commissioning before cutting acceptance.
- `toolpathkit/tool`: router bits with flutes, helix sense, cutting length, collet and holder.
- Chip-load tables by material and diameter (assumed, marked); feeds from rpm × flutes × chip load,
  clamped by the machine.
- Wood and plastics cutting force from specific cutting energy (assumed per material); spindle
  power and torque check in `PlanCheck`; the force feeds SR4 and SR8.
- Materials added to `MaterialLibrary` with their cutting data.
- Tests:
  - feeds from chip load for a stated case;
  - an acrylic cut below the minimum chip load is reported (melting risk);
  - spindle power exceeded at a stated depth and feed is rejected, naming the operation.

**SR14. End-to-end simulated acceptance.**
- The nested cabinet sheet in the app:
  - DXF → nesting → CamKit → ATC changes → vacuum zones → real-time cutting on the sheet stock;
  - freed-part check, inspection of each part against its target.
- The same job as LinuxCNC-dialect G-code through `cnckit` gives the same parts.
- Tests: all parts within tolerance; no slipping parts; no collisions; cycle time recorded; an
  allocation and frame-time budget at sheet scale.

### Phase D: control hardware (bench)

**SR15. Board firmware: timers, encoders, I/O, watchdog.**
- Non-hardware scope checked: [firmware packet](firmware/README.md), five independent
  step timers plus five encoder timers, 14 distinct EXTI lines, nine DMA channels,
  DAC/USART/SPI and all 106 SR17 connector-to-device mappings. G474 LQFP64 allocation
  fits; stock Nucleo routing/oscillator/VCP/LED links remain SR18 checks. A second
  I/O MCU is the recorded fallback if board routing or measured deadlines do not fit.
- Shared no_std pulse timing, encoder extension and latched watchdog/following-error/
  alarm stops pass focused host tests; the real ARM bench target cross-checks.
  The minimal bench firmware still uses virtual motor outputs. Hardware DMA/EXTI
  bring-up, pulse/jitter/counts, watchdog gates and carrier qualification remain SR18;
  State6 encoder/fault wire integration remains SR16, with no wire changes here.
- On the G474 (`boards/nucleo-g474re` grows into the router board):
  - hardware-timer step and direction for 5 axes, with direction setup and hold times and a stated
    maximum rate;
  - quadrature counting on hardware timers;
  - fast inputs with edge capture; SPI I/O expanders for slow I/O; DAC for the spindle;
  - an independent watchdog;
  - device-side following error and drive-alarm stops;
  - USART with DMA.
- First, the pin and timer map is checked against the G474 datasheet. If it does not fit, the
  fallback is recorded.
- Carrier board: schematic and layout (KiCad, sources under
  `machinekit/examples/sheet-router/electronics/`) with differential line drivers, isolated
  24 V inputs, 24 V outputs and an isolated link.
- Tests:
  - virtual-device parity tests run against the board on the bench (same segments, same step
    counts);
  - pulse rate and jitter measured with a logic analyser at the maximum rate;
  - quadrature counts a known pulse train exactly;
  - watchdog drops the outputs.

**SR16. RKD6 first hardware release.**
- Depends on OM-R1 jerk-limited contour execution with optional ZV/ZVD and SR6-C
  measured-mode motion-error acceptance; report modal frequencies without a 40 Hz gate.
- Execution-model decision, before the freeze:
  - What the device executes: degree-5 polynomials on the integer nanosecond clock (current), or
    the time law and geometry evaluated on the device at its servo rate.
  - Admission tolerances: the physical rule (acceleration steps judged by modal response
    Δa/ω², bounded by the coefficient resolution the device actually executes) becomes the
    general clock-admission rule, with strict V/A/J limits kept for spans longer than a few ticks.
  - Device-side hold: a ready jerk-limited stop per published window (TR3 already requires one).
    Device-side feed override ≤ 100% by time scaling (v·k, a·k², j·k³) with k jerk-filtered.
    Overrides above 100% replan from the next window.
  - Record the chosen model with its measured hold and override latency (targets 10 ms / 50 ms).
- Wire additions: encoder counts in `State6`, drive enable, alarm and ready, a following-error
  bound per axis, analog spindle output, safety-relay state input. Then the version freezes, as
  `DEVICE_PROTOCOL.md` requires.
- Deployment for the router board (`robotkit/deployment/sheet-router/`) with the real board id.
- Tests: protocol tests; deployment fingerprint; host and virtual device updated; RobotKit native
  and Haxe suites pass.

**SR17. Electrical design and safety chain (SR-D8).**
- Schematic-data design and focused graph checks complete; see
  [electrical packet](electronics/README.md). Both beds export 57 assembly channels;
  49 explicitly labelled carrier/drive extensions give 106 unique terminal/pin mappings.
  Dual-lane STO dependencies and release-power cut vertices pass, including fault injections.
- 400 V three-phase / about 25 A is assumed, awaiting SR0 workshop facts. Connected
  nameplates exceed it (~31 A before controls); unrestricted simultaneous rated operation
  is refused. The provisional 1.2 kW spindle process cap gives ~23 A including controls.
  Bought-part currents/inrush and supply protection remain hardware release checks.
- PL d/category 3 is the target, not achieved certification: component reliability,
  stopping delay, Z brake and zero-speed hardware remain assumed until supplier data
  and SR18/SR21 fault validation.
- Schematic and wire list:
  - supply, main switch, breakers, contactor;
  - safety relay with category 1 delay, STO to all drives and the VFD;
  - e-stops, gantry trip bars, the release-valve interlock through zero-speed;
  - 24 V supplies, drive wiring, shielding and grounding, cabinet layout.
- The cabinet's I/O count comes from the SR3 assembly; every channel in the model has a terminal
  in the wire list.
- Safety function list with the PL target and a check of the architecture (assumed component
  values until datasheets).
- Tests:
  - every model channel maps to one terminal and one board pin, and the reverse;
  - every e-stop path reaches STO on all drives (a graph check on the schematic data);
  - the release valve has no path to power that bypasses zero-speed.

**SR18. Hardware-in-the-loop bench.**
- One servo and drive on the bench with our board: direction, electronic gear, following error,
  alarm handling, homing on a real switch.
- Then two servos on a short rack section (or two motors with flywheels) for dual drive: skew
  guard, squaring, a forced skew fault.
- The ATC sensors and valve on a test rig with the spindle's release cylinder (or the spindle
  itself before mounting): sequence, timeouts, the zero-speed interlock.
- LinuxCNC reference controller (optional): a Mesa step/dir + encoder card and a PREEMPT_RT PC
  on the same drives and connectors, so the machine can be switched between our board and
  LinuxCNC. Its INI/HAL configuration is generated from the machine model (axes, limits,
  homing, I/O), not hand-written. It is the commissioning fallback if SR15–SR18 slip, and the
  baseline for the SR24 comparison.
- Operator response latency, measured on the bench against simulation:
  - feed hold: braking starts within 10 ms of the request;
  - feed override: the new feed takes effect within 50 ms;
  - LinuxCNC's servo-thread response (about 1 ms) is recorded alongside for comparison.
- Tests:
  - measured following error at 40 m/min equivalent within the stated bound;
  - home repeatability over 20 cycles;
  - a forced skew stops both drives;
  - the release interlock holds with software forcing the output on.

### Phase E: build and commissioning

**SR19. Procurement.**
- Every bought part is checked against its datasheet (rails, racks, reducers, servos and drives,
  spindle, VFD, forks, setter, blower, extractor, safety parts). `ValueBasis` moves to Catalog;
  the checks re-run with the real numbers.
- The BOM is costed, and SR4, SR5 and SR17 are re-run on the bought parts.
- Tests: no Assumed rows left among bought parts; all checks pass on Catalog values.

**SR20. Frame, rails and racks.**
- Weld the frame, settle it, set the feet, replicate the rail pads, align the rails, set the
  racks, following the SR6 procedures. Record the measurements (rail straightness, parallelism,
  twist) in `build/measurements/`.
- Tests: measured values within the procedure's tolerances, or the deviation recorded with a
  decision.

**SR21. Axes commissioning.**
- Mount the gantry, X and Z. Wire the cabinet. Check the safety chain function by function
  first. Then: directions, electronic gear, servo gain tuning, homing, squaring, soft limits,
  following-error bounds.
- If our board is not ready, commission on the LinuxCNC reference controller (SR18) and switch
  over later; the safety chain is the same for both.
- Tests: safety function checks recorded; homing repeatability; following error at the rated
  speeds against the simulation's prediction.

**SR22. Spindle and ATC commissioning.**
- VFD parameters, warm-up, at-speed and zero-speed signals, braking time against the safety
  relay's delay. Rack teach-in (pocket frames measured, compared with the model), setter height,
  tool changes over all pockets.
- Tests: 100 consecutive tool changes without fault; braking time within the delay; tool lengths
  repeat within 0.01 mm.

**SR23. Vacuum, spoilboard and dust.**
- Surface the spoilboard; measure vacuum per zone with and without a sheet; set the fault
  thresholds; measure extraction air speed at the shoe.
- Tests: vacuum levels against the SR8 model (the model is updated from measurement); the shoe's
  air speed meets SR-D8.

**SR24. Calibration and acceptance (SR-D12).**
- Rack pitch error tables; squareness from the calibration plate; scale.
- Run the nested cabinet sheet for real. Measure the parts, cycle time and following error.
- Report against the SR14 simulation, with every remaining assumed value listed.
- If the LinuxCNC reference controller was fitted: cut the same contour panel with both
  controllers, the same tools and feeds, and report measured contour error and cycle time side
  by side. Feed-hold and override latency are rechecked on the machine against the SR18 targets.
- Tests: acceptance targets met or the limiting element named; real cycle time within a stated
  margin of the simulated one; every freed small part held as predicted.

### Phase F: later

- EtherCAT CiA402 drives with host cyclic setpoints, if the pulse-train path limits us.
- Light curtains or pressure mats; automatic sheet loading and unloading; a part labelling
  printer.
- A vertical boring block for cabinet work (drilling banks).
- A touch probe in an ISO30 holder; camera sheet alignment.
- V-carve, chamfer, 3D relief; part-in-part nesting; remnant library.
- A Y = 3150 build.

## Order

```
SR0 ── SR1 ── SR2 ── SR3 ──┬── SR4 ──┬── SR5 ── SR6 ─────────────────────┐
                           │         └──────────────────────────────┐    │
                           ├── SR7 ── SR8 ──┐                       │    │
SR9 (StockKit) ────────────┼────────────────┤                       │    │
SR10 ── SR11 ── SR12 ── SR13 ───────────────┴── SR14                │    │
SR15 ── SR16 ── SR17 ── SR18 ───────────────────────────────────────┴── SR19 ── SR20 ── SR21 ── SR22 ── SR23 ── SR24
```

- Phase C (SR10–SR13) and SR9 need no machine and run in parallel with Phase A.
- Phase D (SR15–SR18) can start after SR3, because the I/O list comes from the assembly. Bench
  parts for SR15 (Nucleo, one servo and drive, logic analyser) are the first purchase.
- SR4 and SR5 decide the beam, reducers and Z screw. Nothing structural is ordered before they
  are done.
- Required OM-R1 supplies jerk-limited path timing and optional shaping before SR13/SR16 close; SR6-C measured modes/damping gate cutting acceptance.
- SR16 freezes RKD6. Coordinate with any other session changing the protocol before closing it.
- Long-lead items (spindle, servos, racks, rails) are ordered after SR19 on checked datasheets.

## Working rules

- Work in `/home/joao/dev/materia` on local `main`, per user instruction on
  2026-10-19 to remove the separate worktree and reuse existing build dependencies.
  Dependencies count only once they are on local `main`.
- A blocked step is marked `blocked: <what>` in Progress, and work goes on to the next unblocked
  step.
- Commit per step, e.g. `Sheet router: helical rack drive (SR1)`, with Progress updated in the
  same commit.
- Diagnose before working around. Numbers not from a datasheet or a measurement are marked
  assumed.
- No legacy compatibility: one schema version, reject others.
- Heavy suites go through the heavy-run wrapper.
- Shop-floor steps (SR18, SR20–SR24) record measurements in `build/measurements/` and photos by
  reference. A step is done when its tests are met on the real machine, not in simulation.
- Safety work (SR17, SR21) is never shortcut by software: a missing hardware interlock blocks the
  step.

## Progress

| Step | State | Commits |
|---|---|---|
| SR0 | reference survey and toolchain/disk gates exercised; workshop facts pending | see SR0 notes |
| SR1 | done: 25 assumed part recipes, HGR20/25 rows; focused gate 292 assertions | this commit |
| SR2 | done: shared servo/reducer/steel builders; 59 focused assertions, existing gantry/router checks, 292 catalogue assertions | this commit |
| SR3 | complete: both beds, project load/hold/homing and focused regressions pass | see SR3 notes |
| SR4 | revised two-bed drive/rack/screw screen complete; 82 sizing/planner assertions pass | see guide-first revision |
| SR5 | geometry frozen after the historical 36-case pass; expanded all-pose J4 study finds contour/reserve exceedances; joint rack-support rerun remains open | [brace study](fem/BRACE_STUDY.md) |
| SR6-C | planned: measured modes/damping and shaper tuning before cutting acceptance | SR13/SR16 gate |
| SR6 | historical reaction envelope passes 132/132 groups per bed at 100 million reversals; expanded J4 dynamic envelope needs requalification (13.03 > 12.67 MPa); fabrication remains gated on this and the named shop acceptances | [fabrication packet](fabrication/README.md), [brace study](fem/BRACE_STUDY.md) |
| SR7 | native checks pass: 42 policy assertions, 83 static poses/bed, four complete exchanges and focused SR-D3 recheck; app/SR16 dispatch and purchased hardware acceptance remain gated | [ATC packet](atc/README.md) |
| SR8 | planning screen passes: 16 core + 30 router assertions; measured vacuum/friction, actual forces/web strength and physical overcut datum remain cutting-acceptance gates | [vacuum packet](vacuum/README.md) |
| SR9 | complete | Compact/dense equivalence; both 0.5 mm full-sheet backends under 300 MB; 20 MB sidecar; 388 ProjectKit + 8 worker + 5 artifact/app assertions. [Evidence](sheet-scale/README.md). |
| SR10 | complete | Exact arcs/bulges, units/layers, INSERT and bounded spline sampling; 42 import + 653 writer assertions. [Evidence](dxf/README.md). |
| SR11 | complete | Tabs/onion/skin, leads/ramps/direction, operation RPM, pecks/surfacing and SR8 admission ordering; 349 assertions. [Evidence](sheet-operations/README.md). |
| SR12 | complete | True-shape no-fit unions, holes/rotations/grain, multiple sheets/remnants, free-form plans; 91 assertions. [Evidence](nesting/README.md). |
| SR13 | non-motion implemented; jerk-limited cutting acceptance held for OM-R1 + SR6-C | cutting/README.md |
| SR14 | planned | |
| SR15 | non-hardware timing/resource/stop checks pass; hardware checks SR18 | firmware/README.md |
| SR16 | planned | |
| SR17 | schematic data/graph checks pass; supply/component/hardware release pending | electronics/README.md |
| SR18 | planned | |
| SR19 | planned | |
| SR20 | planned | |
| SR21 | planned | |
| SR22 | planned | |
| SR23 | planned | |
| SR24 | planned | |
| Phase F | later | |


### SR0 — starting evidence (2026-10-19)

Worktree: `/home/joao/dev/materia-worktrees/sheet-router`, branch `sheet-router`,
starting local main `4df48aacb`. The survey above predates this starting commit;
its dependency claims still need the baseline gate. The supplied plan was copied
from the untracked main-checkout file without changing that checkout.

Baseline setup:
- Pinned Haxeon: `9e37bf4ac00d8f5f5d50c542d35e0577a0a99673`.
  GitHub rejected fetching this commit (`not our ref`). Fetching that exact commit
  from `/home/joao/dev/materia/haxeon` succeeded; no version substitution.
- Toolchain preflight fails: `missing pinned Haxe compiler; run
  scripts/bootstrap-tools.sh first`. The new worktree has no `.tools` installation.
- MachineKit gate submitted through `/home/joao/dev/materia-cache/tools/heavy-run`
  with a 12 GiB cap and 4 GiB memory requirement. Both slots were busy; cancelled
  the queued attempt after finding the missing compiler. No tests executed and no
  baseline numbers or main regressions are claimed. Local logs:
  `build/sr0-machinekit.log`, `build/sr0-toolchain.log`.
- Next: bootstrap the pinned tools, initialise required native submodules, then run
  MachineKit and the router app regression sequentially through heavy-run. Existing
  native outputs are potential build inputs, not evidence for this commit.

Workshop facts pending user response: electrical supply phases/current, floor
space, frame delivery/access route, compressed-air capacity/quality and extraction
route. The plan's electrical and pneumatic assumptions remain assumptions.

Reference survey, checked on manufacturer pages 2026-10-19:

| Reference | Published specification | Published price and scope |
|---|---|---|
| [Format4 profit H08](https://www.felder-group.com/de-at/produkte/cnc-bearbeitungszentren-c1953/nesting-cnc-bearbeitungszentrum-profit-h08-p144268) | 13.25 work area 2500 × 1250 × 85 mm; dual-sided gantry drive, XY racks, 6 vacuum zones; 10/12 kW spindle options up to 24,000 rpm with HSK F63 automatic clamping; 8/11/15 tool positions | No public price on consulted page; quotation pending. |
| [Avid PRO4896](https://www.avidcnc.com/pro4896-4-x-8-cnc-router-machine-p-1337.html) | 2508 × 1260 × 203 mm work area; 2934 × 1700 mm footprint; rack XY, screw Z; modular assembly, servo and ATC options | Page displays USD 11,389 with configurable options. ATC/servo configuration, VAT, import, freight and installed cost are unverified; not an ATC package quote. |

The industrial reference supports the dual-drive/rack and zoned-table direction.
The modular reference provides an access/assembly comparison. Neither has the
1600 mm usable width required here. Neither validates the proposed servo sizing,
ISO30 spindle choice or complete build cost. A documented self-build ATC reference
and comparable configured prices remain open survey items.


### SR0 — disk preflight (2026-10-19)

Continuation was conditional on available disk space. `df -h` reports the worktree
and shared cache on `/dev/sda7`: 485 GiB total, 11 GiB available, 98% used.
The other mounted development volumes have only 2.9 GiB (`DATA1`) and 3.1 GiB
(`DEV`) available. Inodes are not limiting (20% used on root).

The existing main Haxeon `.tools` and `out` directories occupy 1.5 GiB and
4.2 GiB respectively; app native outputs occupy another 1.3 GiB. These are
observations, not a complete fresh-build size estimate. With native submodules
and baseline test outputs still needed, a full bootstrap/gate was deferred to
avoid exhausting the shared filesystem. No build was launched or files deleted.
Resume after freeing headroom or providing a build volume; then recheck disk and
set up the exact pinned toolchain before running the gate. A practical initial
headroom target is 25–30 GiB, subject to checking actual build growth.


### Workspace change (2026-10-19)

At the user's request, router work continues in `/home/joao/dev/materia` on
`main`, reusing its existing toolchain and builds to reduce disk usage. The
separate `sheet-router` worktree is removed; its branch retains commits
`e8ec34a25` and `837fea7b1`. SR0 logs are preserved in
`build/sheet-router-evidence/unpacked/sheet-router-sr0/` in the main checkout. Earlier setup and disk notes
above describe the removed worktree; recheck the current main toolchain and
available disk before the next gate. Unrelated main-checkout edits are preserved.


### SR1 — catalogue parts

The reference parts use `AssumedCatalogComponent`: saved, validated inputs,
explicit `ValueBasis.Assumed`, nominal geometry, named connectors and recipe/BOM
identity. Bought-part dimensions, ratings and material densities remain reference
assumptions until SR19 checks a supplier drawing or measurement. New identifiers
are generic; no supplier name is encoded in a new recipe.

- Motion: HGR20 and HGR25 rail/block rows with unverified metadata; planetary
  reducers (output torque, backlash in arcmin, torsional stiffness in N m/rad,
  axial/radial limits and input inertia); 400/750 W high-voltage servos with a
  spring-applied brake capability; cable-chain fill, bend radius, constant-length
  centreline, travel envelope and posed hollow link envelope.
- Transmission: separate normal-module `HelicalRack` and `HelicalPinion` recipes,
  opposite mating hands, pressure/helix-angle checks, transverse and overlap
  contact ratios, signed axial thrust, assumed mesh stiffness/backlash/efficiency;
  a hinged spring-preloaded pinion mount with force from moment balance and a
  bounded spring stroke. Existing straight rack/spur recipes keep their API.
- Routing: ISO30 ATC spindle and ER32 holder/collet, open-entry forks, linear
  tool rack and reference cover cylinder, setter trigger frame, dust-shoe lift
  cylinder and brush/hose envelope, grooved zoned vacuum table and separate
  isolation valves, bleeder spoilboard and side-channel blower. The release,
  cover and lift cylinders and zone valves are separate BOM components for SR3
  assembly. Layout envelopes do not replace fabrication drawings.
- Power/control: VFD with STO terminals, braking resistor, contactor, breaker,
  dual-channel delayed safety-relay contact interfaces, two-NC emergency stop,
  and cabinet shell/DIN rows. `ControlCabinet.forParts` counts required I/O from
  the supplied physical owners: spindle owns clamp I/O, VFD owns drive/speed I/O,
  and each vacuum isolation valve owns its output. Hardwired safety contacts are
  separate ports, not software safety functions. Wiring/architecture stays SR17.
- Structure/materials: load-rated levelling foot; nominal MDF material for the
  bleeder board. Permeability is stored in mm² and converted to m² for the later
  vacuum model.

The default helical angle is derived as `acos(3*pi/10)`, so a 20-tooth, normal
module 1.5 pinion advances 100 mm/revolution. Pinion flanks are sampled involutes;
ruled loft sections approximate their helices. The rack is skew-lofted and trimmed
at whole transverse pitches for square-ended joints. Geometry and force relations
follow the normal/transverse conventions in the manufacturer's
[KHK gear dimension reference](https://khkgears.net/gear-knowledge/gear-technical-reference/calculation-gear-dimensions/)
and [helical gear technical notes](https://khkgears.net/pdf/helical-tech.pdf).
These references establish formulas/conventions, not the proposed parts' ratings.

Focused gate (reuses native libraries, does not create another native build):

```sh
/home/joao/dev/materia-cache/tools/heavy-run --mem 8G --need 2G --label sr1-parts -- \
  machinekit/scripts/test-sheet-router-parts
```

The script defaults to `app/build/host/native/cadkit`; `CADKIT_BUILD_ROOT` can
select another existing CadKit library directory. It compiles only Haxe bytecode
into the existing MachineKit test tree before running it. Logs for this session
are under `build/sheet-router-evidence/unpacked/sheet-router-sr0/sr1-*.log`. This is the SR1 focused gate, not a
claim that the unfinished SR0 full application baseline has passed.


SR1 closing evidence: `machinekit/scripts/test-sheet-router-parts` passed **292
assertions** through heavy-run (8 GiB cap, 2 GiB requirement), exit 0; log
`build/sheet-router-evidence/unpacked/sheet-router-sr0/sr1-close.log`. The 25 recipes have valid positive-volume
solids, stable direct-constructor/recipe identities, BOM rebuilds, connector frames
and saved-assembly decode. Checks include both rail sizes, a 100 mm/revolution
helical reference, thrust direction, contact ratio, preload and reducer units,
chain fill and constant length over travel, valid posed chain solids at both
limits, setter/fork frames, ER32 collet/holder geometric fit, cylinder release
capacity, six vacuum zones with separate valves, and derived cabinet I/O
(23 inputs, 12 outputs, one analog output for the tested parts).

The straight-rack ratio and original rail selections are also checked. No full
MachineKit/application baseline, SR2 servo-axis integration, safety architecture
validation or hardware acceptance is claimed by this focused result. No native
library was rebuilt. Root free space was 3.5 GiB at closing; future builds must
recheck headroom.

## SR2 — shared servo and steel axis builders

`AxisMotor` now declares the flange cutout and shaft dimensions used by the axis
builders. NEMA, catalogue servo and braked-servo selections supply that interface;
`AxisServoMotor` adds a declared flange/pilot while preserving the existing generic
servo envelopes. The catalogue servo mounting dimensions remain assumed. Rotating
servo/output shafts are separate physical members on the driven joint.

Screw and rack drives accept an optional reducer capability. Its ratio, efficiency
and input inertia enter drive compilation and motor-derived limits. Helical rack
pairs use the existing rack transmission record with matched normal/transverse
pitch and hand validation. Optional preload hardware clears the pinion shaft.
Reducer support plates clear the housing; reduced ball screws carry their fixed
bearing on a lowered bracket and riser.

`GantryOptions` selects per-axis motors and reducers, steel rectangular-tube frame
and beam sections, and X/Y cable chains. Existing constructor defaults retain the
old stepper/aluminium geometry. The source current and regeneration capacity are
derived from the selected electrical motor curves; an explicit undersized supply
is rejected. A braked Z servo retains its typed brake capability. Reducers on belt
drives and braked servos are explicitly rejected by this implementation.

Cable chains are assembled at coordinate zero and expose moving-end frames and
posed geometry over travel. Dynamic preview consumption belongs to the SR3 machine
integration; this step does not add an application animation controller.

Validation uses the existing native libraries, with no native rebuild:

```sh
/home/joao/dev/materia-cache/tools/heavy-run --mem 10G --need 2G --label sr2-axes -- \
  machinekit/scripts/test-sheet-router-axes
/home/joao/dev/materia-cache/tools/heavy-run --mem 10G --need 2G --label sr2-legacy -- \
  machinekit/scripts/test-sheet-router-axes --legacy
```

The focused gate passed **59 assertions** (54 servo/steel checks plus five baseline
signatures). Before/after assembly definitions and preview geometry keys match
exactly for cnc-router, gantry-picker, gantry-welder, overhead-arm and CoreXY. The
mixed 400 W X / dual 750 W Y / braked 400 W Z fixture validates as an assembly and
robot model; its Y speed is derived as 5/3 m/s through a 5:1 reducer. Both Y motors
remain coupled to the same leader with the 0.5 mm skew bound. Checks also cover FK,
new hardware solids, reducer inertia/efficiency, cable endpoints, reduced metric
and ball screws, and invalid bore, supply and belt/reducer combinations. Logs:
`build/sheet-router-evidence/unpacked/sheet-router-sr0/sr2-gate.log`, `sr2-legacy.log`, `sr2-parts.log`.

The full SR0 application baseline and workshop acceptance remain open. This step
adds shared builder capabilities; the full `SheetRouter` assembly is SR3.

SR2 closing evidence: existing `GantryChecks` and `CncRouterChecks` passed (exit 0),
and the SR1 catalogue gate passed all **292 assertions** again (exit 0). Both ran
through heavy-run against the final SR2 sources and existing native libraries.
Root free space at closing was 3.6 GiB.

## SR3 — full-sheet reference assembly

Historical SR3 snapshot; the guide-first revision above supersedes its guide, Z and motor selections.

`SheetRouterSpec` keeps a 1600 mm X work area and a parameterised Y work length
(2600 or 3150 mm in the checks). The rear rack zone adds 300 mm, giving 2900 or
3450 mm Y travel; Z travel remains 250 mm. This replaces the preliminary
approximately 2800 mm Y estimate. The 300 mm zone keeps a fork's approach beyond
an entire full-length sheet rather than cutting across its last edge.

The assembly extends the shared Gantry with a welded lower base, six levelling
feet and nominal M20 leg caps, table crossmembers, a rack crossmember, a vacuum
bed and 25 mm spoilboard. Y uses HGR25 rails, two blocks per side at 140 mm
spacing and separate 12 mm steel replication pads; X/Z use HGR20. The steel beam
is RHS 200 x 100 x 6.3. The 400 W X, dual 750 W Y and braked 400 W Z selections
use the SR2 motor/reducer capabilities. Z has the 16 x 5 ball screw and its fixed
bearing. Stock profiles, purchased dimensions, thread envelopes and loads remain
assumptions; this assembly is not fabrication approval.

A saddle with the flange's actual mounting cutout carries the ISO30 spindle,
release cylinder, ER32 holder/collet and a 120 mm gauge-to-tip tool envelope.
The eight fork centres are X = 415 through 1185 mm at 110 mm pitch. Pickup is at
Y = work length + 140 mm, Z = 222 mm; the open-fork approach starts at Y = work
length + 40 mm. The forks sit ahead of the rack base on risers. The setter has
its own pedestal. The shoe and rearward-retracting cover have separate cylinder,
rod, bracket and valve members, a shared air manifold, and assumed 0.25 mm reed
windows. Their initial states are shoe raised and cover open. The hose neck is
offset so the raised shoe clears the spindle body. The cover uses a 600 mm rearward
storage stroke to clear the Z screw over the rear work edge.

The vacuum bed has six separately listed valves and a common header/blower.
The cabinet's process I/O counts come from the actual assumed catalogue owners;
VFD, braking resistor, breaker, contactor, safety relay and emergency-stop parts
are in the BOM. The VFD drives the spindle port and its resistor is connected.
Unfinished service/safety connections are exposed explicitly. SR17 still owns
the complete electrical architecture, axis I/O allocation, wiring and safety
validation; presence of these parts does not implement a safety circuit.

The project manifest has standard and 3150 mm preview entrypoints and a separate
Start-page machining family. `SheetRouterChecks` is registered in MachineKit
smoke; its focused gate can be run without another native build:

```sh
/home/joao/dev/materia-cache/tools/heavy-run --mem 10G --need 2G --label sr3-router -- \
  machinekit/scripts/test-sheet-router --clearance
```

`--layout-only` runs the FK/reach and chain-shape checks before expensive scene
export. The full check validates a physical robot model, BOM and mass for both
bed lengths. Collision samples cover work-area corners, mid-travel poses, and
each fork's entry, midpoint and seated poses. The rear rack contains fixtures:
arbitrary low-Z moves through that zone are not a permitted cutting envelope.
SR6 owns the tool-change motion interlocks; a full unrestricted XYZ box is not
claimed clear of its own rack.

Full-length helical rack geometry is made from repeated, square-ended whole-pitch
pieces (at most 80 teeth per B-rep wire), retaining tooth phase and material
volume. A focused check compares 80- and 81-tooth volumes. The sheet-router scene
limits automatic geometric mating descriptors to parts with at most 256 faces;
all meshes, mass/inertia and explicit mounting/axis connectors are still exported.
This avoids measuring thousands of groove/tooth faces during project loading.
Other examples retain the default unlimited descriptor export. Optional
`MACHINEKIT_PREVIEW_TRACE=1` reports the component being exported.

X/Y chain routing has endpoint and posed-solid checks over the complete declared
travel, including the rack zone. The published scene carries the initial chain
shape; interactive flexible-chain rendering is still a presentation limitation.
The pose helpers retain the moving end and constant-radius routing for later
runtime visual updates. Full cutting/ATC programs and sheet stock simulation
belong to the following steps.


SR3 also corrects the helical pinion solid: lofting the complete periodic outline
allowed OCCT to change tooth correspondence between sections. Lofting one tooth
and repeating that solid retains the intended helix. Eleven positions over one
rack pitch have zero intersecting volume (`sr3-mesh2.log`). Clearance checks pose
the chain geometry at each sampled axis coordinate and reuse only congruent
relative-pose checks; rack mesh reuse also requires matching tooth/pitch phase.
Chain supports have apertures at the moving end and clear the full return bend.

The loaded braked Z exposed a native startup bug: temporary measured brake-release
holds overwrote the affine commanded coupling state. The runtime now preserves
coupled command anchors while still sending measured holds to the endpoint.
The new compliant-coupling brake regression fails against the original library
and passes with the fix. Existing scalar brake, runtime validation and full runtime
unit checks also pass. Only the existing runtime object/library was rebuilt;
no new native build tree was created. The Haxe planner and strict native coupling
validation are unchanged. Native test logs are `sr3-brake-baseline.log`,
`sr3-native-brake2.log`, `sr3-native-tests.log` and `sr3-runtime-unit.log` under
`build/sheet-router-evidence/unpacked/sheet-router-sr0/`. The unoptimised runtime test executable needs a 64 MiB
stack because its large fixture locals exceed the default stack with helper calls.


The final two-bed CAD/physical gate passed **426 assertions**, including 59
interference samples per length (27 work poses and 32 fork-path poses). Both
physical models validate. Assumed assembly mass is **1694.879 kg** at Y=2600 and
**1847.572 kg** at Y=3150; each BOM has **103 lines**. See
`build/sheet-router-evidence/unpacked/sheet-router-sr0/sr3-clearance6.log` (exit 0). Cutting paths and open-cover,
raised-shoe fork paths are sampled; arbitrary low moves through rear fixtures
and closed-cover/tool-change motion are not declared collision-free.


SR3 adds an optional `MotionSystemBlueprint.homingCaptureSpeedLimits` policy.
Timestamped capture avoids sampling uncertainty but does not remove compliant
load deflection during a fast squaring pass. The router app check authors a
conservative Y final-pass cap of 0.05 mm/s; seek speed, switch repeatability,
home datum, and return tolerance stay unchanged. The cap is a simulation
commissioning assumption pending SR4 dynamics and hardware commissioning.
`HomingTests` checks cap isolation and invalid values; the focused suite passes
(`sr3-homing-policy.log`). The existing desktop-router RKD6 device-homing case
also passes with default policy (`sr3-old-home.log`).

Closing catalogue regression: **292 assertions** pass in
`sr3-regression-final.log`. Closing shared-builder regression: **59 assertions**
pass, including all five exact legacy signatures, in `sr3-axes-final.log`.
The X sensor extension is confined to servo Z selections; stepper examples retain
their previous geometry. `StartPageTests` passes in `sr3-start-page.log`.


Closing app evidence: `ProjectSourceTests` case `sheet-router` passes source
project load, physical model validation, loaded MuJoCo pose hold, affine brake
command anchors and complete Z/X/Y homing with all three leaders referenced
(`build/sheet-router-evidence/unpacked/sheet-router-sr0/sr3-app7.log`, exit 0). Final Y capture uses the declared
0.05 mm/s cap and the existing 20 micrometre return tolerance; no tolerance was
relaxed. Root free space is approximately 2.0 GiB. SR3 is complete under these
reference assumptions; SR4 drive sizing/compliance is next. The full SR0 baseline,
hardware dimensions/ratings and electrical/safety acceptance remain open.


## SR4 — drive sizing and compliance

Historical first sizing snapshot; the guide-first revision above supersedes its masses, Z and motor selections.

`SheetRouterSizing` derives X/Y/Z translating masses from the actual mate-tree
subtrees and component `massProperties()`. A whole routed chain is added when
its moving carrier follows the axis but the chain is attached outside that subtree;
a chain already in the subtree is not counted twice. This bounds changing suspended
chain mass. Output rotary inertia uses each pinion/output shaft or screw/coupling's
centroidal tensor plus the parallel-axis term about local Z, converted from kg mm²
to kg m². Rotor nameplate inertia already includes the motor shaft, which is excluded
from the CAD rotary sum.

For travel per motor radian q and N motors, linear load inertia per motor is
`mass * q² / N`. Output inertia is divided by reduction squared; reducer input
inertia is then added. The reported inertia ratio divides this external inertia
by motor rotor inertia. Torque adds gravity, cutting and drag magnitudes to the
accelerating mass, divided by efficiency; rotor acceleration is not penalised by
transmission efficiency. External rotary inertia also receives a conservative loss
penalty, including the input-side reducer inertia; its true input-side acceleration
torque is smaller than that bound. Deceleration torque is also bounded by adding magnitudes,
so the duty RMS is conservative. Motor speed stays inside the declared rated-speed
region; there is no invented continuous curve above that region. A sustained-cut
check prevents an easy duty/dwell from concealing insufficient continuous torque.

Y uses equal nominal motor shares in this translational screen. Eccentric cutting
and moving-mass moments can change individual guide/drive reactions; SR5 must
check that side-load envelope with the structural model. No yaw/load-sharing
qualification is claimed by the present one-coordinate Y model.

The assumptions are 3 m/s² on all axes, 300 N cutting per axis, 30 N guide/seal drag,
1.5 torque reserve, 100 mm loaded out-and-back travel and one second powered dwell.
These duty and reserve values are study policy, not measured production data. The
selected reference motors pass at both bed lengths; the report records the original
X reduction and dual 400 W Y alternatives with named failures.

| Axis | CAD moving mass, kg | Motor | Reduction | Required rpm | Peak / RMS torque per motor, N m | External/rotor inertia |
|---|---:|---|---:|---:|---:|---:|
| X | 47.119 | 400 W | 7.5:1 | 3000 | 1.211 / 0.787 | 4.649 |
| Y, 2600 bed | 149.170 | 2 x 750 W | 5:1 | 2000 | 1.506 / 0.978 | 6.470 |
| Y, 3150 bed | 149.287 | 2 x 750 W | 5:1 | 2000 | 1.506 / 0.979 | 6.475 |
| Z | 23.018 | 400 W + brake | direct | 1000 | 0.904 / 0.453 | 1.047 |

Torque entries precede the 1.5 reserve. The 16 mm Z screw's conservative fixed/free
Euler buckling load is about 1964 N, versus about 937 N reserved peak axial demand.
Its 1191 rpm operating bound already includes the existing 0.8 critical-speed factor.
A 20 mm candidate with 17 mm race root at the same span reaches about 1557 rpm;
its larger diameter alone cannot restore 3000 rpm. Retaining 16 mm at 5 m/min avoids
claiming a new support arrangement that is absent from the assembly. The brake's
assumed 2.5 N m holding rating exceeds the 0.269 N m reserved static gravity demand;
this is a static screen, not emergency-stop or power-loss validation.

`RackDriveSizing` models rack mesh, output reducer torsion and spring hinge in
series. In SI, `Cgear = radius² / Ktheta` and
`Chinge = tan(alpha_t)² / (springRate * (springArm/leverArm)²)`.
The hinge is a conservative small-displacement, closed-mesh proxy. The selected
spring stack gives about 8.532 MN/m per rack drive (17.065 MN/m for dual Y).
Three arcmin reducer backlash plus 0.04 mm combined rack/pinion allowance gives
about 53.889 µm lost travel on reversal. Cutting plus guide drag and reversal
uses about 92.565 µm in X and 73.227 µm in Y, within the 0.1 mm drive allocation.
Reserved acceleration plus reversal remains below the separate 0.2 mm drive
allocation. These are drive-only budgets: SR5 must add rails, joints and structure
before claiming whole-machine tool-tip accuracy or the 2 N/µm target.

The belt proposal uses `C = radius² * span / (2 * EA * drivenRadius²)` for two
straight, equally loaded spans. The assumed 100 kN EA and the existing HTD5M tooth
clearance are explicit report inputs. Its capacity, tension setting, pulley inertia
and physical mount are unqualified, so the comparison does not certify a complete
belt alternative. The planetary is retained for its higher elastic stiffness and
existing compact mounting envelope.

Tooth strength is a screening calculation with no load-sharing credit: Lewis
bending with 20-degree full-depth virtual tooth count, and Hertz line contact
against a plane rack flank. Steel E=210 GPa, nu=0.3, a 1.5 tooth load factor and
assumed 200/700 MPa root/contact limits are explicit. Reserved acceleration force
is the input, and preload's opposing-flank normal loads are included. The checks
also cover reducer continuous/peak output torque, helical axial thrust, radial
bearing load including preload, and preload against reserved separating force.
Material heat treatment, root fillet, fatigue life, lubrication and load-distribution
qualification remain open; no ISO/JGMA certification is claimed.

Physical reducer/preload owners are optional fields on the rack transmission
record. They survive namespace copying, and their current component values rebuild
stiffness/backlash into the assembly coupling, rather than being cached overrides.
`PlanCheck` already uses a generic coupled-drive Jacobian; it now receives the
complete rack path. Its load calculation also corrects a geared-coordinate error:
output-joint inertia (which already includes reflected rotor armature) is divided
by the actuator ratio squared exactly once on return to rotor coordinates; follower
drag torque is divided by reduction and efficiency. Direct-drive defaults retain
their existing coordinates.

Formula and scope references: [Oriental Motor sizing](https://blog.orientalmotor.com/motor-sizing-basics-part-3-acceleration-torque-and-rms-torque),
[KHK rack selection and qualification](https://khkgears.net/pdf/rack-tech.pdf),
[OFFBEAT Hertz verification](https://foam-for-nuclear.gitlab.io/offbeat/test_cases/Verification/mechanics/contact/hertzContact/index.html),
and [THK permissible screw speed](https://www.thk.com/us/en/products/ball_screw/selection/0007/).
They support calculation conventions and limitations; they do not verify the
reference parts' dimensions or ratings.

Reproduce without another native build:

```sh
/home/joao/dev/materia-cache/tools/heavy-run --mem 10G --need 2G --label sr4-sizing -- \
  machinekit/scripts/test-sheet-router-sizing
```

The focused gate is registered in MachineKit smoke. It checks inertia and torque
by hand, RMS, tooth-load scaling and preload effects, SI conversion, saved-owner
namespace copying, stiffness rebuild after part edits, both bed lengths, the
chosen sizing, named dual-400 W Y rejection in both sizing and `PlanCheck`, and
insufficient-preload rejection. The JSON report is
`build/sheet-router-evidence/unpacked/sheet-router-sr4/sizing.json`; `SHEET_ROUTER_SIZING_OUTPUT` can select a
different output directory. `--checks-only` skips writing the report.


SR4 closing evidence:

- The final focused gate passes **82 assertions** (`sr4-close.log`, exit 0).
  The independent Y hand calculation is
  `(149.169596 / 2) * (0.1 / (2*pi*5))² = 0.0007557020 kg m²`
  per motor for translating inertia, before reducer-input and output rotary inertia.
  The report agrees. Reserved tooth screens peak at about **117 MPa bending and
  682 MPa contact in X**; initial spring force 550 N gives 385 N at the pinion,
  above the reserved X/Y separating demands of about 273/225 N.
- Existing planner checks pass **3865 assertions** (`sr4-plan-regression.log`).
- Catalogue checks pass **292 assertions**, shared servo/steel checks pass **59**,
  and all five exact legacy signatures match (`sr4-assembly-regression.log`).
  The two-bed physical/layout/BOM gate passes **308 assertions** with
  `--skip-clearance`. Geometry is unchanged by ratio, backlash, spring force/rate
  and study rapid selections; the full sampled CAD sweeps remain the SR3 evidence.
- The actual app source project loads, holds on MuJoCo and completes Z/X/Y homing
  with the new compiled drive path (`sr4-app.log`, exit 0). The earlier conservative
  Y capture policy remains in force; no homing tolerance was relaxed.

Logs are under `build/sheet-router-evidence/unpacked/sheet-router-sr0/`. The report is under
`build/sheet-router-evidence/unpacked/sheet-router-sr4/`. Existing native libraries were reused, with no native
rebuild or new build tree. Root free space is approximately 1.8 GiB. This closes
SR4 under the stated reference assumptions. SR5 structural reactions, compliance
and modes are next; SR0 full-baseline and supplier/hardware qualification remain open.

Motion-envelope correction (2026-10-22): the brace-study suffixes 1p5/3 are request
times in seconds, not override multipliers. The user accepted keeping all braces.
Old offline J4 control histories are diagnostic, pending replacement by J5 ready
stops and executor-clock exports. See [motion envelope audit](fem/MOTION_ENVELOPE.md).
No frozen CAD change is authorised by the brace study. Keep root above 8 GB free.

Rack-mount route decision (2026-10-22): retain draft seat geometry only as FEM
mass/compliance input; do not land RackSeat/RackMountPattern/RackSeatHoles as
components. Adopt the shared [RM2 mount family](../../RAIL_MOUNTING.md) after
tooling phase-7 step 2, with welded pads plus replication and a side bar adjusted
with push screws. Y rail and rack may share one datum and replication. The sourced
rack recipe owns holes/pins/datum faces; shared derivation owns seat holes. Rack
parallelism, section-joint pitch and adjustable motor-plate centre distance/backlash
are RM4 assembly relationships. Shared mount mass/compliance must enter FE exports.
The frozen router rebuild and right-rack correction still require user approval.

Joint rack/motion study (2026-10-22): [report](fem/RACK_JOINT_STUDY.md),
[results](fem/rack-results/summary.json), [retention manifest](fem/rack-results/provenance.json).
The draft is rejected; all sixteen braces and frozen CAD stay unchanged. Both
beds, both meshes and all nine poses were rerun with forty modes and separate
seat/bolt springs. Fine-mesh worst X/Y stiffness is 2.03284/1.98085 N/µm short,
1.98448/1.97582 long. Nominal J4 timing reaches 0.064781 mm short; the prepared
long-bed diagnostic reaches 0.056012 mm. These failures remain even after old
J4 controlled histories are excluded from J5 acceptance. Assumed seat mass and
compliance are study inputs only; archived draft source was removed from main.

Nominal-only policy candidates: short ZVD with half X/Y jerk gives 0.027828 mm
(+1.091114 s per representative contour); long half jerk gives 0.030030 mm in
the prepared diagnostic (+0.864532 s). These are finite-grid screens, not SR-D3
release. Await dense uncertainty checks, J5 ready-stop/filtered-clock and raised-
feed replan exports, then SR6-C measured-mode/damping commissioning. Stiffness-
only drive bounds do not pass the unchanged policy. RM2 must address both X/Y
mount compliance; physical design and frozen adoption still require approval.

SR6 fabrication release remains gated. Keep 100 million full-load reversals and
the FAT36 cut-off 12.669282 MPa. Propose a reaction-checked gusset/detail upgrade
at W066 and W064, not a reduction of loads or life. Requalify actual shared mount
and final J5 histories before release. Catalogue rack recipe is committed;
required-mount API is tested in isolation and held for the RM2/frozen-router
sequencing decision because it deliberately rejects today's unsupported racks.
Cable-chain visuals remain queued after this load-path work.

RM2 source milestone (2026-10-22): `b4905d034` shares connector-derived holes,
clearance budgets and service-screw selection across rail/rack receiver steel;
the existing mill delegates to it. The cast/welded datum contract keeps unknown
layer inputs pending and counts owned parts once. Shared checks: 53; existing
rail-seat regression: 116 assertions / 36 screws; all four rack recipes pass.
`a2336dacf` fixes rack connectors to the actual screw-entry/counterbore face.

The [side-mounted receiver candidate](mounting/PROPOSAL.md) has a local native
fixture (19 assertions, minimum conservative pinion/hardware clearance 1.10 mm).
It supplies STEP/contact evidence, not an all-machine stiffness/fatigue pass.
No unsupported rack is repaired in frozen CAD yet. The next physical RM2 work
must include carrier/cleats, adjusted bar, real rail backing, complete mass and
automatic compliance export before the supported-router rerun. Blind M6 into
the historical 8 mm backing fails the existing C45 policy; do not silently move
the rail datum or weaken the policy. Production compound thickness/cure/creep
inputs and the through-bolt/captive-nut route remain open. Keep all braces and
all existing SR-D3/SR6 release gates. The required-mount API must cover actual
side-face support independently of the mesh/back datum; its earlier patch is
not production acceptance. Review the complete passing candidate before frozen
adoption. Cable-chain visuals stay queued.

RM2 receiver milestone (2026-10-22): the shared `LinearMountSteel` recipe now
retains connector-derived drilling and source budgets for rails and racks. It
is distinct from a cast insert and locks the C45 material required by its thread
policy. Shared source checks now pass 55 assertions; the local side-mount fixture
passes 26 including recipe/assembly reload and mass/inertia appearing exactly
once in the existing FEM export. Clearance remains 1.10 mm. This does not close
RM2's carrier/cleats/adjustment-bar/replication or automatic joint-compliance
export, and does not supply new whole-router structural or dynamic results.
Frozen geometry and release gates remain unchanged.


RM2 compliance/through-bolt checkpoint (2026-10-22): shared checks pass 65
assertions and the expanded native fixture passes 54 (rack clearance 1.10 mm).
The receiver's optional explicit translational compliance facet survives saved
assembly reload and is discovered by FEM export with resolved member identities,
posed frames, SI stiffness and assumed/source labels. Missing load-path members
fail; no duplicate lumped mount mass is introduced. Mount-owned additional
hardware is counted once. The thin 8 mm rail backing fixture closes its load
path through real washers and nuts without moving the rail datum or applying a
blind C45 thread policy to the pad. Nut capture, wrench access, host openings
and bearing/pull-through strength remain open. See [validation](mounting/compliance-validation.json).
This closes interface export plumbing, not the full RM2 factory, geometry-derived
compliance, rotational model or router FE consumption. Complete cast/welded
mount geometry and the supported-router rerun remain pending. Frozen CAD and
release gates remain unchanged. Builds stopped at the 8 GB root-space floor;
retained archives were hash-verified and relocated to DEV (DATA1 is full), with
current references updated (relocation inventory moved to `materia-internal/procurement/sheet-router-mounting-evidence-relocation.json`).


RM2 physical fixture checkpoint (2026-10-23): 65 shared, 110 tube-access/capture
and 53 assembled-mount assertions pass. Shared geometry includes a removable
nut cassette with real retaining screws/extraction threads, an integral outward
receiver/adjustment foot, locked weldable pad stock, real bolts/washers/nuts,
service key openings and an explicitly assumed replication layer. The local
Y section preserves its rail/pinion datums. [Evidence](mounting/geometry-validation.json)
is compact on root. No DATA1 writes. These are local 500 mm rack/400 mm rail
fixtures, not complete bed masses or full-router clearance acceptance. X host
geometry, section cuts/joints, end caps and machine withdrawal/wrench corridors,
supplier envelopes, geometry-derived compliance and new weld fatigue remain
open. Frozen CAD and SR-D3/SR6-C gates are unchanged. Root crossed below 8 GB;
implementation/builds paused and reproducible build output was removed.

Motion coordination checkpoint (2026-10-23): use the forthcoming full-chain
J7/J4/J5 curved-panel and J6 pose/control exports for the corrected-envelope
rerun. [Audit](fem/rack-results/current-control-audit.json) verifies 24 currently
available controlled histories, all explicitly offline compiler splices; none
is admitted as runtime J5 acceptance. Request-time suffixes are not override
multipliers. Nominal-only drive screens remain provisional. Keep >100% raised-
feed next-window replan coverage separate from the promised ≤100% grid. Do not
reuse the rejected thin-shelf mass/compliance for the new mount. The complete
joint packet and new rerun remain pending; no frozen CAD change is approved.

Executed-motion/mount checkpoint (2026-10-25): the J6 handoff now supplies 186
hash-validated executed histories (90 pose, 64 phase, 32 full-feed resume),
replacing the offline control evidence for the forthcoming corrected rerun.
Publication-reserve cycle times are excluded; above-100% raised-feed replans
remain separate. See [preparation and limits](fem/RERUN_PREPARATION.md).
Light geometry-derived screens expose a 10 mm pinion axial-reference error in
the local prototype and unresolved preload/chain/switch envelope overlaps.
Native full-machine clearance, X host, section joints and service corridors are
still open. Proposed receiver end anchoring and motor-mount stiffness lead the
provisional drive ranking; no frozen geometry edit or dynamic pass is claimed.
Fifteen focused preparation tests pass. Root is about 5.3 GB free: no structural
solve or modal replay until it exceeds 8 GB; no DATA1 writes. Full supported-rack
mass/compliance, executed-history rerun, 100-million-reversal weld fatigue,
options (a–c), geometry approval and SR6-C remain release gates.

User decision (2026-10-25): hold the complete mount-required `driveRack` migration,
with no optional/unmounted interim path. Land the shared API and every caller in
one change with the real router rack mount, after the rerun selects the Y drive
and motor mount and the native conflicts are designed out. Frozen CAD remains
unchanged beforehand. [RM2](../../RAIL_MOUNTING.md) records the caller inventory:
Gantry, LinearTrack, AxisBuilderChecks, AssemblyIntegrityTests, SheetRouterChecks
and the internal placement call. The [native study](fem/rack-results/mount-native-clearance.json)
records 16 blocking preload/switch pairs per bed; the three chain-bracket pairs
clear. The prototype datum correction passes 54 native assertions with zero
lateral rail error on both beds. Catalogue mount connectors and the widened
RM2 plan are already present; unsupported-rack API enforcement remains pending.
J7 publication reserve/cycle time is excluded from frame acceptance. The Y drive
and motor mount remain first in the braking-following study ranking.

Executed J6 frozen-reference checkpoint (2026-10-26): all 186 histories validate;
36 new structural cases cover both beds, both meshes and all full-Z poses.
Worst fine-mesh X/Y stiffness is 2.165/2.051 N/µm short and 2.109/2.044 long.
Observed uncertainty braking-following peaks are 0.07870/0.09967 mm against the
requested 0.05 mm target. These are sampled uncertainty results, distinct from
nominal geometric contour/residual error; no new acceptance or geometry approval.
See [rerun report](fem/J6_EXECUTED_RERUN.md) for search coverage and retained evidence.
Serial cases stayed below 0.92 GB peak under a 3 GB cap; bulk output is removed
after each case, with root/RAM floors enforced. Cycle times remain excluded.

Executed J6 drive/mount screens (2026-10-26): 28 additional governing-pose
structural cases complete the 64-case study. All use the original serial/3 GB
limits; all 186 input histories still validate unchanged at completion. The best
zero-added-mass preload ×4/reducer ×2/end-anchor bound gives 0.06947/0.09131 mm
braking-following; the gross mount-stock mass sensitivity gives 0.08098/0.11696.
No tested mechanical bound meets 0.05 mm. The latter mass model adds 34.76 kg
moving Y and 49.77/57.70 kg fixed; it is not a qualified mount or catalogue BOM.
Its offline k=0.6 timing bound, including the ready stop, gives 0.02717/0.03811 mm
at the two tested governing poses. This is not a demonstrated policy at nominal
feeds or an existing override command; new executed J6 exports are required.
The drawn preload hinge implies tangential pivot motion while sizing assumes
radial preload. Correct that layout and the native clearance conflicts in the
future lightweight mount proposal. Keep frozen CAD, mount/API adoption and
cutting release held; higher-mode/real-mount/weld qualification and SR6-C remain
open. [Full comparison and retained evidence](fem/J6_EXECUTED_RERUN.md).

Physical mount implementation checkpoint (2026-10-28): the user approved building
[the lightweight proposal](mounting/LIGHTWEIGHT_PROPOSAL.md), superseding the
2026-10-25 implementation hold above. Shared main now contains the physical
rack/pinion mount and required-mount API migration in `2760c26cf`, with formatting
in `ca93d4f4e`; neither commit establishes structural or fabrication acceptance.
The real pivot passed 582 native assertions across both beds. The first fixed
clearance screens exposed insufficient cleat-to-guide allowances, so the current
follow-up recesses the existing M6 web heads and lengthens the cleats while
retaining the conservative connection-load screen. Both beds now pass fixed,
service and continuous full-travel/overtravel clearance on that revision, with
the 1.5 mm independent-body tolerance budget and native-verified full pivot/rotor
enclosures. The 2600/3150 beds have respectively 4,727/5,842 fixed native pairs,
520/636 service trials and 961,085/1,239,253 certified travel pairs, all with zero
failures. The shared-caller and existing router regression suites remain open.
[Implementation and model boundaries](mounting/IMPLEMENTATION.md) track the
native results, actual mass/compliance screen and the assumed sensor-fixing
boundary. Retain the frame and braces. Keep SR5/SR6 release and cutting acceptance held:
one final-geometry campaign must close braking error and the executed-J7 weld
envelope together after the requested reduced-stop histories arrive; SR6-C still
requires measurements. No hard-frequency gate or unsupported override policy is
reintroduced. Existing nominal-stop histories are for the labelled screen only.
