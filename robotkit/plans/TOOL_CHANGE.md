# Automatic tool change

One arm exchanges end effectors at a dock in the middle of a mission: for
example a gripper and a screwdriver, a welding torch and a probe, or two
machine-tending grippers. This started as step SD15 of the robot screwdriver
(`machinekit/examples/robot-screwdriver/PLAN.md`). It moved here because the
same machinery serves machine tending, the welder and any multi-tool cell.

What a tool change has to be:
- **Physically real.** The tool is a CAD subassembly with its own joints (jaws,
  feed slide, spindle) and its own mass and collision geometry. It is attached
  to the flange or parked in its dock. It is not a static configuration picked
  at build time, and not a kinematic object trailing the flange by one tick.
- **Measured.** The cell knows which tool is mounted, and whether it is locked,
  only from fresh, clocked lock and identity feedback, never from what was
  commanded.
- **Owned.** A tool's process outputs (spindle, vacuum, torch) belong to one
  process lease. An exchange cannot start while the outgoing tool is still
  live.
- **Recoverable.** Every interruption leaves a named physical state: which
  tool is where, and locked or not. Resume continues from it rather than
  replaying.

## What already exists (SD15 drafts, 2026-10-13/14)

Compiled and tested in the RobotKit tool-capability suite (660 assertions) and
CadBridge (194):
- `ToolRuntimeSelection`:
  - routes outputs and sensor frames to the selected end effector;
  - an exclusive process lease;
  - outputs initialised safe on selection;
  - a lease cannot be released with unsafe outputs;
  - selection requires the shared lock and fresh feedback for the requested
    identity.
- `ChangerLockObservation`: measured mounted-tool identity, lock state, source
  clock and acquisition time.
- `ToolChangeTransaction`:
  - the outgoing tool is made safe and deselected before unlock;
  - it then advances through measured unlocked, empty, attached and locked
    observations;
  - lock commands can be retried;
  - stale or backward feedback is rejected, keeping the retryable phase.
- The CadBridge shared-lock factory for an `EndEffectorSet`, with a measured
  short-to-long exchange that changes the selected TCP.
- `AssemblySimulationBridge.subtree` / `toFloatingRobotModel`: split a CAD tool
  subtree off the robot, rebase it at its root and compile it as a floating
  articulated runtime that keeps its internal joints. Compiled and covered by
  the current CadBridge suite (203 assertions).

Native attachment support (RobotKit/SimKit, both backends; TC0 verified 2026-10-18):
- A removable fixed joint from one robot runtime's link to a second runtime's
  floating root. It captures the measured relative pose (no snap) and rejects
  duplicates and cycles.
- A fixed follower from any session body, such as a static dock, to a floating
  root.
- Regressions for attach, follow, internal joint actuation, release and static
  dock reattachment pass. The earlier MuJoCo reattachment failure is fixed.

Mission data, SceneArtifact v45 at the time:
- A `toolChanger` record: master and dock connectors, removable CAD
  occurrences, work channels, unique nonzero identity codes (inputs least
  significant bit first; zero means empty), lock command, measured lock and
  identity inputs, initial tool, and maximum feedback age.
- A `changeTool` step.
- Validation across handling steps.

## Steps

**TC0. Land the native joints (done, 2026-10-18).** Build and run the robot-to-robot and
dock-to-robot followers on SimKit and MuJoCo:
- Fix the static-dock reattachment failure, diagnosing it first. Done
  2026-10-14 during SD12, which uses the fixed object follower. There were
  three causes:
  - The MuJoCo backend rebased only a moved root's rest frame when a joint
    attached it, so a floating tool's own links no longer met their joints at
    rest. The whole subtree now moves rigidly.
  - The tests stepped manually after `start()`, but realtime refuses manual
    steps.
  - The tests also released after manual steps without stopping the host.

  RobotKit SimKit and MuJoCo native suites pass.
- Rerun the generated FFI audit.
- Checks:
  - no-snap attach;
  - following under arm motion;
  - the tool's internal joints still actuate;
  - its mass loads the arm;
  - release keeps the pose;
  - topology changes only at a stopped or post-tick boundary.

**TC1. Tools as their own runtimes (done, 2026-10-18).** `AssemblyRobot` compiles the arm without
the changer tools and compiles each tool subtree as a floating articulated
runtime. The tool's own sensors and joints (jaws, feed, spindle, force/torque)
bind to its runtime. At startup the initial tool is attached at the flange and
the others are held in their docks.
- Checks: the gripper and screwdriver behave as today when mounted, and a docked
  tool stays put.

**TC2. Lock and identity I/O.**
- The simulated changer reports lock state and identity code from the physical
  joint state: locked means the follower joint exists and the lock output is
  on.
- It publishes those as clocked cell inputs, and a hardware cell reads the same
  inputs.
- `ToolChangeTransaction` consumes only these.
- Checks: stale, missing, wrong-identity and conflicting feedback each stop
  the exchange with a named reason.

**TC3. Dock motion.**
- Dock approach, insert, retract and fetch paths are planned from the CAD dock
  and master connectors, with the tool's collision geometry following whichever
  body carries it.
- The exchange runs only at a mission boundary where no process lease is held.
- Checks: collision-free dock motion with each tool mounted, with none, and
  with the dock occupied.

