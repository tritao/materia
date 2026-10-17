# CNC cabinet assembly concept

**Current scope:** [SCOPE.md](SCOPE.md) defines fidelity, remaining work and
completion criteria. It supersedes the full-cell physical-fastening gates below.

The current implementation uses one canonical `KinematicCell` scene for tools,
modules, screws, harnesses and enclosure panels. Cabinet fastening uses the shared
`ScrewdrivingRunner` and `PlanningScrewdriver`: qualified pickup attaches the screw
to the bit; the shared torque/angle process advances it; accepted release retains
it on its named support. The cabinet's separate MuJoCo contact owner is retired.

Planning uses one enclosing box or convex per part and capsules per harness
segment. A blocked proxy triggers local refinement to the authored CAD solids.
Bores, sockets and mating faces use exact solids explicitly; their named contact
rules do not change the 1 mm clearance for unrelated pairs. Robot casings use their
existing envelope geometry, while the normal Inspector/physics export remains the
default. Pose estimates, presence inputs and electrical measurements in the
reference tests are synthetic inputs, not hardware qualification.

The continuous run starts at the declared seated-controller/support boundary;
eight recipe prerequisites are prepared inputs, with seating qualified separately.
`CabinetClosureExecution` coordinates every later operation: module assembly, harness installation,
populated backplate transfer, cover closure and electrical process acceptance.
Its unit record contains recipe status, numerical process results and retained
attachments. `cabinet-full-sequence` checks all 36 operations and twenty fastenings,
including a failed final continuity test and a fresh accepted retry on the same
closed product. The timing gates in SCOPE.md still have to pass before this work
is marked complete. Supplier parts, actual electrical limits, hardware transfer
and reliability remain open inputs.

Run the continuous gate from the repository root:

```sh
./haxeon/scripts/haxeon workspace test --workspace materia.workspace.json \
  --only cabinet-full-sequence --no-test-cache
```

## Current validation (2026-10-17)

Migration `7410bfa89` passes all 29 selected cabinet/shared workspace entries.
The separate post-commit continuous run passes every functional assertion: twenty
fastenings, eight harnesses, two panel transfers, and final electrical refusal
followed by a fresh accepted retry. It starts with eight declared prerequisites
and executes the other 28 recipe operations in the same scene.

**Runtime gates remain open.** Test-process wall time is 169.95 s against the
60 s whole-cabinet budget; the modeled production clock is 888.69 s. Several
normal planning tests exceed approximately 10 s, with the lifter test at 32.71 s.
The full-run CPU sample attributes 61.5% to CollisionKit and 10.4% to HashLink;
this is CPU attribution, not a division of wall time. No CollisionKit or engine
optimization follows this profile in this checkpoint.

Times below include scene preparation and checks, exclude compiler/native build
time, and have approximately 0.1 s process-sampling resolution. The matrix took
780 s including compilation; the separate full run took 195 s including its
23 s compilation. The short KinematicCell test finished between process samples
and passed in the workspace runner (under one second).

| Workspace entry | Wall runtime |
|---|---:|
| `cabinet-assembly` | 4.93 s |
| `cabinet-backplate-endpoints` | 8.31 s |
| `cabinet-backplate-guards` | 8.56 s |
| `cabinet-backplate-layout` | 5.22 s |
| `cabinet-backplate-perception` | 11.19 s |
| `cabinet-backplate-scene` | 6.23 s |
| `cabinet-closure-design` | 1.14 s |
| `cabinet-closure-preflight` | 10.78 s |
| `cabinet-closure-scene` | 10.24 s |
| `cabinet-continuous` | 8.00 s |
| `cabinet-continuous-fault` | 7.90 s |
| `cabinet-controller-sequence` | 10.04 s |
| `cabinet-fastening-phases` | 22.62 s |
| `cabinet-fixture-follow` | 22.39 s |
| `cabinet-harness-execution` | 13.61 s |
| `cabinet-harness-plans` | 1.63 s |
| `cabinet-lifter` | 32.71 s |
| `cabinet-planning` | 10.20 s |
| `cabinet-process` | 0.12 s |
| `cabinet-process-execution` | 11.51 s |
| `cabinet-screw-tool` | 11.06 s |
| `cabinet-terminal-presentation` | 21.15 s |
| `cabinet-tool-exchange` | 7.77 s |
| `cadbridge-collision` | 10.13 s |
| `machinekit-screwdriving` | 5.66 s |
| `motionkit-planner` | 0.24 s |
| `processkit-planning-screw` | 0.24 s |
| `processkit-screw-stop` | 0.21 s |
| `robotkit-kinematic-cell` | <1 s |
| `cabinet-full-sequence` (separate post-commit run) | 169.95 s |

Planning profiles no longer carry the `mujoco` test tag. The retired
`cabinet-screwdriving` full-cell physics entry is removed from the default
workspace; its source remains historical. `cabinet-placement` retains its
physics tag and separate qualification. The post-merge native MuJoCo suite
passed 16/16 in 92.38 s; the retained placement campaign passed its 16 cases
(11 accepted, 5 refused) in 1602 s before this migration. They were not repeated
as planning gates. The vendor pin remains `b8f6aa6db35cc29358c801a9a17c3053bc970e63`.

The selected post-merge application regressions pass after targeted fixture
corrections in `152025247`. Robot-screwdriver examples explicitly author a
9.9 Nm simulation reference; old feeder/blow-feed assertions still compared it
to the 16.5 Nm catalog value. Results now match each named authored program and
its source. The numerical-profile fixture now declares both staged screw bodies
as dynamic. The unchanged registration case was not repeated after these
corrections; feeder, blow-feed and the numerical profile were rerun as actual
workspace tests. These tests do not qualify supplier joint values.

| Application workspace entry / selected source case | Wall runtime |
|---|---:|
| `app-regression` (`tests.AppTests`) | 43.61 s |
| `app-screwdriver-bench` (396 checks, both backends) | 2.68 s |
| `assembly-fastening` | 13.21 s |
| `simulation-profile` (corrected fixture, final rerun) | 36.34 s |
| `screwdriver-registration` (both backends) | 1706.8 s |
| `screwdriver-feeder` (normal/jam, both backends) | 1377.1 s |
| `screwdriver-blow-feed` (six cases per backend) | 2045.6 s |

The long project-source runs are shared screwdriver physics regressions,
separate from cabinet planning budgets. A brief sample of the slow deterministic
registration run placed its active CPU time in the existing test backend's
contact step; that backend was not changed. Force-search and drive-one
expectations were updated consistently with the same authored reference; their
full physical campaigns were not part of this selected sweep.

## Historical development checkpoints

The following notes retain earlier results and design investigations. SCOPE.md
and the current implementation above supersede their physical-fastening gates,
multiple-scene descriptions and historical runtimes.

`CabinetClosureExecution` now coordinates the existing module, harness, panel
transfer and process stages in one scene. It requires explicit pose, kit, pickup
and measurement inputs, refuses premature closure before requesting measurements,
and exposes one serializable unit record with recipe status, numerical process
results and final attachments. The reference inputs are illustrative. The normal
`cabinet-closure-preflight` workspace test covers the premature-closure boundary;
full continuous execution and the new runtime budgets remain qualification gates.

This example starts an end-to-end assembly workflow for a three-axis CNC
controller cabinet. It provides CAD geometry, a BOM, a connection map, a
validated operation graph, and an Inspector walkthrough. A separate placement
cell runs the first controller-module operation with a simulated robot and
contact gripper. A continuous planning scene now transfers the actual tools,
places the remaining five modules and fastens all twelve module screws through
the shared process runner. Explicit calibrated pose inputs now feed module
placement. A timed operator process installs and connects the harnesses in the
same planning owner. A reference electrical acceptance process now checks named
measurements and rework; continuous enclosure closure remains under development.

Current simulated qualification: the strict eight-iteration NoSlip force profile
passes the sixteen-case variation/refusal campaign (11 accepted, five refused).
Every accepted placement holds 3 N ± 0.25 N for 0.25 s before release and passes
independent final seating checks. The integrated main/support-thread baseline's
largest accepted position error is 0.004414 mm. Its sixteen exact scene hashes
and case coverage are verified; this campaign used frozen `ae6f7d10c` placement
source. SDF candidates remain experimental: representative manifold tests
reject adoption, and a smooth capsule exposes a separate convex-partition seam
issue. Full assembly and hardware acceptance remain open.

Fastening has a separate engaged-screw process fixture: one successful
tightening/retention cycle and seven measured refusal/cancellation cases pass.
The controller reference uses the shared runner for pickup, geometric
engagement, clocked model tightening, release and retained attachment. It starts
from a seated controller and fitted supports; full controller assembly remains open.

The shared screwdriver stack supplies the planned robot fastening execution.
See [the integration plan](SCREWDRIVER_INTEGRATION.md) for ownership, measurement
mapping and validation gates; avoid extending this fixture into a second
screwdriver execution stack.

