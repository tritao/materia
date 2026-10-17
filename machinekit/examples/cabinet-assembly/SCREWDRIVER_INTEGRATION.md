# Cabinet integration with the shared screwdriver

**Current scope:** [SCOPE.md](SCOPE.md) defines fidelity, remaining work and
completion criteria. It supersedes the full-cell physical-fastening gates below.

## Current planning integration (2026-10-17)

Main was merged at `8200af2e1`, preserving its shared screwdriver and safety
implementation. Planning now uses the shared `PlanningScrewdriver` adapter and
explicit process-entry option on `ScrewdrivingRunner`; default physical execution
keeps its existing path. Cabinet pickup, controlled entry/feed and accepted
retention all use the existing canonical KinematicCell attachments. The former
`CabinetDriverContact` owner and native/canonical synchronization are removed.

Planning geometry starts with boxes/convexes and harness capsules. Only tight
margins and named mating interfaces refine to authored CAD solids. The shank
still checks through-bore material; head seating is bounded by the actual CAD
seat check. Unrelated pairs retain the 1 mm clearance. Planning exports use robot
envelopes and omit Inspector face annotations; semantic thread packets remain.
No MuJoCo engine branch, vendor pin or remote branch is changed.

The continuous workspace gate includes closure and a final electrical
failure/retry with one unit record. Migration `7410bfa89` passes 29 selected
cabinet/shared workspace entries; the post-commit whole-cabinet run passes every
functional assertion in 169.95 s. The 60 s whole-run and approximately 10 s normal
test budgets remain open. Whole-run CPU sampling attributes 61.5% to CollisionKit
and 10.4% to HashLink. The selected application regressions now pass, including
registration, feeder and blow-feed on both backends. Commit `152025247` corrects
stale catalog-torque assertions and the numerical fixture's second dynamic screw;
current test names and times are in README.md and the SCOPE.md landing summary.
The retained placement qualification and shared screwdriver bench stay separate.
The historical sections below are not current completion gates.

This document tracks integration ownership, implemented checkpoints and the
remaining acceptance adapter. The original comparison used screwdriver commit
`9bae25674` and cabinet commit `602d47192`; the checkpoints below supersede that
comparison where implemented.

## Scope transition (2026-10-16)

Last pre-proxy continuous development run: all 36 recipe operations and twenty native/canonical attachment checks passed at 895.32 modeled seconds, then the serialized unit-record assertion failed; 2798.09 s wall, exit 1. No repeat of this slow run.

The continuous development entry reached all five actual module placements but
its driver return selected a clear IK endpoint without finding a connecting
route. Dock and screw air adapters now share route selection across distinct
seeded IK solutions: direct paths first, then the existing bounded RRT search.
Independent FK, full CAD edge checks, copied route endpoints and revision guards
remain mandatory. The registered terminal fixture now includes actual driver
exchange and first-presenter return (47.55 s). Continuous controller exchange and
both screws pass in 30.95 s; nominal plus missing-second-screw execution passes
in 26.95 s. This fixes cabinet motion adapters; shared screwdriver runner/model,
MuJoCo pin and acceptance margins are unchanged. Full extended execution and
full-source runtime qualification remain open.

The new continuous development entry exposed inadequate terminal kit access:
arm link 2 passed only 0.656 mm from an empty drive-x tray rail, below the 1 mm
clearance. The terminal tray now has a separate (-300, 500) mm lane. Actual
small-gripper exchange, pickup/capture and placement pass with preceding modules
declared seated and their empty trays retained (36.31 s workspace-profile
fixture). This fixes authored cell geometry without relaxing the margin; full
continuous execution remains to qualify.

The reference inspection/electrical/release process recipe now checks identified
numerical outcomes: eight continuities, isolation, bus voltage and four device
responses. Limits and durations are explicit illustrative concept inputs. The
live adapter corroborates module/screw/harness ownership and mating; measured
failures consume modeled test time without completing acceptance. Wrong source,
unit, clock, operation, generation or test window refuses before time advances.
Each program/result and detached process receipt now binds an explicit unit ID.
Connection rework revokes testing/release, and returned numerical process results
are detached from internal records. Pure policy/limit faults pass in 0.38 s;
scene-backed installation, continuity/clamp faults, stale replay/generation,
missing attachment refusal and rework recovery pass in 27.75 s. Both have
workspace profiles. This isolated process fixture prepares preceding seating and
shared-model screw results; full continuous closure/acceptance qualification and
full-source runtime remain open. No shared screwdriver or MuJoCo changes.

Native work fixtures now follow live canonical work poses at a released process
boundary, through existing SimKit object-pose APIs. Their bodies are preserved;
accepted screw carriers/offsets persist and update on the next native tick.
Committed screw poses derive from measured threaded-member frames instead of
construction-time world poses. Later shared-runner plans use the live work and
presenter transforms. The twenty-job observed-fixture relocation test passes
translation plus rotation between two actual controller phases, unchanged native
identities and synchronization clocks, CAD/COM conversion, retained screw
following, supply presence and second-screw execution at the moved target
(165.85 s wall / 81.14 modeled seconds). This is an isolated fidelity-boundary
fixture; actual populated-panel carrying remains a separate gate and integrated
plate/cover fastening is still open. Nominal plus missing-second-screw regression
passes in 24.35 s. No SimKit, shared screwdriver or MuJoCo implementation/pin
changes. Full-source runtime remains outside the seconds-only workspace target.

Explicit fastening phases now preflight only their requested screw identities,
seating and recipe guards, then reuse the persistent shared runner/contact owner.
Unknown, duplicate, previously accepted, unseated or recipe-blocked jobs refuse
the entire phase before motion. Runtime failures prevent implicit retries while
retaining earlier accepted attachments. The whole-cabinet backplate continuation
now selects only its twelve module jobs; panel recipe receipts use enclosure
mating targets. The twenty-job development fixture executes the two controller
screws in separate phases with actual pickup/entry, modeled tightening and
native/canonical attachment checks. The gate passes in 179.34 s wall / 81.15
modeled seconds; it remains outside the workspace suite. The fixture mapping
above supersedes that adapter gap; actual later panel fastening and full closure
qualification remain open. This changes cabinet adapters only; shared screwdriver runner/model
ownership and implementation are unchanged.

Populated-backplate handling now passes an isolated planning-stage fixture:
qualified panel/enclosure pose inputs, four measured cup/material contacts,
explicit presence/release/seal feedback, actual lifter exchange, certified lift,
carry, seating and retract on one clock. All 38 attached modules, supports,
screws and harnesses retain their relative transforms. Pickup faults preserve
the fixture and clock; tool/contact changes while carrying refuse. An obstacle
at a lifted screw head confirms retained screw CAD follows its canonical
attachment in collision queries. The fixture declares preceding module seating
and prepares shared process-model fastening results; it does not qualify their
continuous execution or native fixture migration. It passes in 83.97 s wall /
201.48 modeled seconds, peak 968 MiB, and remains a development gate because
runtime still misses the seconds-only workspace target. Cover transfer,
phase-scoped fastening, native fixture following and closure recipe execution
remain open. No shared screwdriver runner/model changes in this step.

Whole-product closure inputs now reuse the shared CAD discovery and packet
builder for twenty actual screws, including four plate and four cover jobs.
Cover bosses expose their top 10 mm as M3 thread while retaining their 118 mm
through-bored geometry; all product fasteners find their intended support with
9 mm engagement (1.60 s). The whole source retains the fitted controller/support
subtree on a separately staged plate, keeps cover/modules/harnesses in their kits,
and passes initial arm clearance plus eight closure approaches/independent FK
(22.48 s). The existing twelve-job backplate source still passes (13.47 s).
A fourth, four-cup lifter uses the existing typed vacuum controls and pressure
feedback. Its actual CAD dock transfer and panel approach, including the installed harness
set, pass (55.33 s), after
moving the dock and adding a standoff to clear the real forearm. This earlier gate is tool
preparation; the populated-panel planning fixture above supersedes its capture
boundary but does not establish full closure completion. Phase-scoped
runner execution and moving native fixture/retained-body poses remain open
cabinet adapters; shared screwdriver runner/model ownership is unchanged.

Harness planning now provides eight distinct sockets/routes with retained
backplate attachments and shared-clock operator installation. The route/access
query uses actual CAD, checks all installed harnesses and keeps every segment
checked except the declared endpoint/socket contacts. Missing or wrong kit
identities block the recipe without changing the current operation; earlier
attachments survive. Explicit disconnect/reconnect rework revokes downstream
inspection/acceptance. This is a process-state transition, not flexible routing
physics or a qualified robot carrying path. Reference kit observations and
handling durations remain assumptions. Later arm motion sees installed route
geometry through the common owner. The continuous development entry calls this
after module fastening; its extended execution remains unqualified. The isolated
stage-seven nominal/fault/rework fixture passes in 24.65 s and route/access
checks in 1.79 s. Pose-input CAD placement still passes in 30.28 s with the added
kit geometry. No MuJoCo code, pin or fastening model changes.

Placement now takes explicit full 3D module/fixture pose inputs instead of
reading canonical truth for motion targets. The shared process-layer validator
uses the existing frame tree and sensor metadata, rejects invalid source/frame/
clock identities, stale or repeated inputs and excessive propagated error,
and qualifies batches atomically. Canonical capture, collision and seating
checks remain independent. The reference producer is synthetic, with declared
accuracy/calibration assumptions; no sensor-physics work or detector is added.
Freshness is checked at operation start with static trays/fixture. The full
perception-enabled twelve-screw continuation and final runtime gate remain open.
The generic pose suite passes in 0.009 s. The real-CAD placement gate passes seven
input refusals without state changes and a displaced, observation-biased power
module capture/seating in 33.38 s; both are workspace tests.

The first complete backplate continuation passes: five kit pickups plus the
prepared controller, actual large/small-gripper/driver transfers, twelve shared
fastenings, native/canonical retained-pose agreement and every module recipe
operation. It takes 449.65 planning seconds / 906.06 s wall (peak 3.4 GiB).
It remains a development gate because that runtime misses the workspace target.
This establishes functional stage-six execution; perception now has a placement
input adapter. Harnesses, enclosure closure, acceptance and final integration
qualification remain open.

KinematicCell now flushes its private collision pose cache before queries,
while canonical observed poses/attachments stay immediately available. Its
observation/descendant/detach/sweep regression passes in 0.019 s. Cabinet screw
air commands additionally retain one query scope through endpoint IK, route
planning and qualification. Shared screwdriver runner/model ownership is
unchanged; no MuJoCo changes or physical fastening gates were added. The
optimized two-screw regression passes in 43.92 s / 67.05 modeled seconds;
optimized full-backplate runtime remains unmeasured. The isolated nominal plus
absent-second-screw regression also passes (37.51 s), with its first attachment
preserved after refusal.

A shared cabinet endpoint helper now serves both dock moves and screw air
motion: deterministic full-frame IK candidates must clear actual CAD collisions
before the shared path planner is called. This removes the inconsistent policy
where dock motion could retry an elbow branch but screw motion accepted the
first obstructed branch. The prepared twelve-job endpoint gate passes all 24
pickup/work approaches with separate CAD FK and no executed-state mutation
(35.25 s). This is preflight, not twelve-screw completion.

Planning recipe integration now binds actual job programs, named supports,
cycle budgets and rework generations. It records executed placement residuals
and both released screw attachments before completing each module operation.
The explicit `planning` report domain cannot substitute these receipts for
simulation/physical clamp and withdrawal acquisitions. The existing acquired
qualification tests and new shared-process-driven recipe tests pass together
in 0.28 s. Prepared fixture/support/controller inputs remain declared boundaries.

Shared `JointScrewdrivingMotion` now optionally plays a prequalified waypoint
route; every edge qualifies before the first is executed. Cabinet screw air
moves reuse RRT-Connect, while contact remains with the physical primitive.
Shared motion/stop tests pass in 0.23 s. This is screwdriving-worktree-owned
adapter code; no additional screwdriver runner or torque-angle model was added.
The prior full-backplate run placed all six modules but refused the first screw's
straight air chord at the backplate; the routed continuation is still unqualified.

