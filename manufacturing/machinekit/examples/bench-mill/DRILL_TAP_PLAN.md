# Drill-tap VMC plan

**Goal.** A third configuration of the mill: a 30-taper drill-tap machining center
that can make our robot-joint housings in house, unattended and cobot-loaded. It
reuses the Compact VMC's mineral-cast frame, cross-slide and Z structure and
replaces what a production machine needs: a high-speed direct-drive spindle, a
tool changer, fast axis drives, a 4th axis, pneumatic workholding, an enclosure
with an automatic door, and probing.

In the editor it machines the reference housing the way the real machine would.
Every check runs against real or catalogue-class parts, so the same model gives
the build package and the Chinese parts list.

**Reference job.** The aluminium T housing of an eRob70T-class joint (Ø73 × 99 mm
drum with a perpendicular stem), about 1,000–2,000 a year, so about 9 a day.
Made from 90 × 90 mm 6061 square bar in two operations, both on the 4th axis:
- **Op 1, A across both axes:** the bar is held by its ends (chuck and tailstock).
  Front bore stack, rear cavity, link socket and most of the outside are cut in one
  clamping.
- **Op 2, A along the stem:** the drum is held by its front register. The 14 radial
  link-screw holes are cut at their index angles, and the two bar-end tabs are
  removed.

The supplier geometry is ZeroErr's `eRob70H××T.STEP`, pinned by the cobot-arm and
zeroerr-arm examples (`zeroerr-arm/reference-layout.json`).

**Scope (2026-10-21).** A modelled reference first; a physical build later. DT0–DT10
are modelling work. DT11 (sourcing and build decision) waits until the model is
complete.

**Not the only route.** Buying a used or Chinese drill-tap center
(Speedio/Robodrill class) is cheaper and quicker for the housings themselves
(DT-D7). This machine is worth building for its own sake: our control stack,
mineral-cast frames, and a repeatable design. A bought machine, if there is one,
is the benchmark it is measured against.

## Status (2026-10-22)

| Phase | State |
|---|---|
| DT0 reference housing | done |
| DT1 selections as layout inputs | done |
| DT2 configuration and envelope | done |
| DT3 axis drives | done: SFS 31×32 on BK25/BF25 on all axes, Z counterbalance, Y trough in the base |
| DT4 direct-drive spindle | done; supplier for the motor/drive open |
| DT5 tool changer | done for the model; swing cam, actuators and editor run open |
| DT6 4th axis | done for the model; drive/encoder records wait for DT8's electrical model |
| DT7 workholding | done for the model; ZPP questions for the owner |
| DT8 enclosure and services | shell, doors, way covers, lubrication, chips, cabinet and the axis drive records done; spindle record, brake and actuators open |
| DT9 indexed CAM | DT9a process plan, DT9b programs, headless cut and bore inspection, DT9c finishing to the drawing done (19.4 min); motion timing and the editor run open |
| DT10 error budget | analytical budget done; FEM and measured thermal map open |
| DT11 BOM and build gate | parts list from the model done; quotes and the decision are the owner's |
| DT12 tending cell | planned (DT12-D1–D3, DT12.1–7); starts once this branch lands and main's tending suite is green |

Run the checks with `haxeon/scripts/haxeon run --project=machinekit/examples/bench-mill/<project>`, using
`haxeon.housing.json`, `haxeon.drill-tap.json` (about 25 min), `haxeon.drill-tap-atc.json`,
`haxeon.drill-tap-axis-sizing.json`, `haxeon.drill-tap-error-budget.json`,
`haxeon.drill-tap-process-plan.json`, `haxeon.drill-tap-housing-program.json`, `haxeon.drill-tap-housing-cut.json`,
`haxeon.drill-tap-bom.json` and `haxeon.drill-tap-enclosure.json`. Each project lists the example
modules it uses in `sources`, because haxeon's build cache only tracks listed sources.

## Targets

| | Compact VMC today | Drill-tap target |
|---|---|---|
| Travel X × Y × Z | 400 × 300 × 380 | 400 × 300 × 380 working, plus Z above it for tool change |
| Table | 700 × 400 T-slot | same |
| Gauge-to-table | 150–530 mm, 100 mm fixture envelope | max ≥ about 550 mm, fixture stack ≤ about 300 mm (set in DT2 from real models) |
| Spindle | BT30 belt cartridge, 2.2 kW / 8,000 rpm study, 1.5 kW motor at 3:1 | **BT30 direct drive, 12–15k rpm, 3–4 kW continuous, orientation, rigid tapping** |
| Tool changer | drawbar and release study only | **about 21 tools** (DT-D4) |
| Axis drives | Z SFU2005 + ELM2H-0750, XY unfitted | 16–20 mm lead ground screws, 30 m/min rapids, about 5 m/s² to start |
| 4th axis | none | bought Ø170 class rotary with brake, air union, tailstock |
| Workholding | AR155-I on manual TS96-155, 60 mm jaw preset | 4th-axis chuck and tailstock (Op 1), front-register bracket (Op 2), AR96 pneumatic plates for other parts, seat sensing |
| Accuracy | not qualified | ±0.005 mm positioning, ±0.003 mm repeatability after pitch compensation; bores H7/K6, about 0.01 mm coaxial |
| Services | motor hoods, written requirements | enclosure, automatic door, way covers, coolant (DT-D5), lubrication, chips |
| Measurement | none | spindle probe, tool setter |
| Automation | vise air ports exposed | door, robot interface signals (machine-tending MT-D2), M-code air valves |

The spindle numbers replace the old belt-drive target. Aluminium needs surface
speed (feed scales with rpm), not power: 2–3 kW already removes more than a
30-taper structure can take.

## Decisions

**DT-D1. Refactor the mill, don't start a new machine.** The frame, casting, guided
cross-slide, Z carriage and head are already parametric. `MillCapacityLayout`
derives them from travel, and they carry continuous sweep, guide-margin, service
and persistence checks. What's missing is the selections that are hard-coded today:
- the Z nut, supports and motor (final fields in `MillZAxisLayout`);
- the XY drive set in `MillXYStageLayout`;
- the belt-only `MillSpindleHead`;
- the fixed head height, fixture height and nose range in `MillCapacityLayout`.

These become layout inputs. Small and Compact VMC keep today's values and outputs.

**DT-D2. Direct-drive BT30 spindle with a servo spindle drive.** Chosen over a belt
drive for:
- speed (12–15k rpm);
- encoder-to-spindle stiffness, which gives orientation for the tool changer and
  rigid-tapping synchronisation;
- smoothness, for the bore finish.

The cost is head height. An ATC electrospindle (18–24k rpm, inverter with encoder
feedback) is the alternative if orientation and tapping prove workable with it.

**DT-D3. 4th axis, not 5 (revised 2026-10-21).** An indexed rotary reaches every
direction perpendicular to its axis.
- **Op 1:** A lies across both the drum and the stem axis, so front, rear and the
  link socket are cut in one clamping. That holds the 39 ± 0.05 socket position
  and the socket-to-drum squareness.
- **Op 2:** A lies along the stem, so all of ZeroErr's radial link screws (11
  counterbored, 3 countersunk) are reachable by indexing.

The harmonic unit and rear cover use axial bolt circles. ZeroErr's link socket is
kept unchanged so the housing stays interchangeable (owner, 2026-10-21). 5-axis
returns only if a later housing needs compound angles.