The `cabinet-planning` workspace test uses the authored CAD collision solids.
It prepares the full robot CAD scene once, then checks geometry and plays
paths without a physics engine. It
checks actual through-hole clearance, refusal against surrounding material,
and controller motion while supports remain fixed. Both controller socket
frames pass the actual arm's joint-limited IK and independent FK checks with
the fitted driver TCP. The normal fixture also certifies actual robot-link
pickup approaches and carried-screw air paths for both screws, updates observed
screw geometry between them, and plays the certified joint curves in the full
CAD state on one planning clock. Carried screws follow the actual link FK; the
first screw remains seated during the second path. New observations invalidate
outstanding paths before playback can advance. It takes about 30 s including
CAD generation and uses declared pickup/seat boundaries; the separate sequence
below connects the physical/process handoff.

`cabinet-controller-sequence` now couples physical pickup and geometric thread
entry to the shared process continuation for both screws, using the existing
`ScrewdrivingRunner`. One local native scene retains the actual CAD driver,
presenters, screws and mounting solids; the full arm follows certified joint
air paths with bounded speed/acceleration. Tightening and withdrawal run on the
planning clock with native physics frozen. At the next contact boundary, the
local feed/spindle coordinates map back to rest; objects, attachments and the
cell clock persist. This supplies process results, not physical clamp/braking
qualification. This isolated sequence starts seated with the driver fitted;
the continuous gates below connect the actual tool exchange.
The nominal plus missing-second-screw workspace gate passes in about 40 s;
the fault preserves the first completed attachment.

That gate now uses `CabinetToolSet`'s actual changer-mounted driver. The same
reference design includes the placement gripper and a bare master, with declared
mounts, a shared contact frame and typed service pass-throughs. Both fitted tools
pass source-CAD IK and independent FK checks; runtime selection uses the existing
changer transaction. The separate `cabinet-tool-exchange` workspace test now
starts at the declared seated-placement boundary with the gripper mounted,
parks it, picks the driver and withdraws through the open side of its actual
CAD docking collar. Full-arm joint paths are collision-certified; body transfers
preserve measured mating poses and use the shared changer transaction. Both
tools keep their identities in one attachment scene and clock. Mis-seating and
a newly observed obstruction refuse movement. The isolated baseline passed in about 64 s
including CAD preparation (19.48 planning seconds). The continuous gates below
now feed its state into the two-screw sequence. Dock retention and changer electrical/pneumatic
interfaces are reference process assumptions pending supplier hardware and ratings.

`cabinet-continuous` now runs from the declared seated-placement boundary with
the gripper fitted, through both docks and the presenter approach, then both
physical pickup/geometric-entry and modeled tightening operations. The same
planner, arm coordinates, tool identities, captured mounting pose, body
attachments and planning clock persist. Each accepted screw attaches to its
named support in the canonical scene and the persistent local contact scene.
The nominal gate passes in about 72 s including CAD preparation, at 67.33
planning seconds. `cabinet-continuous-fault` exercises an absent second screw;
the already accepted first screw must remain attached. Placement contact
qualification remains the retained independent campaign; the continuous scene
begins at its declared seated boundary. The latest two-screw regression passes
in 31.25 s wall / 67.05 modeled seconds. Whole-backplate runtime reduction and
the remaining stages stay open.

Stage-six preparation is now available through `CabinetBackplateCell.scene()`.
It uses the same product CAD and shared fastening discovery for all six modules
and twelve mounting screws, with a separate actual presenter for each screw.
The controller starts seated; the other five modules have independent roots in
actual `PartTray` fixtures. Supports remain fitted reference-cell inputs.
`CabinetBackplateLayout` supplies reachable kit/assembly frames and chooses grasp
direction from the authored upper-housing solids. The terminal housing needs a
smaller gripper; the whole-backplate tool set now explicitly includes that
existing gripper component configuration alongside the large gripper and driver.
Its shared changer runtime and typed air service are checked. These reference
tools still need supplier and hardware qualification.

The `cabinet-backplate-layout` workspace gate checks full-frame IK and independent
CAD FK for every module grasp, screw seat and presenter, plus tool/kit refusals.
`cabinet-backplate-scene` checks actual identities, loose module roots, tray seat
datums and scene serialization. These gates establish prepared inputs and endpoint reach. The development
continuous run additionally executes the five carrying paths, smaller-tool dock
transfer and all twelve fastenings, preserving both native and canonical screw
attachments and completing the module recipe operations.

`CabinetBackplateAssembly` now owns continuous module transfers and selects
among the actual large gripper, small gripper and driver. Jaw opening/closure
uses source CAD FK and checks the complete linear swept geometry before capture.
Module, tool and fixture attachments preserve their observed poses. Planned
tray/support interfaces use a 0.02 mm gap within the declared 0.5 mm seating
window; these transfers do not qualify contact forces or slip. The retained
controller contact campaign is unchanged.

Module placement requires an explicit `CabinetPoseInput`. The shared
`AssemblyPoseInput` transforms full 3D estimates through the existing frame tree,
checks source/calibration/frame/clock identities, exact 64-bit freshness and
sequence, confidence and combined observation/calibration error bounds. Module
and fixture estimates qualify together before any movement. Missing, uncertain,
stale or incorrectly framed inputs refuse without changing the arm or recipe.
The accepted estimate drives the pickup and drop targets; canonical CAD poses
independently check capture, collisions and seating.

`CabinetPoseInput.reference` is an explicit synthetic producer, not a camera
accuracy qualification. Its 50 ms age limit and 20 micrometre / 20 microradian
error budgets are reference operation assumptions. It supplies estimates with
5 micrometre / 5 microradian declared error and zero calibration error unless
biased. Hardware needs measured calibration/pose bounds and upstream fiducial or
CAD registration; no detector or image physics is added here. Trays and fixture
are stationary during an operation; inputs are checked at its start, without
continuous visual servo. The prepared controller seating remains the separate
retained contact campaign. The whole-backplate development runner now explicitly
selects this synthetic source; its complete perception-enabled continuation
still needs final integration qualification.

The `assembly-pose` workspace test covers calibration, exact timestamps above
double precision, uncertainty, atomic freshness and independent truth (0.009 s).
`cabinet-backplate-perception` checks seven refused input cases preserve the
executed state, then places an independently displaced power module using biased
observations and the existing capture/seating gates (33.38 s including CAD).

The backplate guard test refuses incompatible tooling, missing pose inputs,
capture before closure and fastening an unseated module set. Fastening validates
the whole set before allocating its contact scene and revalidates at execution. The twelve-screw
continuation still uses the shared screwdriver runner. The development
`--backplate-run` passed continuously before pose-input integration: six seated
modules, twelve accepted screw attachments and corresponding planning recipe operations, at 449.65
modeled seconds. The first complete run took 906.06 s wall / peak 3.4 GiB.
That runtime does not qualify it as the requested normal workspace gate.

Harness route preflight now uses eight distinct physical socket pairs and
separate authored 3 mm route-envelope segments, with 4.5 mm routing layers.
`cabinet-harness-plans` checks every route against module/support CAD and all
other installed harnesses, plus reference 6 mm plug-access envelopes along the
CAD mating axis. Only each route's endpoint segment may contact its named
socket module. A 1 mm clearance and enclosure/cover bounds are reference
assumptions; they do not qualify a real cable, plug or electrical connection.
Nominal and wrong/missing/displaced/obstructed cases pass in 1.66 s.

`CabinetHarnessExecution` stages the eight named kit envelopes in that same
canonical scene before assembly starts. It consumes an explicit kit-identity
source, requires both modules' completed fastening operations, checks current
CAD routes/access and mating frames, then advances the existing planning clock.
The route envelope changes from kitted to installed process state and attaches
to the backplate; this transition does not certify a rigid carrying path or
flexible cable motion. Reference duration is 4 seconds plus route length at
50 mm/s, pending measured operator data. Subsequent arm queries include every
installed envelope. Both endpoint residuals enter the planning recipe, while
missing/wrong kit or blocked access leaves the process pending. Disconnect/
reconnect rework uses the same process boundary and invalidates downstream
inspection and acceptance.

The isolated `cabinet-harness-execution` workspace fixture declares a seated
module set and prepares its preceding screw attachments with the shared
clocked tightening model; it does not qualify pickup/entry or module assembly.
It checks installation, a missing/wrong third kit item retaining the first two,
inspection blocking, rework and collision-query invalidation (24.65 s). The
existing perception placement regression still passes with the kit geometry
present (30.28 s). The development
whole-backplate entry now calls the same harness stage after its actual twelve
fastenings. That extended continuous run still needs final qualification.

Closure preparation is available through `CabinetClosureCell.scene()`. It
contains all 57 product occurrences and twenty independent presented screw jobs,
using the same CAD fastening discovery and shared packet builder as the smaller
cells. The purchased shell retains its plate supports and cover bosses; the
backplate starts on the original fixture, the cover stays in its kit, and the
five loose modules and eight harnesses remain uninstalled. Staging can now free
a populated root while retaining its fixed children, so the prepared controller
and supports follow the plate. The 0.02 mm fixture gap remains a conservative
planning assumption. `cabinet-closure-scene` passes serialization, retained
subtrees, initial arm clearance and IK/independent FK for all eight actual closure
approaches in 22.48 s; this is preparation, not closure execution.

The cover bosses now use the same M3 support implementation with a 118 mm body,
a through bore and only their top 10 mm declared threaded. All twenty product
fasteners discover their intended support with 9 mm engagement; the
`cabinet-closure-design` gate passes in 1.60 s. These dimensions and the reference
torque/angle programs remain concept inputs, not supplier joint qualification.

