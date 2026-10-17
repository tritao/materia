# Cabinet assembly: simulation fidelity scope (2026-10-16)

## Landing checkpoint (2026-10-17)

Migration `7410bfa89`, workspace cleanup `cc8ce3ac3` and application fixture
fixes `152025247` have passing functional checks. The continuous run starts from
eight declared fixture/support/seated-controller prerequisites, executes the
other 28 operations in one canonical kinematic scene and records all 36.

| Stage | Reference coverage |
|---|---|
| 1 — Product | 57 occurrences, BOM, mating frames and 36-operation recipe; supplier configuration remains open. |
| 2 — Cell | Four interchangeable tools, fixtures, separate kits, reach and collision checks. |
| 3 — Seating | Retained 16-case contact-physics qualification, separate from planning. |
| 4 — Perception | Fourteen qualified synthetic pose inputs, with identity/uncertainty/tolerance refusals. |
| 5 — Fastening | Shared runner/process model, qualified pickup/entry, twenty accepted screw attachments. |
| 6 — Backplate | Five loose modules placed around the prepared controller; all twelve module screws accepted. |
| 7 — Harnesses | Eight clocked connection processes, capsule routes, access checks and rework invalidation. |
| 8 — Closure | Populated plate and cover transferred and seated; eight closure screws accepted. |
| 9 — Acceptance | Inspection/electrical recipes, failed final continuity then fresh retry, one unit record. |

29/29 cabinet/shared workspace entries pass. Representative **test-process wall
times**, including preparation/checks and excluding compilation:

| Workspace test | Seconds |
|---|---:|
| `cabinet-continuous` / `cabinet-continuous-fault` | 8.00 / 7.90 |
| `cabinet-fastening-phases` / `cabinet-fixture-follow` | 22.62 / 22.39 |
| `cabinet-harness-execution` / `cabinet-process-execution` | 13.61 / 11.51 |
| `cabinet-lifter` | 32.71 |
| `cabinet-full-sequence` — one separate post-commit run | 169.95 |
| `app-regression` / `app-screwdriver-bench` / `assembly-fastening` / `simulation-profile` | 43.61 / 2.68 / 13.21 / 36.34 |
| `screwdriver-registration` / `screwdriver-feeder` / `screwdriver-blow-feed` (both backends) | 1706.8 / 1377.1 / 2045.6 |