**DT-D4. 21-tool drill-tap turret (decided 2026-10-21).** It's the fastest changer
and the one this machine class uses. It exchanges with Z motion above the working
stroke, so DT2 must add the exchange height to the column and Z rails. The
12–16-tool umbrella stays the fallback if the turret can't be packaged on the
mineral-cast column.

**DT-D5. MQL first, designed so flood can be added (decided 2026-10-21).**
- MQL + air blast keeps parts dry for the cobot and avoids a coolant-tight cell at
  first.
- The enclosure, way covers, seals, chip path, sump and drain must still be designed
  for flood: tank space, return path, splash height, and a spindle rotary union
  position for through-spindle coolant.
- Chips must leave the bore stack with MQL. DT9 checks that from part orientation
  at each index angle.

**DT-D6. Our own control stack, LinuxCNC as fallback (decided 2026-10-21).**
- The machine runs on the materia stack: CncKit, MotionKit, the RobotKit runtime,
  and EtherCAT servos.
- Everything that leaves the stack (G-code dialect, I/O map, EtherCAT drive
  configuration) stays LinuxCNC-compatible, so LinuxCNC + linuxcnc-ethercat can run
  the same hardware if our runtime isn't ready for a physical build.
- Syntec is no longer a target.

**DT-D7. Building does not block buying.** The plan doesn't decide whether housings
are first made on a bought machine. The targets above match a Speedio/Robodrill
class machine so the two compare directly.

**DT-D8.** One schema version, no compatibility code for old saved mill recipes
(as elsewhere in materia).

## What exists

Surveyed 2026-10-21 on local main c667adae4.

- **Layouts** (`machinekit/haxe/src/machinekit/milling/`):
  - `MillCapacityLayout`: travel-derived table, saddle, rails, column, head datums.
    Constants: `headHeight` 170, `fixtureHeight` 100, `noseMin` 150.
  - `MillFrameLayout`: casting datums.
  - `MillZAxisLayout`: SFU2005, BK15/BF15, ELM2H-0750LA80E, fixed in the class.
  - `MillXYStageLayout`: Small drives; Compact has none.
- **Assemblies:**
  - `MillFrame`, `MillGuidedXYStage`, `MillZAxis`;
  - `MillSpindleHead`: `Bt30Cartridge` (Ø90, 8,000 rpm class), power drawbar,
    compact release cylinder, HTD5M belt, `Bt30SpindleMotor` or `MillSpindleDrivePart`.
- **Checks:**
  - `MillZAxisIntegrity`, `MillXYStageIntegrity`, `MillSpindleIntegrity`;
  - `MillCapacityStudy.main`: 27 poses, continuous swept envelopes, guide margins,
    head-bolt access, motor extraction, persistence.
- **Sizing:**
  - `MillAxisSizing` / `AXIS_SIZING.md`: Leadshine catalogue, screw critical speed,
    rapid screens;
  - `spindle-drive-study/`: 55 Leadshine motors screened against
    `requirements.json` (2.2 kW / 8,000 rpm).
- **Workholding:**
  - `ZppWorkholding`: AR155-I + TS96-155, or CV15075 + TS52-108;
  - supplier STEPs pinned in `tools/suppliers/zppcnc-reference.json`;
  - `WORKHOLDING.md`: Z-stack audit; 60 mm jaw preset only.
  - Pneumatic actuation is unverified (`tools/suppliers/zppcnc-actuation-review.md`).
- **Project:** `materia.project.json` configurations `small` and `compact-vmc`
  (`MillProject.large`), and the `spindle-drive` study.
- **Elsewhere:**
  - `machinekit.hobbing.RotaryTable` (C-axis package, `PrecisionRotaryAxis`);
  - `PRECISION_ROTARY_PLAN.md` (own direct-drive table, later);
  - `examples/enclosure-kit` (extrusion and panel enclosure, sliding leaf);
  - `examples/machine-tending` (arm tends a bench mill; MT-D2 robot interface signal set);
  - `FEM_PLAN.md` and `fem/` (no assembled-machine stiffness result yet).
- **Not available:**
  - no tool changer;
  - no 4th axis on a mill;
  - ToolpathKit defers 4/5-axis tool orientation (`toolpathkit/docs/PLAN.md`);
  - no indexed rotary in CncKit or the stock cutter.

## Phases

Each phase ends with executable checks in the style of `MillCapacityStudy`. Small
and Compact VMC outputs must not change unless a phase says so.

### DT0 — Requirements and reference part
- `drill-tap/requirements.json`: the targets above, each with its source and status
  (assumed or measured).
- `ReferenceHousing`: a parametric machinable T housing. It is checked against the
  supplier eRob70T exterior for envelope and interfaces, and redesigned for
  machining:
  - bores stepping down front to rear;
  - radial holes only around the stem (DT-D3);
  - standard corner radii.
- The inside is **representative**: a size-14 harmonic stack sized from catalogue
  data and labelled assumptions (owner, 2026-10-21). It is a machining reference,
  not an actuator design; a real actuator gets its own plan.
- Setup plan for Op 1 / Op 2:
  - holding tab;
  - stock;
  - the tool list (roughly: face mill, roughing and finishing end mills, ball,
    chamfer, spot, drills, taps or thread mill, O-ring slot cutter, back-chamfer,
    fine-boring tools, probe).
- The spindle target (12–15k rpm, 3–4 kW continuous, direct drive) lives in
  `drill-tap/requirements.json`. `spindle-drive-study` keeps screening the belt
  head of the Small and Compact configurations; DT4 adds a drill-tap section to it.

**Acceptance:** the housing solid and the setup plan exist; the reachability of
every feature is listed per setup and per index angle.

**Findings (2026-10-21), supplier `eRob70H××T.STEP`.** The file has 22 solids in one
flattened product. The housing is solid 8: 275,750 mm³, bounds 73 × 85 × 85 mm.
Axes in the supplier frame:
- **Drum:** axis z, Ø73. Output flange (solid 10) at z 37.5–47; rear cover (solid 21)
  down to z −52, which gives the 99 mm length.