`CabinetToolSet.cabinetTools()` adds a fourth interchangeable tool: a reference
four-cup lifter. Its 310 by 270 mm spreader has a central standoff and a 230 mm
contact depth, placing four 20 mm cups at the plate perimeter (±145, ±125 mm)
while leaving the modules and cable lanes clear. It reuses the generic suction
cups, valve, pressure sensor and typed changer vacuum/control services. The
actual dock transfer and calibrated full-arm panel approach, including all eight
installed harness envelopes, pass in 55.33 s.
Vacuum seal, effective areas, payload and moment ratings need hardware data;
there is no retention-physics qualification.

`CabinetPanelTransfer` now consumes qualified panel/enclosure pose inputs, checks
four distinct cup contacts against actual panel material and openings, and
requires identified presence, fixture release and seal process feedback. Capture
preserves the observed pose. The common arm planner certifies lift, carry,
enclosure seating and retract while the populated attachment subtree follows.
Retained screw CAD follows its canonical support attachment in collision queries.
Tool changes and contact-identity changes refuse while a panel is carried.

The development `--panel-transfer` fixture starts with declared seated modules
and shared process-model screw results, then executes harness installation, the
actual lifter exchange and populated-backplate transfer. It checks pickup faults,
all 38 retained module/support/screw/harness transforms and collision refusal at
a moved screw head. It is an isolated stage-eight fixture, not continuous recipe
qualification. It passes in 83.97 s wall / 201.48 modeled seconds with a
968 MiB peak; it remains outside the normal workspace suite while runtime misses
the seconds-only target. The phase and native-fixture adapters below prepare
later fastening; actual plate/cover fastening, cover placement and closure recipe
execution remain open before the full scene can run.

Fastening phases now use explicit screw identities through
`CabinetControllerSequence.runJobs`. The complete requested phase is checked
before motion: jobs must be known, distinct, not previously accepted and seated;
the caller can preflight recipe/program/generation guards. Later unseated panels
are excluded from earlier phase prerequisites. Success retains the same native
contact owner, shared runner, planner and clock for the next phase. Runtime
failure preserves accepted attachments and prevents implicit retry. The backplate
coordinator selects only its twelve module screws from the full twenty-job source;
plate and cover phases remain gated by their separate recipe operations.
The development `--fastening-phases` gate uses the twenty-job source and runs
the two controller fasteners separately, preserving native/canonical attachments
and completing their recipe operation only after both receipts. It also checks
whole-phase refusal without clock or attachment changes. The gate passes in
179.34 s wall / 81.15 modeled seconds; full-source runtime remains unqualified.
Panel seating/placement receipts use their actual enclosure targets.
At the released process boundary, native work fixtures now map to the observed
canonical poses in place using existing SimKit APIs. Accepted screw carriers and
relative transforms persist; their native bodies follow on the next contact tick.
Committed process poses derive from the measured member frame, and subsequent
screw plans use live work/presenter poses. The development
`--fastening-fixture-follow` gate relocates and rotates the observed plate between
actual controller screw phases, checks persistent body identities, COM/CAD poses,
retained screw following and untouched supply, then fastens at the moved target.
It passes in 165.85 s wall / 81.14 modeled seconds; the ordinary nominal plus
missing-second-screw regression passes in 24.35 s. This isolates a fidelity
boundary, not robot panel-carry or full closure qualification.

`CabinetProcessProgram` defines planning-level inspection, bench electrical
checking, fixture release and final acceptance. Its illustrative electrical
recipe checks all eight harness continuities (0–0.5 ohm), isolation (at least
1 megohm), a 24 V bus (±5%) and responses from the controller/three drives.
These values and 2/10/0.5 second inspection/test/release durations are concept
inputs, not supplier specifications, electrical simulation or hardware acceptance.
Inputs bind unit identity, source, operation, planning clock, recipe generation
and test window. Every caller supplies its unit ID; another unit’s results refuse.
Incomplete, duplicate, stale or misidentified inputs refuse before time advances;
valid failed measurements consume the test duration and leave the operation open.

`CabinetProcessExecution` additionally checks live module seating, named retained
screws and harness interfaces. Nominal process feedback cannot hide missing
geometry/attachments. Reworking a connection revokes inspection, testing and
fixture release through the existing recipe graph. Detached numerical process
results retain failures and clock windows. The registered `cabinet-process`
fixture passes nominal/all-channel limit faults and malformed inputs in 0.38 s;
`cabinet-process-execution` passes actual harness installation, timed continuity/
clamp failures, stale replay/generation, missing attachment refusal and rework
recovery in 27.75 s. That isolated fixture declares preceding module seating and
shared-model screw results; it does not qualify continuous closure.

The terminal module now has its own kit lane at (-300, 500) mm. In the complete
cabinet source, the earlier compact-grid pickup put the elbow within 1 mm of an
empty drive-x tray rail. The new lane passes actual small-gripper exchange,
pickup/capture, placement and final clearance with preceding modules declared
seated and their empty trays retained (36.31 s). The registered
`cabinet-terminal-presentation` fixture now also executes the actual return to
the driver and first-presenter approach (47.55 s); the extended continuous scene
still needs qualification. The shared 1 mm margin is unchanged.

Dock moves and screw air moves now use the same branch-aware route selection.
The planner checks distinct seeded IK solutions with independent CAD FK, tries
clear direct paths first, then the existing bounded RRT search for the remaining
endpoints. A clear endpoint alone no longer commits the move to an unconnected
branch. Screw playback retains the selected route and checks its exact endpoints
and scene revision before requalifying every edge. The seated controller/tool
exchange regression passes in 30.95 s, and nominal plus missing-second-screw
execution in 26.95 s. No shared screwdriver runner/model changes.

Free-space moves now fall back to the existing shared RRT-Connect planner
when a direct joint chord is obstructed. Every returned edge is rechecked in
source joint coordinates before the same edge is played; a changed scene
invalidates the proof. Current-pose obstruction refuses before endpoint IK.
Dock contacts keep their explicit collision policy. CollisionKit queries their
sparse stationary pairs directly, avoiding a search over every fixture pair;
the continuous two-screw reference passes in 49.65 s with that optimization.

The local contact owner batches its initial fixtures and supplied screws
through SimKit's existing topology-update API. It builds the prepared native
model once and keeps the same identities, poses and clock for execution.
The development `BackplateFasteningFaultTests` starts from the twelve-job,
seated-module reference and omits the third screw. It passes both preceding
controller fasteners, refuses the missing screw and leaves every later screw
unattached. Its 98 s runtime still needs reduction before it becomes a normal
workspace gate. It does not replace the continuous placement/fastening test.

`CabinetRecipeExecution` binds the twelve jobs to the same validated product
recipe in an explicit `planning` domain. Prepared fixture/supports and the
seated controller are reference inputs; subsequent placement records use the
executed pose residuals. A module's fastening operation completes only after
both shared-runner results have the bound program, bounded cycle time, released
socket and actual named attachment. Changed programs or rework generations
refuse. Remaining closure jobs still need their planning policies before the
whole recipe can complete.

The shared `JointScrewdrivingMotion` adapter now accepts certified waypoint
routes for screw air moves as well as direct edges. It checks the entire route
before any prefix plays, preserves the selected endpoints and joint limits,
and discards pending edges on stop. This fixes a first-screw air-path refusal
found after the full backplate tool exchange. Its shared motion/stop regression
passes in 0.23 s; recipe nominal/fault/domain/rework checks pass in 0.28 s.
The complete continuous run above separately verifies all twelve screws.

Dock and screw air motion now select collision-free IK endpoints through the
same cached planner helper. Full-frame IK alone may select a blocked elbow even
when another branch reaches the same flange pose. Candidate endpoints must
pass CAD FK and live collision checks before route planning starts.
`cabinet-backplate-endpoints` checks all 24 pickup/work approaches in the
prepared twelve-job scene against actual driver geometry and separate CAD FK;
it passes in 35.25 s without moving the executed arm. Endpoints alone do not
qualify the connecting paths or screw pickup/entry.

The kinematic owner's pose graph remains authoritative immediately after an
observation or attachment transfer. Its private collision cache now updates
before a query consumes it, avoiding unused native pose writes during every arm
sample. Screw air commands also share their compiled query world through IK,
route search and edge qualification. The kinematic-cache regression passes in 0.019 s; the two-screw continuation
passes in 43.92 s at the same 67.05 modeled seconds. Neither optimization
removes collision checks or introduces physics claims. The optimized complete
backplate runtime still needs measurement. The isolated nominal plus missing-
second-screw check passes in 37.51 s, preserving the first attachment on refusal.

## Controller screw execution

`CabinetAssembly fastening-scene OUTPUT.mtrg` exports a two-screw reference
cell. It starts with the controller seated and its supports fitted; each screw
has its own hand-loaded presenter. The shared runner picks each identified
screw, approaches its named support thread, qualifies geometric engagement and
runs the joint process model. Successful release retains the screw on its
support. Clamp force and helical rundown are outside this gate. The isolated exported
scene starts with the driver fitted; the continuous workspace gates include
the preceding tool exchange.