**TC4. Live TCP, collision and capabilities.**
- On a measured lock the mission switches the active TCP and the arm's
  collision description, and moves the tool's capabilities (screwdriver,
  gripper) to the selected runtime.
- Planning in progress is invalidated rather than continued with the old tool.
- Checks: a move planned for the screwdriver's TCP is rejected after a change
  to the gripper.

**TC5. Mission step and recovery.**
- `changeTool` runs the transaction end to end.
- Interruptions are named:
  - mid-unlock;
  - the tool left in the dock but not released;
  - nothing mounted;
  - the wrong tool mounted.
- Resume continues from the measured state.
- Checks: each interruption, then a resume, then a complete exchange on both
  backends.

**TC6. Cells.** One-arm variants:
- the screwdriver cell (SD15a with gripper and screwdriver);
- machine tending with two grippers.

Show equivalent mission behaviour on both backends and scripted cell I/O.

Order: TC0 → TC1 → TC2 → TC3 and TC4 (independent) → TC5 → TC6.

## TC0 current-main acceptance (2026-10-18)

Work continues on branch `tool-change`, based on committed main `2c45249ef`;
unrelated main working changes are left in place. Both current RobotKit native
suites pass, including no-snap attachment, duplicate/cycle refusal, moving-arm
following, independent internal tool joints, release pose, dock reattachment
and refusal of topology edits while the realtime host owns the world.

A shared physical-load regression now runs on both backends. A 19.62 N effort
drive lifts a bare 1 kg vertical carriage at 0.981 m/s after 0.1 seconds. With
a separately simulated 2 kg tool attached to it, the same drive produces
-0.327 m/s, matching the combined mass and gravity. This distinguishes a
physical attachment from copying the arm pose without transmitting tool load.

The generated SimKit FFI audit passes for Linux x86-64, Windows x86-64, macOS
x86-64 and macOS ARM64 with `portable-abi64`. Its output is byte-identical to
the checked-in interface. Evidence is retained outside the repository under
`tool-change-20261018`. TC1 through TC6 remain open; these native checks do not
claim an executable mission exchange.

## TC1 partition and physical mass foundation (2026-10-18)

`AssemblyToolPartition` separates removable tool subtrees from the arm before
runtime compilation. Internal articulation, saved coordinates, docked world
poses and local metadata are retained. The source cell is not mutated.
Overlapping tool subtrees and non-fixed attachment boundaries are rejected,
so one physical body cannot accidentally belong to both the arm and a tool.

Floating CAD tools no longer inherit the fixed world's synthetic 1 g anchor
mass and inertia. A new exact CAD-mass assertion failed before the change and
passes after it (195 assertions). The expanded CadBridge suite passes all
203 assertions, including root inertia, two-tool partitioning, saved internal
motion, dock pose, source immutability, invalid boundaries and conservation of
the combined arm/tool mass. Fixed assembly conversion keeps its existing anchor.

Application-side fragment startup now compiles each floating tool with only its
physical joints, sensors and work outputs. Its ownership, internal joint motion
and parked-tool regression passes on both backends, as does the complete app
test suite using current main's pinned SDK (9e37bf4ac / NativeKit 6168df3b8).

Normal application startup now splits changer tools automatically, attaches the
selected tool at the live flange and holds the others at their CAD docks. The
focused process regression has passed pneumatic gripper actuation and a complete
screwdriver tightening cycle on both backends (`tc1-process-runtime5`). The
powered-up arm startup and homing check passes too. The lower-level manual
fixture exposed a parent-only attachment defect in MuJoCo, now fixed and covered
by both native suites. Reset lifecycle coverage and the complete app regression now pass against the
paired reset rebuild (`tc1-reset-lifecycle-green`, `tc1-reset-integrated-app-green`).
All six native RobotKit and SDK core/session suites pass. Attached resets preserve
the mount graph; detached resets restore the free tool to its original pose.
Reset has an explicit backend operation rather than relaxing ordinary constrained
pose-write checks. TC1 is complete; executable exchange remains TC2 through TC6.

TC2 groundwork is in progress: a native snapshot query returns the physical
follower joint, parent identity, both body poses and the original physics clock.
Its generated FFI audit passes on all four targets. A shared clocked digital
input adapter rejects missing, stale, unknown, contradictory and backward
lock/identity feedback. The input/transaction acceptance passes 111 checks, including controller-clock
rollback and local discrete inputs (`tc2-clocked-final-runtime`).
Simulation input publication and mission consumption are not yet integrated.

## Native mount state and parent-only displacement (2026-10-18)

The mount query returns a follower only when its joint is present in the sampled
physics state. Parent and tool-root poses and the original physics clock come
from that same snapshot. A dock may share a carrier body with another interface;
the query retains both poses rather than inferring the interface from a body ID.
Detachment clears the mount without manufacturing a newer acquisition time.

A second native regression reproduced the application's direct-attachment
failure: an arm displaced 0.125 m, with its floating articulated tool still at its
original 0.5 m position, attached successfully on SimKit but failed on MuJoCo.
MuJoCo had only rebased a mount's rest frame when the child moved. Fixed mounts
now always derive that rest frame from their explicit joint frames, retaining
the live pose and the whole tool's internal rest relationships. Both RobotKit
native suites and the MuJoCo SDK core/session suites pass. No tolerance changed.