- **Stem:** axis −y, Ø73 with flat sides at x ±36.5.
  - Link socket face at y −39 (the drawing's 39 ± 0.05).
  - Socket Ø58, 9.5 deep, to y −48.5.
  - Radial holes at y −43: 11 × Ø3.3 counterbored Ø5.8, 3 × Ø3.4 at 45°.

The rear cavity (z −45 to −23, boards and brake) is modelled hollow. Everything from
z −23 to the output is a **filled placeholder** with only the Ø18 through bore. There
is no stator bore, gear register or bearing seat to read, so the internal bores have
to come from an internal stack we choose: size-14 strain-wave gear (ratios 50–120),
frameless torque motor, two encoders, friction brake, driver.

**Status (2026-10-21): reference housing and setup sheet done.**
- `ReferenceHousing.hx` holds the part. Each feature has its entry point, tool
  approach, cutter section, tolerance and source (drawing, STEP, catalogue or
  assumed).
- `drill-tap/requirements.json` holds the targets.
- `haxeon.housing.json` runs `ReferenceHousingChecks`, which prints the setup
  sheet. 150 assertions pass:
  - the envelope matches supplier solid 8, within 0.01 mm;
  - the link pattern is ZeroErr's: 11 counterbored and 3 countersunk;
  - every feature lies in its setup's rotary plane and has a clear tool path;
  - walls are at least 3 mm around bores and pockets, and at least 1.5 mm around
    tapped holes.
- **Part:** 195 cm³, about 527 g in 6061.

The inside sizes:

| Feature | Size | Source |
|---|---|---|
| Gear register | Ø66 H7 × 10 | Assumed. Harmonic Drive's CSF-14-2XH unit is Ø73 overall, so a size-14 gear set with its output bearing fits inside the drum. |
| Gear screws | 12 × M3 on Ø58 | Assumed |
| Stator bore | Ø50 H7 × 36.5 | Assumed |
| Rotor bearing seat | Ø42 K6 (6806) | Standard bearing size |
| Rear cavity | Ø56 × 25 | Assumed |
| Cover screws | 6 × M3 on Ø63.5 | Assumed |
| Stem pocket | Ø32 × 8 | Assumed |
| Cable hole to the rear cavity | Ø10 | Assumed |

The rear cavity is smaller than ZeroErr's (their boards are about Ø68), because
the cover screws need walls.

**Op 1** holds the bar by its ends: chuck on one, tailstock centre on the other,
with Ø30 tabs. It uses three index positions:
- **0°, front:** facing, the drum OD contour and the bore stack. The deepest reach
  is the bearing shoulder at 62.5 mm from the stock face; the Ø42 seat is at 59.5 mm.
- **90°, socket:** the socket face, Ø58 G7 socket, stem pocket, cable hole and stem
  contour.
- **180°, rear:** the rear face, cavity, pilot, cover screws and drum OD contour.

**Op 2** holds the drum on the angle bracket, with A along the stem. It uses 14
index positions: 0, 30, 60, 90, 120, 150, 180, 210, 225, 240, 270, 300, 315 and
330°. These cut the link holes and remove the tabs at 0° and 180°.

**Stock:** 90 × 90 × 155 bar, 1,256 cm³. 84 % of it becomes chips (1,060 cm³). DT9
should price this against a near-net sawn blank or a 3D-printed sand mould.

**Tools:**
- Ø50 face mill;
- Ø16 roughing and finishing end mills with 50 mm reach, which the 45 mm OD
  contours need;
- Ø8 finishing end mill;
- Ø6 ball;
- Ø6 90° spot/chamfer tool;
- Ø2.8 and Ø3.3 drills, and a Ø3.4 drill with a countersink;
- Ø5.8 counterbore;
- M3 form tap;
- four preset fine-boring bars, Ø66, Ø58, Ø50 and Ø42, 65 mm reach (DT9b: a tended cell cannot reset one head
  between bores);
- spindle probe.

That is 15 tools, which fits the 21-tool turret with sister tools.

**DT0 leftovers for later phases:**
- DT6/DT7 check the Op 2 bracket's clearance to the hole tools at 90°.
- DT9 turns the contour and face entries into toolpaths.
- A real actuator would replace the assumed inside sizes.

### DT1 — Refactor: selections become layout inputs
Make these layout inputs, defaulting to today's values:
- `MillZAxisLayout`: screw/nut, supports, motor.
- `MillXYStageLayout` / `MillGuidedXYLayout`: X/Y drive sets (screw, supports, motor,
  coupling or belt).
- `MillCapacityLayout`:
  - head height and nose range derived from the selected spindle package, not constants;
  - fixture stack height as an input;
  - a tool-change height above the working Z.
- `MillSpindleHead`: split into a spindle package interface with today's belt
  package and a direct-drive package (DT4).

**Acceptance:** existing mill, Z, XY, spindle, capacity, workholding and machining
tests pass unchanged; scene and checks outputs for Small and Compact are identical.

**Status (2026-10-21): done, apart from the guided XY drive set.**
- **`MillScrewDrive`** is one HZMotion-supported screw drive: fixed motor mount,
  floating support, servo and coupling. It derives every mounting datum from part
  data instead of literals:
  - screw-end profile and lengths from the mount's end profile;
  - floating bearing centre from the journal and the bearing's ISO 15 width;
  - bolt pattern from the support's base holes;
  - bearing centre and bolt seats from the STEP review data.
  The bolt seats (BK12 24, BF12 31, BK15 and BF15 32) were measured on the pinned
  STEP files and added to `tools/suppliers/hzmotion-cad.json`. Only the coupling is
  stated.
  - Z uses `m80eBk15()`, with the SFU2005 nut as a separate input.
  - The Small mill's supplier Y uses `m60dBk12()`. It replaces the `supplierY` flag
    and its literal datums (83, 41.5, 34, 20, 7, ±23).
- **`MillXYDrive`** is the generic X/Y set: 1605 nut, BK12/BF12, ELM2H-0400,
  coupling.
- **`MillSpindlePackage`** is the spindle interface: seat, diameter, head height,
  maximum rpm, and the assembly it installs.
  - `MillBeltSpindle` is today's belt BT30. Its motor adjustment and drive are
    package fields.
  - `MillFramePreview.concept`, `assemble` and `attachSpindle` take a package; their
    adjustment and drive arguments are gone.
  - The Z head takes the spindle diameter from the package. The old clearance check
    used the legacy ER20 cartridge's diameter.
- **`MillCapacityLayout`** takes options for spindle package, head height, fixture
  height, minimum nose and tool-change height. The tool-change height extends the Z
  rails and stroke above the working range and leaves the gauge range unchanged.
- **Proof of no change:** the assembly recipe and solved poses of Small (bare and with
  its machining setup), Compact VMC (capacity and with its setup), the motor study
  and the belt spindle are byte-identical before and after.
- **Moved to DT3:** a drive set for `MillGuidedXYLayout`. The Compact VMC's guided
  cross-slide has no drives fitted, so an input now would be unused.
- **Still open:** `MillSpindleHead`'s legacy no-drive branch (old motor and mount).
  Removing it is separate cleanup.

### DT2 — Drill-tap configuration and envelope
- `DrillTapLayout` built on `MillCapacityLayout` with the DT targets.
- The `drill-tap` configuration in `materia.project.json`.
- Z stack from real models:
  - AR96-155 (confirm height and holes with ZPP);
  - AR155-I with an 80 mm jaw setup;
  - the 4th axis centre height;
  - the reference block;
  - the longest tool.
- From that, the gauge range, Z rail length, column height and tool-change height.

**Acceptance:**
- the capacity checks (poses, sweeps, guide margins, service access) pass for the
  new configuration;
- every Op 1 / Op 2 feature is reachable with the real tool lengths.

**Status (2026-10-22): done.** `haxeon.drill-tap.json` runs `DrillTapStudy`: 1,475 assertions,
115 tool reaches and 30,984 continuous envelope pairs pass. The `drill-tap` configuration
(`DrillTapScene.scene`) shows the mill with the 4th axis and the Op 1 bar.
- **4th axis:** `MillIndexer` (library) is a bought 180-class NC rotary, its faceplate on joint A, a
  Ø160 4-jaw chuck and a tailstock. `MillIndexerSpec` keeps each value's basis. The Nikken PDFs could
  not be fetched, so centre height (135), face (Ø180), bore (Ø60) and clamp torque (303 N m) come from
  a CNCZ180 used-unit listing, and the outline is assumed until a vendor drawing replaces it.
- **Op 2 holding:** a bracket with the same 90 mm square shank as the bar, gripped in the same jaws,
  with a leg on the front register and a spigot in the output recess. The cobot alternates the two
  operations without a jaw change; DT7 makes the chuck pneumatic. The leg stops at the widest
  link-hole holder plus 2 mm.
- **Tools:** `DrillTapTooling` gives the DT0 list as BT30 assemblies (gauge length, stickout, holder
  nose), all assumed catalogue-class, and the tools that cut each feature kind. The long Ø16 rougher
  (70 mm stickout) is needed for the 62.5 mm bore stack.
- **Z stack, derived in `DrillTapLayout`:**

  | | mm above the table |
  |---|---|
  | A axis | 135 |
  | Swing: Op 1 bar / Op 2 part and bracket / faceplate | 63.6 / 88.5 / 90 |
  | Rotary body top (the stack top) | 235 |
  | Gauge range | 250–630 (380 working) |
  | Cuts need | 251–318 |
  | Tool change above the stroke | 70 (BT30 shank 55 + 10, rounded) |

  The column grows to 1,340 mm and the Z rails to 810 mm. The rotary sits at the table's −X end on
  the +40 mm slot (its motor overhangs the front otherwise); the faceplate is at table X −125.
- **Checks:** the capacity study's checks became `MillCapacityStudy.verify`, which takes what the
  table carries. The tool and holder may enter the work, because their clearance to the
  workholding belongs to the toolpath; `MillSpindleIntegrity` takes the same exemption. Every
  feature and tool is then checked at its index: the gauge it needs lies in the Z range, the cut lies
  in X travel, the holder clears the part above the stickout, and tool and holder clear the body,
  faceplate, chuck, tailstock and Op 2 bracket. The longest tool (fine-boring head, 150 mm) parked
  at the top of the stroke clears the stack while indexing.
- **Conservatism:** the swept-envelope audit takes the full XY travel, so the lowest nose sits above
  the rotary body everywhere, not just over the part. A zone limit could lower it later.
- **Moved on:** the brake air, release and motor ports are optional until DT8 models the services.

### DT3 — Axis drives
- Ground C5 screws, 16–20 mm lead. Add catalogue data: TBI or Chinese ground-screw
  makers, with nut and support patterns.
- Supports: fixed-fixed or BK/BF.
- XY nut and bearing integration (pending in `CAPACITY_STUDY.md`).
- Leadshine EtherCAT servos sized with `MillAxisSizing` for 30 m/min and the new
  moving masses; Z brake and holding.

**Acceptance:** sizing passes torque, inertia, critical speed and buckling; the
complete races are in the scene; drives are serviceable.

**Status (2026-10-22): done.** Sizing first, then DT3b placed every drive in the model.
- **Screw data:** `tools/suppliers/sfs-reference.json` pins the Anaheim Automation L010973 SFS sheet
  (TBI-style flange nuts; ground C5 is an ordering option) by URL and SHA-256. `sfs.py --emit`
  generates `SfsFamilyData` (kgf converted to N), and `tests/test_sfs.py` keeps it current.
- **`DrillTapAxisSizing`** (`haxeon.drill-tap-axis-sizing.json`) reuses `MillAxisSizing`'s torque,
  inertia and RMS model, now parameterised by an `AxisDuty`: 30 m/min, 5 m/s², 6 m/min feed, 500 N
  cut, 100 mm moves. It takes the drill-tap's own moving masses from the mate tree. Every SFS row is
  screened for:
  - critical speed and d·n ≤ 70,000;
  - L10 ≥ 20,000 h at the cycle's cubic-mean load;
  - axial deflection ≤ 0.01 mm under the cut with the nut at the far end (shaft and nut stiffness);
  - a Leadshine servo with 1.25 reserve, its rated speed and an inertia ratio ≤ 10 (braked on Z).
- **Result:**

  | Axis | Moving mass | Screw | Screw rpm | Under the cut | Servo |
  |---|---|---|---|---|---|
  | X | 220 kg | SFS Ø31 × 32 | 938 | 4 µm | ELM2H-0850 |
  | Y | 329 kg | SFS Ø31 × 32 | 938 | 4 µm | ELM2H-1300 |
  | Z | 136 kg | SFS Ø31 × 32 | 938 | 4 µm | ELM2H-0850 with brake |

- **Decision (recommended): counterbalance Z with a pneumatic cylinder.** The direct-drive head and
  turret-height Z carriage weigh 136 kg. Without a counterbalance, Z needs the 2.9 kW
  ELM2M-2900LD180ET-H (10.5 N m RMS); with one, 0.85 kW. The brake still holds the residual and power
  loss.
- **The 16–20 mm lead target becomes 32 mm.** The Ø15 high-lead screws fail stiffness (13 µm under
  500 N); Ø31 × 32 passes everything with the smallest servos.
- **DT3b, the drives in the model:**
  - **`MillZDrive`.** The Z layout and assembly now take any drive behind this interface. The HZMotion
    drive moved behind it unchanged: the Small, Compact VMC, Compact Z and motor-study assemblies are
    byte-identical (recipe and solved poses) before and after.
  - **`MillSupportedScrewDrive`** is the second drive:
    - an `SfsDrawingScrew` with ends machined for Vallder BK25/BF25 (pinned STEP). Its seats were
      audited into `VallderSupportSeats`, which also holds the renamed BK15/BF15 audit;
    - the `SfsNut`;
    - the braked servo on a fabricated `MillZMotorChair` (bar on the pads, stem carrying the BK25,
      shelf and feet above the column top);
    - a coupling sized from the servo's shaft.
    The checks prove the screw shoulder meets the BK25's rear sleeve, the floating journal meets the
    BF25, and shaft and screw grip the coupling without touching.
  - **Z counterbalance:** two Ø50 cylinders (`MillZCounterbalance`, opt-in on the Z layout) hang from
    the drive's fixed mount on the carriage's top corners. They carry 139 kg at under 5 bar (checked).
  - **X (`MillGuidedXDrive`):** BK25/BF25 on the saddle top, the servo off its +X end on a bracket, the
    nut on a bracket under the table deck. The table riser now derives from the servo's whole envelope,
    connectors included (`riserFor`): 120 mm instead of 60, so the column grows to 1,400 mm.
  - **Y (`MillGuidedYDrive`):** the screw runs in a trough down the base casting (a new opt-in
    `MillFrameLayout` feature with full-height material kept beneath it), the servo outside the
    base's front face, the nut under the saddle. The trough's depth and length derive from the screw
    axis (the nut flange plus 10 mm below the saddle) and the nut's travel.
- **Audits:** the capacity audit takes X and Y motion from the mate tree (identical sets for the Compact
  VMC). It leaves out pairs that overlap by design (the Y nut and bracket on the screw and in the
  trough); the drill-tap study checks those, and the table and saddle against every drive part, with
  exact geometry every 20 mm of travel.
- **Results:** the study now passes 2,581 assertions and 31,318 swept pairs. `DrillTapAxisSizing`
  takes the placed bearing spans (X/Y/Z critical speeds 9,393 / 7,793 / 3,994 rpm against 938) and
  the moving masses with the drives (X 259 kg, Y 389 kg, Z 139 kg); the same servos pass.

### DT4 — Direct-drive spindle
- BT30 direct-drive cartridge, 12–15k rpm (Taiwanese/Chinese drill-tap class).
- Coupling.
- Spindle servo 3–5.5 kW.
- Drawbar release arrangement: hollow-shaft motor with rear cylinder, or a cylinder
  in the coupling housing. Decide here.
- Orientation and clamp/release feedback (README ATC permissives).
- Rigid-tap synchronisation as a controller relation on the measured spindle angle,
  reusing the hobber/lathe electronic-gearbox work.

**Acceptance:**
- the head fits Z;
- motor removal and release service paths are clear;
- the payload passes `MillSpindleIntegrity`;
- the spindle-drive screen passes with a named motor/drive pair.

**Status (2026-10-22): done, apart from a named motor/drive pair.**
- **Decision: hollow-shaft motor with a rear release cylinder.** It keeps a rotary-union position on top
  for through-spindle coolant (DT-D5), and the coupling needs no ring piston around it. A cylinder in
  the coupling housing would need a standard motor but give up through-spindle coolant.
- **`MillDirectSpindle`** is the second `MillSpindlePackage`. It reuses the BT30 cartridge envelope
  and drawbar internals.
  - `MillSpindleServo`: an assumed catalogue-class hollow-shaft spindle servo, 3.7 kW S1 from 1,500 to
    12,000 rpm (constant power above base speed), 180 mm flange, Ø14 bore, 2²⁰-count encoder.
  - `MillDirectSpindleHead`: adapter on the cartridge, a disc coupling on the rotor (one joint for
    spindle and motor, so the encoder reads the spindle), the long drawbar through the motor, the
    release cylinder and piston on its rear, and the reserved union envelope.
- `MillSpindleHead` and the new head share `MillSpindlePayload` for member placement.
  `MillSpindleIntegrity.checkMotorRemoval` takes the package's `motorRemoval()` list (the belt list is
  unchanged), and two threaded joints (adapter and motor bolts) join its engagement list.