The selected M3 tool has a screw-sized rigid vacuum nose. Native CAD checks
verify socket clearance, its head-plane sealing land and controller housing
access; they do not establish suction or seal performance. Process joints are
owned by the wired controller of the robot carrying the tool. Physical forward
rundown uses effort-bounded velocity control, rather than repeatedly requesting
a small position increment from the measured spindle position.

Open `fastening.project.json` to execute the cell in the editor; its manifest
marks the presented screw as dynamic. Run its repeatable evaluation with:

```sh
./haxeon/scripts/haxeon workspace test --workspace materia.workspace.json --only cabinet-screwdriving --no-test-cache
```

The normal test checks the exact scene hash, picked screw identity, observed phases,
process-model torque and final retained seat, without writing per-attempt bundles.
The explicit `process_model` option integrates program angle and speed on the
shared session clock, so spindle braking dynamics do not gate modeled completion.
Pickup and engagement still qualify the identified body against the live frames. The explicitly authored simulation
target is 2.15 Nm, with source `simulation-reference:cabinet-controller/M3`,
synthetic 3 Nm/rad final joint stiffness and a 0.2–1.0 rad final-angle window. These are reference execution inputs, not
cabinet joint specifications. CAD-derived programs now require an explicit
joint target and source; catalog guidance cannot supply them implicitly. Scene
artifacts use schema v46 and must be regenerated from source. Clamp force is
unavailable in this shared tool contract and remains unclaimed. Real joint qualification, support installation,
both-screw execution, recipe evidence integration and hardware remain open.

## Engaged-fastener process fixture

`robotkit.manipulation.FasteningAcceptance` evaluates the measured sequence:
rundown with rotation/advance agreement, tightening at the authored torque band
and measured rest, then retained clamp with the existing actuator owner's
acknowledgement that zero drive is applied. A stationary stalled spindle is
insufficient. Missing,
stale, discontinuous, changed-clock or wrong-fastener feedback, excessive torque/clamp force,
unexpected reversal, premature torque rise and time/depth violations latch a
refusal. Stable duration starts at the first qualifying
observation; interrupted bands discard earlier stable time. The tool owner must
stop the drive when requested and continue supervising the actuator. The
evaluator emits phases and owns no tool outputs. `FasteningMonitor` is only the
reference velocity adapter used by the engaged-screw fixture; shared screwdriver
execution retains its existing owner. Observations and phases have independent
types so evidence consumers do not depend on the velocity adapter.

`simkit/sim_mujoco/bench/fastening.cpp` provides a live command/observation fixture.
Its starting condition is an aligned, engaged helical joint with the driver
already coupled. MuJoCo computes encoder motion, actuator torque and actual
head-to-seat contact force. A joint equality models lead; an explicit Coulomb
law adds prevailing torque and load-dependent thread friction. Exact constraint
inertia and strict NoSlip resolve the mixed-unit coupling and joint friction.
The constitutive law is a reference model, not geometric thread contact or a
supplier calibration. The fixture records its XML inputs, native executable
hash and complete process/braking observations.

With an existing MuJoCo-enabled SimKit build:

```sh
cmake --build simkit/build-assembly --target nativekit_sim_mujoco_fastening_fixture --parallel 4
./haxeon/scripts/haxeon run --project machinekit/tests/cabinet-fastening/haxeon.json -- \
  ../../../simkit/build-assembly/sim_mujoco/nativekit_sim_mujoco_fastening_fixture build/evaluation.json
```

The nominal fixture advances approximately **3.00944 mm / 6.01966 turns**, reaches
**0.012 N m**, sustains its tightening band for at least **0.15 s**, and retains
approximately **188.74 N** after stopping. These values describe this simulation
fixture and are not acceptance specifications for the cabinet's purchased screws.
Missing screw, lost thread coupling, early rotational jam, wrong lead, interrupted
drive, excessive drive torque and cancellation all refuse completion and reach
measured rest under zero drive. An early jam is not evidence that geometric
cross-threading has been simulated. Robot screw pickup, driver engagement and
thread-start acquisition remain open.

Assembly recipes now use **version 4** and run reports **version 5**. Regenerate
older recipe exports before execution. Every fastener check declares its scope:
`installed` requires an authored joint policy, torque provenance and a
`fasteningRetention` policy naming the actual tool and minimum clearance.
Completion replays both `fasteningAcquisitions` and
`fasteningRetentionAcquisitions` through RobotKit's shared gates. A passing
boolean or accepted drive stop alone cannot establish an installed connection.
An isolated `drive-stop` reference must declare that narrower scope explicitly.
The cabinet's joint and withdrawal qualifications remain unset, so reference
fixtures cannot complete its `fasten-controller` operation. Walkthrough review
remains synthetic and separate.

An optional qualified `fasteningLeadInM` requires `fasteningStart` geometry tied
to the exact first acquired frame. Live collection and completion replay use
the same `AssemblyRecipe.boundFasteningPolicy` function to derive remaining
travel from the authored entry/seat and measured screw start. Missing binding,
changed geometry, frame mismatch and starts outside the lead-in refuse the
operation. A start binding cannot be supplied to a check without that explicit
qualification. Torque, clamp, timing and retention limits remain unchanged.

`AssemblyFasteningCapture` collects owner-supplied acquisition pairs for one
ready recipe check in the run's declared domain. It continues through stopping
and withdrawal, preserves the first rejection and exposes detached evidence.
It commands no actuator and records no operation automatically. Its `complete`
method still requires every sibling check and replays the whole operation
before recording it. Rework invalidates all captures from the earlier run
generation, including captures that have not yet completed.

`MissionPlayer.captureAssemblyFastening(run, operationId, checkId, stepIndex)`
binds this capture before a single-pass physical-tightening step starts. It
checks the recipe/mission screw identity and simulation domain, then samples
immediately after the mounted tool owner's physics callback. Missing, changed
or stale frames refuse capture without interrupting the owner's bounded stop.
Session reset, world replacement or explicit release closes the observer and
invalidates the capture. Scripted evidence tests and native registration/reset
checks pass; those checks do not establish executed cabinet tightening.

Thread attachment can publish measurements before driving starts. Capture now
waits for the identified owner's explicit drive-start boundary, then requires
its very first current-frame acquisition and measured start. Missing or foreign
first frames refuse acceptance. The optional `first-drive` mode of
`app/tests/assembly-fastening` passes a native 32-frame prefix comparison against
the actual owner, sequences 17917–17948. The recipe remains incomplete; this
bounded diagnostic does not qualify tightening or withdrawal.

The shared `machinekit.screwdriving.Fastenings` discovery now resolves both
controller mounting screws to their own named internal M3 support threads.
The design gives 9 mm engagement for each M3 x 12 screw through the 3 mm flange;
the shared aluminium engagement rule requires 4.5 mm. Entry points, axes and tips
are derived from the seated CAD assembly. No qualified angle window or cabinet
tightening policy is inferred from these dimensions.

```sh
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- \
  fastening-map build/controller-fastenings.json
```

The map is design evidence, with `executionQualified: false`; its nominal thread
uses the versioned `JsonWire` representation of `ThreadSpecData`. It does not
credit screw installation. Support-to-backplate attachment also remains a design
gap: the current through-tapped support has no male stud or separately specified
attachment fastener. Resolve that joint before implementing support installation;
the placement fixture continues to declare its supports as initially fitted.

## Product

The concept has 57 occurrences: an enclosure, removable backplate, cover, six
modules (controller, power, three drives and terminals), 20 M3 screws, 20 mounting
supports, and eight pre-made harness route envelopes. The purchased enclosure
includes its four backplate supports and four cover bosses. Module supports are
installed during the recipe. Module dimensions are authored concept envelopes,
not vendor specifications. All geometry uses millimetres; pose acceptance angles
use radians.

Backplate mounting holes, module support bores, flange clearance holes and screw
seats are represented in CAD. Harnesses are rigid route envelopes with named
endpoints, not deformable cables. No electrical rating, circuit design or
physical terminal/pin specification is implied by the connection map. Threads
remain semantic. Exported mass properties describe these simplified envelopes.

## Open in Materia

From the workspace root, build and launch the editor as usual:

```sh
./haxeon/scripts/haxeon build --project app/haxeon.json
./app/run-built.sh --project=./machinekit/examples/cabinet-assembly/materia.project.json
```

The default job shows the populated backplate on its horizontal fixture.
The project's job selector also offers the finished cabinet and the parts kit.
The Inspector's **Review next**, **Review again** and **Restart** actions replay
the recipe. Amber identifies the next operation's parts and green identifies
parts involved in previously reviewed operations. This highlights the chosen CAD
view; it does not move parts or animate an assembly operation. Selection alone
does not complete a step. Closing the project discards walkthrough progress.

In a fresh worktree, initialize Haxeon and CollisionKit's pinned dependencies and
bootstrap the Haxeon tools first. CadKit requires a prebuilt OCCT prefix; when
using the shared cache from another checkout, set `MATERIA_CACHE_DIR` to that
cache directory or `CADKIT_OCCT_DIR` to its matching OCCT prefix.

## Run and export

```sh
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- check
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- plan
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- walkthrough build/walkthrough.json
./haxeon/scripts/haxeon run --project machinekit/examples/cabinet-assembly/haxeon.json -- export build/export
```

