# Simulation fidelity levels

Simulation currently advances the runtime/device pipeline even for checks that
only need geometry. MuJoCo models dynamics, contacts, compliant couplings and
authored drive laws; the deterministic backend supplies simplified test dynamics.
Physical execution matters for seam tracking, force search, brake holding and
frame stretch. Long deposition checks, reach sweeps and preview scrubbing can
use other explicit contracts. This plan adds fidelity levels over one execution plan.

Packages involved: `simkit` (backends and model layers), `robotkit` (runtime/device simulation),
`app` (players, project-source cases, editor), `machinekit` (example acceptance).

## Levels

| Level | Evaluates | Typical checks |
|---|---|---|
| Kinematic | The plan's timed joint states replayed exactly; no forces, steps or contacts | Toolpath and deposition geometry, reach and collision sweeps, long prints, plan timing |
| Ideal | Rigid bodies, ideal drives and transmissions, contacts | Grasp and handoff, pneumatics, contact-dependent cycle time |
| Physical | Ideal plus compliance, motor holds, step rounding, encoder placement, sag | Tracking accuracy, force search, holding and brakes, printer frame stretch, shaping residuals |

`Test` is a separate diagnostic category for the deterministic test backend:
simplified dynamics, exact target/projection laws and collision proxies. Runtime,
device and orchestration tests still need it, but it cannot satisfy any of the
three engineering levels above. Every session reports a concrete level; backend
default selection is a construction request, not a nullable result. Level enum
numbers are not an accuracy ordering.
Acceptance also has an explicit `Model` requirement for simulation-free data and
contract checks. It is not a backend level or an unclassified session.

## Rules

- One plan for all levels. Planning, certification, streaming and device compilation never change
  with the level; only the simulator chooses which effects to evaluate. A lower level cannot hide a
  planning defect.
- Each check declares the minimum level it requires. Requesting a result the level does not
  model (seam error from a Kinematic run) is an error, not an ideal answer. Tests run each check
  at its declared level, so a pass at a lower level is never reported for a physical property.
- Levels are whole model layers. Physical adds the compliance/motor-hold/quantization layer; Ideal
  omits it; Kinematic bypasses dynamics. No scattered fast-mode branches inside models, and the
  models themselves are identical across levels.
- Results record the level they ran at. Engineering numbers (bead volume, seam error, cycle time)
  are reported with it.
- Relation to `app/plans/REALTIME_PREVIEW.md` (sheet-metal branch): that contract requires the
  real physics at real time and forbids animation-only playback presented as the preview. Kinematic
  playback here is a separately labelled mode for geometry and scrubbing, never the real-time physical
  preview. The two plans share the level vocabulary; RP keeps its no-substitutes rule.

## Steps

**SF0. Survey and baseline.** Inventory where each effect is switched on today (MuJoCo vs
deterministic backend, motor holds, couplings, step observation, pneumatic substeps) and which
project-source/MachineKit checks depend on which effects. Record suite wall time and peak memory per
case on local main as the baseline.

**SF1. Level vocabulary and model layers.** A `SimulationFidelity` value owned by the simulation
session; effects grouped into layers selected once at world construction. Physical reproduces today's
results bit-for-bit. Acceptance boundaries follow asynchronous simulation builds; worker
observations are synchronized and cannot bypass Model-only or minimum-level admission.

**SF2. Kinematic backend.** Replays the ExecutionPlan's timed joint states, with deposition, stock
removal and collision queries driven from them. Identical joint trajectories to the plan at sample
times; no device stepping. The [replay contract](FIDELITY_REPLAY.md) describes
session ownership, ordered window retirement, explicit process barriers and
geometric consumers; its matched benchmark retains the original compiler.

**SF3. Declared check levels.** Each acceptance check declares its minimum level; the harness refuses
mismatches. Migrate project-source and MachineKit cases; cases whose checks are all geometric move to
Kinematic, contact-only ones to Ideal. The [Ideal/check contract](FIDELITY_CHECKS.md)
records the executable declarations, Model-only checks, explicit Test comparisons
and the isolated Kinematic stock / Ideal contact cases. Mixed force/tracking checks
retain Physical; a lower level cannot erase their assertions.

**SF4. Cross-level consistency.** For each reference scene, a periodic check that Kinematic geometry
and Physical geometry agree within the physical model's derived deviation (for example belt stretch
m·a/K), so the levels cannot drift apart unnoticed. The [reference contract](FIDELITY_CONSISTENCY.md)
checks same-clock free fall across Kinematic/Ideal/Physical and spring-driven
geometry against independent continuous envelopes and discrete solutions, with
stiffness/timestep variants; real-machine bounds remain model-specific.

**SF5. Editor.** Level shown and selectable in the editor; scrubbing and long-job preview use
Kinematic, clearly labelled; Play keeps the real-time physical contract of REALTIME_PREVIEW.
The [editor contract](FIDELITY_EDITOR.md) defines separate Preview/Play actions,
actual-level labels, bounded print-job replay, backward recompile and explicit
input assumptions. Process kinds without a geometry adapter are rejected.

**SF6. Acceptance.** Suite wall time and peak memory against the SF0 baseline; full printer cube and
the pellet printer's large parts checked at Kinematic for geometry and at Physical on short
representative sections; no check's verdict changes. The [printer acceptance](FIDELITY_ACCEPTANCE.md)
records the full Kinematic cube, unchanged geometric limits, Physical short-tab
checks, full-size chunk publication, process wall/RSS and the remaining suite/pellet gates.

External byte-pressure accounting and the printer/editor memory results are in
[FIDELITY_MEMORY.md](FIDELITY_MEMORY.md). The rebased checkpoint covers 207 cases:
158 pass and 49 fail identically on fresh main; [the paired ledger](fidelity-suite-comparison.json)
retains each exception and semantic trace. Native/Haxe, workspace, editor and SDK
coverage is recorded in [the runtime verification](fidelity-runtime-verification.json).
Physical state samples match main bit-for-bit in seven representative cases; the
Kinematic cube keeps its 905184361181 ns plan clock. Existing verdicts and tolerances
are unchanged by fidelity selection. This is not a completely green workspace.

Main's tending implementation/certificate is retained. Experimental placement,
roll/reach changes and their 119 s interlock failure are moved to the
[tending follow-ups](../../machinekit/examples/machine-tending/PLAN.md#follow-ups-separated-from-simulation-fidelity),
with preserved commit hashes and backup. The current main certificate mismatch
fails identically in fresh controls; no tending behaviour is changed here.
Pellet full-size/short Physical acceptance still requires PL fixtures; PL1 remains
outside this landing's frozen scope.

**Order.** SF0 -> SF1 -> SF2 -> SF3 -> SF4 -> SF5 -> SF6. Before or alongside pellet PL1; PL8 and
PL12 rely on Kinematic for full-size parts.

## RF13 checkpoint

RF13 motor holds are implemented on this branch at the user's request; the 13 Physical/mixed
selections pass on the coordinated main snapshot `7b406da44`.
The SF6 ledgers above describe the earlier checkpoint, before this integration;
they do not certify the changed Physical drive/impedance behavior. Ideal retains
its exact-drive contract. RF13 acceptance and the explicit mill gain policy are
tracked in the [printer plan](../../machinekit/examples/printer/PLAN.md) and the
[source-qualified verification record](rf13-verification.json).