- **Checks (in `DrillTapStudy`):** 12,000 rpm; 3 kW from base speed to 12,000 rpm; release force at
  6 bar with the 0.8 allowance; release stroke = rod gap + drawbar travel, confirmed on the joints;
  encoder resolution; the cylinder and union lift 100 mm clear at the top stop; the full capacity audit
  (payload, Z stroke, motor withdrawal) with the direct head.
- **Open:** no supplier is named for the motor and drive (DT11). The spindle-drive study still screens
  the belt head only.
- **Rigid tapping waits on the same named pair.** The relation is an electronic gear (`ElectronicGear`, as the
  hobber's): the spindle in position mode follows Z's measured position at 2π per pitch while Z feeds in and out,
  so depth comes from the path and every turn is locked to it. `GearBinding` builds the follower from its drive
  record (amplifier position loop and encoder), and the spindle has none yet: its assumed winding cannot reach
  12,000 rpm on any bus without field weakening, which the drive model does not represent. Until then the program
  taps with a reversed spindle at pitch × rpm (`CamJob.tap`), which a real control must not run unsynchronised.

### DT5 — Tool changer
- Decide DT-D4.
- Magazine model with real pockets, a tool table for the DT0 tool list, and
  exchange kinematics.
- Sequence and interlocks: zero speed, orientation, exchange position, clamp
  feedback, air, guards.
- Tool-to-fixture and tool-to-magazine clearance for every tool.

**Acceptance:** a full tool change runs in the editor; interlocks reject each unsafe
state; tool-change time is reported.

**Status (2026-10-22): done for the model; the swing cam and the actuators are open.**
- **`MillToolTurret`** (library) is a 21-pocket BT30 disc on a carrier that swings about a vertical
  pivot on a bracket beyond the column side. Swung in, pocket 0 meets the spindle at the V-flange
  plane at the top of the working stroke. Parked, the disc and its tools hang in front of the column,
  clear of the head's whole Z path. Joints: `swing` (0 parked) and `index`.
- **Geometry is derived, not tuned:**
  - The disc centre sits a quarter turn from the pivot-to-spindle line, so the arriving pocket moves
    along its own mouth.
  - Each mouth is the Ø46 V-flange swept along its real path relative to the disc (1° steps, 0.5 mm
    running clearance).
  - The pitch radius (270 mm) keeps the neighbouring pockets' BT30 shanks clear of the cartridge's
    Ø125 nose flange at the exchange.
- **`DrillTapAtc`** is the exchange sequence: stop and orient, swing in, release, pull off, index,
  lower, clamp, swing out. Each step lists its interlocks: door, zero speed, orientation, air
  ≥ 5 bar, Z at target, home pocket empty or occupied, next tool present, swung in, indexed,
  released or clamped with the tool present, parked.
- **`DrillTapAtcChecks`** (`haxeon.drill-tap-atc.json`): 166 assertions.
  - Pocket 0 meets the spindle gauge line.
  - The swing clears the head and its tool at every 7.5°.
  - The index clears the pulled-off head through a full turn.
  - The parked turret and tools clear the head every 20 mm of Z.
  - Neighbouring tools clear each other, and the longest tool hangs clear of the 4th-axis stack.
  - All 48 interlock conditions reject their unsafe states.
  - Two changes run on the assembly's joints, each clamping its tool from its own pocket.
- **Time** (assumed actuator figures, 30 m/min and 5 m/s² on Z): 1.6 s tool to tool to the next
  pocket, 2.1 s for half a turn; 2.5–3.0 s including the spindle stop and orientation.
- **Tools** park in pockets 1–13 as `DrillTapToolPart` envelopes. Pocket 0 is the spindle tool's
  home; the spindle still carries the reference end mill until DT9 gives tools independent
  ownership, as the sheet router does.
- **Open:**
  - the Z-driven swing cam (a production turret's) — the model sequences the swing as its own joint;
  - swing, index and drawbar actuators, their sensors and their real times;
  - an editor run of the sequence through the RobotKit runtime (DT9 and DT12 need it).

### DT6 — 4th axis
- Bought rotary and tailstock from supplier STEP.
- A-axis joint with brake and air union.
- Mounting on the table; a TS96 round plate or L-plate on the faceplate.
- Kept separate from `RotaryTable`. Shared code is generalised to
  `machinekit.rotary` only if the precision-rotary plan adopts it.

**Acceptance:** Op 1 reach at every index angle, with swept clearance against
head, door and table travel.

**Status (2026-10-22): done for the modelled scope.** `MillIndexer` carries the faceplate on joint A
with brake air, release and released-signal ports, and the chuck's air goes through the rotary's union
(clamp, release, seat sense and blow-off channels). DT2's reach checks cover Op 1 and Op 2 at every
index, with tool and holder clear of body, faceplate, chuck, jaws, tailstock and bracket; indexing
clears the longest tool parked at the top of the stroke. Door clearance waits for DT8; the drive and
encoder records wait for the DT8 electrical model.

### DT7 — Workholding and table layout
- AR96 pneumatic plates.
- AR155 jaw setup for the block.
- The Op 1 bar holding: rotary chuck on one bar end, tailstock centre in the other.
- The Op 2 fixture: an angle bracket on the faceplate with a spigot into the front
  register and a draw bolt through the drum, stem along A. Check the clearance to
  the hole tools at 90°, and add a bell centre on the socket if needed.
- Seat-sensing and blow-off ports.
- Table layout: the 4th axis carries both operations. A vise station stays as an
  option for other parts.
- Send the ZPP questions:
  - fail-safe on air loss;
  - AP96 studs;
  - sensing ports;
  - AR96 height and holes;
  - jaw lead time.

**Acceptance:** the WORKHOLDING-style Z-stack audit passes for both setups; the
Op 2 fixture locates on the Op 1 register.

**Status (2026-10-22): done for the modelled scope.**
- **Chuck:** a pneumatic Ø160 4-jaw (stroke 3 mm per jaw, 18 kN at 6 bar, assumed). Its four jaws
  are separate members on prismatic joints, coupled to `chuck-jaw0`, with clamped and released
  switches.
- **Op 2 bracket:** its 90 mm square shank sits in the same jaws as the bar, so the cobot alternates
  Op 1 and Op 2 without a jaw change. Checks:
  - the spigot centres in the output recess (0.2 mm radial);
  - the leg seats on the front face without cutting into the part;
  - an M12 draw bolt passes the Ø38 bearing-shoulder bore to a Ø50 washer on the rear-cavity ceiling,
    which is the shoulder bore's own end.
- **Clearance to the hole tools at 90°:** the leg stops 2 mm beyond the widest link-hole holder, and the
  reach checks prove it.
- **Seat sensing and blow-off:** air channels on the chuck through the union. The bracket's own seat
  check is still a port to add when it becomes a component.
- **Open:** the ZPP questions are for the owner to send. The vise station stays an option, and its
  Z stack (AR155 seat 176 + 60 mm stock) sits well inside the gauge range.

### DT8 — Enclosure and services
- Decide DT-D5.
- Enclosure: extend enclosure-kit or a machine-specific sheet-metal design.
- Automatic door.
- Telescopic way covers with compressed and extended envelopes.
- Chip path and auger.
- Coolant or MQL.
- Central lubrication.
- Cabinet, door locking, safety relay.
- The MT-D2 robot interface signal set.

**Acceptance:**
- covers clear at every travel extreme;
- the door opening meets the cobot's loading envelope;
- service access checks pass.

**Status (2026-10-22): shell, doors and services sized; the electrical model open.**
- **`DrillTapEnclosure`** (`haxeon.drill-tap-enclosure.json`) fits the shared front-loading shell
  (`EnclosureLayout` / `GeneratedEnclosure`, as the hobber uses) to the drill-tap's swept bounds.
  - It samples X/Y/Z at their ends (Z including the tool-change stroke) and the turret swing in 10°
    steps, 80 samples.
  - Members turning with A are bounded about the A axis; the turret disc and tools are bounded about
    the index axis.
  - The loading box is the chuck, jaws and bar at the front stop with an 80 mm gripper reservation
    and a 150 mm lift.
- **Result:** 2,023 × 1,862 × 1,837 mm (W × D × H above the base top), opposed leaves with a 530 mm
  opening. Checks: the shell clears the swept machine by 75 mm, the door admits the loading envelope,
  and the roof clears the lift.
- **Flood readiness (DT-D5):** the panels are assessed for wet machining. The 78 issues are the
  shared shell's open evidence — construction heat, fire and coolant records, sealed seams, the
  window assembly, a floor-to-trough drain and mist extraction — the same list as the hobber's.
- **Services, `DrillTapServices`** (`haxeon.drill-tap-services.json`), sized from the built machine:
  - **Way covers.** The guarded rails and the saddle, table and Z carriage are posed at every travel end.
    Each cover is a telescopic steel cover where one folds into its gap (`TelescopicCover`), else a
    bellows (`BellowsCover`); the report says what steel would need. Y front 70–370 mm and Y rear
    74–374 mm take bellows (steel would need about 75 mm more base), above Z 95–545 mm a bellows, below Z
    575–1,025 mm two steel sections. The X table already spans its saddle; 210 mm plates under its ends
    cover the 185 mm it can uncover. The frame leaves room for them: `MillCapacityLayout` takes the base
    kept clear in front of the saddle (`yFrontReserve`) and the column kept above the Z carriage
    (`zTopGap`), both derived from the bellows for the drill-tap's strokes.
  - **Lubrication:** 15 metered points (12 rail blocks, 3 ball nuts), 3 cm³/h, 0.24 L a two-shift week
    (assumed shot and interval).
  - **Chips:** 15.9 L loose per housing (assumed bulk 15), 509 L in a full shift of 32; the auger carries
    3 L/min at the roughing peak into a 600 L skip emptied each shift.
  - **Cabinet:** the model's 4 servo drives and chuck reeds, the devices DT8 adds (door, presence,
    scanner, air, lube, auger, beacon, E-stop, safety relay) and the MT-D2 set (7 robot requests,
    9 mill states) give 19 inputs and 16 outputs, sized 24/20 with 25 % spare in an 800 × 300 × 1,200
    cabinet.
- **Open:** chuck and turret valves; the door actuator; covers as moving parts in the model; MQL; door
  motion in the editor.
- **Drive records (2026-10-22):** the X, Y and Z servos are recorded on their screw joints (`addMotor`), each read by its
  own encoder (a servo is now an `EncoderPart`; its built-in encoder is taken as incremental), on Leadshine EL7-EC1500N
  EtherCAT amplifiers in a `MillDriveCabinet` on the floor beside the shell (the enclosure study checks it stands clear).
  - **Windings from Leadshine's product pages**, which state what the datasheet PDF does not: ELM2H-0850LD130E/F-HD
    0.84 N m/A, 64 V/krpm, 1.1 Ω line, 5.2 mH; ELM2H-1300LD130F-HD 0.88 N m/A, 62.5 V/krpm, 0.56 Ω, 3.4 mH
    (`LeadshineServo.WINDINGS`). Back EMF is read as line-to-line RMS (the pages do not say) and mechanical
    efficiency is assumed 0.95. Other Leadshine motors keep no winding.
  - **Amplifier from Leadshine's EL7 catalogue:** EL7-EC1500N, 200–240 VAC, 9.5 A rated, 31.1 A peak, 80 × 175 ×
    179 mm. The EC1000N's 18.7 A peak is below the 850 W motors' 19.5 A, so all three axes take the 1500. The current
    limit is what each motor's peak torque takes (19.3 A and 28.6 A).
  - **Bus:** 230 V three-phase rectified (325 V), the line the 220 V-class drives take: from a 400/230 V transformer
    in the cabinet on a 400 V shop supply (assumed). One rectifier stands for the drives' own input stages.
- **Still open:**
  - the spindle's record. Its assumed winding cannot run 12,000 rpm on any bus without field weakening, which the drive
    model does not represent; it waits for DT11's named motor and drive;
  - the Z brake binding. Leadshine publishes no brake torque or timing for the E variant;
  - the A axis (a bought rotary, drive torque unpublished) and the turret's index drive.

### DT9 — Indexed 3+1 CAM and cutting
- A rotary axis in `MachineBinding`, CncKit (A word, rotated work offsets) and the
  stock cutter.
- An indexed `MillingJob` over setups and index angles.
- The housing program for Op 1 / Op 2.
- Real-time cut in the editor, with a virtual inspection of the bores (diameter,
  coaxiality) against the drawing.

**Acceptance:**
- the housing machines from the block in the editor;
- the cycle time is reported against the 20–40 min target.

**Status (2026-10-22): DT9a process plan, DT9b programs, headless cut and bore inspection done; motion
timing and the editor run open.**
- **`DrillTapProcessPlan`** (`haxeon.drill-tap-process-plan.json`) turns every feature and tool (DT2's map)
  into operations by setup, index and tool. It takes the faster order per setup; both operations come
  out tool first, indexing between holes with one tool. Times come from:
  - CAD removal volumes, with stock = finished + Op 1 + Op 2 checked;
  - the spindle's continuous power (270 cm³/min power-limited), capped at an assumed BT30 rigidity
    of 200 cm³/min until the FEM;
  - assumed 6061/carbide finishing, boring, drilling and rigid-tapping feeds;
  - DT5's tool-change sequence (3.5 s chip to chip) and the 4th axis's speed with its brake;
  - a 15 s probe per setup and a 45 s cobot transfer per part.
- **Result: 14.8 min per housing** (Op 1 11.4 min with 11 tool changes, Op 2 2.7 min with 5), under
  the 20–40 min target: about 64 a day on two shifts against the ~9 a day the volume needs.
- **Programs, `DrillTapHousingProgram`** (`haxeon.drill-tap-housing-program.json`): one per operation,
  in the plan's order, G54 for Op 1 and G55 for Op 2, each with its origin on A at the setup's
  centre, so every index is cut in the same offset with the part turned under it (`G0 A…`).
  - The outside, bores and pockets come from the part's own sections (`CamWaterline`): the Ø50 face
    mill faces, the Ø16 rougher clears with 0.3 mm allowance, the Ø16 finisher climbs every wall it
    reaches and leaves 0.1 mm in the precision bores. The workholding (chuck, jaws, tailstock, Op 2
    bracket, the bar ends) is kept out of by cutter and holder and never finished. Holes, taps and
    bores are cycles at their feature points.
  - Op 1: 2,211 cutting moves over 41.8 m; Op 2: 401 over 11.8 m. Both read back from their G-code
    unchanged, lower onto the machine's axes inside travel, and every hole tip, driven through the
    machine model (X, Y, Z at the program's machine coordinates, A at its index), lands on its
    feature: 98 tips.
- **Cut, `DrillTapHousingCut`** (`haxeon.drill-tap-housing-cut.json`): both programs on one 0.25 mm
  tri-dexel bar in the part frame, each index's moves turned into it; between the operations the bar
  ends part off 3 mm from the chuck face and leave.
  - No rapid touches stock and no holder or shank meets it.
  - Op 1 removes 648 cm³, the parting 373 cm³, Op 2 37 cm³ (tabs and link holes).
  - Against the drawing: deepest gouge 0.018 mm (tessellation), 2.1 cm³ left. DT9c measured what
    that was and finished it (below).
  - **Bores from the stock's rays:** Ø66, Ø58, Ø50 and Ø42 on size at three depths each; stator
    bore and bearing seat coaxial to datum A within Ø0 µm (the program's own geometry; the DT10
    budget covers the machine).
- **What DT9b changed elsewhere:**
  - CncKit: the A word indexes a configured rotary joint.
  - CamKit: `CamWaterline`, and CamJob's `index`, `tap`, `bore` and `waterline`.
  - StockKit: framed moves (C ABI 6), three-axis motion turned into the stock.
  - CadKit: planar offsets that keep their winding, fuse what they grow together, handle arcs
    about −Z and survive MakeOffset failures.
  - haxeon: guarded catch-all cases in switch expressions.
- **Tooling:**
  - T03 moves to an 85 mm shrink holder (140 mm) to finish the bearing shoulder 60 mm down.
  - The one boring head becomes four preset bars (T12 Ø66, T14 Ø58, T15 Ø50, T16 Ø42): a tended
    cell cannot reset a head between bores.
  - The M3 holes carry a Ø3.2 × 90° chamfer.
  - The tabs end 3 mm short of the chuck face, the parting clearance (`ReferenceHousing.PARTING`).
- **Open:**
  - motion timing of the programs through the machine's drives (the app's CNC player);
  - the run in the editor: `DrillTapScene` shares identical parts' definitions
    (`AssemblyPreview.scene`) and stays under the scene file's 2 MB cap; the app test
    (`ProjectSourceTests`, `drill-tap`) is written and waits for a machine with the memory to run it;
  - parting the tabs while the cobot holds the part (DT12).

#### DT9c — Finishing to the drawing

The 2.1 cm³ was not thin. Measured as the distance from each leftover node to the part (the least of
its distances along X, Y and Z, a bound from above), Op 2 left up to **3.9 mm**, from four causes:

| Where | Depth | Cause | Fix |
|---|---|---|---|
| Drum–stem crease | 3.9 mm, within 7 mm of it | The two Ø73 cylinders meet in a sharp concave crease; the Ø16 finisher's radius stays in it | ISO 13715 internal edge state +3 on the drawing, finished by a Ø6 ball |
| Socket wall at the link holes | 1.2 mm | Holes drawn with flat bottoms: the drills' points stopped the full diameter 0.5 mm short of the socket | Holes drawn as drilled |
| Drum round the tabs | 0.7 mm | Op 2 cleared the tab cylinders only, not the corners Op 1's finisher left round them | Op 2's tab stock carries those corners; a ball finishes the blend |
| Stem above the drum, drum above the tabs | 0.33 mm | The finisher steps 20 mm; where the drum or a tab pushes a lap off, the roughing allowance stays on the wall above | One rest lap per wall |

- **Holes drawn as drilled** (`ReferenceHousing`): full diameter to the stated depth, then a 118° point.
  Through holes run their full diameter 1 mm past the socket wall at the hole's edge. A drill goes to
  its section's point, checked against its own point angle. A countersink drill goes where its sink
  meets the drawn one, checked to take the full diameter as deep; T09's sink moves to 7 mm from the
  tip so it can.
- **Junction edge state:** `junction-blend`, internal edge +3 (`ReferenceHousing.JUNCTION_BLEND`). OCCT
  cannot fillet two equal cylinders that turn tangent where they meet, and a sharp internal crease
  cannot be cut; the drawing allows the blend a Ø6 ball leaves.
- **CamKit `CamSurface`:** a drop-cutter over the part's mesh for a ball (facet, edge and vertex
  contact) and a flat end mill (the highest point under its bottom). Guides drawn in XY are sampled,
  halved where the surface stands more than 2 µm above the straight move, split where they fall off
  the surface, and simplified by Douglas–Peucker. Each path starts at its shallower end and comes down
  above the stock as it lies along the tool there (`CamJob.projection`).
- **Passes** (`DrillTapGuides`, shared by the program and the plan's times):
  - Ø6 ball, 50 mm neck (T05): at Op 1's socket index, loops round the stem across the finisher's
    band over the drum; at Op 2's tab indices, lines along the drum over the tab and its corners.
    Scallop 0.01 mm.
  - Ø16 finisher: one rest lap round each contoured wall (drum front and rear, stem). Its bottom rests
    on what stands below the wall, and its side takes the allowance left above.
- **Result** (`DrillTapHousingCut`): Op 2 leaves 0.13 cm³. Outside 3.25 mm of the crease (the edge
  state and one ray spacing) nothing stands more than **0.022 mm** proud; the cut asserts ±0.1 there
  and at most 0.2 cm³. No rapid or holder contacts. Bores unchanged.
- **Cost: the cycle goes from 14.8 to 19.4 min** (Op 1 13.0, Op 2 5.7): about 4 min of ball work, the
  rest laps, and deeper drilling. That is still 49 a day on two shifts.

### DT10 — Structure, thermal and error budget
- FEM (per `FEM_PLAN.md`) with the new head, spindle and table loads:
  tool-to-work static compliance, modes, the effect of the column height.
- Thermal growth of the spindle and screws.
- An error budget for the bore coaxiality and positioning targets.

**Acceptance:** the budget meets the bore targets, or names what limits them.

**Status (2026-10-22): analytical budget done; FEM and measured thermal map open.**
`DrillTapErrorBudget` (`haxeon.drill-tap-error-budget.json`) takes travels, screw stiffness, feature
radii and the bore depth from the model, and labels everything else (JIS C5 lead variation,
runout, squareness and straightness targets, indexing 20″/4″).

| Target | RSS | Worst case | Verdict |
|---|---|---|---|
| Positioning X / Y / Z, ±5 µm | 4.8 / 3.6 / 5.4 µm | 5.7 / 4.5 / 6.3 µm | X statistical, Y met, **Z limited by screw growth (1 K over 450 mm = 5.3 µm)** |
| Repeatability, ±3 µm | 1.5 µm | 2.1 µm | met |
| Bore coaxiality, Ø0.01 over the 60 mm stack | 4.1 µm | 7.3 µm | met (one clamping, one index) |
| Socket floor, ±0.05 | 10.1 µm | 13.8 µm | met |
| Socket squareness to A, 0.02 | 6.1 µm | 8.7 µm | met |

**Findings:**
- Positioning is thermally limited, not geometrically. Without a thermal model, X sits at the limit
  and Z exceeds it. Options are a screw thermal model with a temperature sensor per axis, hollow
  cooled screws, or linear scales on Z.
- The C5 lead variation (8 µm per turn) is removable only with a pitch table at ≤ 4 mm spacing
  (lead/8). Our controller must support that density, or the screws must be C3.
- The bore targets hold because the stack is cut at one index in one clamping (DT-D3).

**Open:**
- FEM tool-to-work compliance and modes with the new head, turret and table loads;
- the spindle's own thermal growth (Z only; the tool setter and probing cover it until measured);
- the DT3b bearing stiffness.

### DT11 — BOM, sourcing and build gate
- Decide DT-D6.
- Parts list with Chinese/Taiwanese options and quotes for: spindle and servo, ATC,
  screws and guides, servos, 4th axis, control, probe and setter, coolant/lube/covers,
  chiller, electrics and safety.
- Compare total cost and time against buying a machine (DT-D7).

**Acceptance:** a written build or buy decision with costed BOM.

**Status (2026-10-22): the parts list from the model is done; quotes and the decision are open.**
- DT-D6 is decided (own stack, LinuxCNC fallback).
- **`DrillTapBom`** (`haxeon.drill-tap-bom.json`) takes the drill-tap model's bill of materials and
  classes every line by how it is sourced. An unknown type stops the list. Result: 74 lines.

  | Sourcing | Lines | Parts |
  |---|---|---|
  | Bought, supplier data pinned (HIWIN, HZMotion, Leadshine, ZPP, SFU) | 10 | 24 |
  | Bought, catalogue-class: name a supplier and quote | 35 | 41 |
  | Standard hardware | 11 | 356 |
  | Made to drawing (castings, inserts, saddle, table, head, carriage, brackets) | 17 | 34 |
  | Workpiece stock | 1 | 1 |

  The catalogue-class lines are the spindle servo, BT30 cartridge and drawbar parts, the turret, the
  rotary with chuck and tailstock, the BT30 tool assemblies and the feet.
- The DT3 selections (SFS 31×32 ×3, BK25/BF25, three Leadshine servos, the Z counterbalance) join the
  list as selections until DT3b places them.
- **`parts-list.json`** also lists what still needs a quote: spindle servo and drive, cartridge,
  turret, rotary, ground screws, probe and setter, MQL, covers, enclosure, EtherCAT drives and the
  cabinet.
- **Open:** the quotes themselves and the build-or-buy comparison (DT-D7). Both are the owner's to
  run with suppliers.

### DT12 — Tending cell
Bring the drill-tap configuration into `machine-tending`: the cobot loads blocks
into Op 1, moves parts to Op 2, and unloads finished housings through the door,
using the MT-D2 handshake.

**Acceptance:** an unattended multi-part cycle runs in the editor.

**Plan (2026-10-22).** The tending cell (`machine-tending`, MT0–MT14) is built around the enclosed bench mill and its
vise. Its mechanisms carry over: two controllers, the MT-D2 handshake, signals as wires, pneumatic cylinders as
actuators, grip and clamp by contact, blanks as free bodies with their own stock, and planned collision checking. The
drill-tap differs in what holds the part, so DT12 starts with three decisions.

- **DT12-D1. Op 2 clamps itself.** The M12 draw bolt through the drum (DT7) is tightened from inside the rear cavity,
  which a cobot cannot do. Recommended: a pneumatic expanding draw collet in the bracket's shank, fed through the
  chuck's union, that enters the Ø38 bearing-shoulder bore, expands under the rear-cavity ceiling and pulls the drum
  onto the leg. Its clamped and released states are switches, like the chuck's. To check: the force against the
  cutting loads, and the collet's reach through the bore.
- **DT12-D2. The tailstock quill is pneumatic,** with an advanced switch, so the mill clamps the bar without an
  operator. Its thrust against the chuck's jaw grip is checked.
- **DT12-D3. Batches, not alternation.** The chuck holds the bar or the Op 2 bracket. Recommended: run Op 1 on a tray of
  bars, then swap to the bracket once and run Op 2 on the tray, so the bracket is swapped once per batch rather than
  once per part. The bracket parks in a tray slot. Parting: at the end of Op 1 the cobot grips the housing's drum and
  holds it while the mill parts off the bar ends; the ends drop down the chip chute.

Steps:
1. **DT12.1 Cell model:** the drill-tap configuration in the tending cell's frame (riser, table, trays), the arm's
   reach to the chuck at A = 0 through the door, and the door sweep. The bar tray, the bracket slot and the
   finished-part tray come from the MT trays.
2. **DT12.2 Actuated workholding:** the pneumatic tailstock and the Op 2 draw collet (D1, D2) as cylinders on valves,
   with their switches and the chuck's, wired to the mill controller's outputs and inputs.
3. **DT12.3 Handshake:** the MT-D2 signal set extended with the tailstock, the collet and the operation select. The
   programs' load position is the A = 0 chuck face nearest the door (`G53`, derived).
4. **DT12.4 Grasps:** the bar's opposite faces, the housing's drum (for parting and unloading) and the bracket's shank,
   from the parts' planar and cylindrical faces (MT-D6).
5. **DT12.5 Op 1 batch:** load, clamp, Op 1, grip, part off, unload, repeated over the bar tray, unattended in the
   editor.
6. **DT12.6 Op 2 batch:** the bracket swap, then the housings from the tray through Op 2 and out to the finished tray.
7. **DT12.7 Cycle and stops:** the measured cell cycle against the process plan's 19.4 min plus transfers, and every
   interlock refusing an unsafe request (door, clamp, robot clear).

DT12 builds on the tending cell as it stands on main. Its reach certificate is stale there (main-repair owns it), so
DT12.1 starts after this branch lands and main's tending suite is green.

## Order

```
DT0 → DT1 → DT2 → DT3 ┐
                  DT4 ┼→ DT5 → DT8 → DT10 → DT11
                  DT6 ┤
                  DT7 ┘
DT9 needs DT2, DT6 and DT7.
DT12 needs DT5, DT7, DT8 and DT9.
```

DT1 is pure refactoring and can start immediately. DT3, DT4, DT6 and DT7 are
independent once DT2 fixes the envelope.

## Open questions for the owner

None at the moment. The housing changes and the representative inside were
approved on 2026-10-21.