The runner resolves relative output paths from the example directory. Export
creates `product.json` (parts, final target/mating frames, connectors, harness
endpoints and aggregated BOM), `assembly-recipe.json`, and `assembled.mtrg`,
`backplate.mtrg`, `kitted.mtrg`. The `.mtrg` files open directly in Materia without
executing source, but do not include the executable Inspector extension.
The workspace test runner includes this example as `cabinet-assembly`.

## Recipe and evidence

The 36 operations cover fixture setup; six sets of support installation,
placement and fastening; eight harness connections; inspection and bench test;
fixture release; backplate installation and fastening; inspection; cover
placement and fastening; and final acceptance. Module mounting branches can be
ready independently. Placement operations name their pick and target connectors
and a 40 mm approach distance; these are planning inputs, not certified paths.

`machinekit.assembly.AssemblyRecipe` in `machinekit-process` validates unique identities, resource references, acceptance
checks and acyclic prerequisites, and round-trips a versioned JSON format.
`AssemblyRun` records an entire operation only after every acceptance check
passes. Pose checks require finite, nonnegative position and angle errors within
the authored tolerances. Fastener checks require the authored policy and measured
acquisition evidence described above, including explicitly qualified torque
provenance and live receipt timestamps. Assembly report v5 preserves detached
measured-start geometry, drive and withdrawal acquisition envelopes. Installed checks additionally replay
`FasteningRetentionEvidence`, including socket release, actual tool clearance and
continuous unpowered retention. Bare observations cannot complete fastening.
Other checks receive a pass/fail result from the
appropriate tool, operator or test adapter; no observation is fabricated by the
run itself. The shared driver now publishes relative motion, clamp and matched-frame
withdrawal observations. Full physical cabinet qualification and live recipe
execution wiring remain open.

Each run has an evidence domain: `walkthrough`, `simulation` or `physical`.
Evidence from another domain is rejected. The CLI and Inspector only generate
synthetic walkthrough evidence. Calling `invalidate(operationId)` removes that
operation's record and every dependent record, so rework invalidates subsequent
inspection, testing and product acceptance while preserving independent work.
This API is an in-memory foundation; physical sensor adapters and persistent
production records are not implemented.

Finished-product mates are used only in the assembled view. Kitted and backplate
views have independent occurrences and no final assembly constraints. Staged
poses are authored previews, not contact-simulation outcomes. Cabinet plates,
module flanges, spacers and the enclosure now export authored convex solids
that retain their holes and cavity in contact and collision queries.

## Simulated controller placement

```sh
./app/run-built.sh --project=./machinekit/examples/cabinet-assembly/placement.project.json
```

Press **Play** to run pickup from the tray, contact-guided placement on the
prepared backplate's two standoffs, jaw opening, retreat, and **Verify seating**. The cell reuses the
850 mm cobot, pneumatic parallel gripper, robot controller, air supply, tray,
CAD-derived handling frames, motion planner and MuJoCo backend. The loose
controller is a dynamic rigid body held by jaw contacts. The fixture, backplate
and installed supports are the declared starting setup.

The `verifyPlacement` mission step reads the live part and target connector
frames after release. It requires position error at most **0.5 mm**, orientation
error at most **0.02 rad**, linear speed at most **3 mm/s**, and angular speed at
most **0.02 rad/s**, continuously for **0.25 s**. A **5 s** deadline refuses an
unsettled placement. Held parts, stale/missing observations and nonfinite
measurements cannot earn acceptance. Only measured seating results complete
`place-controller` in the simulation recipe report.

Run the repeatable evaluation from the workspace root:

```sh
./haxeon/scripts/haxeon run --project machinekit/tests/cabinet-placement/haxeon.json -- build/evaluation.json
# Or include the test in the workspace runner:
./haxeon/scripts/haxeon workspace test --workspace materia.workspace.json --only cabinet-placement --no-test-cache
```

The report is written to `machinekit/tests/cabinet-placement/build/evaluation.json`.
It records the scene schema and whether the complete suite or a named selection
ran. Each report owns a separate `<report-path>.artifacts/` directory containing
trial input manifests, exact `.mtrg` scenes and failure traces. Input manifests
and trial results identify the scene by SHA-256; solver options remain explicit
in each input. Concurrent reports therefore retain their own evidence.
`CABINET_SEATING_PROFILE=force-noslip8` runs the qualification inputs with the
validated 3 N force policy, ratio 100, eight strict NoSlip iterations, forty
substeps and an explicit 512 MiB solver arena. Authored identification trials
refuse this override so their meanings remain fixed.
`CABINET_NOSLIP_ITERATIONS=8` overrides the iteration cap only for trials which
already opt into NoSlip, and is recorded in their inputs. It does not enable
NoSlip in the reference scene. A new run removes the previous report before evaluation; failed runs do not
leave an older success report in its place. Workspace test-result caching is
disabled for this suite because `CABINET_TRIALS` changes its execution scope.
It records the nominal trial, eight seed-1337 trials with pickup translations up
to ±0.8 mm, pickup yaw up to ±0.008 rad, and fixture translations up to ±2 mm.
A separate control requests a placement 5 mm off target and must be refused.
With the authored solids it can exceed the placement load limit before final
verification; the report retains the actual exceeded load, displacement and
release/grasp state. A separate post-release control applies **3 N laterally for
one tick** after normal placement. It must settle outside the **0.5 mm** pose
limit and be refused by final verification, independently of the load guard.
The verifier records motion-only settling separately from accepted seating, so
a stationary part at the wrong pose has explicit settling evidence and cannot
be accepted. Missing, invalid or temporally discontinuous observations clear
earlier measurement evidence.
Each successful trial records the observed grasp, elapsed simulation
time, measured errors/speeds/stable interval and recipe evidence. Input
translations use millimetres; measurement fields with `M`/`Mps` use SI metres.
The report explicitly identifies preinstalled fixture/support operations as
starting setup, not simulated installation.

Each trial also captures controller contact loads every five simulation ticks
(50 ms at the default timestep), plus the final observation. The trace records
world-axis net force, torque about the body-frame origin, active contact count,
and the largest individual contact force. The sampled maximum distinguishes jaw
pinch loads that can cancel in the net wrench; it is not a bound on transients
between samples. Successful trials additionally require the final upward
contact load to balance the CAD-derived controller weight within 3% or 0.02 N,
whichever is larger. These are MuJoCo solver measurements, not hardware sensor
readings. Missing force feedback fails the evaluation rather than becoming zero.

The cell now uses a **60 kPa** regulated supply, **50 mm/s** placement transport,
and **20 mm/s** approach/retreat. Its final **3 mm** search runs at **2 mm/s**.
The search endpoint extends **0.5 mm** past the nominal tool goal to accommodate
grasp and servo deflection. This is a bounded search allowance, not a change to
the measured mounting datum or its acceptance tolerances. Other placements
default to zero overtravel; authored overtravel must be smaller than the search
distance. Missing fixture support still prevents release at the search endpoint.
`contactSeat` stops the planned search when a coherent physics capture measures
at least **0.5 N** of upward fixture support and mounting alignment within
**0.5 mm / 0.02 rad**. The arm requests a bounded stop along the existing search path, lets the
trajectory owner observe rest, checks support/alignment again, and only then opens the jaws and
executes a newly checked retreat. Reaching nominal depth alone cannot release
the part. Final post-release seating verification remains a separate gate.

A placement may use an independent `contactSeat.target` connector for its
measured seat datum while approaching a coarse `at` frame. The reference cell
permits **two** alignment reapproaches, with **6 mm** clearance and a total
corrected tool-goal envelope of **4 mm / 0.05 rad** about the original request.
Reorientation has a separately programmed **0.03 rad/s** feed bound, including
corrections with very little translation.
On fixture support, the search stops before further descent even when the
module is misaligned. After the arm settles, measured mount frames and the
current tool pose determine a full rigid-grasp correction. The robot first
retracts along its approach axis without turning, then aligns above both the
old and corrected seats, approaches and repeats the slow search. Each leg
uses the normal checked motion planner; force guards and the mission deadline
remain active. If an aligned touch unloads while the arm stops, the search may
continue toward the same absolute endpoint. Its contact-acquisition window
(twice the full slow-search duration plus two seconds; **5.5 s** in this cell)
is never extended by these continuations. The report counts them
separately from alignment corrections. An aligned pose without support at the
actual search endpoint fails. Excessive corrections, missing measurements and exhausted
attempts fail while retaining the module. Reports record every attempted
correction separately from the final release and seating measurements.