Initial local contact fixtures/screws now use the existing SimKit topology
batch, avoiding repeated native-model compilation during setup. No engine work
or runtime scene reset is involved. The prepared twelve-job missing-third-screw
test passes: both controller attachments survive and missing/downstream screws
remain unattached (98.36 s, peak 2.7 GiB). It remains a development test pending
runtime reduction. Shared screwdriver runner/model ownership is unchanged.
The continuous planning scene has executed all six placements and the three-tool
transfers; twelve-screw completion and recipe receipts remain open. Two earlier
continuations received SIGTERM from the system's earlyoom service under memory
pressure; they are not fastening results. Subsequent heavy checks run serially.

The cabinet motion adapter now uses the existing shared RRT-Connect search
for a blocked free-space joint chord instead of imposing obstructed Cartesian
midpoints. Returned source-coordinate edges are requalified before playback;
current-pose collisions refuse before any endpoint search or movement.
CollisionKit retains explicitly checked stationary pairs without traversing
all fixture pairs. Its loop/tree identity tests and all four native tests pass;
the continuous two-screw gate passes in 49.65 s / 67.33 planning seconds.
No MuJoCo engine or ABI change is involved.

The whole-backplate coordinator now preserves one executed attachment graph
through module capture, seating and the three-tool changer. Gripper configuration
changes use CAD joint FK and swept geometry; named compliant pad contacts remain
process assumptions. Tray/support planning clearance is 0.02 mm within the
existing 0.5 mm seating tolerance, without a force or slip qualification.
Unseated jobs refuse before a native contact owner is allocated and are checked
again when execution starts. This is a cabinet adapter; the shared screwdriver
runner and its process model remain owned by the screwdriving worktree.
The later complete-run checkpoint above supersedes this earlier twelve-screw
execution gap; acceptable full-backplate runtime remains open.

The source scene builder now accepts an explicit module subset and reuses the
same shared fastening discovery/program/staging path for every module. The
prepared whole-backplate scene supplies twelve actual screw jobs/presenters;
five loose modules stay on real tray datums, while the controller and reference
supports start fitted. A third actual gripper configuration addresses the
terminal housing's smaller aperture through the same changer/service stack.
Layout reach/FK and prepared-scene tests cover these inputs; continuous module
placement, the extra dock transfer and the twelve-screw continuation remain open.
No additional screwdriver runner or tightening implementation was introduced.

The `cabinet-continuous` gate now carries the actual tool-exchange planner,
executed attachment graph, captured tool calibration and clock into both shared
screw runs. The local contact owner takes its driver root and world poses from
that executed scene. Loose screws remain physics observations until an accepted
process result attaches each to its named support in both scene owners.
The nominal gate passes in 71.81 s wall / 67.33 planning seconds. It starts at a
declared seated-placement boundary, with the existing contact campaign retained
separately. The missing-second-screw gate checks preservation of the first
attachment. This connects the previously separate exchange and fastening gates;
whole-backplate execution and planning-cost reduction remain open. Shared
screwdriver execution remains owned by the screwdriving worktree and is unchanged
by this continuation adapter.

Dock preflight now preserves the selected joint endpoint through playback.
It previously solved IK again and could choose an obstructed elbow branch.
Reference-branch retries and every played joint edge still pass the actual CAD
collision certifier. The driver first clears its collar before reorienting.
Successful proofs are reusable only for identical ordered endpoints, active
screw identity and scene revision; new observations invalidate them.

`CabinetToolSet` now declares a reference robot master, matching tool halves and
the actual gripper/driver payloads. Services cross explicit typed interfaces;
unmapped services still fail the existing end-effector checks. Cobot mounting
uses the declared EOAT mount instead of assuming `tool/plate`; the built-in
single/dual grippers now declare their mount. Cabinet IK calibrates flange-to-TCP
from the actual scene, including the changer stack. The local native driver root
and TCP are also resolved from scene declarations. The normal controller gate
now uses this changer-mounted driver and passes nominal/missing-second-screw in
40.12 s. Both tool configurations and the shared lock/runtime transaction pass
their CAD check in about 5 s; existing end-effector regressions pass in 10.43 s.
The separate `cabinet-tool-exchange` gate now certifies actual full-arm dock
paths and transfers the real gripper/driver solids at their measured mates in
one scene. It uses the existing changer transaction and preserves parked-tool
poses. Its nominal plus seating/obstruction faults pass in about 64 s
(19.48 nominal planning seconds). It starts at a declared seated-placement
boundary; its final state now feeds the two-screw runner in the continuous gates above.
Dock retention is a planning/process assumption, not contact qualification.
Supplier lock/payload ratings and connector implementations remain stage 10
inputs. The motion adapter's optional attitude tolerance matches the cabinet's
50 microradian IK acceptance; its default remains unchanged. That shared adapter
is screwdriving-worktree-owned code.

The new `cabinet-controller-sequence` workspace gate uses one persistent local
contact scene and the existing shared runner for both actual screws. Full CAD
arm air paths use joint speed/acceleration limits; local CAD driver dynamics
cover pickup and geometric entry. `ProcessScrewdriverHandoff` then keeps that
runner and model on the planning clock through tightening and withdrawal,
without native ticks. On the return to contact fidelity, feed/spindle map back
to rest with `setJointPositions`; the local tool sensor sampler restarts,
while bodies, attachments, native time and the cabinet planning clock persist.
This explicitly omits release/braking dynamics. The nominal sequence passes in
about 31 s including CAD generation, at 40.51 planning seconds (13.15 modeled
tightening). The normal workspace gate includes nominal plus absent-second-screw
execution and passes in 51.01 s; the fault preserves the completed first screw.
It starts seated with the screwdriver fitted; placement and tool exchange are
still open integration work. This supersedes the slow dynamic-arm process gate
below, and changes shared screwdriving-owned output/motion adapters.

The default cabinet reference now explicitly selects the existing shared
`process_model` mode: identified-body pickup and geometric engagement, modeled
torque/angle, and member attachment on success. The existing shared simulated driver has a small explicit `processClocked`
option for this mode: program angle/speed follow the session clock, with modeled
feedback distinct from actuator measurements. This code is owned by the
screwdriving worktree. No cabinet-only runner was added. The optional physical scene remains historical and is not a gate.