**Runtime gates remain open:** several normal planning tests exceed ~10 s and
the whole cabinet exceeds 60 s. Whole-run CPU sampling attributes 61.5% to
collision checks and 10.4% to HashLink. No CollisionKit/native optimization was
started after this profile. The modeled production clock is separately 888.69 s.
[README.md](README.md#current-validation-2026-10-17) has every test name/time,
compile-time accounting and the separate physics qualification results.

Open inputs remain supplier drawings/tolerances, support fastening details,
qualified joint programs, tool payload/lock/vacuum ratings and actual electrical
procedures/limits. Stages **10–11** need physical-cell calibration/commissioning
and real reliability/failure data. Work stops at this review checkpoint; the user
decides when it lands on main. No merge to main, push, engine or pin change.

Updated by the user after the main merge: planning uses simple collision proxies
and kinematic screw engagement. The budgets below are completion gates.

This decision supersedes the open full-cell physical-fastening gates in
`SCREWDRIVER_INTEGRATION.md`. That document stays as history. It no longer
defines what "done" means for this example.

## Why

This records the situation at the scope change; the landing checkpoint above is current.

The example exists to plan and check the assembly of the cabinet:

- reach and collision-free paths;
- feasible sequence, tool access and precedence;
- cycle time;
- process logic and fault handling (missing screw, torque or angle out of
  window, part not seated).

None of these questions needs thread friction, rundown clamp force or spindle
braking simulated in MuJoCo contact dynamics. A real screwdriver runs its own
closed-loop torque/angle controller and reports pass or fail. The cell
consumes that result.

About 36 hours and 130 commits went into this work. It produced one placement
and one screw. Full-cell runs take 15 to 23 minutes each. Stages 4 and 6 to 11
have not started. The cost is in the wrong place.

## Fidelity by question

| Operation | Fidelity |
|---|---|
| Motion, reach, collision, sequence, tool change | One kinematic scene with simple collision proxies: one convex hull or box per module/part, capsules for harness segments. Refine to exact CAD hulls only for tight margins or intended contact, including bores, sockets and mating faces. |
| Controller placement and seating | Keep the existing contact-physics gate (16-case campaign, passing) |
| Fastening | Kinematic pickup and attach-on-engage events on the existing KinematicCell attachments, followed by the shared joint process model (torque vs. angle, duration, fault outcomes). Retain the accepted screw on its named support. Planning has one scene and no MuJoCo session to synchronize. |
| Harness, enclosure, electrical test | Sequence and process logic first. Add physics only for a specific question that needs it. |

The process-model level is the clean model here: it is the level at which the
real cell is controlled. Do not build a cabinet-only fastening stack. If the
shared screwdriver runner has no process-level completion path, add one there
as a small explicit fidelity option. Keep that change minimal and note it in
the commit message: the screwdriving worktree owns that code.

MuJoCo contact remains for the existing placement seating gate and the shared
screwdriving project's bench. Do not start new native pickup/entry sessions for
planning or optimize CollisionKit queries over full CAD hulls.

Detailed fastening physics (helix friction, retention, braking) belongs to the
screwdriving project as an optional single-screw bench. It is not part of the
cabinet gate.

## Stop

- **MuJoCo engine work.** Keep the branches `assembly-noslip-reference`,
  `assembly-noslip-factorized` and `assembly-bounded-servo` in the
  `simkit/vendor/mujoco` fork as they are. Do not push them, do not change the
  pin, and make no new engine commits. The sparse-Jacobian fix
  (`e7bdf4a5`/`e5cdea41`) is a real upstream bug and a candidate for a
  separate upstream PR later; that is not part of this work.
- **Full-cell physical fastening runs** as a gate. Let the current run finish
  and record its result in one line. Start no new ones.
- **Per-attempt evidence bundles** (frozen binaries, checksums, native
  bundles). Ordinary tests and commit messages are the record. Keep what
  already exists; add no more.
- **Characterization-only commits.** Each commit should move a plan stage
  forward or fix a defect.

## One quick check before switching

**Completed earlier:** the assumed `0.00042 kg m²` spindle armature passed all four
small shared fixtures in 2.12 s on the pinned engine; see SCREWDRIVER_INTEGRATION.md.
This check is closed. The original bounded instruction follows for context.

The spindle uses CAD-derived inertia only (8.6e-7 kg m^2). A real screwdriver
also has motor rotor and gearbox inertia, which is much larger: rotor inertia
times gear ratio squared. Set a realistic `armature` on the spindle joint
(SimKit already passes `armature` to MuJoCo) on the pinned engine. Then rerun
the small braking and loaded shared fixtures, not the full cell. Record the
outcome in a few lines. Spend at most about an hour on this. Whatever the
outcome, the cabinet still switches to process-model fastening.

## Next, in order

1. Process-model fastening with attachment for both controller screws, plus
   the tool change, run continuously from the seated placement. This must be
   quick enough to run as a normal workspace test (seconds, not minutes).
2. Whole-backplate assembly (stage 6) at planning fidelity: sequence,
   precedence, reach and collision for every module and fastener.
3. Perception (stage 4) at the level the sequence needs: pose-estimation
   inputs and their tolerances feeding placement. No sensor-physics
   research.
4. Harness installation and enclosure closure (stages 7 and 8): sequence and
   access first.
5. Acceptance testing (stage 9): the electrical test recipe as process logic.

Stages 10 and 11 (hardware transfer, reliability) still need real supplier
parts and a physical cell. Leave them as documented open inputs.

## Runtime budgets

- Each normal cabinet workspace planning test: **under approximately 10 seconds**.
- The complete continuous cabinet sequence: **under approximately one minute**.
- Measure wall runtime including scene preparation and checks. Cold compiler and
  native build time is reported separately. The modeled production cycle clock
  remains separate from the test's wall runtime.
- The retained contact-physics seating qualification and shared screwdriver bench
  answer separate physics questions; report their runtimes separately.

These are gates to achieve, not claims about the current implementation. Reducing
collision fidelity outside tight margins and removing the planning physics session
must supply the speed; do not relax reach, attachment identity or process checks.

## Done for this example

- Every simulated stage runs end to end in one continuous scene at planning
  fidelity, with one canonical KinematicCell scene and no parallel screw physics session.
- Workspace tests cover nominal and fault cases per stage, and each test runs
  in seconds.
- The README states plainly what is simulated at which fidelity, and what
  needs hardware.