This runner uses discrete, measured alignment and reapproach. RobotKit's
`AxialAdmittance` supplies a bounded one-dimensional force-regulation law.
MotionKit's `AxialForceRunner` connects it to the existing Cartesian servo owner;
six-axis tests use a synthetic elastic fixture and exercise feedback, clock and
command-validity failures. In position-tracking mode the same axial, lateral
and angular envelope checks both measured tool poses and each proposed drive
reference before submission. An existing reference outside the entry envelope
prevents takeover. A refused proposal leaves the last accepted reference intact;
fault handling rebases to measured joints and brakes without resuming regulation.
Its position-tracking mode also regulates **2 N**
against actual MuJoCo pad/wall contacts, including fixture motion and overload
refusal. An optional `contactSeat.regulation` now connects the stopped, aligned
seat to that servo owner. It specifies target force/band, virtual mass/damping,
speed/acceleration, settling time, timeout and rest speed. Its travel remains
inside the original absolute search window; it cannot authorize release until
the load and measured motion settle, and final verification remains independent.
This integration is opt-in and is not enabled in the reference scene; its
validated simulation scope is recorded below.
The `force-regulated-cancel` trial passed its retained-grasp and measured-position
hold checks on both the earlier default-friction configuration and the current
ratio-100, **0.2 mm/s** search profile with applied-contact recording enabled.
It prevents release and acceptance without further mission updates. This checks
command ownership and retained grasp, not an acceptable fault-stop load envelope.
The **3 N** regularized `force-regulated` identification trial without strict
NoSlip remains unresolved: average load can approach the target while raw readings do not
sustain its **0.25 s** load-band gate. Deadlines and overloads still refuse release.
Its trace records actual/reference tool poses, measured load and stable duration.
Its success gate is unchanged; it has not been reclassified as a passing refusal.

The experimental profile also enables opt-in applied-contact windows. Each
regulation sample retains the fixture/part pair's **10 ms** mean projected load
and peak sum of contact-force magnitudes across **40** native substeps, from the
same captured frame as its mounting observation. These are diagnostic fields;
the raw feedback, release band and existing contact guards remain unchanged.
With the current ratio-100 profile, the last second before the force deadline
measured **0.70–7.16 N** interval means (mean **2.94 N**) and a **28.62 N**
substep pair-load peak. Endpoint loads ranged **0.64–8.27 N**. The variation
therefore persists in the applied loads and is not solely an endpoint-readout
effect. Before the acquisition-deadline stop fix, fault stopping produced a larger transient: interval mean
**58.23 N**, pair peak **69.80 N**, followed by the existing sampled overload
refusal. That earlier failed run establishes neither stable regulation nor
acceptable fault-stop loads; the deadline-stop result below is separate evidence.

Numerical convergence can be evaluated without changing contact response,
physical mass, controller tuning or acceptance limits:

```sh
CABINET_TRIALS=force-regulated CABINET_PHYSICS_SUBSTEPS=80 \
  ./haxeon/scripts/haxeon workspace test --workspace materia.workspace.json \
  --only cabinet-placement --no-test-cache
```

The positive integer override is retained in each trial's input; regulation
telemetry records the actual native substep count. `ApplicationSimulation`
preserves `SimWorldOptions.physicsSubsteps` as an immutable numerical floor when
building or rebuilding its world. Authored stability requirements may increase
it further. Default runs continue to derive their resolution from those
requirements.

The **80-substep** run reached regulation but still expired its force deadline.
Its final pre-fault second measured **0–8.46 N** interval means (mean **2.92 N**,
standard deviation **1.79 N**) and an **18.39 N** substep pair-load peak.
Telemetry confirms 80 actual native substeps. Together with the 40-substep
result, this does not establish numerical convergence or acceptable regulation;
finer stepping alone has not resolved the force variation.

The **160-substep** run also reached regulation and expired the same deadline.
Its final pre-fault second measured **1.01–5.09 N** interval means (mean
**2.82 N**, standard deviation **1.04 N**) and a **13.71 N** substep pair-load
peak. Actual recorded counts were 160. These three runs show smaller peaks at
finer resolution, but do not establish convergence or a sustained 3 N load band.

`force-fixed-reference` isolates the actual cabinet robot and contact grasp from
continued outer force updates. After an endpoint reading first enters the
requested band (at least ten force observations), it aborts the seating owner
and holds its last loaded joint references for **200** ticks, before any new
physics tick can apply the cancellation hold. Every tick verifies unchanged
references and retained grasp, and records fresh fixture/part loads. This is an
identification case with `accepted:false` and `identificationOnly:true`, not a
placement acceptance. Its 40-substep run retained the grasp for two seconds but
the last-second interval means still ranged **0.29–4.36 N**, averaging **1.25 N**
(standard deviation **0.74 N**). Thus load variation and unloading can occur
without ongoing outer force commands. The separate cancellation trial holds
measured positions and must never restore the loaded references.

Force faults now latch their stop transition once, avoiding repeated rebasing
on persistent bad feedback. Physical pad/wall and synthetic servo contract
checks pass. A fresh 40-substep cabinet run still reproduced the **68.16 N**
sampled overload after the force deadline, so latching alone did not resolve the
initial fault-stop transient.

The extended normal-cancellation case also passed its **200-tick** unchanged
measured-reference and retained-grasp checks. Its last-second interval means
ranged **2.34–13.01 N**, averaging **5.91 N**. These checks establish that no
further force-owner updates are required to hold the robot and retain the part;
they do not establish that rebasing all joint references unloads the fixture.

Acquisition-deadline failure now brakes the existing drive reference. Later
feedback/command faults can escalate that stop once, and cancellation retains
its measured-joint hold behavior. The seating parent also preserves an already
stopped child's terminal reference rather than applying another measured-joint
reset. Six physical pad/wall cases pass, including a loaded, deliberately unmet
force-band deadline that refuses acceptance and holds approximately **2 N**.
Synthetic contracts additionally verify feedback loss during deadline braking.

The full 40-substep cabinet rerun still failed the required 3 N regulation gate,
but stopped on the force deadline without the earlier overload. Its additional
**200** post-failure ticks retained grasp, unchanged references and available
feedback. The largest sampled counterpart load was **25.50 N**, net force
**1.54 N**, and torque about the part origin **0.00081 N m**, within the authored
limits. The fixture/part pair's recorded substep peak was **13.27 N**. This is
bounded evidence for that deadline-stop case, not for every fault or continuous
loads on every counterpart. Mean fixture support over the two seconds fell to
**0.62 N**, so stable seating regulation and grasp/contact drift remain open.

The full-plant fixed-reference trace now retains the measured tool FK and part
mount frame in the same handling coordinates. At ratio 100, the mount moved
approximately **0.65 µm axially relative to the tool** over the two-second hold;
actual tool translation was also below one micrometre. Increasing only the
friction impedance ratio to **1000** did not reach the fixed-reference hold:
the guarded place operation exceeded **60 N** (measured **61.18 N**). Its failure
artifact preserves the actual guard observation and whether cancellation was
entered, instead of losing the original failure behind an unmet test precondition.

The pinned MuJoCo NoSlip pass is being characterized separately. In the existing
fixed-pad, free-body friction fixture at ratio 100, three NoSlip iterations with
the default **1e-6** early-termination tolerance reduced two-second drift from
**6.47 µm** to **1.11 µm**. Thirty iterations at that same tolerance produced the
same result; thirty with tolerance **1e-12** reduced drift to **2.13 nm**. Normal
load remained within **0.01%**, with unchanged geometry, physical mass, friction
coefficient and normal compliance. This distinguishes the iteration cap from
actual convergence. With the same strict **1e-12** tolerance, one, three, five
and eight iterations produced **2.80 µm**, **0.454 µm**, **76.1 nm** and
**5.21 nm** drift respectively, including reset replay. These results motivate
a lower-cost profile comparison; they do not establish cabinet convergence.
NoSlip is a friction post-processing correction with its own
multi-contact stability and inverse-dynamics tradeoffs, not a physical pad
calibration or demonstrated cabinet fix. Application worlds can now opt in through
`SimWorldOptions.noSlipIterations` and `noSlipTolerance`; defaults remain disabled.
Public API, typed-option, reset/rebuild, enable/disable and impulse-consistency
tests pass, and the C descriptor layouts remain unchanged.

The full-cabinet NoSlip experiments exposed a solver-memory failure before the
regulated or fixed-reference operation could be qualified. MuJoCo reported
insufficient arena memory at **33.9695 s**, then a stack allocation failure with
**436** contacts and **1309** constraint dimensions. The regulated process did
not return normally and was terminated after that fatal diagnostic. The separate
fixed-reference experiment refused after recording an **8472.58 N** sampled
pair load, but that reading followed the capacity warning and is not valid
physical process evidence. These runs establish neither grasp improvement nor
safe contact dynamics. Backend resource sizing and containment of solver errors
must be fixed before repeating this experiment; increasing the iteration limit
or relaxing the load guard would not address the failure.

Solver-error containment is now covered separately. A native **576-contact-point**
stress fixture exhausts the arena and verifies a backend error, unchanged last
successful clock, rejected future steps/reset/live snapshots, and continued
access to a previously captured snapshot. Actual fatal stack allocations are
also intercepted in concurrent native tests, with pre-existing foreign error
handlers preserved outside backend scopes. Constraint/contact capacity warnings
and invalid-state warnings invalidate the world instead of being accepted as
physical observations. MuJoCo physics/session and six physical force-contact
cases pass with this boundary. Resource sizing for the cabinet remains open;
the containment tests do not establish that its NoSlip simulation can run.

`SimWorldOptions.solverMemoryBytes` now supplies an explicit arena/stack budget
without changing the physical model or solver tolerances. It probes an isolated
data allocation before committing; the capacity test rejects a one-byte proposal
while preserving the original moving state. With **64 MiB**, the 576-point
fixture executes all **20** steps, observes all **576** contacts and a finite
**43.70 N** pair-load peak, and replays after reset. Resizing an existing moving
state and persistence through topology rebuilds are checked separately. Native,
typed-option and four-platform binding audits pass.