The bounded spindle check used pinned MuJoCo `b8f6aa6`: reference rotor
[Maxon RE25, 10.5 g cm²](https://www.maxongroup.com/maxon/view/product/motor/dcmotor/re/re25/118755)
with an assumed 20:1 ratio gives armature `0.00042 kg m²` (not supplier calibration).
CAD-only braking oscillated at 1 ms and 0.1 ms; armature settled at both with
peak effort 0.012 Nm. All four small shared loaded/control fixtures passed in
2.12 s: both handed loaded joints accepted and retained ~60.15 N after stop;
unloaded controls correctly refused reversal. No engine or pin changes.

The default reference now executes both controller screws continuously, each
from its own wired presenter. Both identified bodies pass their own runner
result and remain on their independently named supports/seats. This integration
test passes at 65.12 simulated seconds / 95 s wall including CAD checks and
setup. It still starts seated with the screwdriver fitted, and its dynamic arm
execution is too slow for the intended normal test gate. Next is continuous
placement plus tool change with kinematic motion/collision execution; the
shared process nominal/five-fault regression already passes in 0.43 s.

Final legacy full-physics run: refused on tightening-result timeout at 57.918 simulated seconds / 3764 wall seconds (exit 1); no further full-cell physical fastening runs.

The shared driver's `continueProcess()` now hands an already retained screw and
qualified entry to `ClockedTighteningProcess`, adopting its existing model. The
caller advances the remainder on the planning clock without native ticks. An
accepted, stopped release commits the modeled seat and named-member attachment;
the native pose follows if physics resumes. The regression covers nominal and
four process faults, duplicate/premature handoff, changed work and reset
invalidation. The cabinet still needs to connect this bounded handoff to its
continuous motion/tool-change scene. This is shared screwdriving-owned code,
with modeled process feedback and no clamp or hardware-stop evidence.

`robotkit.planning.KinematicCell` now supplies the fast continuous planning
scene: pose-preserving attachments, a shared planning clock and CollisionKit
swept translation checks. The two-tool exchange fixture uses the existing
`ToolChangeTransaction` and passes nominal/capture/cycle/thin-obstacle checks
in 0.016 s. It does not yet prove cabinet IK, robot-link clearance or the
combined placement/fastening sequence; those are the next integration work.

The CAD planning bridge now uses `AssemblySimulationBridge.collisionPieces`
directly, retaining authored bores and cavities with explicit SI conversion.
The cabinet fixture checks gauge passage through the actual controller,
support and backplate holes, refuses an offset gauge against material, and
moves the controller without moving its prepared supports. The actual arm,
joint limits and driver TCP also pass full-frame socket IK / independent FK
for both screws; an unreachable or invalid target preserves accepted arm
coordinates. These combined checks pass in 1.76 s. Robot-link path clearance
and connection to the shared process owner remain open integration work.

Shared `KinematicScrewdrivingMotion` now separates move qualification from
playback: a planner callback runs before each requested move, and playback
commits constant-attitude pose samples without per-tick IK or motor dynamics.
The screw-stop workspace fixture covers preflight refusal, controlled stop and
pose-owner failure propagation. It supplies planning rest only, never hardware
stop evidence. Connecting this adapter to the cabinet's certified robot paths
and existing physical pickup/entry handoff remains open.

`CabinetPathPlanner` now uses `CellCollisionSnapshot`, the shared named screw
contact policy and `CollisionPlannerSpace` for actual full-robot path checks.
Both pickup approaches and carried-screw air paths pass; observed screw
geometry is updated between operations. New obstacles remain checked after
pickup, and nonfinite/out-of-limit arm coordinates are refused. The path
fixture passes in 22.21 s including CAD generation, without a physics engine.
The contact pickup/retract section is explicitly outside this air-path proof;
its nominal handoff and first completed-screw pose are declared test boundaries,
not fabricated physical or process measurements. Playback must follow the
certified joint interpolation, and process coordinates remain held at the
source snapshot. Physical handoff, tool exchange and continuous execution
remain open; reference-pose or endpoint checks alone cannot close those gates.

`CabinetPathPlanner.motion()` now uses shared `JointScrewdrivingMotion` to play
the certified joint interpolation in its full CAD state. Both screws' air
motions share one planning clock, actual held-body FK, and independent socket
endpoint FK checks. A newly observed scene invalidates outstanding playback
before another sample; failed certificates preserve the accepted state and
clock. Planning stops and pose-owner failures are covered in `screw-stop`.
Contact moves are refused by this air adapter and remain with their physical
primitive. The three-second air-motion clock uses reference 1 rad/s joint
speeds, without acceleration or hardware cycle-time qualification. The
post-pickup and first-seat boundaries are still declared test inputs; physical
handoff, process continuation and tool exchange remain to be connected.

## Main integration checkpoint (2026-10-16)

Integration uses committed local main `4a4996565`, including the screwdriver
acceptance checkpoint `a61406111`. Main's uncommitted work is excluded.

- Scene v42 combines main's v41 controller/tool ownership with the cabinet's
  guarded placement and measured force regulation. Cabinet scenes now use the
  per-controller mission list and explicitly assign tool controllers.
- SimKit uses main's body-A contact wrench internally. The cabinet's body-B
  interface converts signs at the boundary; an opposing-load regression checks
  that both captured views agree without losing compression to cancellation.
- Velocity servo stopping preserves main's measured rest and later hold
  acknowledgement. Position tracking retains the cabinet's bounded reference
  integration and preload. The long host-stall regression checks both zero
  resumed velocity and the later hold acknowledgement.
- Robot creation accepts a counted array of link shapes, consumed during the
  call, alongside the existing inline-descriptor API. Main's detailed arm
  geometry exceeded the inline capacity in this cell. Validation precedes
  topology mutation; the native regression covers more than 768 shapes,
  invalid final entries, conflicting inline input and caller-storage lifetime.
- Free generated CAD parts retain the cabinet's flattened authored collision
  pieces and shared CAD inertia resolver. Duplicate main inertia/shape helpers
  are consolidated into that path.

Native RobotKit SimKit/MuJoCo, the five selected SimKit core/contact suites,
ProjectKit (385 assertions), RobotKit core, cabinet recipe, force/servo checks
and the eight engaged-fastener fixture cases pass at this checkpoint. The
integrated nominal placement passes at 0.0041841 mm position error; overload,
missing support and excessive recovery correction also pass their refusal
gates. These four trials used the main-integration binary before the support's
named-thread metadata was added. The full sixteen-case campaign against the
updated cabinet geometry now passes: eleven accepted placements and five
expected refusals. All sixteen scene hashes and exact case coverage were
verified, with a maximum accepted position error of 0.00441396 mm. This campaign
used the frozen `ae6f7d10c` placement binary and its original integrated native
libraries; subsequent screwdriver/evidence changes are separate checkpoints.
Main's previous screwdriver
acceptance is evidence for its own source state; the integrated whole-tool and
cabinet screw sequences still require validation. No cabinet screw installation
or hardware acceptance is established here.

## Ownership

### One-controller-screw reference checkpoint

`CabinetScrewdrivingCell` now executes one M3 screw through the shared runner.
Native CAD checks establish access for the selected 4 mm-radius sleeve, no
bit/screw overlap, and an annular nose ending at the actual screw head plane.
The controller owns the mounted tool's feed/spindle through its actual mounting
chain; presenter presence is explicitly wired. The shared `ScrewdrivingScene`
owns start-of-run supply staging, including the old screwdriver example's path.

The live operation passes pickup, physical threaded rundown, process-model
tightening, measured stopping, release, retreat and retained CAD seat at
31.75 simulated seconds. The actual picked occurrence is retained; the second
controller screw is absent. Final torque is the model's 2.15 Nm catalog
demonstration target with synthetic 3 Nm/rad stiffness and a 0.2–1.0 rad angle
window. No cabinet joint specification or clamp measurement is established.
The product recipe remains unqualified for fastening.

Forward physical rundown uses a native process-owned velocity target under
the existing torque ceiling. A native regression measures 1 rad/s for a 1 rad/s
request, versus 0.2657 rad/s with repeated short position targets, and checks
the effort ceiling, braking and later position hold. Stop, reverse, feed and
the final process-model path retain their existing ownership and commands.
The hand-loaded presenter has no unowned escapement actuator. Vacuum nose
geometry does not qualify seal/airflow performance.

The existing four-M6 physical-thread sequence also passes against this native
velocity path: all four fastenings engage, achieve their reference process
results and retain their identified CAD seats. This is shared-runner regression
evidence, separate from the cabinet's one-M3 reference operation.

### Shared execution ownership

Reuse ProcessKit's screwdriver execution, device ownership, feeding, pickup,
entry search, recovery and identified attempt reports. Keep cabinet operation
dependencies and assembly evidence in MachineKit. Keep the engaged-fastener
native fixture as an isolated physics regression.

`FasteningAcceptance` evaluates observations and returns a phase, with no
actuator outputs. Recipe replay depends directly on that evaluator.
`FasteningMonitor` now only adapts those phases to the isolated fixture's bounded
velocity request. Do not run that adapter alongside the shared runner as a
second actuator owner. Recipe replay and live acceptance use the same evaluator.

`robotkit.manipulation.FasteningEvidence` now owns the acquisition envelope and
the common live/replay validation. It preserves decimal 64-bit sequence,
acquisition clock/time, separately observed receipt clock/time, evidence domain,
torque provenance, relative motion, clamp and applied-zero acknowledgement.
The shared screwdriver adapter delegates to it rather than maintaining another
sequence or replay implementation. Physical evidence cannot use process-model
torque; simulation acquisitions cannot complete a physical assembly run.

Recipe fastener checks now require an explicit torque source alongside their
joint policy, and completion consumes `fasteningAcquisitions`, not a bare trace.
Assembly run report v3 persists detached acquisition envelopes. Replay checks
the recorded receipt time rather than replacing it with acquisition time.
The native fixture supplies its own sequence and answers a separate clock query
after receipt without refreshing the acquisition. Its paused simulation clock
establishes simulation-time freshness, not wall-clock transport performance.

`processkit.screwdriving.ScrewFasteningEvidence` now passively adapts existing
`ScrewdriverAcquisition` frames plus synchronous joint observations. It requires
exact clock/time agreement, increasing sequence, explicit torque provenance,
actual screw advance/speed, clamp force and the existing owner's applied-zero
acknowledgement. It checks freshness at live receipt and preserves receipt time
and clock in detached snapshots. Controller OK and tool feed stroke supply none
of the missing channels. Only a completed evaluator can export accepted
observations; recipe completion uses the full snapshot to retain receipt and
torque provenance.

Synthetic boundary checks cover a complete rundown/tightening/retention stream,
missing channels, wrong identity, stale/future frames, changed clocks, unmatched
timestamps, repeated sequence, changed torque provenance and controller faults.
A stationary, clamped screw with unacknowledged drive remains pending beyond
the full settling interval; acknowledgement starts a fresh retained interval.
The native engaged-screw fixture and recipe replay also require that zero drive
is actually applied. Removing that acknowledgement from an otherwise passing
native trace prevents recipe completion.

The live cabinet cell is not yet supplying this evidence to its recipe. Its
existing mode still uses modeled final tightening. The opt-in shared-driver API
below supplies separate physical clamp observations and acquisition envelopes;
saved-scene and cabinet mission integration remain open. Independent sensor clocks require qualified
synchronization before this strict boundary; labeling them with the same clock
does not establish synchronization. Missing channels remain unavailable.

## Measurement mapping to resolve

| Cabinet observation | Shared screwdriver integration requirement |
| --- | --- |
| Fastener identity | Bind the actual installed occurrence from the attempt report to the cabinet connection. A replacement screw keeps its own identity. |
| Time and source clock | Preserve acquisition timestamps and clock provenance; validate freshness at receipt, and ordering/gaps during replay. Replay alone cannot establish live receipt freshness. |
| Unwrapped angle and angular speed | Confirm units, sign, reference and reset behavior for every acquisition and re-engagement. |
| Screw advance and axial speed | Measure screw motion relative to its threaded member. Tool feed stroke includes compliance and robot motion and cannot be substituted directly. |
| Torque | Preserve whether it is actuator torque, measured spindle torque or a process-model output. Compare like quantities against authored limits. |
| Clamp force | The existing seven-channel screwdriver contract has no clamp channel. Fixture head-contact force is available in simulation; hardware needs an appropriate measurement or a separately qualified acceptance method. Do not infer measured clamp from torque alone. |
| Drive stopped | Require measured rest and acknowledgement from the existing owner; sending zero or closing a connection does not establish physical stop. |

Unavailable measurements remain unavailable. Do not fill them with zero,
nominal values or the controller's OK result to satisfy cabinet evidence.
Hardware torque/angle acceptance and simulation clamp validation may require
different explicitly declared evidence requirements.

## Integration sequence after the merge

1. Bring the tested main changes into the cabinet branch and resolve scene,
   runtime and recipe compatibility. Preserve the existing placement evidence;
   rerun affected placement checks against the integrated runtime.
2. Map cabinet screw, threaded support, head-seat and approach frames into the
   shared CAD fastening model. Author cabinet-specific tool access and joint
   policies; the reference fixture's values are not cabinet specifications.
   The program builder now requires an explicitly authored joint torque target
   and source, distinct from catalog guidance. The reference cells declare
   simulation targets; production cabinet joint specifications remain absent.
3. Execute one controller screw through the shared presenter/pickup, approach,
   entry, rundown, tightening, stop and release sequence. Record actual identity
   and measured observations with their provenance.
4. Add the independent acceptance checks and bridge the accepted report into
   the cabinet recipe. Keep the recipe gate closed for missing requirements.
5. Execute both controller screws after qualified placement. Check the module
   remains seated after tool withdrawal and invalidate dependent assembly
   records if either fastening needs rework. Preserve the same live part
   identities and physical state across placement, tool change and fastening;
   combining reports from separately initialized cells does not establish that
   sequence. The current screw reference cell still initializes a seated module.

The controller's design-only mounting assembly now resolves both screws through
the shared CAD discovery code: M3 x 0.5, 9 mm engagement, distinct support/seat
faces, and no qualified angle window. `fastening-map` exports these connections.
This establishes CAD mapping only. The support-to-backplate attachment has no
specified male stud or separate fastener yet and must be resolved before the
support installation stage; the top screw connection alone cannot prove that
the module is secured to the backplate.

## Validation gates

- Preserve the shared screwdriver's recovery and staged-tightening regressions.
- Port the cabinet fixture's nominal, missing, stripped, early-jam, wrong-lead,
  interrupted-drive, overload and cancellation cases without relaxing gates.
- Retain stale/changed-clock/wrong-identity rejection, uninterrupted settling
  intervals, clamp-loss-after-stop rejection and detached evidence snapshots.
- Exercise compliant feed with tool stroke differing from actual screw advance.
- Exercise replacement identity: accept the installed reserve against the right
  connection and refuse reuse of its trace for a different connection.
- Prove the cabinet operation cannot complete from a bare OK flag, incomplete
  stop/retention evidence or a fixture trace for an unrelated screw.

The default screwdriver simulation provides physical helical rundown and hands
final tightening to a process model. The opt-in shared-driver path below keeps
the physical helix instead. Adopting it in the actual M3/M6 cells still requires
whole-tool comparison, stable stop/retention and recovery checks. Neither model establishes geometric
cross-thread behavior or calibrated hardware preload.

## Native retained-clamp candidate

SimKit now has an opt-in compliant-helix friction law:
`friction_loss + effective_radius * abs(elastic_flank_load)`. The effective
radius is an explicitly authored friction coefficient times radius in metres.
The backend evaluates current flank spring extension at every physics substep
and force query. It never supplies a motor command or a pose hold. The existing
unconfigured helix and solver defaults are preserved. Nonphysical backends
refuse the friction configuration.

`nksim_joint_uncouple` removes a specified socket transmission while preserving
both joints and their current coordinates. The spindle can then turn freely
without turning the installed screw. This avoids destroying an arm's process
joint to release its socket. Direct and batched topology changes are tested.
An independent, clock-zero solver option selects exact projected constraint
inertia for explicit numerical comparisons; the law does not select it silently.

`simkit/sim_mujoco/tests/helix_friction.cpp` tests both thread hands, 1/2 ms
world timesteps and enabled/disabled load friction with eight strict NoSlip
iterations. Its reference geometry uses 1 mm/revolution lead and a 50 micrometre
initial head gap. The explicit reference velocity servo has 0.003 Nm/(rad/s) damping
gain and a 0.02 Nm effort ceiling; a torque ceiling alone does not establish the
torque a free-motion velocity controller actually requests. With exact inertia,
the reference law retains approximately 112 N after zero motor effort and
socket uncoupling. The constant-friction control unloads to zero. Head-contact
force agrees with independently computed elastic flank load within 1%; measured
linear and angular rest, reversal, law disabling and reset/reload are checked.
Reset clears preload while preserving the authored law. Both exact and
approximate inertia configurations pass, with different numerical preload.

```sh
cmake --build simkit/build-assembly --target nativekit_sim_mujoco_helix_friction_tests --parallel 4
ctest --test-dir simkit/build-assembly --output-on-failure -R '^sim_mujoco_helix_friction(_approximate)?$'
```

This establishes a native physical primitive, not a completed cabinet operation.
The reference bodies, inertia, material response and friction radius are not
supplier calibration. The shared-driver API below now retains the helix through head seating,
releases only its socket, and publishes actual contact clamp and relative screw
motion. Integration into saved scenes and the actual cabinet tool still needs
its explicit joint policy and qualified geometry/control inputs. Compare the real shared
M3/M6 tool sequences and failure/recovery cases before replacing the existing
model handoff. Cabinet acceptance must also verify retained clamp after actual
tool withdrawal, with the original execution owner supervising stop/release.

## Runtime socket lifecycle checkpoint

RobotKit now exposes opt-in thread friction, owned socket release/re-engagement
and explicit process-joint unpowering through its C and Haxe APIs. The existing
thread descriptor ABI and default factory path remain unchanged. Screw sockets
require a process-owned spindle. Socket edits require a stopped physics host,
reject another Simulation's handles and preserve the actual screw pose.
Re-engagement captures the current spindle/thread angle offset. It does not
establish bit/head contact; the execution owner must qualify contact first.

The native RobotKit SimKit and full MuJoCo suites pass, including both socket
ratios, ownership refusals, release, free spindle rotation and re-engagement.
The new `robotkit-screw-socket` Haxe/native test passes the same lifecycle through
the public SDK. Native and Haxe coast checks prove that unpowering applies zero
measured effort while allowing continued motion, rather than imposing a hidden
velocity brake or position hold. The owner must brake and observe rest before
using passive retention as acceptance evidence.

These tests qualify the API lifecycle, not cabinet preload. The default shared
`SimulatedScrewdriver` keeps its original physical-rundown/model-tightening
handoff. The opt-in physical tightening path below is a separate checkpoint.

The public-SDK check also runs a separate reduced head/seat contact fixture for
both thread hands, with and without load-dependent friction. With the explicit
reference spindle inertia and a 0.02 Nm drive ceiling, it measures approximately
154 N retained after unpowering and socket disconnection. Contact clamp agrees
with independently computed elastic thread extension within 1%. The
constant-friction controls unload to zero. After disconnection the spindle
rotates freely while the screw remains at measured rest with retained clamp.
This extends SDK qualification through actual physical seating; it does not
include the cabinet, vacuum nose, axial feed or shared runner.

## Authored joint torque checkpoint

`Fastening.torqueTarget` now holds a detached, explicitly authored target and
source. `FastenedAssembly.join` accepts this specification; CAD discovery leaves
it unavailable when absent and reports invalid direct policies by screw
identity. The catalog tightening row remains separate guidance.
`TighteningPrograms.fromFastening` refuses a missing target/source or missing
angle window rather than selecting the catalog maximum implicitly.

The generated program preserves `targetTorqueSource` through validation, copying
and scene serialization. Scene schema v43 records this field; earlier scene
artifacts must be rebuilt. Directly authored low-level programs may omit the
source, but the CAD-derived program builder requires it. A source label identifies
a claim; it does not qualify the joint or establish measured torque provenance.

The M6 shared reference cells explicitly declare 9.9 Nm with a simulation-reference
source. The cabinet reference declares 2.15 Nm with its own simulation-reference
source and records both in its evaluation report. The actual cabinet product
still has no qualified torque/angle policy, and its design-only fastening map
exports an unavailable joint target. Neither example authorizes those targets
for physical hardware. Full cabinet/tool physical tightening and recipe-level tool-withdrawal acceptance
remain open.

Validation passes: CAD fastening checks (93 assertions), screwdriver process
checks (38), the selected controller/hardware/feed/retightening/final-pass/
mission/staging/recovery checks, and ProjectKit's suite including target-source
wire round-trip checks. The rebuilt v43 cabinet reference still completes at
31.75 simulated seconds with a 6.984 micrometre axial seat error. Its report
records the target source and explicitly reports clamp measurement unavailable.

## Shared-driver physical tightening checkpoint

`ScrewdriverSetup.physicalTightening` now explicitly opts the existing
`SimulatedScrewdriver` into measured physical tightening. Its native thread
remains dynamic through seating, tightening, controlled rest and unpowered
retention. Vacuum release disconnects only the socket; the thread remains owned
for reset/cleanup. The fixture cannot impose a body hold. No `TighteningModel`
instance, modeled torque or modeled seating pose participates in this path.

The setup requires an authored `FasteningPolicy`, matching lead/travel and
torque target/source, the actual supplied screw occurrence identity, the head-seat
body, friction radius and explicit spindle velocity-servo damping gain. The
supplied screw identity is separate from the design connection and is preserved
in every acquisition; an installed identity cannot be reassigned to another body.
RobotKit exposes explicit velocity-servo damping with a positive effort ceiling;
default mass-normalized velocity control is unchanged. Approach
speed and physical gain are separate inputs: a torque ceiling alone neither
sets developed torque nor bounds impact force. Measured clamp overload remains
an independent refusal. Acquisition cadence must resolve rotation within the
tool's rated speed envelope.

`PhysicalScrewTightening` supplies decisions to the existing owner; it commands
no actuator. It measures unwrapped screw rotation and advance in the threaded
member's frame, and sums head-seat contact wrenches from the same physics
capture. Actual spindle effort is checked against that capture's physics time.
The common `FasteningEvidence` boundary records simulation-domain, actuator-
torque acquisitions with source/receipt time and decimal sequence. The owner
brakes, commands zero effort and observes its application before retention can
complete. The device's seven-channel feedback continues reporting actual
spindle encoders and torque magnitude; screw motion and clamp remain separate
observations. Paused simulation-time freshness does not establish wall-clock
transport performance.

The public component test `processkit-physical-screw` exercises both thread
hands at a 1 rad/s reference speed, explicit 0.03 Nm/(rad/s) gain and 0.02 Nm
target. The fixture rejects any request for kinematic retention. Both loaded
trials retain approximately 48.18 N after zero drive, socket release and a
measured 20 mm carrier withdrawal. Head contact agrees with independently
computed elastic thread extension within 1%. The constant-friction controls
reach stopping, then refuse unexpected reverse rotation after zero drive; their
residual approximately 6.12 N is below the authored 30 N minimum. Accepted
acquisitions replay through the independent evaluator; removing applied-zero
acknowledgement prevents completion. JSON evidence includes each raw stream,
the result observation and the separate post-withdrawal observation.

This reference has no physical tool collision geometry, presenter/search or
supplier calibration. Its accepted trace covers engaged-joint stop retention;
post-withdrawal inspection is separately checked and recorded. The cabinet
recipe is still closed: it needs an explicit post-withdrawal acceptance record,
saved-scene/MissionPlayer wiring and actual M3/M6 whole-tool comparisons. Full
physical reverse recovery, re-engagement, staged tightening and virtual-device
measurements are explicitly unsupported in this new mode; the existing modeled
mode retains those paths. The product's actual joint specifications remain
unavailable.

Native RobotKit SimKit and MuJoCo suites pass with assertions enabled. Existing
shared screwdriver simulation checks pass on both backends (122 base, 108
retained-engagement and 52 head-seat-continuation checks). The four-M6 MuJoCo
physical-rundown/model-tightening sequence also passes against the updated native
runtime. These preserve existing behavior; they do not qualify full physical
tightening for those actual tool assemblies.

## Measured drive-start geometry checkpoint

Physical travel is now bound at the first actual start acquisition.
`ScrewStartBinding` checks the actual supplied identity, source clock, time and
sequence against that acquisition; the CAD entry/seat span remains unchanged.
The observed socket must lie within the already authored lead-in. The remaining
travel is resolved from that measured socket to the CAD seat, with every other
force, torque, geometric, freshness and settling limit preserved. This records
the initial state rather than widening a depth tolerance to cover it.

The driver exports a detached start binding for identical replay and separate
acquisition envelopes after stop acceptance for subsequent withdrawal inspection.
Those later frames are not appended to the terminal stop trace. Both-hand
component trials still pass their retained-clamp/withdrawal checks and both
constant-friction controls are refused. Tests reject substituted identities,
edited seat geometry and starts outside the qualified lead-in.

The first actual cabinet full-physical trial exposed a 0.490 mm pre-entry start
inside its declared 0.5 mm lead-in; its nominal 9 mm travel must therefore be
resolved to approximately 9.490 mm. The bound-start trial progresses beyond
that earlier refusal, but still has no measured head-seat clamp and correctly
refuses depth overshoot. Saved-scene/MissionPlayer integration and the actual
cell's contact/body representation remain work in progress; this checkpoint
does not qualify the cabinet fastening.

## Saved physical-tightening configuration checkpoint

Scene v44 adds an explicit `physical_tightening` mission mode and a versioned
per-joint profile. CAD lead/travel and the authored program remain the single
source of dimensional and torque targets. The profile supplies contact-friction,
velocity-servo and acceptance limits; the runtime compiles the same data into
`FasteningPolicy`. ProjectKit round-trip and invalid-profile/mode checks pass
with the existing scene suite (385 top-level assertions).

MissionPlayer passes this configuration to the existing shared screwdriver,
including the actual screw identity and separately simulated clamped member.
This mode currently refuses staged invocations and recovery; the existing
physical-rundown/model-tightening mode remains available. Saved configuration
and mission wiring do not qualify the actual cabinet joint. Full-cell physical
execution and post-withdrawal recipe acceptance remain open.

## Independent clamped-member staging and contact profiles

Full physical tightening now refuses an unavailable native contact-wrench
channel or a clamped member coalesced with the threaded support's rigid body.
The shared-driver component suite passes both thread hands, retaining about
48.18 N with load-dependent friction and correctly refusing the controls.

`AssemblyStaging.freeAtCurrentPose` removes fixed design connections before
simulation creation. It preserves solved world poses for every resulting root,
including children detached by releasing their parent, and refuses moving-joint
ownership and invalid/duplicate identities without changing the saved scene.
Targeted rotated-parent and middle-member checks pass. This is startup staging,
not an operation that releases a live fixture or evidence of executed assembly.

Authored per-occurrence contact surfaces now apply to independent free CAD
objects as well as rigid robot-link hulls. Both paths share the occurrence map;
existing defaults remain unchanged when no surface is authored. The existing
one-M3 physical-rundown/model-tightening reference passes again at 31.75 simulated
seconds with the integrated changes.

The experimental independent-controller physical cell initially refused setup
because 624 generated contacts exceeded MuJoCo's automatic 14 MiB constraint
arena. Its evaluation harness now explicitly allocates 128 MiB without removing
contacts or changing acceptance limits. This permits initialization but does
not yet establish whole-cell speed or physical acceptance. Its solver settings
are currently harness inputs; portable scene-level solver configuration remains
a reproducibility/integration task before claiming editor equivalence.

## Opt-in cabinet physical evaluation

`physical-fastening.project.json` stages the controller and selected screw as
independent dynamic occurrences, preserving their CAD poses, and explicitly
authors assumed contact response on the participating parts. The controller
starts seated and the supports start fitted; neither is installed by this cell.

`machinekit/tests/cabinet-screwdriving/haxeon.physical.json` evaluates the actual
shared-tool sequence. Its executable accepts an output path followed by an
optional NoSlip iteration count (default 8; zero is an explicit comparison).
It records measured-start binding, independent evidence replay and a separate
post-withdrawal clamp/rest interval. It also compares the independently dynamic
controller against its staged CAD target using the existing recipe position
and angle limits; a seated screw cannot substitute for a seated module. These cabinet withdrawal assertions remain an evaluation harness. The shared
retention gate described below still needs cabinet mission and recipe wiring.
The unqualified full-cell evaluation is not registered in the default workspace
suite. Do not credit cabinet assembly from its configuration or from component
regressions.

Initial full-cell performance diagnostics with the same geometry, 2 ms ticks,
eight substeps and 128 MiB constraint arena measured 0.564 simulated seconds in
80.847 wall seconds with NoSlip 8, at approximately 670 contacts. The NoSlip 0
comparison progressed substantially faster through pickup; its complete physical
acceptance result remains pending. Both initial diagnostic runs were deliberately
terminated for instrumentation/performance comparison and establish no accepted
fastening. The comparison preserves all geometric and acceptance limits.

Evidence for scene validation, component checks, staging, the passing legacy
sequence and these diagnostic runs is archived with SHA-256 hashes under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/physical-scene-staging-20261016`.

### NoSlip-zero full-cell refusal

The explicit NoSlip 0 comparison reached physical head seating and then
correctly refused at 34.132 simulated seconds: `Fastening clamp limit exceeded`
against the unchanged 200 N reference ceiling. The clamped controller and thread
anchor are distinct native bodies. Later braking frames measure approximately
41–55 N head-seat clamp; these frames are not the overload peak. This establishes
actual contact measurement, not accepted fastening. The archived failing scene
hash matches its exact scene artifact.

The evaluation initially retained only later periodic observations after a
refusal. The driver now preserves the first rejecting acquisition through braking and
settling, with detached snapshots, so the seating transient can be diagnosed
without guessing its peak from later frames. Both-hand component controls pass
checks that later settling and caller mutation cannot overwrite this evidence;
accepted cases have no rejecting acquisition. No acceptance limits have been
relaxed.

### Captured seating overload and damped reference trial

The instrumented repeat reproduces the refusal at 34.132 simulated seconds.
Its detached first rejecting acquisition is sequence 17014 at 34.028 seconds:
227.439 N clamp, 3.19790 rad/s actual screw speed, 0.000423859 m/s axial speed
and 0.00226936 Nm actuator torque. The final-speed request was 1 rad/s. Later
braking readings remain separate and cannot overwrite this acquisition. The
exact failing scene and acquisition are archived with verified hashes.

A new unqualified reference trial uses 0.1 rad/s final speed and 0.2 Nm/(rad/s)
spindle velocity damping, versus the previous 1 rad/s and 0.02 gain. This lowers
the seating approach speed while increasing damping; available stall effort is
still sufficient to reach the unchanged 0.012 Nm reference target. It changes
no force, torque, geometric, rest or retention acceptance limit. The legacy
mode's program and gains are unchanged. Full physical acceptance remains open.

The evaluator now enables native contact-window diagnostics and reports the
measured substep count beside contact count and elapsed wall time. Its recorded
`physicsSubstepFloor` is explicitly a minimum, since compliant mechanics may
require more integration steps. A five-second CPU sample of the NoSlip-zero
reference shows substantial native collision work; it is archived as a local
profile, not a cabinet-wide performance qualification.

## Shared withdrawal-retention evidence gate

RobotKit now provides `FasteningRetentionEvidence`, a passive continuation from
accepted tightening and drive-stop evidence. Drive and withdrawal gates share
`FasteningAcquisitionStream` for receipt freshness, canonical 64-bit sequences,
clock continuity, evidence domain and torque provenance. The original accepted
trace is immutable; a separate withdrawal trace preserves its coordinates,
reversal history and original operation deadline.

Observe continuously through release and retreat. Each tool/socket observation
must match the screw acquisition's clock, timestamp, sequence, screw and tool
identity. The gate requires acknowledged zero drive throughout withdrawal,
retained clamp/geometry, actual socket release, signed axial tool clearance
above an authored positive threshold, and a fresh stable interval after those
conditions hold. Interrupted clearance resets that interval. Missing, stale or
mismatched evidence, re-driving, clamp loss and changed screw geometry refuse.
No tool commands or torque/clamp estimates are emitted.

Core boundary tests and the existing ProcessKit acquisition-adapter tests pass.
The shared-driver physical component tests now use this gate for both thread
hands with actual carrier motion, native socket release and same-frame tool/screw
poses. Each passing withdrawal trace contains 334 acquisitions, ends at about
19.846 mm measured clearance and retains about 48.184 N. Both constant-friction
controls still refuse their post-stop unloading/reversal. These are reference
joint results, not a cabinet or supplier qualification.

The cabinet's current full-cell trial remains an independent experiment. Its
latest diagnostics measure eight substeps per 2 ms tick before thread attachment
and twenty afterward; the authored eight-substep setting is a floor. Cabinet
mission supervision, recipe serialization/replay and both-screw continuous
assembly still need integration with the shared withdrawal gate.

### Shared driver's matched-frame withdrawal acquisition

`SimulatedScrewdriver.physicalWithdrawalAcquisition()` now publishes the screw
acquisition together with native socket-release state and signed axial clearance
between the actual tool TCP and screw-head datum. Both poses come from the same
immutable frame used for screw acceptance; clock, timestamp and 64-bit step
sequence must match. The tool identity is its existing sensor identity. No feed
stroke or commanded retreat distance substitutes for measured clearance.

Both-hand component tests consume this owner-provided acquisition through the
shared retention gate and independently compare its clearance with native poses.
Detached snapshots, unavailable-before-start and clear-after-reset checks pass.
The same loaded/control outcomes and approximately 48.18 N retained clamp remain.
This supplies the acquisition adapter; cabinet mission/recipe supervision is
still separate integration work.

### Damped trial refusal and control-cadence comparison

The slower 0.1 rad/s, higher-damping reference still refuses at 47.516 simulated
seconds. Its first rejecting acquisition (sequence 23577, time 47.154 s) measures
200.17072 N clamp, 1.59007 rad/s screw speed, 0.000266237 m/s axial speed and
0.00376029 Nm actuator torque. The 200 N limit remains unchanged. Slowing the
request alone has not qualified the remaining seating oscillation.

The opt-in evaluator now accepts a third argument for the control timestep in
seconds. The next explicit comparison uses 1 ms, NoSlip 0, the same geometry,
friction, program, damping and acceptance limits. Its trace additionally records
the owner-provided withdrawal acquisition, actual clamped-member pose and native
last-step pair-load/mean-force interval. These interval quantities are diagnostics
and do not replace instantaneous clamp acceptance. No complete cabinet fastening
or production joint qualification is established by either refusal.

## Shared MachineKit operation graph

The product operation graph, bound execution records and evidence validation now
live in `machinekit-process` as `machinekit.assembly.AssemblyRecipe`, with its
`AssemblyRun` and record types. The cabinet example and placement/fastening
consumers import that implementation directly. The base CAD component package
retains its existing dependencies; operational RobotKit evidence belongs in the
process package alongside the screwdriver integration. There is one recipe
implementation and no example-specific execution fork.

This extraction preserves recipe v2 and report v3 behavior. The cabinet's
57-part/36-operation graph, bound-recipe edits, evidence refusals, CAD mapping,
BOM and scene checks pass through the shared implementation. Withdrawal-policy
serialization and installed-fastener completion requirements are the next
behavioral change; extraction alone does not credit installed assembly.

## Installed-fastener recipe acceptance

Recipe v3 requires an explicit `installed` or `drive-stop` scope on every
fastener check. Cabinet product connections declare `installed`; their actual
joint/withdrawal qualification remains unavailable until authored. An installed
check requires both accepted drive evidence and a `fasteningRetention` policy
with actual tool identity and minimum measured clearance. It replays continuous
withdrawal acquisitions through RobotKit's same gate before recording anything.
An isolated drive-stop fixture must identify that narrower scope explicitly and
cannot attach ignored withdrawal evidence.

Report v4 preserves detached drive and withdrawal envelopes. The bound recipe
hash includes the withdrawal qualification; later authoring edits cannot change
an active run's clearance requirement. Missing/truncated withdrawal, wrong tool,
clock, sequence or domain, absent release and wrong check identity leave the
operation pending. Rework removes both evidence streams and dependent records.

The new `assembly-recipe` workspace test covers these boundaries using explicitly
synthetic evidence, including decimal sequences above 2^53, persistent record
detachment and downstream invalidation. These checks qualify the product-level
evidence boundary; live cabinet operation execution remains open.

### One-millisecond full-cell refusal

The 1 ms, NoSlip-zero comparison also refuses at 46.829 simulated seconds.
Its first rejecting acquisition (sequence 46807, time 46.807 s) records
203.58013 N instantaneous clamp, 2.15121 rad/s actual screw speed and
0.00527623 Nm actuator torque. The following captured 1 ms applied-contact
interval records a 203.58764 N pair-load peak and about 111.79 N mean upward
force on the screw. Those interval quantities remain distinct from instantaneous
clamp; the overload is not established solely by a later force query.

An explicit NoSlip-one comparison is now running the same frozen executable
with the same 1 ms timestep, geometry, control gains and acceptance limits.
This investigates friction-solver convergence; it is not an accepted fastening
or an implicit change to the cabinet's production configuration.

## Native thread-solver characterization

The existing helix fixture now accepts explicit NoSlip count, contact response,
thread lead, tightening effort and tool effort ceiling. Defaults retain the
original exact/approximate-inertia regressions. Force, rest, retention, reversal
and reset gates remain unchanged. A new registered half-millimetre-lead case
uses 0.5 ms contact response, 0.012 Nm tightening, a 0.02 Nm tool ceiling and one
NoSlip iteration. This is the same reduced flat-seat/5 mm-radius-head fixture,
not the cabinet's M3 geometry or actual shared tool.

Both default regressions pass. With approximate inertia, the 1 mm-lead reference
passes with NoSlip 1 but loses all preload after unpowering with NoSlip 0, even
when load-dependent friction is enabled. The half-millimetre-lead variant also
loses preload with NoSlip 0 (including an exact-inertia comparison), while
NoSlip 1 and 8 pass their complete both-hand, 1/2 ms lifecycle checks. At the
first 1 ms/right-hand loaded case, NoSlip 1 retains about 60.2 N after unpowering
and socket removal. This isolates a solver-accuracy requirement independently
of the cabinet's large contact manifold. It does not qualify a NoSlip-zero
physical tightening path.

An initial 0.012 Nm tool-ceiling variant retained clamp with NoSlip enabled but
could not satisfy the existing backout gate. Tightening effort and the tool's
maximum effort are now authored separately: the final comparison keeps 0.012 Nm
tightening and supplies 0.02 Nm for reversal. The original underpowered-backout
refusals are preserved as diagnostics. No force or retention threshold changed.

The large-cell NoSlip-one comparison remains running, at substantially lower
throughput than NoSlip zero. Next investigate an explicit per-joint friction
solver response before relying on global friction post-processing for all
cabinet contacts. Any candidate must preserve passive torque limits, zero-drive
retention, backout and reset, then pass the actual cabinet sequence.

## Rejecting a drifting thread-friction precision candidate

An experimental per-helix friction response used a 0.5 ms time constant and
constant 0.9999 impedance without global NoSlip. It preserved the original
friction-capacity law and passed the short both-hand, 1/2 ms reference lifecycle
with both inertia modes. However the one-minute approximate-inertia reference
loses clamp from 44.5721 N to 30.7481 N, about 31%, exceeding the existing 25%
retention-loss gate. Passing a short settling window does not qualify that
response for cabinet assembly.

The candidate API and backend changes were removed. Its exact source patch,
binaries and short/long traces remain archived under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/rejected-thread-response-20261016`.
No runtime profile or default behavior was adopted.

The native fixture now accepts `--retention-seconds=60`, retaining the original
800-tick behavior when omitted. The new registered long-retention regression
uses NoSlip 1 and approximate inertia, and checks one minute after zero drive
and another minute after socket removal for both thread hands at 1/2 ms. All
four registered helix tests pass. Acceptance thresholds are unchanged.

The pinned MuJoCo checkout already implements `mjINT_DISCRETE`, including an
implicit stiffness/constraint metric, but SimKit currently exposes only Euler,
implicit-fast and RK4. That existing implementation is a candidate for explicit
integrator comparisons before adding a custom solver. Neither its suitability
for the cabinet nor its contact-window/actuator semantics has been qualified.
The frozen large-cell NoSlip-one run continues independently.


## Discrete-integrator comparison

The existing pinned MuJoCo discrete integrator was evaluated through a temporary
native adapter, without changing the coupling substep floor, friction-capacity
law or acceptance thresholds. With approximate constraint inertia and NoSlip 0,
the original friction response loses all preload in the first loaded reference
case. Applying the previously rejected 0.5 ms, 0.9999-impedance friction response
under discrete integration also fails the one-minute retention gate: clamp falls
from 45.1418 N to 26.3555 N (about 42%). Both runs stop at the first loaded
failure, so neither establishes a complete handedness/timestep matrix.

All temporary enum, adapter and friction-response changes were removed. Exact
patch/source, candidate binaries, build logs and failure traces are archived at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/discrete-thread-comparison-20261016`.
Discrete integration alone does not resolve the observed passive-friction
retention issue. No new integrator or numerical profile is exposed by this
checkpoint. Continue qualifying the existing NoSlip path and investigating its
cost before adopting a replacement. The frozen full-cabinet NoSlip-one trial
continues independently.


## Current-main integration follow-up

Committed local main `bc3658a91` is integrated by `16a7bcfc6`, adding the reference
robot and tending-cell work without copying the root checkout's uncommitted
changes. The merge required no conflict resolution. The assembly-recipe suite
passes against this integrated source, including installed-fastener withdrawal,
replay, policy binding, persistence and rework. The cabinet product checks also
pass for 57 parts, eight harness envelopes, 36 operations, CAD/BOM/scenes and the
two named controller M3 connections.

After removing the discrete-integrator prototype, all four native helix tests
pass again, including the one-minute passive-retention regression. These are
reduced-fixture and product/integration checks; they do not rerun or extend the
frozen placement campaign and do not qualify full-cell physical fastening.

The physical cabinet mission test also compiles against the integrated
application (2,548 source files). This is compile-only compatibility evidence;
its new bytecode has not replaced or restarted the live frozen NoSlip-one
comparison. Solver settings remain harness-only until a portable profile is
implemented and qualified.


## Continuous cabinet test capture

The opt-in physical cabinet mission test now observes every owner acquisition
from the exact measured start through drive stop, release and retreat. It feeds
`FasteningEvidence` live, then immediately forks `FasteningRetentionEvidence`
for the following acquisition. The test no longer substitutes a manual clamp
and rest check performed only after the mission has already finished. Missing
started-cycle bindings or tool ownership refuse execution.

The test explicitly authors a simulation-reference withdrawal tool identity
`arm/tool/driver/carrier.screwdriver` and 19 mm axial clearance. These remain
reference inputs, separate from unavailable supplier/product qualifications.
The original drive deadline, geometry, force, provenance, freshness and settling
limits remain active across the handoff. Success requires independent strict
replay of both streams and exact equality between the live captured drive
stream and the owner's terminal trace. A still-pending stable interval continues
after mission completion through the same gate.

Reference-operation reports advance to version 2 and persist
`fasteningRetentionAcquisitions` as matched tool/screw pairs alongside the
authored `fasteningRetention` requirement. Failure diagnostics retain partial
streams and the first rejecting drive or withdrawal acquisition. This integrates
the common evaluator into the test harness; production mission/recipe completion
and a successful physical cabinet withdrawal remain separate outstanding gates.
The older frozen NoSlip-one run is not restarted or upgraded by this change.

Refusal capture is passive: the first bad frame is latched while the existing
runner finishes its bounded stop. The terminal acquisition is recorded
separately, so later zero-drive settling cannot replace an overload peak. The
failure artifact also preserves the measured-start binding and resolved policy
needed to replay the partial stream. The corrected physical diagnostic retains
the exact prior scene hash
`f6efb450c1f858de3b74e072cf082d27d0c5bc82eec123a208a364ab4af6fda8`.

Both physical and modeled test entries compile against the final capture source.
The modeled reference operation passes again at 31.75 simulated seconds, with
report v2 preserving its narrower modeled-tightening scope and empty physical
acceptance streams. The corrected NoSlip-zero diagnostic is running; no positive
full-cell physical retention result is established by this checkpoint.

The corrected NoSlip-zero diagnostic has now terminated with the same clamp-limit
refusal as the earlier damped 2 ms trial: 200.170720 N at 47.154 s, sequence
23577. Its live stream contains 14,615 consecutive accepted acquisitions from
sequence 8962 through 23576; the rejecting acquisition is preserved separately.
The later runner-failure sample at 47.516 s is distinct and does not acknowledge
applied zero drive. Neither that braking sample nor its reduced 52.54 N clamp
establishes drive-stop or installation acceptance. No withdrawal evidence was
accepted and no success report was written. Exact outputs extend the existing
`continuous-cabinet-withdrawal-20261016` evidence archive.


## Portable numerical profile

Scene v45 adds `project.simulation`, with an explicit backend, control timestep,
physics-substep floor and optional supported solver settings. Solver-memory
bytes use a canonical positive signed-64-bit decimal string. Decode and encode
both validate authored settings; unknown options, fractional iteration counts,
nonfinite values, unsupported backend combinations and invalid memory strings
refuse the scene. This is a numerical input profile, not a qualification result.

The generated physical reference now saves its existing 2 ms/eight-substep-floor,
NoSlip-eight/1e-12, 128 MiB and applied-contact-window inputs. The application
loads and detaches the profile through project materialization and document
installation. Portable export preserves it alongside manifest-owned dynamic
parts. Runtime backend selection must match; explicit timestep and individual
solver overrides remain available for diagnostics. Unprofiled projects retain
their defaults instead of inheriting another project's timestep.

Background preparation now retains constructor solver overrides as well as the
saved profile. Installation publishes its actual timestep while preserving
pending caller edits. The application test measures actual native contact
intervals and distinguishes a requested substep floor from mechanical adaptive
substeps: the reference fixture raises a floor of three to four. These checks
cover numerical configuration, not successful physical cabinet fastening. Frozen
NoSlip-one execution remains on its original v44 bytecode and scene.

Validation passes for the ProjectKit saved-profile boundaries and its existing
385 assertions, the cabinet CAD/BOM/scene suite, and the native application
profile test. The latter measures 1 ms/eight substeps, 1 ms/four actual substeps
for a floor of three (foreground and background), and a 2 ms explicit override.
It verifies detached settings, mismatch refusal, pending edits after background
installation, unprofiled default restoration, and actual physical source-project
export preserving both dynamic participants and the saved reference profile.
The updated physical cabinet test compiles (2,550 sources); full fastening on the
new v45 artifact has not been qualified or substituted for frozen trials.


## Owner-confirmed physical drive stop

The continuous NoSlip-zero diagnostic exposed a distinct terminal-stop gap:
the shared runner could finalize its NOK once spindle speed fell below its
threshold, while the physical owner still applied braking effort. The earlier
47.516 s terminal acquisition explicitly had no applied-zero acknowledgement.
That is failure evidence, not a confirmed shutdown or installed connection.

`ScrewdrivingRunner` now accepts an optional passive owner-stop acknowledgement.
Its normal tightening stop, transport-loss stop, recovery preparation and
reverse-stop transitions require that acknowledgement alongside their existing
measured-rest requirements when supplied. The physical mission supplies it;
legacy callers retain their existing speed contract. A missing acknowledgement
still reaches the existing bounded stop fault and cannot complete or release a
successful screw. Cancellation and exceptional faults are not reclassified as
confirmed shutdowns by this observer.

`SimulatedScrewdriver.physicalStopAcknowledged(fastenerId)` requires the actual
cycle identity, that cycle's source/receipt clock, the current native step/time,
owner-applied zero effort, a matching runtime timestamp and measured zero torque
and spindle rest. A different device clock is not relabeled as the cycle clock.
A failed physical cycle continues owner braking until spindle rest before
unpowering. Shutdown acknowledgement establishes no joint geometry or clamp
acceptance. First refusal and terminal acknowledgements remain separate report
fields in the cabinet diagnostic.

Runner fixtures pass success/NOK gating, measured speed plus acknowledgement,
transport loss, recovery/reverse inhibition, bounded missing acknowledgement
and legacy behavior. Both hands of the native shared component pass loaded
retention/withdrawal and unloading refusal, with current-frame acknowledgement
checks, wrong-identity refusal, an intentionally unobserved-step refusal and
reset clearing. The physical cabinet mission compiles. Its new overload-stop
diagnostic remains to execute; this checkpoint does not qualify full-cell
physical fastening or physical reverse/recovery.


## Measuring the full-cell solver cost

Read-only 15-second `perf` CPU-clock samples at 99 Hz identify the dominant
cost in the live frozen NoSlip-one trial: 59.44% of sampled CPU is in
`mj_makeARNumeric`, another 16.98% in memory clearing called from that routine,
and 14.40% in constraint residual evaluation. No samples were lost. User-space
symbols resolve; restricted kernel symbols do not. The NoSlip-zero diagnostic
was sampled separately, at a different simulation state and timestep, so these
profiles are attribution evidence, not a controlled end-to-end speed ratio.
Neither trial was restarted or changed by profiling.

The explicit `nativekit_sim_mujoco_dense_gram_benchmark` target compares the
pinned engine's transpose/Gram routine with blocked row dot products. It checks
numerical agreement before timing deterministic dense and six-column-block
synthetic inputs, alternates execution order, and reports the best repeated
samples as JSON lines. The default 18 cases and six additional boundary-size
cases pass their accumulation-error checks. The inputs are not captured cabinet
Jacobians and do not qualify solver behavior or physical fastening.

At 2,600 rows the candidate is about 1.99/2.26/2.13 times faster for dense widths
8/32/64; corresponding sparse-block results are about 1.78/1.16/0.70. A blanket
replacement therefore has a demonstrated regression case and is not adopted.
The pinned MuJoCo checkout, production backend and runtime defaults remain
unchanged. Use this benchmark when assessing a guarded assembly strategy or a
solver path that avoids materializing the full constraint-space matrix; any
candidate still needs native lifecycle, long-retention and full-cell gates.

Reproduce the isolated experiment with:

```sh
cmake --build simkit/build-assembly --target nativekit_sim_mujoco_dense_gram_benchmark --parallel 4
simkit/build-assembly/sim_mujoco/nativekit_sim_mujoco_dense_gram_benchmark
```

Optional positional arguments select `ROWS WIDTH REPEATS`. Performance data was
collected while both cabinet trials were active, so it is an engineering
microbenchmark rather than a dedicated-machine throughput claim.


## Full-cell owner-stop diagnostic outcome

The `f85cfce60` v45 NoSlip-zero, 2 ms diagnostic terminates with the same first
clamp overload as the prior case: 200.170720 N at 47.154 s, sequence 23577,
after 14,615 consecutive accepted drive acquisitions. The new owner guard
prevents the earlier speed-only terminal transition. At 49.156 s (sequence
24578), however, owner shutdown is still unacknowledged: actual spindle speed
is -0.0219492 rad/s and actuator torque is 0.00438983 Nm. The screw's measured
angular speed is -0.000957584 rad/s. The two-second stop bound is retained.

This verifies refusal of an unacknowledged shutdown, not a physically completed
stop. The primary overload remains unchanged, and neither lower later clamp nor
small screw speed replaces measured spindle rest and applied zero drive.
The exact failure report extends `owner-confirmed-screw-stop-20261016`.
Future cabinet diagnostic reports additionally persist the mission failure and
per-phase runner failure separately from the primary fastening refusal, so a
stop-confirmation fault cannot be hidden by the earlier clamp refusal. No stop
or fastening threshold is relaxed. NoSlip-zero full-cell shutdown remains
unqualified; the older frozen NoSlip-one comparison continues independently.


## Explicit Jacobian representation

The profiling checkpoint motivates comparing MuJoCo's existing sparse storage
before implementing a custom NoSlip solver. SimKit now exposes clock-zero
`nksim_world_configure_jacobian` with explicit auto/dense/sparse modes. It rejects
invalid handles/modes, foreign-thread and post-step changes, and unsupported
backends. Both the live model and rebuild specification retain the option;
existing default behavior remains automatic. No engine fork, friction parameter,
solver tolerance, force limit or actuator ownership changes are introduced.

Scene v46 carries optional `project.simulation.jacobian` values `auto`, `dense`
or `sparse` through the SDK, document and background-preparation paths. Other
backends refuse the setting rather than silently ignoring it. Native bindings
are regenerated with the portable ABI audit. The physical diagnostic accepts a
fourth argument after report path, NoSlip count and timestep; its requested mode
is recorded with effective runtime inputs. The reference scene's default mode
is not changed to sparse.

All seven native helix CTests pass, including explicit dense and sparse modes,
the half-millimetre lead, and one-minute sparse/NoSlip-one holds after unpowering
and socket removal. Both thread hands and 1/2 ms steps retain their existing
lifecycle gates. Sparse/NoSlip-zero still loses all preload in the first loaded
control and correctly refuses retention. Saved-profile checks and native
application foreground/background override checks pass. These establish the
option's bounded API and reduced-fixture behavior, not full-cell fastening
qualification or a measured full-cell speed improvement.

The new native core/plugin bundle is isolated at
`/media/joao/DEV/materia-builds/cabinet-assembly/jacobian-native-v1/out`.
The original frozen NoSlip-one trial continues with its original libraries.


### Sparse full-cell startup result

A matched startup comparison uses the same `ecac9f08c` source, native bundle,
NoSlip-one/1 ms settings and byte-identical v46 scene
`c342f76c8cf2993bfb2d85d1b7cba8a4771937f95c822d644937fe9470b4f6aa`.
Only the requested Jacobian representation differs. Over the common 0.05–0.28 s
simulation interval, interpolated progress samples measure 50.75 wall seconds
for automatic storage and 109.36 seconds for sparse storage, about 2.15 times
slower. The older frozen trial remained active during both measurements. This
is a startup-window result, not a whole-operation throughput claim.

The sparse CPU profile attributes 53.87% to numeric matrix assembly, 29.04% to
sparse symbolic assembly, 9.16% to residuals and 3.32% to diagonal lookup.
Sparse storage therefore adds substantial pattern work without avoiding the
large constraint-space matrix in this cell. It is not adopted as a cabinet
performance fix. The automatic comparison was intentionally bounded to a
0.25-second minimum simulation window; the sparse experiment was deliberately
terminated after the regression was established. Neither partial run claims
assembly acceptance. The original frozen NoSlip-one trial continues unchanged.

The explicit representation option remains available for controlled diagnostics
and other geometries, with its API and reduced retention gates already tested.
The next solver experiment should target matrix materialization and residual
work directly, preserve the same friction law and force limits, and qualify
both dense and sparse Jacobians before any production adoption.

### Factorized NoSlip checkpoint

The isolated engine experiment now avoids constructing the full Gram matrix
for primal-solver NoSlip, using whitened Jacobian rows and an incrementally
updated generalized force product. PGS keeps its original path. The engine
flag defaults off; the production submodule pin is unchanged.

A new fixed-state probe covers 576 configurations with 16 states each,
including six-dimensional contact friction, free-joint friction, both cone and
Jacobian representations, all three solvers, four integrators, exact diagonal
and island options. Both initial engine builds expose the same pre-existing
sparse-Y construction failure after 4,640 states. The common correction uses
the allocated mass-row pattern instead of a different kinematic parent chain,
with capacity checks before writes. The corrected reference passes all 34
engine constraint tests, including the added free-joint regression.

Both corrected engines complete all 9,216 states. The strict 1e-9 absolute/relative
comparison still refuses 12 scalar values; maximum acceleration difference is
3.2572244e-6. In the largest differing case, the original sparse result differs
from its dense result by 3.2572271e-6, whereas the candidate sparse/dense difference
is 2.9e-12. Preserve this discrepancy rather than claiming exact parity.
The candidate passes seven native helix/retention tests and four contact,
friction and session tests. These are reduced-fixture checks, not full-cell
acceptance or a throughput measurement.

Materia checkpoint `91a313081` contains the probe and strict comparator;
`simkit/sim_mujoco/bench/NOSLIP.md` describes reproduction and limits. The isolated
engine reference is `e5cdea41`, candidate `b0b65405`, both based on pinned
`b8f6aa6d`. Their source is preserved in a Git bundle and patches, alongside
28 checksum-verified evidence files at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/factorized-noslip-fixed-state-20261016`.
No unpublished engine commit is installed as the production submodule pin.

The bounded full-cell startup comparison uses the same frozen `ecac9f08c`
executable, byte-identical scene
`54ab3ab24614f8d67d2cdfcafd4e34d4b337851f342bba728248842285d01e91`,
NoSlip-one, 1 ms and automatic Jacobian selection. Corrected reference:
0.524 simulated seconds in 124.028 wall seconds. Factorized candidate:
0.543 simulated seconds in 12.909 wall seconds. The sampled endpoints differ;
this supports a roughly tenfold startup throughput improvement, not an exact
matched-window ratio or a complete-operation speed claim. The original frozen
long trial remained active during both runs. Each bounded experiment was
deliberately terminated at its predeclared half-second minimum boundary.
Mapped-library captures verify their separate native prefixes; the shared
native core is byte-identical. Fourteen checksum-verified evidence files are at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/factorized-noslip-startup-20261016`.

All 4,608 dense fixed-state cases pass the strict numerical gate; the twelve
scalar discrepancies are confined to sparse cases. The first isolated
full-operation diagnostic with candidate `b0b65405` was interrupted by SIGTERM
after its last progress sample at 12.385 simulated seconds. The system's
earlyoom journal identifies that exact PID at low available memory. It has no
assembly result and is preserved separately from a failed fastening.

A new diagnostic uses fresh artifacts, the same frozen `ecac9f08c` cabinet
executable, NoSlip-one/1 ms/automatic settings and continuous drive/withdrawal
capture. Its native prefix is
`/media/joao/DEV/materia-builds/cabinet-assembly/noslip-candidate-v1/out`.
That attempt is now terminal with the full-cell refusal recorded below; neither
attempt qualifies the current branch.

### Original NoSlip-one full-cell refusal

The original frozen `5e109fa28` trial is now terminal with exit 1. It first
rejects clamp overload at 46.053 simulated seconds, sequence 46053: 212.661413 N
against the unchanged 200 N maximum. The following applied contact interval
peaks at 212.894145 N. The later decrease in load does not replace this refusal.
The older runner terminates at 46.084 s with its "no start" failure and no
acknowledged zero drive; actual screw angular speed is 3.600331 rad/s and clamp
is zero. This frozen source predates the current owner-confirmed stop guard and
continuous capture, so it cannot establish those newer behaviors. NoSlip-one
has not resolved the full-cell overload or qualified withdrawal.

The original refusal and interrupted prototype attempt, including raw artifacts,
frozen executables and the system memory-guard journal, are preserved in 17
checksum-verified files at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/physical-noslip-one-outcomes-20261016`.

### Recipe-bound continuous capture

Checkpoint `c3ecd1148` adds `AssemblyFasteningCapture` to MachineKit. It binds a
ready, qualified recipe check and the run's evidence domain; observes drive and
withdrawal through the existing RobotKit gates; preserves rejecting frames;
and provides detached evidence. It issues no tool commands. Explicit completion
still replays the immutable recipe and requires every sibling acceptance check.
Rework advances the run generation and invalidates existing captures, including
pending ones. The subsequent lifecycle integration is described below.

Recipe v4 optionally qualifies `fasteningLeadInM`. When present, report v5 must
include `fasteningStart` bound to the exact first acquisition; both live capture
and replay use `AssemblyRecipe.boundFasteningPolicy` to derive actual remaining
travel from nominal CAD geometry. No start correction is allowed without that
qualification, and no torque, clamp, freshness or retention limit is changed.
The cabinet's supplier/joint qualifications remain unset.

Synthetic tests pass valid measured-start capture/replay, identity and geometry
refusals, discontinuity, malformed frames, first-failure preservation, atomic
sibling checks, rework and detached persistence. Cabinet checks pass 57 parts,
eight harness envelopes and 36 operations. The application/physical diagnostic
compiles against this boundary (2,551 sources); that is compatibility evidence,
not an executed assembly result. Fifteen checksum-verified source, binary,
fixture and log files are preserved at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/recipe-fastening-capture-20261016`.

### Production mission lifecycle integration

Checkpoint `443973987` adds `MissionPlayer.captureAssemblyFastening` for an
explicit ready recipe operation/check and pending mission step. It requires a
simulation-domain run, a non-looping single-pass physical-tightening job, exact
fastener identity and one mounted tool owner. Duplicate and late bindings are
refused. `AssemblyFasteningObserver` runs after that owner's physics callback;
it checks the current physics sequence/time and continuously feeds the passive
recipe capture, independently of render frames and mission progression.
Reader loss, stale frames or changed identity preserve a capture refusal while
the existing owner remains responsible for bounded stopping. Session reset,
world replacement and explicit release unregister and invalidate captures.
Completed historical operation records remain detached from later resets.

Scripted observer tests pass drive/withdrawal collection, explicit completion,
missing/stale frames, changed identity, missing start geometry, reader faults
and reset refusal. Native tests bind the actual cabinet mission, step two
pickup ticks, and verify duplicate/foreign-domain/foreign-fastener refusal,
reset, release and world replacement. Those two native ticks do not establish
actual tightening acquisition or joint acceptance.

Checkpoint `0a5b885ca` makes the full physical cabinet diagnostic bind a
separate one-joint simulation-reference recipe through this production API.
It compares the mission capture's complete streams to the independent test
observer and records recipe completion only after drive and withdrawal pass.
Report v3 persists that reference recipe/run and preserves an incomplete run
on refusal. Cabinet supplier qualifications remain unset. A detached
`FasteningPolicy.configuration()` export supplies the authored policy without
duplicating limit definitions; policy export/travel binding tests pass.

Core recipe tests pass, both diagnostic entries compile (2,552 physical sources),
and the modeled operation passes at 31.75 simulated seconds with no claimed
recipe completion. Twenty-eight checksum-verified source, binary, fixture,
dependency-fingerprint and log files are preserved at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/mission-fastening-lifecycle-20261016`.
The `0a5b885ca` full physical run with candidate engine `b0b65405` terminated
with exit 1. Physics repeated the overload and unconfirmed stop below, while
production capture separately refused initialization with zero frames: the tool
publishes thread-attached measurements before its measured drive-start binding
exists. The independent collector waited for that binding and accepted 28,047
frames. Stream equality therefore did not pass. The complete refusal, frozen
executable, log and scope are preserved at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/mission-capture-pre-drive-refusal-20261016`.
No runtime library is overwritten between runs.

The follow-up fix exposes the identified physical owner's explicit drive-start
boundary separately from pre-drive measurements. Capture ignores pre-drive
frames, then requires its very first actual drive acquisition, current physics
frame and measured start. Missing/foreign first frames, lost owner cycles and
later acquisition faults refuse passively. Scripted faults, native reset and
the four shared physical screwdriver fixtures pass. A bounded actual cabinet
run captures exactly 32 frames, sequences 17917–17948, byte-equivalent as JSON
to the complete owner evidence prefix. The measured start binds sequence 17917,
and no recipe operation completes. This validates the transport/start fix, not
final tightening, withdrawal or the complete recipe. The engine remains the
frozen factorized candidate `b0b65405` for this diagnostic.
The source snapshot, compiled diagnostics, native prefix comparison, component
logs and scope are checksummed at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/mission-capture-drive-start-20261016`.

### Factorized full-cell physical outcome

The restarted prototype trial using frozen `ecac9f08c` is terminal with exit 1.
It records 28,047 consecutive accepted drive acquisitions, sequences
17917–45963, then refuses sequence 45964 at 45.964 s for 307.715784 N clamp
against the unchanged 200 N maximum. Continuity through the rejecting frame is
verified. Withdrawal never starts. The primary refusal remains distinct from
the owner's later spindle-stop failure: at 47.966 s, shutdown is unacknowledged,
spindle speed is 0.686451 rad/s and actual screw clamp is 309.286010 N. The
two-second stop bound is unchanged. Wall time is 940.623 s.

This confirms useful experimental runtime but does not qualify the integrated
dynamics, retained installation or production adoption of the engine. The
original and prototype trajectories have materially different overload values;
fixed-state comparisons alone cannot establish full-operation equivalence.
Ten checksum-verified files preserve the complete refusal stream, scene,
frozen executable, native engine, runner and scope at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/factorized-noslip-full-cell-20261016`.

### Isolated saturated spindle braking

Checkpoint `e695b6610` adds the explicit native `servo_braking` probe and exports
the cabinet tool's CAD-derived parameters from the native lifecycle fixture.
Spindle inertia is 8.636477520317598e-7 kg m^2; feed mass is
0.06925010602547277 kg. These values are not supplier measurements or the full
coupled effective inertia.

With that rotor inertia, the unchanged 0.2 N m/(rad/s) damping and 0.012 N m
effort ceiling, an isolated contact-free rotor at the observed 0.68645148 rad/s
alternates between +0.68645148 and -0.70300388 rad/s at 0.1 ms. Over two seconds
it reverses 20,000 times, increases kinetic energy 10,000 times and never rests.
Euler, implicitfast and discrete all show this saturated response. At 0.025 ms,
implicitfast/discrete reach rest after one zero crossing; Euler still oscillates.
The pinned engine skips velocity derivatives for force-clamped actuators, so
its implicit schemes give the explicit response while this actuator is clamped.
This isolates a mechanism that can prevent the spindle stop; the cabinet clamp
overload still requires separate validation.

The independent scalar backward-Euler force control reaches rest without energy
increase or meaningful reversal, with the same gain, inertia, timestep and force
bound. Its peak torque for the actual-inertia 0.1 ms case is 0.00568312 N m.
Across the full 60-case comparison, all thirty scalar implicit controls pass
energy/rest checks; the original affine actuator is dissipative in six cases
and reaches rest in eight. The original engine `b8f6aa6d` and factorized
prototype `b0b65405` produce byte-identical output. NoSlip is inactive in this
contact-free test. Six invalid inertia inputs are also correctly refused.

This scalar control assumes a known isolated inertia and is not installed as
a production actuator. A general correction must solve bounded implicit
actuation together with coupled robot/contact dynamics and report the force
actually applied. No production gain, inertia, force cap, integrator or engine
pin changes here. Native parameter/lifecycle checks pass again. Reproduction,
analytic reference and limits are in `simkit/sim_mujoco/bench/SERVO_BRAKING.md`;
22 checksum-verified source, binary, fixture, configuration and result files are
preserved at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-braking-20261016`.

### Coupled bounded-servo experiment

Materia checkpoint `e6edbeedc` adds independent coupled and loaded diagnostics.
Isolated engine branch `assembly-bounded-servo`, commit `f82bc845`, implements
default-off compliant box-force rows for a restricted scalar velocity-servo
subset. Servo compliance is preserved during NoSlip; represented derivatives
are excluded from the implicit metric. The position-stage row uses the known
unit-gear joint Jacobian, since actuator transmission has not run there yet.

All 60 scalar braking records pass dissipation/rest checks. All 324 coupled and
joint-limit configurations pass independent end-velocity force, torque bound,
momentum/energy and applied-force checks at their documented scopes. The
preceding factorized engine fails the first coupled velocity oracle as expected.
Seven helix/retention and three contact-window/friction/session regressions pass
against this candidate. These regressions do not qualify every eligible servo.

The prototype remains unsuitable for production adoption. Its high-level
forward wrappers do not yet cover all public staged APIs, and reclassification
of solved servo forces leaves intermediate smooth-acceleration/constraint
workspace consistency requiring an architectural correction. Inverse dynamics,
derivatives, changing eligibility, fallback, reset and full cabinet behavior
also remain unqualified. No production engine pin changes. Sources, binaries,
engine bundle, negative control, build cache and results are checksummed at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-coupled-20261016`.

### Implicit actuator accounting and integration follow-up

Isolated engine commit `faa635ca` replaces the prototype's force reclassification
with an explicit `qfrc_actuator_implicit` field. Total actuator force remains
reported in actuator/joint space; the smooth force/acceleration baseline excludes
implicit actuator force, and external constraint force excludes actuator rows.
Integration includes all three contributions. Public acceleration/constraint
stages own preparation/classification, repeated solves update force by a delta,
and inverse dynamics uses the same row reference and classification. Memoryless
explicit motors sharing a joint can change control between step1/step2 when no
aggregate joint cap couples their limits. Sleep and IPC fall back to the old path.

The API diagnostic passes 108 configurations: public staged Euler/implicitfast,
full/split execution for all three integrators, repeated solves, forward/inverse
agreement, copied/reset force fields, control clamping, changing an explicit
motor command between stages and independent analytic transition derivatives.
Every case requires an actual bounded-servo row. The previous `f82bc845` engine
fails the smooth-baseline consistency oracle. The 324 coupled/loaded cases,
60 scalar records and ten helix/contact regressions still pass. Raw discrete
stages, unsupported fallback matrices and general derivative coverage remain
outside those claims.

A separate damped-coupling diagnostic preserves a new failure: against an exact
bounded 2x2 backward-Euler step, discrete passes 36/36, but Euler and implicitfast
each pass 18 and fail 18. Maximum velocity error is 0.269661 rad/s; maximum
end-velocity servo force error is 0.0104346 N m. Those schemes solve the bounded
rows against M before integrating other dampers against a different effective
inertia. The next correction must make those operators consistent. Earlier
discrete-only thread retention also failed, so switching the cabinet integrator
is not qualified by this reduced fixture. No cabinet run or production pin
change is claimed. Exact sources, binaries, negative control, engine bundle and
results are checksummed at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-accounting-20261016`.

### Consistent bounded-servo metric

Isolated engine `9a38016a` makes effective-mass usage distinct from discrete
spring-row integration. Euler retains its joint-damping diagonal; implicitfast
uses its existing lower-pattern velocity derivative. Both solve the bounded
rows and advance velocity with that same operator. Public actuation refreshes
the metric before constraint regularization, preserving public staged behavior.
Constraint-coupled free bodies stay in the shared symmetric solve; decoupled
standalone bodies retain their local gyroscopic correction. Flex, plugins and
passive callbacks remain outside the experimental servo subset.

The damping matrix expands to 324 cases with joint, other-actuator and tendon
damping. Initial results passed 316: eight discrete/tendon/NoSlip cases exposed
the old NoSlip backbone approximation. When bounded servos coexist with rank
couplings, NoSlip now uses inverse-Jacobian rows from the full effective solve,
allocated only for the current island. It avoids a rows-squared Gram matrix;
large-model cost of this exact path remains unmeasured. All 324 cases now pass,
with maximum velocity error below 1.1e-15 rad/s. Prior failures remain archived.

The API matrix expands to 216 passing cases with passive joint damping and an
extra explicit motor, including independent analytic derivatives of the damped
2x2 system. The prior 324 coupled/loaded cases, 60 scalar records and ten
thread/contact regressions also pass. Four shared physical screwdriver cases
pass with the frozen candidate bundle: both loaded handedness cases retain
clamp through withdrawal, and both unloading controls refuse.

Two initial native attempts failed before physics because the copied `.so`
aliases became separate files, loading duplicate simulation-core registries.
The corrected `servo-metric-candidate-v3/out` preserves aliases to one inode per
library and uses matching freshly built NativeKit libraries. Those bootstrap
refusals are distinct from the passing physical fixture. No live runtime library
is overwritten. Exact sources, compiled probes, native bundle, fixture evidence,
intermediate failures and scope are checksummed at
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-metric-20261016`.
The production engine pin remains unchanged. Full cabinet execution, broader
fallback/API coverage and unfactorized-path comparison remain separate gates.

### Unfactorized comparison and fresh inverse input

Engine `9a38016a` also passes the 216 API, 324 damping, 324 coupled/loaded cases
and 60 scalar records with factorized NoSlip OFF. This closes that reduced
option-comparison gate; it does not establish full cabinet equivalence or the
bounded-servo-OFF comparison.

An independent 162-case inverse fixture supplies only state, controls and
acceleration to fresh data. Another joint's position/velocity actuator exercises
negative-clamped, unclamped and positive-clamped force. All primed cases passed,
but 60 fresh cases failed at `9a38016a`, maximum force error 0.007099 N m.
Engine `16859bc6` evaluates force-clamp state from current inputs for supported
memoryless scalar fixed-gain none/affine-bias joint actuators. It leaves dynamic,
delayed, plugin and nonlinear actuator handling unchanged. All 162 fresh and
primed cases now pass, maximum force error below 2e-18 N m, and the existing
API, damping and coupled/loaded matrices still pass. The ongoing cabinet trial
continues using frozen `9a38016a`; it is not evidence for this later inverse fix.

### Addressed actuator blocks and disabled-feature checks

Engine `11644f13` indexes control limits by control address and gear rows by
output address. The 648-case probe includes 324 supported scalar cases after a
multi-input PID and 324 SO3 fallback cases. Baseline `16859bc6` fails 108 PID
cases; the corrected lookup passes all 648. SO3 remains outside the supported
transmission subset and explicitly requires the known legacy saturated step.
Initial tests incorrectly expected a bounded row for SO3; that fixture
expectation was corrected without widening engine eligibility.

The 162 fresh-inverse, 216 API, 324 damping, 324 coupled/loaded cases and 60
scalar records still pass. With bounded servos OFF, the 60 scalar and 9,216
fixed contact/friction records are byte-identical to engine `b0b65405`.
This is reduced compatibility evidence, not general trajectory equivalence.

### Frozen full-cabinet outcome and native integration bypass

The `778f521ed` cabinet executable with frozen engine `9a38016a` is terminal,
exit 1. It accepts 28,047 consecutive drive frames, sequences 17917–45963,
then refuses 45964 at 45.964 s: clamp 307.715784 N exceeds 200 N. At 47.966 s,
spindle stop remains unacknowledged, shaft speed is 0.686451478 rad/s and
retained clamp is 309.286010 N. Withdrawal never begins. Reported execution
wall time is 1389.794 s; this concurrent-work run is not a performance comparison.

The production recipe capture now matches the independent collector for the
entire accepted prefix and the rejecting frame. The recipe remains incomplete.
The drive stream, rejecting frame and terminal physical acquisition also equal
the earlier `b0b65405` trial exactly.

Code inspection identifies a native bypass: SimKit creates a motor plus servo
per joint, sets a joint aggregate effort cap, and retains motor gain 1 while
commanding that motor to zero in servo mode. The experimental engine rejects
this shared-cap configuration. Thus the native fixture passes above establish
legacy-path compatibility, not active bounded-servo qualification. The next work
is a native small-inertia braking regression and a single affine actuator per
joint for its mutually exclusive drive modes, followed by renewed physical
qualification. No clamp/torque threshold or production pin has changed.

The fresh-inverse/unfactorized evidence is checksummed under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-fresh-inverse-20261016`;
actuator-block and disabled-feature evidence under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-blocks-20261016`;
and the frozen full-cabinet refusal, native bundle and collector comparison under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/servo-metric-full-cell-20261016`.

### Single-drive activation and contact convergence

Materia `2a8dcbe91` replaces the paired actuators with one affine actuator per
joint, resetting its law on each mode change. With experimental engine
`11644f13`, the NativeKit small-inertia regression passes all 36 cases; the
paired-actuator negative control fails all 36 and reproduces its frozen output.
The pinned engine passes its 11 native regressions and all four shared physical
fixtures, whose reports are byte-identical to the earlier pinned reference.
The experimental native suite passes 12 tests before the additional diagnostic.

Active bounded integration exposes a coarse-step issue in the shared loaded
fixture: eight substeps time out, with periodically zero final-state clamp and
axial-speed oscillation above the unchanged rest limit. Applied contact-window
mean clamp remains approximately 46–51 N. At 16, 32 and 64 substeps, all four
fixtures pass, including refusal of unloaded controls and loaded stop/release/
withdrawal retention. At stop acceptance, the right loaded 32/64 cases differ
by less than 0.01% in clamp and 0.077 micrometre in depth. This qualifies the
reference fixture convergence only; it does not prove cabinet convergence.

The diagnostic CLI accepts an explicit physics-substep floor, leaving the
authored scene and all acceptance limits unchanged. Cabinet reports now include
the engine's compiled bounded-servo support, total actuator count and actual
bounded constraint-row count. The query does not evaluate physics or apply
pending commands. Native tests check mode-specific row activation, unchanged
rotor feedback, wrong-thread/backend/handle refusal, and pinned-engine support
reporting. Both engine variants pass the new diagnostic API test; all 36
experimental native cases also pass with explicit row-activation assertions.

Evidence and frozen runtimes are checksummed under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/native-single-affine-drive-20261016`
and `.../physical-contact-convergence-20261016`. The next full cabinet run uses
1 ms, NoSlip one, automatic Jacobian and an explicit 32-substep floor. A
successful physical cabinet installation, the continuous placement/tool-change/
two-screw sequence, and product qualification remain open. The production
MuJoCo pin is unchanged.

The first diagnostic-enabled cabinet launch (`b971e0575`) stopped before
driving: the application attempted the owner-thread-only world query after
hosting began, correctly receiving `NKSIM_ERROR_WRONG_THREAD`. Its frozen
bootstrap refusal is under `.../single-drive-host-query-refusal-20261016` and
does not establish a physical fastening outcome. The follow-up publishes an
immutable backend diagnostic payload with each simulation snapshot and exposes
MuJoCo snapshot/frame readers. Cabinet observations use the retained frame.
Tests cover hosted session reads, concurrent snapshot readers, snapshot/frame
lifetime after world/session destruction, and a frozen servo snapshot retaining
its row after the live drive changes to effort mode. Both the experimental and
pinned engines pass the diagnostic API checks; the experimental native braking
matrix and the MuJoCo world/session/contact-window regressions also pass.

The immutable snapshot path and its frozen native runtime are retained under
`.../snapshot-actuator-diagnostics-20261016`. Both the experimental 32-substep
fixture set and the pinned default fixture set pass after this change; each
set's four reports and summary are byte-identical to its preceding reference.
The follow-up diagnostic uses `nactuator`, independently of scalar control-slot
count `nu`; pinned and experimental diagnostic checks still pass, including
all 36 experimental braking cases. The full cabinet trial remains a separate
qualification gate; these fixture results cannot complete it.

### Current-main lifecycle integration

Main `b56526d18` is merged in `da616f88e`, retaining the shared CAD collision
path while adopting asynchronous simulation retirement. The screwdriver
branch's deterministic Stop setup fix (`6d631f963`) is reused in `378531c2a`.
The tending fixture initially refuses its old reach fingerprint. Normal reach
revalidation checks all 96 saved poses and 23 production paths against current
inputs; only the input fingerprint changes (`a22c7bf92`). All layout, pose and
route values remain identical.

The lifecycle check then exposes dependence on first-path planning: playback is at 0.01 seconds,
with one planner active and no simulation/playback error. The controlled test
fixture now holds the real cell's production mission on its measured initial
blank-presence input before planning. It verifies that input through the
mission's sensor route and requires zero planners during setup. All original
clock-publication, busy-worker Stop, responsive-frame, transport-exclusion,
retirement and restart checks remain. Two consecutive runs pass: Stop returns
in 0.092/0.059 ms and the slowest shutdown UI frames are 7.92/7.70 ms. Core and
background loading checks also pass. This establishes lifecycle behavior in
the controlled fixture, not execution of the tending production cycle.

Source snapshots, the original refusals, successful runs, certificate comparison
and frozen pinned runtime are checksummed under
`.../main-lifecycle-integration-20261016`. The complete cabinet objective and
all stages in `assembly-plan.json` remain unchanged.