Both cabinet NoSlip cases still exceeded **64 MiB** at **33.9698 s**, and now
returned a backend error before publishing invalid physics. Their logs remain
separate from the earlier fatal runs. Both **256 MiB** follow-ups also refused
with a capacity error at approximately **33.971 s**, with **2260** contacts.
A contact-distribution trace in the regularized solver observed up to **2266**
active contacts, all involving the controller; the fixture/controller pair
alone contributed **1115** contacts at one captured instant. This locates the
constraint burden in the compound part/fixture contact, rather than unrelated
background collisions. The **512 MiB** run with that older partition was
cancelled after the replacement partition completed its own fixed-reference
NoSlip experiment. Its physical outcome remains unestablished. With the new
partition, that two-second identification hold retained unchanged references
and the grasp, with mean raw support **1.880 N** and standard deviation
**0.024 N**. It did not accept seating or maintain the **3 N** target. Those
identification results preceded the successful eight- and thirty-iteration
nominal force trials and the sixteen-case eight-iteration campaign described
below; they remain separate evidence, not seating acceptance.
Failure diagnostics now
include contact count, remaining constraint count and arena size. Each trial
writes an input manifest before execution, clears stale failure artifacts and
preserves its already captured trace prefix if stepping throws. Thus a backend
error cannot leave an older failure report appearing to describe the new run.

The native `sim_mujoco_friction` fixture isolates regularized-friction drift in
a free workpiece held by fixed pads, with no controller or attachment. Changing
only MuJoCo's friction impedance ratio from **1** to **10 / 100** reduces its
two-second drift from **0.647 mm** to **0.0647 / 0.00647 mm**, with unchanged
normal load and balanced weight. This characterizes the pinned solver; it does
not establish a cabinet solver profile or physical pad calibration.
`SimWorldOptions.frictionImpedanceRatio` now exposes this setting explicitly;
it requires an elliptic-friction backend and a world clock of zero. Unsupported
backends/cones fail rather than ignoring it. The existing C descriptors retain
their layouts. Public-API tests verify the drift response, owner-thread checks,
invalid values, topology-rebuild persistence and replay after reset. The current
cabinet experiment uses elliptic friction with ratio **100** and a **0.2 mm/s**
final search, and retains its
raw load guards and independent post-release verification. Cabinet
force regulation, angular compliance, regrasp recovery and hardware execution
remain open.

`nativekit_sim_mujoco_grip_preload` is a separate identification executable in
the native test build. It measures a free **0.1533 kg** workpiece between two
force-driven **12 N** jaws against a stop, under fixed position references.
It reports load variation, actual slip, two-jaw contact and refusals for twelve
combinations of carrier mass, pad response and friction impedance. It uses a
simple 10 Hz position drive, rather than the cabinet robot's complete drive
model, and starts at the grasp; it is not pickup or assembled-unit evidence.
Build with `cmake --build simkit/build-assembly --target nativekit_sim_mujoco_grip_preload`
and run `simkit/build-assembly/sim_mujoco/nativekit_sim_mujoco_grip_preload` for JSON lines.

Replaceable pad contact response is now saved in each finger's component recipe
and exported on that physical occurrence. The **0.5 ms** default retains the
earlier contact response. Other values are explicit simulation assumptions until
calibrated. A **5 ms** cabinet-pad experiment exceeded the pickup load guard and
was refused; it is not enabled in the reference scene.

`ContactGuardedSkill` checks loads before starting and at every control tick.
The reference limits are **60 N** per counterpart body, **8 N** net force,
**0.5 N m** torque about the body-frame origin, and **30 ms** observation age.
The counterpart load sums individual contact-force magnitudes, so splitting a
contact patch or applying opposing contacts cannot hide load through vector
cancellation. Unavailable, invalid, stale or repeated feedback prevents further
child commands; an overload aborts the active motion. The guard does not issue
a gripper opening command. These are reference study settings, not supplier
ratings. They are checked at controller ticks, not continuously between ticks.

The evaluation also omits both physical standoffs in a missing-support case and
applies a real **12 N downward, one-tick disturbance** after 20 mm of carried
transport in an overload case. Both must refuse acceptance and retain the grasp;
the missing-support case must never issue the release sequence. Reports retain
the actual support-force and pose observations that authorized release, plus
each step's guarded peak counterpart load and fresh-observation count.

Additional trials deliberately approach **1.5 mm** off target or with a
**0.03 rad** heading error. They must execute a measured corrective reapproach
and pass independent seating verification at the true datum. A **6 mm** offset
must be refused as outside the recovery envelope while retaining the grasp.
`CABINET_TRIALS=coarse-approach,rotated-approach` selects named trials for focused
debugging; omitting it runs the sixteen-case qualification matrix. Solver-identification
experiments remain available through explicit names and retain their success
gates even when they currently fail. They are not silently treated as passing
refusals or included in the default qualification selection.

Integrated scene artifacts use **v42**, combining main's v41 controller/tool
format with guarded placement and seating regulation. Older consumers must
reject these execution requirements. Rebuild the editor and regenerate exported
`.mtrg` artifacts together when upgrading. The archived placement qualification
below predates this integration and must be requalified against the new runtime.

The **v34** baseline passed the complete serial **16-case** evaluation: **11**
placements accepted and **five** negative controls refused. Accepted position
errors were approximately **0.014–0.036 mm**. That complete run predates the
experimental force-regulated cases and does not validate their execution.

Generated free workpieces use the same authored collision pieces as assembly
links, with their CAD centroidal inertia and centre of mass shifted into the
body frame. Edited mass scales the tensor. Free editor objects without exported
mass properties use a uniform bounding-box approximation. The previous unit
inertia fallback and enclosing box for generated preview parts did not model
their rotational response or bores correctly; results from that earlier model
are not validation of the corrected bodies.

These trials use known live poses and simplified rigid
geometry. They do not establish vision accuracy, hardware performance,
robustness to unknown poses or end-to-end cabinet assembly. Placement still
rests the module on support tops; it does not install screws. Fastening,
flexible wiring and electrical acceptance remain open.

`machinekit.component.DrilledCollision` constructs conservative convex solids
from rectangular drilled stock or hollow cylinders. The current candidate
partitions stock into nearest-bore cells and removes each intersecting polygonal
hole using radial wedges. Every hole is subtracted from every intersecting cell,
so overlapping, contained and coincident bores still remove their union. This
avoids extending each tangent cut through remote stock. Independent native
material-grid checks and bore/cavity gauges pass; the backplate has **464**
pieces instead of **575**. The named 16-case contact-stop baseline passed with
this partition: 11 accepted placements and five expected refusals. The
selected nominal run passed at **0.00338 mm / 0.00000007885 rad** after release
and recorded a maximum of **640** active contacts, compared with **2230**
in the earlier nominal run. The selected regularized force trial still exceeded
its acquisition deadline. Strict NoSlip force profiles subsequently passed the
complete nominal pickup, acquisition, regulation, release and retreat sequence
at both eight and thirty iterations. They held the instantaneous **3 N ± 0.25 N**
band for **0.25 s**, with measured forces **3.07671 N** and **2.90485 N**,
respectively. Final seating errors were **0.004015 mm** and **0.004278 mm**.
The force owner now applies its terminal hold before the placement runner submits
release. The named force-profile campaign also passed all **16** original variation and
negative-control inputs: **11** accepted placements and **five** correct refusals.
The largest accepted position error was **0.004020 mm**. All report scene hashes
were verified against their archived `.mtrg` bytes. This qualifies that profile
for these selected simulated inputs, not arbitrary poses or hardware.

Those grid checks exposed a native convex collision-query defect: a small
sphere wholly inside an oblique prism could be reported clear even though
signed distance measured **0.215 mm** penetration. Convex collision checks now
use signed distance, as geometric inflation already did. A native regression
reproduces the old refusal to detect penetration and passes with the fix; the
four native collision suites pass, including clearance restoration and margins.

Polygonal holes lie inside their CAD circles and outer cylinder polygons enclose theirs, with a default
maximum radial approximation error of **0.01 mm** in this millimetre-based
example. Overlapping holes are subtracted as a union. These pieces require no
voxel decomposition or inflation that could close a small bore. Gauge tests
query the native collision backend: a centred gauge must fit, and the same
gauge shifted into surrounding material must collide. The assembly snapshot
adapter preserves these same authored pieces for independent fixtures.

## Seating qualification and next experiments

The bounded contact-stop handoff passed the original **16-case** baseline
with the 575-piece partition: **11** accepted placements and **five** correct
refusals. This named selection does not cover the experimental force cases.
The corresponding baseline with the new 464-piece partition also passed.
The earlier version without
executor updates reached physical rest but left the motion session stopping
and refused release with `Program aborted`. Braking now updates that owner
until it reaches idle, without replacing references with deflected measured
joints.

Keep the qualified force profile as the repeatable assembly baseline. Use the
recorded instantaneous load, interval means and substep peaks to investigate
further contact-generation changes without changing the release gate.
The regularized force experiment with bounded contact stopping still missed
its **3 N** settling deadline. The instantaneous load-band gate remains
closed; neither interval averaging nor a larger solver arena constitutes
force-regulation acceptance. The strict NoSlip nominal results above establish
that gate for their selected profiles; the sixteen-case variation campaign also passes with the eight-iteration profile.

### Experimental SDF collision investigation

`simkit/sim_mujoco/bench/drilled_sdf.cpp` independently probes an analytic
centred through-bore plate with a sphere. It checks known clearance and
penetration poses, analytic distance/gradient values, native interface normals,
and copy/reset replay. Static queries use an explicit gauge mass and consistent
sphere inertia to keep compiler inertia limits separate from geometry scaling.
`--loaded` adds physical one-second top/wall tests at the authored scale, with
a primitive-box top reference. Neither mode establishes cabinet acceptance.

The pinned MuJoCo SDF descent has a fixed minimum line-search factor of
`1e-4`. Increasing descent iterations from 10 to 40 did not resolve the shallow
contacts missed by this fixture. An isolated comparison reduces just that
factor to `1e-8`, then tests a candidate that scales both initial and minimum
factors to the local intersected AABB extent, using double precision epsilon
for the latter. Copied engine objects link into separate executables; neither
vendored MuJoCo sources nor the production backend are modified.

Build and compare using an existing Ninja SimKit build:

```sh
cmake --build simkit/build-assembly --target nativekit_sim_mujoco_drilled_sdf --parallel 4
python3 simkit/sim_mujoco/bench/compare_sdf.py \
  --build-dir simkit/build-assembly --output-dir /path/to/separate/sdf-evidence
```

Each geometry scale covers 18 configurations (20/50/100 starts, 10/40 iterations,
three proportional penetration depths), each with 78 poses and three replay
sweeps. Reported misses count poses in the first sweep; all three sweeps must
agree. At scales 0.1, 1, 10 and 1000, unmodified MuJoCo missed **490, 194, 14
and 0** positive poses respectively. The smaller fixed factor passed all four
scales without missed or false contacts or interface-normal failures. Raw
JSONL and copied candidate sources are retained by the comparison script.
The scale-relative candidate also passed all four scales with zero misses,
false contacts or interface-normal failures. At the original scale its measured
query time was about 3.6 times the stock solver in this run; these timings were
collected under concurrent workloads and are not a controlled performance claim.

This supports investigating a general MuJoCo numerical improvement. The subsequent tests below extend this to additional primitive/SDF pairs,
rotated and offset geometry, loaded dynamics and the current convex partition;
they do not establish a candidate suitable for adoption. The interface normal uses the original gradient
witness, recovering MuJoCo's half-penetration shift of the stored contact point;
surface-normal deviation is recorded separately from interface correctness.

The `scale-sqrt` variant stops at `sqrt(DBL_EPSILON)` times the local scale.
It also passes the static poses, but loaded tests expose lateral drift with the
generic SDF search. With the same 5 ms contact time constant, 0.5 ms timestep,
1 g sphere mass and matching inertia, the primitive top passes both start-count
settings. Across the six loaded cases, the stock SDF fails four and `scale-sqrt` fails
three; the two primitive references pass for both variants. These are recorded
failures, not relaxed gates. The initial 20 ms default-contact experiment also
failed the primitive reference's penetration limit and is retained separately.

`sphere_center_candidate.inc` explores a separate exact-SDF sphere kernel. It
queries the centre distance and gradient directly, constructs a single contact
from the closest surface and sphere, and avoids randomized-start descent.
It passes all static poses at all four scales, both at the origin and with a
45-degree Y rotation plus world translation. It also passes all six loaded
cases in both poses. The untransformed SDF top matches the primitive reference's
support force, penetration and residual speed; peak contact count is one.
Observed static and loaded query times are substantially lower than the generic
SDF search in these fixtures, not a cabinet-wide performance result.

```sh
python3 simkit/sim_mujoco/bench/compare_sdf.py \
  --build-dir simkit/build-assembly --output-dir /path/to/sphere-evidence \
  --variants sphere-center --loaded --transformed
```

This specialization assumes an exact plugin field. It does not establish a
valid contact manifold for arbitrary concave geometry, approximate/voxel fields,
larger spheres bridging opposite bore walls, or box-to-SDF collision. It remains
isolated from the production backend. Broader manifolds and cabinet-relevant
primitive pairs are the next investigation; these results do not justify
replacing the cabinet's current convex partition.

### Cabinet-relevant shape and manifold checks

The benchmark's `--shapes` mode adds frictionless 1 g boxes, cylinders,
horizontal capsules and a 2 mm-radius sphere bridging the 1.7 mm-radius bore.
`CabinetAssembly collision-fixture DIRECTORY` exports the actual
`DrilledCollision.plate` implementation as 32 MuJoCo convex meshes and a geometry
manifest. The comparison validates the manifest and actual vertex bounds before
loading it; both representations have a 20 x 12 x 3 mm plate centred at Z=0.

```sh
# Run the compiled cabinet example with: collision-fixture /path/to/partition
python3 simkit/sim_mujoco/bench/compare_sdf.py \
  --build-dir simkit/build-assembly --output-dir /path/to/shape-evidence \
  --variants stock sphere-center --loaded --shapes \
  --partition-dir /path/to/partition
```

At 100 SDF starts, the one-second loaded results are:

| Fixture | Stock SDF | Sphere candidate | Production partition |
| --- | --- | --- | --- |
| Box on plate | Refused | Refused | Passed |
| Cylinder on plate | Refused | Refused | Passed |
| Horizontal capsule on radial seam | Refused | Refused | Refused |
| Sphere bridging bore | Passed | Refused | Passed |

The primitive-box top references pass for the box, cylinder and capsule. The
sphere candidate's bore-bridging failure establishes why its single-contact
construction cannot replace the generic concave manifold. Its box/cylinder/
capsule results use the unchanged generic SDF path, not a newly implemented
kernel for those shapes. Candidate failures cause a nonzero comparison exit
and remain visible in the raw JSONL and summary.

The production capsule's radial-seam control drifts **0.56218 mm**. Moving its
initial Y position **0.4 mm** away from the seam reduces drift to
**0.0000492 mm** and passes both start-count settings. Thus the benchmark also
exposes a convex-partition contact issue for this particular smooth probe; it
does not declare all partition contacts qualified. Switching to MuJoCo's older
libccd routine (`--legacy-ccd`) does not resolve it and introduces additional
refusals in the box/cylinder references. Keep the default collision routine.

The first partition export mistakenly used +3 mm as its upper endpoint. Those
partition results are explicitly marked invalid and are superseded by the
validated -1.5/+1.5 mm fixture; none of the table uses that run.

Decision: retain the current convex representation for the qualified controller
placement. Do not adopt the sphere specialization or expose a production SDF
shape on this evidence. A whole-placement SDF comparison is gated on a candidate
that first passes these representative geometry and manifold checks; there is
currently no such candidate. Contact generation across partition seams and
multiple SDF surface contacts remain concrete research targets. The complete
sixteen-case force-profile campaign above supports continuing assembly work
without making that research a prerequisite.

Add compliant alignment/insertion and bounded regrasp recovery to the measured
reapproach baseline. Introduce perception error separately from physical pose variation.
Use this deterministic baseline and its acceptance check to compare a learned
recovery skill under uniform versus success-guided task sampling. Add fastening
only once seating succeeds over a substantially larger variation range.

## Full implementation scope

`assembly-plan.json` retains all eleven stages and their completion gates:
product definition, cell preparation, realistic seating, perception, fastening,
whole-backplate assembly, harness installation, enclosure closure, acceptance
testing, hardware transfer, and reliability/learning. Existing tests prove the
concept recipe and simulated controller placement; they do not prove the
remaining stages. Real supplier parts, electrical test criteria and a physical
cell remain required inputs for product-specific and hardware acceptance.


## Saved physical simulation profile

Scene schema v46 preserves numerical settings in `project.simulation`. The
physical reference scene authors MuJoCo, a 2 ms control tick, an eight-substep
floor, NoSlip 8 at tolerance 1e-12, a 128 MiB solver arena and applied contact
windows. These are reference inputs, not a passing cabinet qualification.
Mechanical stability requirements may increase the actual substep count.

Artifact loading and document sessions preserve this profile. Application
simulation uses its timestep unless explicitly overridden and merges explicit
constructor solver overrides by field. A backend mismatch refuses the build.
Background preparation preserves the same settings. Diagnostic CLI timestep and
NoSlip arguments remain explicit overrides, recorded separately from the saved
scene. Older scene artifacts must be regenerated; frozen evidence retains its
original schema and native bundle.


The saved profile optionally accepts `jacobian: "auto"`, `"dense"` or `"sparse"`.
The physical diagnostic CLI accepts the same optional fourth argument after
report path, NoSlip iterations and timestep. This selects matrix representation;
it does not replace NoSlip precision or qualify the cabinet joint. The measured
sparse startup path is about 2.15 times slower than automatic storage and is
not adopted for this cabinet. See `SCREWDRIVER_INTEGRATION.md` for the isolated
factorized NoSlip experiment, its strict comparison discrepancy and the
remaining full-cell qualification gates.
