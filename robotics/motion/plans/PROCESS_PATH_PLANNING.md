# Process path planning plan

Status: in progress (see Progress). Planned 2026-10-05, revised 2026-10-06 (see "Revision
2026-10-06"). Runs in `/home/joao/dev/materia-worktrees/gantries` with the same Codex session; the
gantries work it builds on is on local main. The G17 track weld and gantry welder benchmarks are the
starting point.

**Goal.** Plan long process paths (welds, surface passes, arm toolpaths, arm + track or positioner) in
seconds instead of minutes. Decide the discrete choices once, globally:
- IK branch;
- how much the external axes move;
- tool roll where the process leaves it free.

Then make the path smooth, time it once, and check collisions only where the chosen path goes.

Target: the G17 2.6 m track weld plans in under 15 s, down from about 306 s. The robot-welder and
gantry-welder whole-weldment missions plan at least 10× faster than **PP0's original planner** with
the same weld quality. The baseline is PP0's numbers, not the industrial re-baselines (revision 8).

## Revision 2026-10-06

After an architecture review, five decisions change. They supersede anything below that disagrees.
Work already done stays where it fits; what doesn't is reworked in the step named.

1. **IK comes from one general geometric method, not hand-derived families** (PP-D3, PP1).
   - Use **EAIK** (`github.com/OstermD/EAIK`, BSD-3-Clause, C++ core with Eigen; build only the C++
     library, no Python). It derives a subproblem decomposition from the joint axes and positions
     (H/P vectors), returns all solutions (least squares at boundaries) and locks joints for redundant
     chains.
   - EAIK covers spherical-wrist arms (OPW's family), three-parallel-axis (UR-type) arms, and other
     6R arms with intersecting or parallel axes, through 1-D/2-D search where there is no closed form.
   - A spike decides it (PP1a). If it passes:
     - EAIK becomes the 6R backend;
     - the hand-written UR solver goes;
     - OPW (and its vendored library) is deleted once EAIK matches it on every arm OPW handled *and*
       is at most 2× OPW's median time per call (PP1a's speed rule). Otherwise OPW stays as the fast
       path for its family.
   - **No hand-derived polynomial or algebraic IK in materia.** The offset-wrist research work
     (`offset_wrist_polynomial.h`, `scripts/research/offset-wrist-polynomial.py` and the commits that
     prototype it) is replaced by EAIK if the spike shows EAIK solves `RobotArm` as authored.
   - Cartesian machines and their C/C+A heads keep our own small closed form: they have prismatic
     joints, and EAIK targets revolute chains.
   - `RobotArm`'s 35 mm wrist offset: **decided by the user (2026-10-06): `RobotArm` becomes a standard
     industrial spherical-wrist arm** (PP0a). OPW solves it exactly. EAIK's spike targets
     `CobotArm` (UR-type) and generality, not `RobotArm`.
2. **One collision world: materia-collision** (PP-D5, PP-D6, PP5, PP10).
   - The coal collision plan (`collision/plans/COLLISION.md`, CL0–CL8; CL1 done on branch
     `collision`) owns collision: a native world posed from body poses (CL2 materia-collision, CL3 cell
     geometry, CL4 plan validation), avoidance rows (CL5), collision-aware path search (CL6) and
     RRT-Connect (CL7).
   - This plan does not add a second collision system. PP5's lazy checks go through a narrow
     clearance interface. `ArmClearance` implements it until CL2–CL4 land; then materia-collision does,
     and the `ArmClearance` path is deleted.
   - PP10 is now "adopt materia-collision", not a coal API in materia-kinematics.
   - CL6 and PP5 are the same job for process paths: when the collision plan reaches CL6, it reuses
     PP5's interface rather than writing a second path search.
3. **One graph search, owned by us** (PP3).
   - The structured ladder DP (neighbour edges, coarse to fine) is the only search. The Descartes
     dispatch is removed in PP3's close-out.
   - The vendored `descartes_light` submodule is deleted once nothing calls it (PP9).
4. **One route from Cartesian paths to joint paths** (PP6).
   - Every MoveL and FollowPath section in `ProgramCompiler` gets its joint path from the
     `JointPathPlanner`. A short move is a ladder with one candidate per sample.
   - Point-by-point path IK, `RedundancyResolver` and its parameterizations are deleted (PP9), with
     no parallel code path kept for "other" cases.
6. **`RobotArm` follows industry geometry and conventions** (PP0a, decided 2026-10-06).
   - Industry has two dominant 6R families:
     - industrial arms with a spherical wrist (ABB, KUKA, Fanuc, Yaskawa, all arc-welding robots;
       OPW);
     - cobots with three parallel axes (UR; `CobotArm`).
   - `RobotArm` becomes the first; `CobotArm` already is the second.
   - The 35 mm offset was a by-product of stacking identical joint modules, not a design intent.
7. **Plan within the drives, and check geometry once** (PP4, PP5, PP8; from the G17 diagnosis,
   2026-10-06).
   - **What went wrong.** The G17 refined track path peaks at 2.26 m/s² against 0.74 m/s² allowed.
     TOPP-RA retries and then uniformly stretches the weld 1.39×: 378 s instead of about 227 s at
     feed. The track travels 2.2 m instead of 2.6 m, so the arm absorbs the rest (margin 0.628 rad).
     Planning is 88 s, of which 46.6 s is time-law generation with retries and 20.6 s is clearance on
     the timed trajectory. The native search is about 1.1 s.
   - **Fix 1: drive-aware refinement** (PP4).
     - The refinement makes redundant coordinates feasible for their drives before timing.
     - It never hands TOPP-RA a path whose track or positioner motion exceeds the drive at the
       process's speed.
   - **Fix 2: clearance once, on geometry** (PP5).
     - The timed trajectory is a re-timing of the joint path that was already checked. It deviates
       only by the lowering tolerance.
     - Check the geometric path once, with the margin increased by a bound on how far that deviation
       can move any link (collision plan's CL-D5 motion bounds).
     - Drop the separate dense clearance pass on the timed trajectory.
   - **Fix 3: the search wrapper** (state costs, packing, Haxe wrapper work) comes only after fixes 1
     and 2.
8. **Speed targets are measured against the original planner; two more savings** (PP8, 2026-10-06).
   - **Corrected baseline.**
     - The "10× faster" whole-weldment target compares against PP0's original planner, which is what
       it was written to measure.
     - The industrial re-baselines (PP0a) already ran on the new pipeline, so a 10× target against
       them (1.47 s) is not meaningful.
     - PP0's robot welder totals: MuJoCo 223.92 + 17.03 + 3.43 + 49.32 = **293.70 s**; test backend
       161.06 + 17.50 + 3.33 + 47.27 = **229.15 s**. The 10× targets are ≤ 29.37 s and ≤ 22.92 s.
     - The current 9.74 s and 9.81 s meet them (about 30× and 23×).
     - Gantry welder: use PP0's gantry planning numbers if they were recorded. Otherwise use the
       pre-planner Phase E log (40.69 / 124.41 / 193.74 / 437.51 s, total 796.35 s, in
       `gantries-phase-e-app-posture-runtime.log`). Record which.
   - **Saving 1: choose the travel direction before the full search.**
     - Today both directions are fully built and searched (about 978k candidates each).
     - Run the coarse pass for both, pick the direction with the lower coarse cost, and run the fine
       search and refinement once.
     - Fall back to the other direction only when the chosen one fails the fine search, refinement
       or the clearance proof.
     - The two must agree with today's full search on every authored weld; record any case where the
       coarse choice differs.
   - **Saving 2: certify the compiler's checks instead of repeating them.**
     - The task-space check (1.6 s on G17) and the execution checks (1.3 s) re-sample the timed
       trajectory densely.
     - For a refined process section, the exact analytic re-solve and the lowering's validated joint
       deviation already bound task-space error, just as PP5's curve proof bounds clearance.
     - Derive that bound once per section and skip the dense re-sampling where the bound holds.
     - Keep the dense checks for sections without a proof (generated entries, opaque policies,
       timing backends without a lowering bound), as PP5 does.
     - Audit the bound against restored dense checks on G17 and the whole weldment.
   - **Measurement.** Report G17 planning as the median of 5 runs on a quiet host, and say whether the
     host was quiet. A single run between 14 and 17 s is not a pass or a fail.
5. **Refinement is an interface** (PP4).
   - The spline smoothing plus exact re-solve is the first implementation behind a
     `PathRefinement`-style interface.
   - A constrained optimizer (clearance from materia-collision, CL5 avoidance rows, Lane D's QP) can
     replace it later without changing search, timing or callers.

## Why the current planner is slow (survey 2026-10-05, at `878931b06`)

Every arm process plan in production goes through numeric IK in `ManipulatorKinematics`. Descartes
and OPW are built and tested, but no production code uses them.

### Welds

`processkit/haxe/processkit/WeldPathPlanner.hx` + `WeldingPlanRunner.hx`.

**Search structure.**
- The plan, then its rotated closed runs, then the reversed plan (`plan` 157-206).
- For each, 8 fixed rolls at π/4 (`ROLLS` 115).
- For each roll:
  - 6 entry "ways" (`ways` 380-389);
  - 12 numeric entry goals (`sampleCandidates`) plus a continued solve (342-352);
  - corner styles (`follow` 263-288);
  - a budget of 1024 segment tries per entry (`BUDGET` 108).

**Per candidate.**
- The seam is sampled every 2 mm (`STEP` 100).
- `chain` (473-512) does sequential, seed-chained numeric IK per sample. Each result gets a jump check
  and an `ArmClearance.violation`.
- `verify` (291-324) then compiles the whole program (`ProgramCompiler.compile`: IK again inside
  `lowerPath`, differential IK for dq/ds, TOPP-RA) and checks the compiled trajectories for clearance.
- `launch()` compiles once more for the rate schedule (`WeldingPlanRunner` 358).

**Inside the compiler.**
- A plain 6R arm solves point by point.
- With external axes, `RedundancyResolver` runs a beam search. It does (1+2d)·B numeric IK solves per
  sample (up to 300 iterations each, B ≤ 48), plus B² edges and a smoothing re-solve.
- For the 2.6 m track weld that is about 190k IK solves per compile.

**Profile** (`machinekit/GANTRY_PLAN.md` 3851-3998).

| Run | Planning | Checked poses | Notes |
|---|---|---|---|
| G17 track weld, before clearance broad phase | 689.9 s | — | |
| G17 track weld, with broad phase | 385.4 s | — | |
| G17 track weld, with snapshot cache | 306.2 s | 224,878 | current |

- In one run, 49 candidates compiled and were rejected. **All 49 failed in the approach op**:
  - 26 joint-limit overshoots;
  - 17 IK-continuity failures;
  - 6 task-space failures.
- None failed on clearance.
- The time goes into building plans that are thrown away, and into numeric IK.
- Whole-weldment runs take 117–450 s for their worst run (robot welder) and up to 437 s (gantry
  welder).

### Other runners

- `SurfacePlanRunner`: one numeric solve, then `FollowPath`, solved point by point or through
  `RedundancyResolver`.
- `ToolpathPlanRunner`: numeric solve per waypoint, emitting MoveJ per point, with no path IK.
- `HandlingPlanRunner`: MoveL through `lowerPath`.

### What already exists and is unused

**Descartes ladder graph, native.**
- `motion/native/src/configuration.cpp`:
  - `mk_select_configurations` takes caller-supplied candidates;
  - `mk_select_opw_configurations` handles 6R arms (8 OPW branches × ±2π wraps, capped at 64 per
    sample, sample 0 pinned).
- Edge cost: Σ wᵢ|Δqᵢ|, infeasible above `max_jump`. Optional preferred-posture state cost.
- No free axes, external axes, collision or derivative limits.
- Haxe wrapper: `PathConfigurationSelector`.
- `ProgramCompiler`'s 14th constructor argument accepts it, but no production caller passes one.

**OPW analytic IK.** `OpwKinematics` (native `mk_opw_inverse`).
- Parameters are derived from the model and checked by FK.
- Tested on the ABB IRB2400, KUKA KR6, Fanuc R2000 and Stäubli TX40.
- It rejects UR-type offset wrists and any prismatic joint.
- `machinekit` `RobotArm` (used by both welders and the track arm) is documented as spherical-wrist and
  is probably OPW-compatible, but it has never been tested.
- `CobotArm` is UR-type, and there is no closed-form UR IK anywhere.

**Timing.**
- `mk_time_path` / `ToppraPathTiming` already accepts a fixed joint path:
  `JointPathSamples(s, q, q', q'', ?before)`. There is no IK inside timing.
- `ProgramCompiler` still checks the compiled plan against the Cartesian path at 1 ms
  (`checkTaskSpace`).

**Collision.**
- `ArmClearance` is pure Haxe: convex hull corner sets, a sphere/AABB broad phase, and GJK
  (`ConvexDistance`). It returns the first violating pair.
- coal is vendored in materia-kinematics but built only for a smoke test.
- There is no native distance API.

**Tool freedom (G2).**
- `OrientationPolicy` is set per path primitive. `FreeAboutTool` frees spin about TCP +Z
  (`ToolFreedom`).
- A roll sampler enumerates `target.rotation * Quat(Z, roll)`; `WeldPathPlanner` 241-243 already does
  this.

## Decisions

**PP-D1. Geometry first, timing once.**
- The planner produces a complete, limit-respecting, continuous joint path before anything is timed.
- TOPP-RA runs once, on the accepted path, so it can only fail on dynamics.
- **Rejected:** compiling and timing candidates to find out whether they are geometrically feasible.

**PP-D2. Global choice over a lattice, continuous refinement after.**
- A ladder graph over sampled candidates decides the discrete structure: IK branch, external-axis
  usage, roll.
- Smoothing the redundant coordinates plus an exact analytic re-solve makes the result continuous.
- **Rejected for process paths:**
  - numeric beam search (`RedundancyResolver`);
  - per-candidate generate-and-test (the weld planner's roll × entry × corner loops).

**PP-D3. Geometric IK derived from the model, all solutions** (revised 2026-10-06).
- 6R arms use EAIK's subproblem decomposition, derived from the `RobotModel`'s joint axes and
  positions and verified by FK. That covers spherical-wrist, UR-type and other intersecting/parallel
  axis arms.
- Cartesian machines and their rotary heads (XYZ, XYZ+C, XYZ+C+A) use our own closed form.
- Every solver returns *all* branches.
- Arms EAIK cannot decompose use multi-seed numeric IK as a slower fallback, flagged in diagnostics.
- **Rejected:** hand-derived per-family or polynomial solvers in materia.

**PP-D4. External axes are part of the graph, not a second solver.**
- A group splits into an external chain (track, gantry axes, positioner) and an arm sub-chain whose
  base pose comes from the external values (G3 derives the split).
- Candidates are external-lattice values × free-axis values × arm branches.
- **"Rule" presets** are a degenerate lattice with one value per sample. Examples:
  - "track follows the TCP at a fixed offset";
  - "positioner holds".

  They are the cheap industrial default, and the full lattice is used when a rule fails.

**PP-D5. Collision lazily, on the winning path; geometry checked once.**
- Search ignores collision.
- The chosen path's samples and joint-space edges are checked. Colliding candidates or edges are
  removed and the search repeats, up to a bound.
- The refined path is checked once, with a margin covering the lowering tolerance's worst link
  displacement (revision 7). The timed trajectory is not checked again densely: its joint deviation
  from the checked path is already bounded and validated by lowering.
- **Rejected:** checking every candidate. Most are never on the winning path.

**PP-D6. Native core, Haxe orchestration.**
- Candidate generation, graph build, search and refinement are C++ in MotionKit's native library,
  next to `configuration.cpp`.
- Haxe passes the problem in and gets a joint path plus diagnostics back.
- Collision goes through a narrow clearance interface. `ArmClearance` serves it until materia-collision
  (collision plan CL2–CL4) lands; then materia-collision's native world does (PP10). No second collision
  system.

**PP-D7. Deterministic.** The same inputs give the same path: single-threaded by default, with stable
candidate ordering and tie-breaks.

**PP-D8. The process states preferences; the planner knows no process.**
- Welding, painting and handling supply:
  - tool freedom per sample;
  - a preferred roll and the cost of roll changes;
  - corner-continuation hints;
  - posture and limit-margin weights;
  - external-axis cost.
- The planner never imports ProcessKit.

**PP-D10. One search, one route, one collision world** (2026-10-06).
- The structured ladder DP is the only graph search (Descartes removed).
- `JointPathPlanner` is the only Cartesian-to-joint route in `ProgramCompiler`.
- materia-collision is the only collision world once it lands.

**PP-D12. Redundant coordinates respect their drives before timing** (revision 7).
- A redundant coordinate x(s) (track, positioner, roll) moves at the process's planned path speed v(s).
- So its drive's limits become path-shape bounds that refinement enforces:
  - |x'(s)|·v ≤ v_max;
  - |x''(s)|·v² + |x'(s)|·|dv/ds|·v ≤ a_max.

  v_max and a_max come from the compiled model's drive-derived limits; the second bound is
  conservative where v changes.
- TOPP-RA then has no reason to stretch the process. A stretch or retry on a refined process path is a
  defect to report, not a fallback.

**PP-D11. Refinement behind an interface** (2026-10-06). Spline plus exact re-solve first; a
constrained optimizer can replace it without touching search, timing or callers.

**PP-D13. Lattices where the solution lies; refinement minimizes the ladder's objective** (2026-10-14).
- **External grids in a moving chart.** A joint-space grid fixed at the seed turns a smoothly moving
  external axis into a staircase that the arm absorbs at every step.
  - At 2.5 mm samples a turntable needs 0.008 rad per sample against 0.25 rad cells, so the ladder
    drifted the arm instead.
  - Each sample's searched external grid is centred on one least-motion continuation: weighted damped
    least squares on the task's hard rows, iterated to convergence, from the start (a free start's
    first pose is solved fully). External motion uses the ladder's weights.
  - One grid index is then a smooth motion. Grids still span each axis's whole range; the
    continuation only places them.
  - `ExternalSpacing.radiusFrom` uses the floor of (jump + origin shift + spread) / cell. Pairs
    further apart always exceed the jump, and the ceiling added a never-legal index ring wherever the
    origin moved (G17 search 2.6 → 4.4 s).
- **Free spin centred on the preferred spin.** For a free spin about a hard tool axis (FreeAboutTool,
  Cone), the lattice is centred on the spin the process prefers: the stated preferred orientation, or
  the authored target. PP-D8: the process states where it wants the tool; cells measure departures.
  - A machine whose spin window is narrower than a cell (a ±0.2 rad C axis, 30° cells) then finds
    its preferred spin when one is stated.
  - Two alternatives were tried and rejected:
    - **Centring on the continuation's spin.** Near a wrist singularity the spin about the tool axis
      moves fast, so adjacent lattices no longer align within a joint jump. Rate-limiting the centre
      made it lag. The robot welder failed at step 3, and G17 took 170 s.
    - **Parallel-transporting the start's spin.** A constant index then means no spin about the tool
      axis, but an arm following a seam spins naturally. Following it needs whole-cell roll switches
      that exceed the jump, so the robot welder failed at step 0.
  - A fully free rotation keeps its SO(3) lattice in the start's frame.
- **One objective.** The ladder minimizes weighted time-like motion, Σ w|Δq|/v, plus state costs.
  - Soft posture and orientation preferences are a cost per metre of path
    (`JointPathPreferences.PER_METRE` = 500, equal to the former per-sample cost at the weld planners'
    2 mm step). A resampled path is preferred equally.
  - Posture is the arm's: external axes are free to bring the work to it.
  - External motion costs a tenth of the arm's by default (`StructuredJointPathPlanner.forGroup`),
    the rule `RedundancyResolver` used.
  - `HandlingPlanRunner` states its spin preference as the solver's preferred orientation, not a
    state-cost lambda, so refinement honours it too.
- **One refinement** (PP-D11's second implementation; replaces PP-D12's separate drive-aware mode).
  The banded QP keeps each coordinate within half a lattice cell of the route.
  - Inside the bands it minimizes the ladder's own objective: the squared linearized joint rates at
    the ladder's weights and the linearized preferences, plus a little curvature
    (`mk_refinement_cost`).
  - A timed process adds its drive limits: linearized arm rate rows at 0.8 of each limit, and the
    external drives' own limits. The exact recheck holds the full limits. An untimed path has no rate
    rows; the native QP treats an infinite limit as free.
  - The arm is linearized at the ladder's interpolating curves, which meet every sample. Where the
    exact recheck fails between knots, that sample becomes a knot. Where a knot's pose is
    unreachable, the bands (also the trust region) are halved, down to 1/64 of a cell. Where a fit
    meets every pose but a knot breaks a drive limit, the arm is linearized again at that fit (at
    most three sequential QP steps).
  - The native QP takes only bounds, costs, curvature and optional rate limits. Route and seed
    pulls, the linear posture gradient and their weights are gone.
  - Deleted from PP-D12: the straight-section track-follows-tool seed, its posture floor, the seed
    weight and the joint-range-centring gradient. The moving chart gives the track its motion.
- **Limit clearance** (2026-10-15). An arm keeps margin from its stops through a stated preference,
  not a special-case seed.
  - `ManipulatorKinematics.limitClearance` gives a clearance per joint. Only a shortfall costs:
    Σ max(0, d − margin)² on each side, weighted `JointPathPreferences.CLEARANCE` = 10 times a posture
    departure, per metre like every preference. A stop outranks comfort, so the planner raises the
    smallest margins first, which approximates the max-min margin where it matters.
  - The ladder adds it to its state cost. Refinement states it exactly as one-sided costs: the native
    QP's `MK_COST_BELOW_TARGET` / `MK_COST_ABOVE_TARGET`, one nonnegative slack each.
  - Welds state `WeldPathPlanner.LIMIT_CLEARANCE` = 1 rad on revolute arm joints.
  - Why it is needed: without the seed G17's margin fell to 0.646 rad. Joints 3 and 5 trade against
    each other, and the preferred posture (home) itself has only 0.60 rad on joint 5. A sum-of-squares
    range-centring cost balanced them and gave 0.416 rad. Clearance at equal weight gave 0.687 rad;
    at 10 it gives 0.879 rad (the seed gave 0.790).
- **Check what is executed.** Entry and exit motions are first checked against the route's end
  states. If refinement moves a free end, the check is repeated on the refined state, and a failure
  blocks that route state. Pinning the ends instead made the drive QP infeasible on G17 (one QP ran
  117,102 iterations, 129 s).
- **One entry for discrete poses.** `StructuredJointPathPlanner.planSamples` runs the same problem,
  ladder and refinement with task rates from central differences. `solvePath` uses it for every
  non-swivel group with external axes and for EAIK; a single pose is solved by IK.

**PP-D9. No legacy paths.** When a runner moves to the new planner, its old search code is deleted in
the same step. `RedundancyResolver` and `PathConfigurationSelector` are deleted once nothing uses them
(repo policy: no compatibility code).

## Design

```
task path (poses, per-sample freedom, preferences)
   │
   ▼ sample (s grid; process-defined step, coarse then fine)
candidates per sample = external lattice × free-axis lattice × analytic IK branches (± wraps)
   │                     (filtered by joint limits; cheap)
   ▼ ladder search (structured DP: edges only between compatible neighbours)
discrete route: branch, external values, roll per sample
   │
   ▼ lazy collision on the route ──(collides)──► remove candidates/edges, search again
   ▼ refine: smooth external + roll along s, re-solve arm analytically on the fixed branch
joint path q(s), q'(s), q''(s)  ──► TOPP-RA once ──► final checks (limits, task space, clearance)
```

**Structured connectivity.**
- Descartes' generic ladder connects every pair of candidates in neighbouring rungs. That is C² edges
  per rung: with C ≈ 8 branches × 24 rolls × 40 track values ≈ 7700, far too many.
- Candidates carry lattice coordinates (branch, roll index, external indices). Edges connect only:
  - the same branch, with neighbouring lattice cells (±1 per redundant coordinate);
  - different branches where joint distance is below `max_jump` (wrist flips near singularities, found
    by a joint-space hash).
- That makes edges O(C·k).
- Coarse-to-fine: a coarse pass (e.g. 20 mm, coarse lattices) finds a corridor, and the fine pass
  searches only inside it.

**Costs.**
- Edges: Σ wᵢ|Δqᵢ|/vᵢ, with external axes weighted by the process's external cost, plus roll-change
  cost.
- States: limit-margin penalty, posture preference, process-preferred roll.
- Infeasible when any |Δqᵢ| exceeds `max_jump`.

**Entry and exit.**
- Approach and retreat lines (e.g. along the wire) are part of the path, so the ladder covers them.
- The move from the robot's current state to the path's first configuration is a joint-space motion.
  The ladder's free start is costed by joint distance from the current state.
- Its clearance is swept. If blocked, the next of the k-best starts is tried.
- Joint-space sampling-based planning (RRT-Connect) for blocked entries is "Later".

## Steps

**PP0. Baseline and harness.**
- Prerequisite: the gantries close-out:
  - submodules at their pinned commits, haxeon runtime rebuilt;
  - main merged in;
  - one full suite passing;
  - G18 skipped or done.
- Then:
- A benchmark runner over the existing focused app checks prints, per run:
  - planning seconds;
  - checked poses;
  - IK solves;
  - quality numbers: travel, arm margin, leg size, cycle time, clearance.
- Checks covered:
  - `PROJECT_SOURCE_ONLY=track-weld` (G17);
  - `welder` (robot-welder whole weldment, MuJoCo + test backend);
  - `gantry-welder`;
  - a surface/paint run (WallFinishing);
  - handling.
- Record every number in this plan's Progress section. They are the targets PP8–PP9 must beat,
  with weld quality unchanged.

**PP0a. Industrial `RobotArm`** (revision 6). Do this before PP1a.
- **Stop and delete the offset-wrist work:**
  - `motion/native/src/offset_wrist_polynomial.h` and `scripts/research/offset-wrist-polynomial.py`;
  - the offset geometry/inverse prototypes, interval and certificate code, and their tests and app
    selectors.
  - Revert or remove them in one commit that lists what went. Keep nothing "for later": EAIK covers
    non-spherical wrists if ever needed.
- **Spherical wrist.** Redesign the wrist links so the j4, j5 and j6 axes meet at one point:
  - the j5 housing becomes a fork/clevis around the wrist centre;
  - j6 is coaxial with j4 at j5 = 0, ending in the tool flange.
  - Keep the joint-module parts (servo, gearbox, X8 drives), and change how the wrist links carry
    them.
  - Hollow-wrist routing for a torch cable is welcome, but not required.
- **Proportions as size classes,** like `CobotArm`. The OPW-shaped parameters (shoulder offset a1,
  elbow offset a2, upper arm c2, forearm c3, wrist-to-flange c4) resemble a known ~0.9 m reach
  industrial arm (IRB 1200 / KR 6 R900 class). Generic names; values marked assumed.
  - The default class keeps the welders' and track arm's reach needs. Check every cell that uses
    `RobotArm` still reaches its work, and move fixtures only where reach requires it.
- **Standard zero pose and directions:**
  - at zero, the upper arm is vertical and the forearm horizontal (ABB/Fanuc convention);
  - right-hand joint directions;
  - datasheet-like limits, marked assumed.
- **Named configurations.**
  - Label every IK solution the way controllers do: shoulder front/back, elbow up/down, wrist
    flip/no-flip, plus turn counts per joint (compare ABB `cfx`, Fanuc "N U T").
  - Programs and missions can pin a configuration.
  - Ladder candidates (PP2/PP3) and diagnostics carry the label.
  - Implemented once in MotionKit for every 6R family, using each family's convention mapping.
- **Tests:**
  - `OpwKinematics` extracts `RobotArm`'s parameters from the compiled model (no hand-written
    values);
  - FK round trips contain all 8 labelled solutions;
  - configuration labels match OPW branches;
  - MachineKit checks (FK, interference at joint limits, drives, BOM) pass for each size class.
- **Re-baseline.** Re-run the robot-arm mission, robot welder, gantry welder (unchanged arm-free
  control), track arm/G17 weld, and every other `RobotArm` user (about 13 construction sites).
  Record new baselines with the reason "industrial spherical-wrist RobotArm". These replace PP0's arm
  numbers as the targets for PP8.

**PP1a. EAIK spike** (revision 1). Decide EAIK before more IK work.
- Vendor `OstermD/EAIK` as a pinned submodule (BSD-3-Clause; record it in `THIRD_PARTY.md`). Build only
  its C++ core (`CPP/src`, CMake) into MotionKit native, using MotionKit's Eigen.
- Feed it H/P vectors from the `RobotModel` arm sub-chain (with the base pose from external joints).
- **Checks:**
  - every OPW-tested arm (IRB2400, KR6, R2000, TX40): EAIK's solutions contain OPW's, FK round trip;
  - `RobotArm` after PP0a: EAIK agrees with OPW;
  - `CobotArm` size classes: same;
  - cost per solve, closed-form and 1-D search cases, against the ladder's budget;
  - an Emscripten build compiles;
  - determinism, and behaviour at singularities.
- **Speed measurement** (makes the decision mechanical):
  - Native Release build, single thread, same machine, back to back.
  - 100,000 reachable targets from fixed-seed random joint vectors, on the PP0a `RobotArm` (default
    size class) and on IRB2400.
  - Time all-solutions calls for OPW and for EAIK, and report the median and the 95th percentile per
    call (µs).
  - Ratio R = EAIK median / OPW median, taken as the worse of the two arms.
  - Report numbers only from completed, uncontended runs, with the commands recorded.
- **Outcome recorded here.**
  - **Correctness** is required for every outcome below. For every OPW-tested arm and for `RobotArm`:
    - EAIK's solution set contains OPW's (each joint within 1e-9 rad, after wrapping);
    - FK round trips hold within 1e-9 m and 1e-9 rad.

    If it fails, EAIK is not used for that family.
  - **R ≤ 2:** EAIK is the single 6R backend.
    - Switch `RobotArm` and every other 6R arm to it.
    - Delete OPW: `OpwKinematics`, `mk_opw_*`, the `opw_kinematics` submodule and its tests (keep the
      four published-arm checks, now run against EAIK).
    - Delete the UR closed form.
  - **R > 2:** two backends behind the same all-solutions interface, each justified by the measurement.
    - OPW stays the fast path for ortho-parallel spherical-wrist arms (`RobotArm`), selected
      automatically when OPW can extract the model's parameters.
    - EAIK serves every other arm (`CobotArm`, future arms).
    - Delete the UR closed form.
    - Record R, so the choice can be revisited if EAIK gets faster.
  - **EAIK fails correctness or the Emscripten build:** OPW for its family. Keep per-family solvers only
    for what EAIK can't do. Record why.

**PP1. Analytic IK backends** (PP-D3; revised by PP1a).
- A native `mk_analytic_*` family behind one Haxe interface. Given an arm sub-chain and a base pose, it
  returns all branches.
- **Supported 6R (accepted PP1a decision):** EAIK for compiled RobotArm spherical-wrist
  and CobotArm parallel-axis chains. Derive axes, displacements and terminal flange rotation
  from the compiled model, compose the current upstream base/work frame, and preserve geometric
  configuration labels and physical turns. Test every authored size class and delete OPW/UR.
  The 100,000-target production timing report is non-gating.
- **Cartesian machines:** XYZ, XYZ+C and XYZ+C+A heads (G14). C and A follow from the tool axis
  direction, giving 2 branches for C+A, with the axis singularity handled explicitly.
- **Fallback:** multi-seed numeric IK (seeds from neighbouring candidates and a fixed seed set), with a
  diagnostic naming the family as unsupported.
- **Tests:** FK round trips over random joint vectors contain the original branch, for every family.
  Wraps within limits. Singular configurations are reported, not silently dropped.

**PP2. Candidate sampler** (PP-D4).
- Native. Per sample: external lattice values (per external DOF: range, resolution, optional rule) ×
  free-axis lattice (`FreeAboutTool` roll grid; `Cone` tilt rings) × analytic branches, filtered by
  joint limits.
- Candidates carry lattice coordinates.
- Haxe builds the problem from a `KinematicGroup` and the `PathRequest` freedoms: arm/external split
  from G3, limits from the compiled model (X9a).
- **Tests:**
  - candidate counts and determinism;
  - a rotated track;
  - a positioner;
  - a gantry with a C+A head;
  - roll lattice vs `ToolFreedom.orientationError` = 0.

**PP3. Structured ladder search.**
- Native DP with the connectivity and costs in "Design", coarse-to-fine.
- Diagnostics name the first disconnected sample and why: no candidates (unreachable or limits), or no
  edges (jump).
- The structured DP is the only search (revision 3). Remove the Descartes dispatch in this step's
  close-out; small problems are just small lattices.
- **Close-out (2026-10-06): we keep Descartes' strategy, not its library.**
  - The structured DP is the same ladder-graph idea, with neighbour edges instead of all pairs.
  - Two of its rules must be justified physically, or measured, before Descartes goes.
  - **Same-configuration step from physics, not a fixed ±1 cell.**
    - Today a same-branch edge may move each external coordinate and the roll by at most one lattice
      cell per sample, even when the joints allow more. That is an arbitrary smoothness rule. With a
      finer lattice, or the coarse pass's sample stride, it can reject a physical route that
      all-pairs would accept.
    - Derive the allowed cells per sample, per redundant coordinate, from the drive: cells =
      max(1, ceil(v_max × Δt / cell size)), where Δt is the time between the two samples at the
      process's planned speed (the same v_max and planned speed PP-D12 uses). Use the coarse pass's
      actual sample spacing.
    - The joint-jump check stays exact on top.
    - Diagnostics report when the step limit, rather than the joint jump, disconnected a layer.
  - **Measured corridor gap.**
    - The coarse-to-fine corridor is approximate: it widens, then falls back to the full graph, so
      it never misses a feasible route, but it can return a costlier one.
    - Add a non-default exact mode (full fine graph, no corridor).
    - On G17, the robot-welder whole weldment and the gantry welder, record the corridor result's
      cost against the exact optimum, per section.
    - Fail the check if any section is more than 1 % worse, or if the exact optimum chooses a
      different configuration label or travel direction.
    - Record the gap and the exact mode's run time.
  - The existing brute-force reference stays as the test oracle (100 random trials), extended to
    the physical step rule. Descartes is not needed as an oracle.
- **Tests:**
  - brute-force agreement on small problems, including the physical step rule;
  - a dead-end branch avoided, as in `testPathConfigurationSelector`;
  - a route that needs more than one cell per sample at the coarse stride is found;
  - corridor vs exact gap within 1 % on the authored welds;
  - a 2.6 m track path at 2 mm with 7700 candidates per sample searched in under 1 s native (Release).

**PP4. Continuous refinement.**
- Smooth the external values and the roll along s with a spline, period-aware for roll. Keep the
  branch fixed.
- Re-solve the arm analytically at every fine sample.
- q'(s) and q''(s) come from the differential relation, with the redundancy rates known from the
  spline, cross-checked by finite differences.
- Output `JointPathSamples` for `ToppraPathTiming`.
- The spline-and-re-solve is one implementation of a refinement interface (revision 5). Callers and
  timing depend only on the interface.
- **Drive-aware refinement (revision 7, PP-D12).** Replace the plain spline with a small constrained
  smoothing problem over the redundant coordinates along s:
  - **Objective:**
    - stay close to the ladder's route (it carries the global choices);
    - penalize curvature;
    - reward posture/limit margin (the same state costs the ladder uses).
  - **Constraints:**
    - PP-D12's velocity and acceleration bounds at the process's planned speed;
    - joint limits of the re-solved arm, linearized around the route and re-checked after the exact
      re-solve;
    - the ladder's branch and configuration pins.
  - **Solver:** a banded QP. proxsuite is already vendored; a hand-written banded solver is fine if
    smaller. It's native, deterministic, and solved once per section, with at most a few
    re-linearization rounds.
  - **Seed and check, not a special case:** for a straight seam parallel to a track, the "track
    follows the tool at a constant offset" rule (PP-D4) gives zero track acceleration and constant
    arm posture. Use it as the QP's seed and as a sanity check.
- **Tests:**
  - task-space error ≤ the compiler's path tolerance by construction;
  - no jumps;
  - derivatives match finite differences;
  - TOPP-RA succeeds on the track weld **with no retries and no stretch**;
  - the G17 refined track path stays within 0.74 m/s² at the weld feed;
  - G17 track travel and arm posture margin meet PP8's gates (≥ 0.775421815 rad);
  - an infeasible case (drive too weak for the feed) reports the binding coordinate and the feed it
    could sustain, instead of stretching silently.

**PP5. Lazy collision** (PP-D5).
- After each search, check the route's samples and the joint-space interpolation between them through
  the clearance interface (revision 2). `ArmClearance` (broad phase plus GJK) implements it until
  materia-collision lands (PP10).
- Remove the failing candidates, or the failing edge for a sweep failure, and search again, up to N
  rounds.
- Return the closest clearance on the final route.
- **Clearance once, on geometry (revision 7):**
  - check the refined joint path (samples plus swept edges) with the clearance margin increased by δ;
  - δ is the largest distance any link point can move when each joint deviates by at most the
    lowering tolerance: per joint, its tolerance × the farthest distance from that joint's axis to the
    geometry it carries (the collision plan's CL-D5 motion bound, computed from the same hulls);
  - lowering already validates the joint deviation, so the timed trajectory needs no second dense
    clearance pass. Remove that pass from process compilation.
- **Tests:**
  - an obstacle forcing a branch or roll change is avoided in a bounded number of rounds;
  - an impossible case reports the blocking pair and sample;
  - δ is conservative: sampled timed trajectories never come closer than the plain margin, on G17 and
    on the whole weldment;
  - G17's compiled-trajectory clearance time (20.6 s) disappears from the planning profile.

**PP6. Compiler integration.**
- `ProgramCompiler` takes a `JointPathPlanner`, replacing the unused `configurationSelector` argument.
  It is the only Cartesian-to-joint route (revision 4): every MoveL and FollowPath, short moves
  included. `lowerPath` asks it for the joint path of each FollowPath / MoveL section, with the section's
  freedoms and the process preferences. The result goes straight to timing.
- Approach and retreat lines join their path section.
- The free start is costed against the current state, with k-best starts kept.
- Delete `PathConfigurationSelector` and the selector argument.
- **Tests:** the existing MotionKit program, redundancy, posture and freedom suites pass. Numbers that
  move are recorded with reasons (e.g. a different but better branch).

**PP7. Entry and exit as motions.**
- The joint move from the current state to the chosen start is swept for clearance. If blocked, try the
  next of the k-best starts, then report.
- The exit mirrors this to a safe retreat configuration.
- When materia-collision reaches CL7 (RRT-Connect), a blocked entry with no clear k-best start uses it,
  instead of failing.
- **Tests:** a blocked first-choice entry falls back to the second start; this mirrors
  `WeldPlanningTests`' blocked-entry case.

**PP8. Welds on the new pipeline.**
- `WeldPathPlanner` becomes a problem builder:
  - per seam chain: tool freedom (`FreeAboutTool`), preferred roll and continuation hints from
    `WeldCorner`, and corner styles as path variants;
  - closed runs: the start sample is a free choice in the ladder, not rotated retries;
  - reversed travel: one alternative problem.
- Delete the roll loop, the entry-ways enumeration, the 1024-try budget and the per-candidate
  compile-and-verify.
- `WeldingPlanRunner` compiles once. Reuse that compilation for the rate schedule instead of compiling
  again in `launch()`.
- **Performance order (revision 7).** Measured on G17 with `PROCESS_PATH_PROFILE=1`, after PP1's
  production EAIK adoption:
  1. drive-aware refinement (PP4): removes the stretch, the TOPP-RA retries (most of the 46.6 s time
     law) and the posture regression;
  2. clearance once (PP5): removes the 20.6 s timed-trajectory pass;
  3. only then the search wrapper (state costs 3.8 s, packing and wrapper work 7.3 s, native search
     about 1.1 s per direction) and candidate construction (4.4 s).

  Re-profile after each step and record the split here.
  4. Then revision 8's two savings: choose the travel direction from the coarse pass, and certify the
     task-space and execution checks for refined sections.
  5. **Gantry welder (2026-10-06).** It plans in 69.17 s against a ≤ 9.63 s target (1.39×), while the
     arm welds meet theirs.
     - The gantry has no redundancy lattice (its five axes are solved directly), so the time is
       elsewhere.
     - Profile it with `PROCESS_PATH_PROFILE=1` before further G17 tuning, and record the split here.
     - Suspects: corner-slowing time laws, sections without a proof that still run dense checks, and
       per-section overhead across its four runs.
- **Acceptance (on the PP0 benchmarks):**
  - G17 track weld under 15 s planning: 2600 mm, 5 mm leg, arm margin ≥ the PP0 value, no clearance
    violation, cycle time within 5 % of PP0 (**<=248.43 s**, from 236.6 s),
    arm margin **>=0.775421815 rad**. Industrial re-baselines do not reset these
    acceptance thresholds; the diagnostic 383.4 s / 0.628358847 rad result failed both;
  - robot-welder and gantry-welder whole weldments at least 10× faster **than PP0's original planner**:
    - robot welder: ≤ 29.37 s (MuJoCo) and ≤ 22.92 s (test backend);
    - gantry welder: against PP0's recorded numbers, or the Phase E log as revision 8 says;
    - every seam welded, and leg sizes and the `WeldPlanningTests` cases unchanged;
  - G17's under-15-second figure is the median of 5 quiet runs (revision 8).

**PP9. Other runners.**
- `SurfacePlanRunner`, `ToolpathPlanRunner` (FollowPath instead of MoveJ per waypoint) and
  `HandlingPlanRunner` use the planner.
- Delete `RedundancyResolver`, `SwivelParameterization`, `ExternalAxesParameterization`, point-by-point
  path IK and `PathConfigurationSelector` (revision 4).
- Delete the vendored `descartes_light` and, after PP1a's parity check, OPW and its vendored library
  (revisions 1 and 3).
- Live servo uses the QP differential IK, not these. If anything else turns out to need one, record it.
- **Tests:** WallFinishing, excavator toolpaths, handling, mobile-base missions, gantry picker, and the
  machine-tending missions if on main.

**PP10. Adopt materia-collision** (revision 2).
- When the collision plan's CL2–CL4 are on main, implement the clearance interface with materia-collision's
  native world. Delete the `ArmClearance` path from process planning.
- Same checks as PP5, plus the PP8 benchmarks with collision time recorded.
- If CL2–CL4 haven't landed when PP9 is done, record that PP10 is waiting and finish PP11.

**PP12. Integrate main** (2026-10-06). `gantries` is 68 commits behind local main and growing.
- The mobile welder's P3 (touch searches, registration, checked stow) and the rest landed there. They
  were built on the old offset-wrist `RobotArm` and the old planner.
- PP0a and PP1 changed both, so this can't wait for the end. Do it at the next phase boundary (after
  the current PP8 saving), and again whenever main gains welder or arm work.
- **Steps:**
  - merge local main into `gantries`;
  - port P2/P3 code to the industrial `RobotArm` (configuration labels, EAIK), the structured
    planner and the clearance certificate;
  - delete any old-planner paths the merge brings back (PP-D9).
- **Acceptance:** on both backends, the complete mobile weld mission (stations, touch registration,
  all seams, stow) plus every PP0a baseline user, and the full suite. Record moved numbers with
  reasons.
- Landing on local main stays the user's call. This step leaves `gantries` mergeable.

**PP11. Cleanup and docs.**
- Update `motion/plans/README.md`, `LANE_C_PLANNING.md` (C5 configuration selection superseded) and
  `robot/ARCHITECTURE.md`.
- Remove dead code found on the way, and record the final benchmark table.

## Order

```
PP12 (integrate main) runs at the next phase boundary and again whenever main gains welder or arm
work.
PP0 → PP0a → PP1a → PP1 → PP2 → PP3 → PP4 → PP5 → PP6 → PP7 → PP8 → PP9 → PP11
                                   (collision plan CL2–CL4 on main) → PP10
```

PP0a comes first: it settles the welders' arm, and with it the IK backend and the track-weld
baseline. PP1a then settles EAIK for the cobot family and other arms.

## Later

- Whole-path trajectory optimization (TrajOpt-style) for clearance margin, warm-started from the
  ladder: a second refinement implementation (PP-D11), using materia-collision and CL5.
- 7-axis arms: the stereographic SEW angle (`rpiRobotics/stereo-sew`) as one more lattice dimension,
  with EAIK solving the arm at each SEW value. Check its licence first.
- Multi-threaded candidate generation (deterministic ordering kept).
- Coordinated multi-robot paths (after MT6 controllers).

## Environment

Same as the gantries work:
- the worktree and test commands in the gantries Codex prompt;
- the full suite at phase boundaries, with focused suites in between.

Submodules come from the main checkout's stores, not from other worktrees (which get deleted).

## Progress

| Step | State | Commits |
|------|-------|---------|
| PP0 | closed: handling, robot/gantry welder and track baselines recorded and used as the PP8 targets; the surface checked-pose diagnostic was never added and can no longer be measured (the old planner is deleted) | `0d43b32c0` |
| PP0a | complete: industrial geometry/zero, configuration pins, all-size analytic/physical acceptance, all-user re-baselines and phase gate passed | see progress |
| PP1a | complete: compiled-model/singularity/browser gates pass; historical worst median R=1.27263; production timing report non-gating | see EAIK_SPIKE_RESULTS.md |
| PP1 | complete: production EAIK chain/base adapter, labels/turns, Cartesian backends and explicit numeric fallback; OPW/UR deleted; adoption gate passes | see EAIK_SPIKE_RESULTS.md |
| PP2 | samplers, problem construction, external grids and spin lattices done (PP-D13); open: segmentation at antipodal orientation-chart transitions, and reachable-orientation lattices for underactuated groups | `601fff4ba`, `8569a2a98`, `e28f1092e`; PP-D13 |
| PP3 | complete: physical step radii, Descartes removed, corridor kept as opt-in filter (production searches are exact) | see "PP3 close-out and gantry welder speed" |
| PP4 | drive-aware revision 7 implemented: native banded QP, exact rechecks and strict process timing; G17 cycle/posture and phase gates pass; broader transition close-out remains | drive-aware evidence below |
| PP5 | revision 7 continuous quintic certificate, lowering displacement and timed-pass removal complete; phase gate passes | original phase: `e1435022f`, `e5336893f`, `bfd03d585`; revision 7 evidence below |
| PP6 | complete: the structured planner is the default for every non-swivel group (external axes and positioners included); de-quantizing refinement; `ExternalAxesParameterization` deleted (PP-D13) | `46f29f74f`, `4edacf8af`, `fc0efe042`; see "PP6 default planner for external axes" |
| PP7 | complete: generated entry/retreat selection, retries and emission; full MotionKit/native gate passed | `92b8c69ee`, `093e65a46`, `e41bdfffa`; retreat gate below |
| PP8 | targets met: robot welder 1.33 s, gantry welder 6.84 s (≤ 9.63), G17 6.65 s (single non-quiet run); weld-planner migration close-out remains | see "PP3 close-out and gantry welder speed" |
| PP9 | in progress: handling and surface use the planner, `ExternalAxesParameterization` deleted; `ToolpathPlanRunner` waits on an orientation policy for position-coupled yaw (see "PP9 toolpath runner and remaining deletions") | runner migrations below |
| PP10 | complete: `ArmClearance` deleted; process planning runs on materia-collision with identical quality and faster planning | PP10 evidence below |
| PP11 | docs updated (motionkit README, Lane C C4/C5/LC-D4 and KINEMATICS K6d/K6e marked superseded; robotkit ARCHITECTURE has no planner text); final benchmark table below | see "Final benchmark table" |

### PP0 setup (2026-10-06)

- `gantries` includes local main `5e4bca72b`; Haxeon is at its pinned
  `80d00f541f1f480e8187614303936c8aba2a5670`. Its native runtime was rebuilt
  in `haxeon/out/cmake/pp0-release`; dependencies were initialized from the
  main checkout's stores. G18 remains skipped.
- App, MotionKit tests and RobotKit tests compile with the pinned compiler.
  MotionKit's runtime suite passes `71403` assertions, including numeric-query
  counter isolation. Combined workspace/peer and native CTest evidence is
  recorded below; baseline completion remains pending.
  The first workspace gate found uninitialized root dependencies (proxsuite,
  MCAP/LZ4 and MuJoCo's vendored dependencies); their pinned commits have now
  been initialized from the main checkout's stores. This attempt is not a
  passing gate; it must be rerun after its current actions finish.
- `motionkit/scripts/benchmark-process-paths.py` saves raw logs and structured
  run/quality records for the five baseline cases. Numeric pose-query counters
  are isolated per thread or caller-owned kinematics context; their isolation
  test is included in the MotionKit suite.
- Handling metrics count worker compilation steps under the worker's condition
  lock, excluding lookahead waits; `ManipulatorMotion` retains cumulative
  metrics across completed programs. The focused handling check emits per-step
  deltas and pick/place quality. The app compiles with this instrumentation;
  its runtime benchmark remains pending.
- Surface planning uses a complete synchronous compilation of the same patch
  for measurement, since runtime lookahead startup does not measure full
  compilation. An initial startup-only measurement was discarded.
- Baseline results are not yet established; no speedup is claimed.

| Baseline case | Run | Planning seconds | Numeric pose queries | Motion cycle seconds |
|---|---:|---:|---:|---:|
| Wall finishing, default backend | 1 | 0.906981 | 310 | 86.624458 |
| Wall finishing, default backend | 2 | 1.007403 | 312 | 85.395973 |
| Wall finishing, default backend | 3 | 1.005243 | 310 | 85.397328 |
| G17 track weld, MuJoCo | 1 | 161.044064 | 634552 | 236.6 |
| Arm handling, MuJoCo | 1 | 0.199098 | 61 | — |
| Arm handling, MuJoCo | 2 | 0.189073 | 51 | — |
| Arm handling, MuJoCo | 3 | 0.277194 | 53 | — |
| Arm handling, MuJoCo | 4 | 0.277770 | 59 | — |

Handling completed four pick/place steps in `23.460000000000868 s`, with a
`0.14152727976814344 m` lift. Placement and reset assertions passed. Each run
reports complete worker compilation time excluding lookahead waits; individual
motion-cycle times are not yet emitted. Evidence:
`/home/joao/dev/materia-cache/claude-scratch/process-path-baseline-missions/handling.log`.

Track-weld baseline: `224878` checked poses, `2.5999986904836363 m` track travel,
`0.7754218150152417 rad` arm margin, maximum joint step
`0.00001774160193779295 rad`, full `2600 mm` bead with `4.998146645480292 mm`
leg, maximum seam error `0.000022282434410538006 m`, wire error
`2.980232238769532e-8 rad`, no clearance violation. This refreshed-toolchain
baseline replaces the historical 306 s value for speedup comparisons; the
absolute under-15-second requirement remains. Evidence:
`/home/joao/dev/materia-cache/claude-scratch/process-path-baseline/`.

Wall-finishing quality: coverage `0.9959946595460614`, excluded-region coverage
`0`, maximum tracking error `7.777754145844614e-16 m`, RMS tracking error
`2.516468919819489e-16 m`. The focused check passed 71 assertions. These
planning measurements include program construction and full compilation;
motion-cycle numbers sum trajectory durations (excluding dwell barriers).
The current surface checker does not expose a checked-pose or clearance-distance
count; these are still missing from the PP0 harness. Raw JSON/log evidence is in
`/home/joao/dev/materia-cache/claude-scratch/process-path-baseline-surface-complete/`.

### PP1 preparation

The first native Cartesian backend is implemented as
`mk_analytic_cartesian_forward/inverse`: model-derived zero-pose space axes,
origins and TCP pose describe XYZ, XYZ+C and XYZ+C+A. Free-spin C+A returns
both geometric branches; fixed orientation filters them. Axial C singularities
are explicitly flagged, preserving the supplied seed when spin is free.
The native test exercises 600 round trips with a rotated translation basis,
displaced rotary origins and a pitched home TCP, plus singular/invalid-model
cases. Release checks remain enabled. MotionKit/TrajectoryKit native CTest
passes all `9` tests; the portable ABI audit passes Linux, Windows and both
macOS targets, and bindings are regenerated. The Haxe `CartesianAnalyticIk`
adapter now extracts the descriptor from `KinematicGroup`, verifies it against
compiled FK, and enumerates all rotary lifts within finite compiled limits.
Unsupported freedoms and unbounded wrap ranges are diagnosed explicitly. Its
shared `AnalyticIk` interface preserves branch identity and singularity flags.
Haxe model round trips for all three families (rotated base, displaced frames
and mounted tool) pass in the focused C4 suite. Actual picker/welder gantry
round trips under `PROJECT_SOURCE_ONLY=gantry-analytic` pass: `200` each for
XYZ picker, XYZ+C yaw picker and XYZ+C+A welder, all preserving mounted TCP
position/orientation and using zero numeric pose queries. Evidence:
`process-path-pp1-gantry-analytic.log`. OPW also implements the shared interface,
retaining its native branch identities, singularity flags and legal periodic
lifts, including lifts beyond one turn. The combined focused suite now passes
`6659` assertions (`process-path-pp1-cartesian-haxe.log`).
`OpwKinematics` now accepts a `KinematicGroup` with external axes, separating
its six-joint arm at the first arm driver's parent link. `OpwGroupIk` derives
the arm base in the current group reference (including a moving work frame),
solves the arm analytically at the supplied external lattice values and
restores the complete group configuration. Its FK composes the analytic arm
pose with that base. The focused suite passes `103568` assertions, including
rotated-track and track-plus-positioner round trips, complete seeded solves,
legal branch recovery and zero numeric pose queries. Evidence:
`process-path-pp1-external-opw.log`. External joints inside the arm chain are
diagnosed as unsupported; no flattening into a fictitious six-axis model occurs.
Production path compilation still uses its existing solver until PP6; the
analytic external-cell API is ready for PP2 sampling. UR, the authored offset
RobotArm decision and numeric fallback diagnostics remain pending; PP1 is
incomplete.

The pinned workspace gate passes all standalone suites; its one failure is the
peer-dependent TCP integration launched without robotd. That integration has
now passed separately with the documented robotd fixture (camera, multi-joint,
test authorization), including SkillRunner GoTo and MissionExecutor. Evidence:
`process-path-pp0-peer-runtime.log`. This is combined suite evidence, rather
than a claim that the unassisted workspace command exits zero. RobotKit's
native runtime was rebuilt with `ROBOTD_BUILD_TESTS=ON`; all `19` native CTest
cases pass, including wire, serial PTY, virtual-device, inference and SimKit
checks. Evidence: `process-path-pp0-runtime-ctest.log`. The normal build option
disables runtime tests, so the earlier two-trajectory-test pass was insufficient
and is superseded by this full pass. PP0 baseline completion remains pending.

PP0's robot-welder MuJoCo whole-weldment measurement is available; the focused
welder check is still running its other cases/backends.

| Robot-welder MuJoCo run | Planning seconds | Checked poses | Numeric pose queries |
|---:|---:|---:|---:|
| 1 | 223.917895 | 428451 | 476366 |
| 2 | 17.033878 | 7892 | 9801 |
| 3 | 3.428612 | 4636 | 905 |
| 4 | 49.322336 | 5571 | 27818 |

Quality: all 10 seams in four runs, cycle `114.4 s`, no clearance violation,
maximum seam error `0.00028911608356520056 m`, wire error `0 rad`.
Legs (mm): `4.9921112577618745, 4.988490679606122, 4.9699010788607945,
4.921193060062008, 4.973832402680148, 4.940971967400651, 4.92748327327362,
4.961859324866635, 4.9973399334701885, 5.001373493520714`.
Lengths (mm): `40, 39.99999999999998, 40, 39.99999999999998, 40, 40, 40, 40, 180, 180`.
Raw evidence: `process-path-baseline-missions/welder.log` in the scratch directory.

| Robot-welder test-backend run | Planning seconds | Checked poses | Numeric pose queries |
|---:|---:|---:|---:|
| 1 | 161.057081 | 428451 | 476366 |
| 2 | 17.499276 | 7892 | 9801 |
| 3 | 3.326203 | 4636 | 905 |
| 4 | 47.265934 | 5571 | 27818 |

Test-backend quality: all 10 seams, cycle `114.4 s`, no clearance violation,
maximum seam error `0.0002891857583632866 m`, wire error `0 rad`.
Legs (mm): `4.970854314068294, 5.0150636878779045, 4.961363053145066,
4.921848223437177, 4.995847873437931, 4.938814463483445, 4.930586331039058,
4.942692233198144, 4.997339933470188, 4.9973399334701885`.
Lengths match the MuJoCo run. The focused welder check's additional regression
cases are still running; the process exit and gantry-welder baseline remain
pending.

`PROJECT_SOURCE_ONLY=arm-analytic` checks 100 deterministic joint vectors
within the authored MachineKit arm's limits, using the actual generated
RobotModel and mounted suction tool. It checks OPW/model FK agreement and that
analytic inverse solutions contain the original configuration. The test is
implemented in the app project-source checks and compiles. Its first runtime
check fails during model extraction: `OPW joint j4 violates the
parallel-base/spherical-wrist axis pattern`. The existing fixture extractor
therefore does not yet support the authored arm. Parameter extraction must
handle its actual joint frames and reference pose and then pass the round-trip
proof; do not assume its compatibility from the spherical-wrist description.
Evidence: `/home/joao/dev/materia-cache/claude-scratch/process-path-pp1-arm-analytic.log`.
The assembly bridge embeds the initial placement in each parent joint frame
and shifts robot limits to that reference; extraction must handle this without
hard-coded initial angles.
OPW external-chain support, UR and Cartesian backends remain
unimplemented; this preparation does not satisfy PP1.

Extraction is being extended to recover a canonical straight-arm reference
from the model's axis lines and to test wrist-axis intersection rather than
coincidence of the selected axis origins. This uses no assembly-specific
initial angles. The code compiles; authored-arm and existing OPW runtime
checks are pending. Its authored-arm runtime check now reaches wrist-axis
intersection and rejects the geometry: the `j4` and `j6` axis lines are
separated by `35 mm` along the `j5` direction. The authored wrist is therefore
offset, despite its spherical-wrist description, and cannot satisfy an OPW
round-trip proof unchanged. The user has been asked to choose between keeping
the geometry and adding its analytic family, or redesigning it as spherical.
Neither decision is assumed yet. Existing OPW fixture diagnostics have also
been restored for the UR arm's perpendicular-axis violation. The focused C4
suite now passes `310` assertions, including 30 inverse round trips after
shifting the model's joint references and displacing each axis origin along
its own axis. This verifies the new extraction conventions on a genuine OPW
chain; it does not make the authored offset wrist OPW-compatible.

PP1 native UR backend preparation: added parameterized standard-DH forward
and closed-form inverse functions, preserving shoulder/wrist/elbow branch IDs
and wrist/elbow singularity flags. The BSD-licensed ROS-Industrial inverse
was adapted to receive inferred dimensions, offsets and signs; no robot-size
table is used by the solver. A near-singular round trip exposed its original
absolute tolerance snapping a valid wrist angle; the tolerance was tightened.
Native tests now pass 1,600 round trips over four dimension fixtures, signed
and shifted joint conventions, wrist singularities, unreachable targets and
invalid parameters. All 10 native CTests pass, and the regenerated Haxeon ABI
passes the four-platform audit. Model-derived UR extraction and Haxe adapter
remain outstanding, so this is preparation rather than PP1 completion.

PP0 mission baseline harness has finished: handling, robot welder and gantry
welder all exited successfully. Gantry MuJoCo planning runs took
3.429471970, 23.115318775, 20.144918919 and 49.658793926 seconds
(total 96.348503590), checking 5,192 / 5,798 / 10,033 / 12,186 poses
and making 522 / 13,829 / 514 / 14,253 numeric IK queries. The ten-seam
weldment cycle was 182.3 seconds, with no clearance violation; bead legs were
4.995715197–5.015761457 mm. Full records are retained in
`process-path-baseline-missions/results.json` under the external scratch
folder. Surface checked-pose/clearance-distance diagnostics are still missing
from the PP0 harness, so PP0 is not yet claimed complete.

PP1 UR Haxe adapter now derives canonical joint references, axis signs and DH
geometry from the standalone arm model, absorbs fixed base/tool placement,
and verifies extraction against compiled FK. It enumerates native branches
and legal rotary lifts through the shared AnalyticIk interface. The existing
UR-like contract fixture passes 30 forward/inverse round trips; a second
30-round-trip fixture verifies shifted joint references. Compiler-only build
and focused C4 runtime pass (103,688 assertions). Actual authored Cobot models,
external axes, equivalent displaced axis origins and wider geometric coverage
remain to be verified; PP1 is still incomplete.

PP1 UR external-chain support is now implemented: arm branches are evaluated
at the upstream/workpiece coordinates supplied in the complete seed, then
restored into the group's joint vector. Rotated-track and track-plus-positioner
fixtures pass 30 round trips each, including all returned branch TCP/orientation
checks and exact preservation of external coordinates. The standalone shifted
reference fixture also displaces each joint origin along its own axis and
passes. Focused C4 runtime passes 180,868 assertions. Authored Cobot validation
is still underway; its examples declare moveJoints missions at the flange,
so the fixture must use missionFrames rather than toolFrames or a handling
runner.

PP1 authored Cobot acceptance now passes: Reach500, Reach850, Reach900 and
Reach1300 each complete 200 analytic FK/inverse round trips over legal joint
vectors with the original lifted configuration among the returned branches.
Their simulation models are built from the actual example projects, using the
mission flange connector; extraction reads model frames/axes, not CobotReference
size tables. Each check observes zero numeric pose queries. App compiler-only
build and authored runtime exit successfully; log
`process-path-pp1-cobot-runtime.log` is retained in external scratch.

PP1 unsupported-family fallback now exists behind the shared branch interface.
BranchIk selects FK-verified Cartesian/OPW/UR geometry or returns NumericBranchIk
with the failed extraction diagnostics. Numeric enumeration tries neighbouring
seeds followed by a deterministic centre/axis seed set, deduplicates converged
configurations and holds external coordinates at the supplied lattice cell.
Numeric seed IDs are explicitly not persistent geometric branch IDs, and their
singularity classification is explicitly unknown (`singularityKnown=false`).
Tests cover family selection, repeated deterministic results, neighbour
retention/deduplication, task residuals and held external coordinates. Compiler
build and focused C4 runtime pass (180,958 assertions). This factory is not yet
wired into production planning; PP2–PP9 migrations remain outstanding, as does
the authored RobotArm geometry decision noted above. PP1 is not complete.

PP2 preparation: native orientation lattice sampling now enumerates fixed
orientation, free TCP-spin grids and concentric cone tilt/azimuth rings with
free-spin grids. Every sample carries roll/tilt/azimuth coordinates. Count and
sampling APIs validate dimensions, capacity, finite poses and overflow before
writing. Native tests cover deterministic counts/coordinates, rotated targets,
unit quaternions, preserved position, exact ring tilt, invalid requests and
zero-angle cone reduction. All 11 native CTests and the four-platform ABI audit
pass. The Haxe adapter respects Cone's independent axis in the path frame;
313 orientation samples pass existing ToolFreedom constraint checks, including
a tilted cone axis. Compiler-only build and focused C4 runtime pass (182,213
assertions). This is the orientation part only: native external-axis Cartesian
products, analytic branch/wrap filtering, and full candidate assembly remain
outstanding. PP2 is not complete and production planning remains unchanged.

PP2 native limit/lift preparation: added complete finite-range periodic joint
lift counting and enumeration, with lexicographic wrap coordinates, nonperiodic
limit filtering and locked-joint handling. Count/index overflow and infinite
planning ranges fail explicitly rather than truncating candidates. Native
coverage includes mixed joints, exact boundary lifts, rejected branches,
insufficient output capacity, locked joints and 200 legal lifts beyond the
old 64-turn restriction. All 12 native CTests and the four-platform ABI audit
pass. Cartesian and UR adapters now use this native implementation through
JointLifts instead of their Haxe wrap loops; compiler-only build and focused
C4 runtime pass unchanged at 182,213 assertions. The Haxe wrapper retains wrap
coordinates for the forthcoming candidate lattice. OPW's existing seeded
unbounded-range policy has not been replaced here. Native external-axis cell
products and combined analytic candidate assembly are still outstanding; PP2
remains incomplete.

PP2 external lattice preparation: native Cartesian-product sampling now emits
complete seeded joint configurations plus external-axis coordinates, with
included endpoints and deterministic last-coordinate-fastest ordering. Rules
are one-point ranges; no external axes gives a single unchanged configuration.
Validation rejects duplicate joint indices, invalid/duplicate sample ranges,
nonfinite seeds and product overflow. Weighted endpoint interpolation avoids
finite-range subtraction overflow. All 13 native CTests and the four-platform
ABI audit pass. Haxe ExternalAxisGrid validates descriptor ranges against the
compiled group limits, orders axes by group DOF, and holds omitted axes at the
sample seed. Rotated-track and track-plus-positioner grids verify cell counts,
coordinates, preserved arm joints and original analytic UR branches in each
cell, with zero numeric IK calls. Compiler-only build and focused C4 runtime
pass (182,310 assertions). Combined native cell × orientation × branch/wrap
candidate assembly remains outstanding; this does not complete PP2.

PP2 combined native serial-arm sampling now exists for UR and OPW. It composes
upstream arm-base and moving-workpiece space screws at each external cell,
transforms each work-frame orientation target into the analytic arm frame,
enumerates geometric branches, and filters/enumerates legal lifts while holding
external values. Candidates retain branch/singularity flags, external/roll/
tilt/azimuth coordinates and joint wrap indices. Count and sample APIs reject
invalid descriptors, out-of-limit grids, count overflow and insufficient
capacity explicitly; unreachable tasks return zero candidates. Independent
native FK checks cover a rotated track, rotating positioner, displaced/pitched
tool, all fixed/roll/cone cells, deterministic output and legal bounds for both
families. All 14 native CTests and the four-platform ABI audit pass; added
unreachable/duplicate-driver cases also pass the focused candidate test.
Haxe export of the native space-screw model and combined Cartesian sampling
remain outstanding. These APIs are not yet called by production planning;
PP2 is still incomplete.

PP2 combined Cartesian native sampling is now implemented alongside UR/OPW.
The shared descriptor records the actual arm joint count (3–6). XYZ, XYZ+C and
XYZ+C+A use native analytic branches and limit/lift enumeration. Free-spin and
cone constraints solve the tool axis directly; singular C samples use the roll
grid as seeded C choices, while repeated nonsingular geometric configurations
retain their first lattice coordinates. This avoids losing C+A branches by
requiring an unrelated discretized full rotation. Native tests verify original
configurations, branch counts, legal limits and FK task constraints for all
three Cartesian families across fixed/roll/cone policies. All 14 native CTests
and the four-platform ABI audit pass. Additional focused checks reject double
application of a Cartesian TCP offset and periodic XYZ flags. Cartesian's native
model already contains its full TCP; its separate tool transform must be
identity. Haxe model-derived export and combined sampler invocation still need
to be implemented. PP2 remains incomplete and production planning is unchanged.

PP2 Haxe-to-native Cartesian candidate bridge is implemented. It exports the
standalone Cartesian group's joint ordering and compiled limits, uses its
FK-verified native screw/TCP descriptor, builds the orientation policy once,
and calls combined native candidate counting/sampling without Haxe per-cell
or per-orientation IK loops. Returned records retain branch/singularity flags
and wrap/roll/tilt/azimuth coordinates. OrientationLattice.describe is shared
with the orientation-only adapter. Integration tests cover 40 model vectors
per XYZ / XYZ+C / XYZ+C+A family and fixed/free-spin/cone freedoms, with rotated
bases, displaced joints and a pitched/displaced TCP. Original legal vectors
are retained, all returned task residuals satisfy compiled FK / ToolFreedom,
and numeric IK query counts remain unchanged. Compiler-only build and focused
C4 runtime pass (190,110 assertions). Serial-arm space-screw export, combined
external-cell Haxe integration, PathRequest problem building and production
planner integration remain outstanding; PP2 is not complete.

PP2 serial Haxe-to-native export and invocation are now implemented. SerialCellModel
walks the model's upstream and work-frame paths at q=0, exports their root-frame
space screws, and composes the FK-verified analytic base/tool conventions with
the group's reference frames. Shared external joints can move both base and
work frame (scope 2), verified by independent native FK tests. SerialCandidateSampler
uses model-derived limits and one combined native grid/orientation/branch/lift
call; it performs no Haxe per-cell/per-orientation IK. ExternalAxisGrid.describe
is shared with its cell-only wrapper. UR and OPW integration checks cover a
rotated track alone and with a positioner, fixed/free-spin policies, pitched and
displaced TCPs, original centre-cell branch retention, coordinate values and
all returned task residuals. The first test grid was far from its target's
external coordinates near full arm extension; it correctly returned no candidates.
The centred grid includes a known reachable configuration. Compiler-only build,
all 14 native CTests, four-platform ABI audit and focused C4 runtime pass
(262,066 assertions). PathRequest problem building, cone integration across
serial groups, authored combined-sampler acceptance and production migration
remain outstanding; PP2 is not yet complete.

PP2 PathRequest candidate construction is now implemented as CandidateProblem.
It selects the model-derived native family, validates aligned path/joint inputs,
passes each sample's orientation freedom and external grid/rule to the combined
sampler, and retains complete candidate layers with lattice metadata. The old
PathRequest.maxCandidates cap does not truncate native enumeration. Unsupported
geometry retains its explicit diagnostic and numeric neighbour-seed fallback;
its singularity metadata remains unknown. Options support pinned or free first
layers and per-sample external-axis rules. A pinned first layer samples the
start's exact FK pose after verifying the original task constraint, so valid
cone-start spin is independent of orientation-grid resolution. Tests verify
pinned/free starts, deterministic branch/joint ordering, complete native layers
beyond the legacy cap, one-point track/positioner rules for both serial families,
zero native-family numeric queries and a one-roll-grid pinned cone start.
Compiler-only build and focused C4 runtime pass (265,425 assertions).
Broader authored combined-sampler acceptance and serial cone/determinism checks
remain outstanding; this builder is not wired into production selection yet.
PP2 is not claimed complete, and PP3–PP11 remain to be implemented/verified.

PP2 serial acceptance coverage is extended across fixed/free-spin/cone policies
for UR and OPW with rotated tracks and optional positioners. Cone checks hold
the known external cell while testing all returned task residuals. Repeat calls
verify every returned joint, branch/singularity flag, wrap, external coordinate
and orientation coordinate; every configuration respects compiled bounds and
external coordinates are never independently lifted. Compiler-only build and
focused C4 runtime pass (1,159,649 assertions). Authored Cobot and Cartesian
example checks now include combined native sampling; their app compiler-only
build passes, and the authored runtime job is running (results not yet claimed).
PP2 acceptance is still pending that job and the appropriate phase gate.

PP2 authored validation exposed an empty candidate set after Cobot500 passed,
while checking Cobot850. Cone centres were built from ToolFreedom's canonical
axis-alignment quaternion, discarding the requested target spin. The lattice
centre now minimally aligns the target's tool axis to the cone axis while
preserving its spin preference; when the axes already match, the original
orientation is retained. Stable atan2 alignment handles antipodal and nearly
antipodal axes without the cancellation of a 1+dot construction. All orientation
and combined-sampler wrappers share this convention. Regression checks verify
spin retention and exact/near-antipodal alignment, and existing candidate/FK
coverage passes. MotionKit and authored-app compiler-only builds pass; focused
C4 runtime passes 1,143,524 assertions. The authored Cobot/gantry job has been
restarted after the earlier job terminated, and its acceptance remains pending.

PP2 authored Cobot checks now pass all four size classes: 200 analytic round
trips and 60 combined native candidate sets each, covering fixed/free-spin/cone
constraints, mounted TCP FK and compiled bounds. The gantry XYZ case also
passed, but the yaw variant exposed a wrapper rejection when KinematicGroup
marks axes inside the complete Cartesian chain as external. The verified
Cartesian descriptor already contains these task axes, so the sampler now
solves them geometrically; CandidateProblem does not classify them as separate
redundant lattice axes. Regression fixtures explicitly mark a leading axis
external across all three Cartesian families and verify FK and pinned layers.
MotionKit and app compiler-only builds pass; focused C4 runtime passes
1,143,540 assertions. Gantry authored checks are rerunning after the previous
job terminated. The MotionKit full phase-gate runtime is also running on the
preceding compiled module; its result and the authored gantry result are still
pending. PP2 is not claimed complete.

PP2 authored acceptance now passes: all four Cobot classes complete 200 analytic
round trips plus 60 combined native sets each; XYZ / XYZ+C pickers and XYZ+C+A
welder each complete 200 analytic round trips plus 30 native sets. FK, task
freedoms and compiled limits are checked on every returned candidate, with no
numeric queries. The full MotionKit phase gate remains running. A further audit
found OPW's singular inverse chooses a zero q4 representative, so a valid pinned
start with nonzero q4 can be absent. A seeded q4/q6 coupling correction and
zero/pi wrist tests with signed/offset conventions are staged, awaiting native
validation after the running gate releases the shared library. PP2 remains open.

PP2 wrist-pole acceptance: combined OPW sampling now preserves seeded q4 at
both q5=0 and q5=pi and derives the coupled q6 from the target rotation.
Signed/offset conventions exposed a roundoff-induced negative square root in
the vendor wrist cosine; finite cosine clamping fixes that without masking
unreachable-arm NaNs. Four native seed-retention cases verify every emitted
pose against FK. All 14 native CTest cases pass after this correction.
The preceding full MotionKit gate passed 1,214,827 assertions; that gate
predates this correction, which has native regression coverage. Production
planning migration and the remaining plan phases are still outstanding.

PP2 Haxe wrist-pole regression: CandidateProblem retains exactly one pinned
OPW start at both wrist poles, keeps the full seed exact, reports singularity
and performs no numeric IK. Compiler-only build and the focused analytic/
candidate suite pass (1,143,558 assertions) against the corrected native
library. Structured ladder search (PP3) remains the next implementation step.

PP3 initial implementation: an internal native structured DP indexes same-
branch lattice neighbours (periodic roll/azimuth) and uses a three-coordinate
joint hash for nearby cross-branch moves, checking all joint jumps exactly.
It retains two cost layers plus route predecessors, includes weighted joint/
velocity travel, roll changes and supplied state costs, and reports the first
disconnected layer with empty-candidate versus no-edge classification.
One hundred random small problems agree with a brute-force structured-graph
reference, and dead-end/empty-layer/jump-disconnection cases pass with native
assertions enabled in Release. This is internal preparation: public ABI/Haxe
integration, Descartes dispatch, coarse-to-fine and the 1301 x 7700 performance
gate remain outstanding; PP3 is not complete.

PP3 input and seam checks: the internal structured solver rejects invalid
dimensions, nonfinite/invalid jump and speed values, unrepresentable hash
coordinates, out-of-range orientation indices and mismatched/invalid state
cost arrays before searching. A periodic-roll seam regression verifies legal
physical continuity despite changing wrap labels. Hash bucket width includes
the jump comparison tolerance so boundary branch changes are not lost.
The focused native structured-ladder test passes with Release assertions
enabled; no public API or production planning migration is claimed yet.

PP3 scale investigation: added an explicit synthetic track-shaped benchmark
(8 branches x 24 rolls x 40 track cells plus 20 periodic lifts = 7700
candidates). This is a performance probe, not an authored-track acceptance
fixture. The initial 1301-layer materialization terminated with exit 143
without a timing result; its observed resident memory exceeded 10 GB. The
current fixed-size 64-joint candidate representation therefore needs a
streamed/compact layer interface before repeating the full-size probe.
Exact branch bounding boxes now skip impossible cross-branch searches, and
single-cell orientation coordinates skip redundant neighbour probes. The
small random-reference test still passes; a 21-layer optimized probe took
0.183113 s and tested 1,367,600 edges. The <1 s requirement is not achieved.

PP3 streaming scale evidence: structured DP now accepts a layer provider
whose two-slot cache keeps only the current/prior candidate layers. Validation
runs as each layer is consumed. One hundred random problems produce identical
routes, costs, failure indices and edge counts with stored versus streamed
layers, in addition to brute-force agreement. The complete synthetic
1301 x 7700 probe now finishes with ~60 MB peak RSS rather than >10 GB.
Initial streaming timing was 13.305743 s; hashing/comparing only active
lattice coordinates reduced it to 5.741541 s (88,894,000 tested edges),
including streamed candidate generation. The one-second acceptance target
remains unmet, and this synthetic probe is not authored-track coverage.

PP3 native interface: mk_search_ladder reads candidate slices without copying
the candidate ladder and returns global selected indices, cost, edge counts,
first failed sample/distance and empty-layer versus no-edge diagnostics.
Requests carry compiled jump/speed limits, process weights, free-start
configuration and lattice dimensions; nonnegative per-candidate costs
(including +infinity for disabled states) carry margin/posture preferences.
Native API regressions cover successful selection, failed edges, empty
layers, invalid slices and invalid limits. All 15 native CTest cases pass,
and the regenerated portable ABI passes Linux/Windows/macOS x86_64/arm64
audit. Haxe bridging, small-problem Descartes dispatch, coarse-to-fine and
the subsecond large-path gate remain outstanding.

PP3 Haxe bridge: StructuredLadder.search exports CandidateProblem layers,
compiled request jumps/speeds, process joint weights, roll cost and optional
state-cost callback to mk_search_ladder. Selection retains full lattice
candidates and typed failed-sample/distance diagnostics; +infinity state
costs disable candidates for later lazy pruning. CandidateProblem retains
its configured orientation dimensions. The output report is now explicitly
annotated for FFI ownership/projection, and the four-platform ABI audit
passes. Compiler-only build and focused runtime pass (1,143,579 assertions),
including deterministic selected-route FK, disabled-state and empty-layer
diagnostics and no numeric IK calls. This bridge is not yet wired into
production compiler selection; PP3/PP6 and later phases remain outstanding.

PP3 initial coarse-to-fine implementation: sparse sample anchors and a
coarsened lattice produce a route; a streamed fine corridor interpolates
external/orientation coordinates, respecting periodic roll/azimuth seams.
All branches and wraps inside the corridor remain, and fine edges retain
the original jump limits. Disconnected corridors widen, then fall back to
the full graph. Corridor selection is approximate and does not promise the
full-graph global optimum. Tests cover unchanged full-corridor results on
100 random ladders, widening around an off-centre bend and full fallback.
The synthetic 1301 x 7700 probe completed in 0.963783 s, peak RSS 86412 KB,
17,653,870 tested edges, cost 2.602 (same as full search on that fixture).
This is one preliminary Release measurement including synthetic streamed
generation, not authored-track acceptance or a production speedup claim.
Coarse-to-fine remains internal: native/Haxe API integration, Descartes
dispatch and authored performance verification are outstanding.

PP3 coarse API integration: native mk_ladder_request now exposes opt-in
sample/lattice strides, corridor radius and widening count. Its default
remains the full structured graph. The native wrapper validates all input
candidate records, coordinates and state costs before corridor filtering,
so invalid excluded records cannot silently pass. Haxe CoarseSearchOptions
exports the same settings through StructuredLadder.search. Native API tests
exercise coarse selection and invalid options; Haxe verifies full-corridor
selection agrees with full search. Compiler-only and focused runtime pass
(1,143,581 assertions), all 15 native CTest cases pass, and the portable
four-platform ABI audit passes. Descartes small-ladder dispatch, authored
large-path acceptance and production migration remain outstanding.

PP3 bounded Descartes dispatch: the shared native entry point uses
LadderGraphSolver for ladders with at most 32 candidates per layer and
one million potential edges; large ladders retain indexed DP, and explicit
coarse settings select the corridor solver. The Descartes adapter preserves
structured neighbour/branch-change connectivity, exact joint jumps,
weighted travel, roll costs, per-state costs and free-start travel. A
structured reference supplies validation/failure diagnostics for these
small problems and provides fallback if Descartes cannot produce a route.
The result reports the actual backend (structured/corridor/Descartes), and
native tests explicitly prove Descartes executes and agrees with the
brute-force cost on reachable random small ladders; disconnected cases
agree on their first failure. All 15 native tests, four-platform ABI audit,
compiler-only and focused Haxe runtime (1,143,581 assertions) pass.
Authored large-track acceptance and the PP3 phase gate remain outstanding.

PP3 corridor-validation hardening: common settings validation now runs
before coarse lattice indexing, and all consumed source candidates are
validated before corridor/coarse filtering. Invalid state costs are checked
even when the candidate would be omitted. Regressions reject oversized
external dimensions and an off-corridor NaN joint rather than accepting
the remaining path. Focused native tests pass. The full synthetic probe
with this validation measured 1.050869 s and 1.179377 s after replacing
the hash-range division with its equivalent multiplication; these timings
do not establish a stable subsecond acceptance gate.
Authored TrackWelder inspection confirms it includes RobotArm, whose
35 mm offset wrist remains unsupported by OPW. A user geometry decision
(preserve offset wrist and add a supported solver, or redesign for OPW)
is pending; the authored OPW/track acceptance requirement is still open.

PP3 conservative coarse connectivity: initially use the original joint-jump
limits at coarse anchors, then retry with stride-scaled jumps only when
that coarse graph disconnects. This avoids building a dense cross-branch
coarse graph on paths whose arm posture moves little. Fine legality is
unchanged, and the off-centre bend test explicitly proves relaxation plus
corridor widening still finishes with the corridor backend. Focused native
regressions pass. The full synthetic 1301 x 7700 probe now tests 1,546,870
edges (previously 17,653,870); three measurements were 0.867291, 0.915042,
0.811200 s total. Candidate generation consumed 0.591217, 0.627135,
0.524589 s; search consumed 0.276073, 0.287907, 0.286611 s respectively.
All retained cost 2.602. This proves the synthetic search scale only;
authored-track acceptance and overall production planning remain open.

PP4 independent spline preparation: RedundancySpline fits a natural C2
cubic in path distance, unwraps periodic roll knots before fitting, and
evaluates the value and analytic first/second derivatives without wrapping
the output back across its seam. It rejects invalid knots, extrapolation
and unrepresentable intervals/coefficients/samples. Cubic overshoot is
explicitly left for refinement bounds validation rather than clipping
and breaking smoothness. Tests cover affine and two-knot reproduction,
roll-seam continuity, knot interpolation and C1/C2 continuity, derivative
finite-difference agreement and invalid inputs. Compiler-only and focused
runtime pass (1,144,398 assertions). This does not complete PP4: fixed-
branch analytic arm re-solving, differential joint derivatives,
JointPathSamples/timing integration and authored-track acceptance remain
outstanding, as do the earlier PP1/PP3 authored gates.

PP4 serial analytic refinement preparation: AnalyticPathRefiner fits
external values and orientation swing/twist from selected configurations
using actual FK, then re-solves a fixed geometric branch through the
combined native serial sampler at each supplied fine target. Recovering
spin from FK preserves pinned starts whose task pose has different free
spin, instead of assuming the pinned lattice roll index is their spin.
Every output is checked against compiled limits, original joint-jump
limits and task position/orientation tolerance. External spline overshoot
and unreachable branches are diagnosed. Explicit branch transitions must
be segmented; numeric and Cartesian refinement support remain separate
outstanding work. UR tests cover eleven fine fixed-orientation samples
and eleven free-roll samples, exact pinned spin recovery, continuous lifts
and no numeric IK calls. Compiler-only and focused runtime pass
(1,144,570 assertions). Differential q-prime/q-double-prime, complete
JointPathSamples/timing integration and authored acceptance are not done;
this helper alone does not complete PP4.

PP4 differential relation: native mk_path_differential solves J q-prime =
task velocity with redundant rates prescribed, then J q-double-prime =
task acceleration - J-prime q-prime with prescribed redundant curvature.
Column-pivoted QR checks rank, and residual checks reject incompatible
six-dimensional task derivatives. Rank loss is explicit. Native cases
cover a six-axis arm plus moving external coordinate, exact known rates,
Cartesian XYZ, all-known rates, task residuals and invalid inputs.
Haxe PathDifferential uses the compiled TCP Jacobian and a centred
directional difference for J-prime along the solved q-prime; q derivatives
are obtained from the differential relation, not joint-position differences.
AnalyticPathRefiner.derivatives supplies the external spline rates and
checks that the configuration matches them. Independent UR FK differences
recover the expected joint rate and zero curvature. All 16 native tests,
four-platform ABI audit, compiler-only and focused runtime pass
(1,144,582 assertions). Refined orientation task derivatives, full
JointPathSamples/timing integration, broader moving-reference acceptance
and the authored track gate remain outstanding; PP4 is not complete.

PP4 refined orientation derivatives: OrientationDifferential composes a
moving centre quaternion, spline swing vector and periodic roll with
second-order scalar jets. It returns analytic spatial angular velocity and
acceleration, including centre/swing/roll coupling. A squared-tilt power
series avoids the polar singularity at zero swing. AnalyticPathRefiner uses
this same composition for poses and refinedDerivatives adds these angular
rates before the Jacobian differential solve. Centre rates must describe
OrientationLattice.centre, including any changing cone axis. Independent
quaternion differences over 21 nonlinear cases check angular velocity and
acceleration, while a zero-swing case checks exact coupling and finite
rates. Existing fixed/free-spin refinement and differential tests remain
green. Compiler-only and focused runtime pass (1,144,735 assertions).
Full JointPathSamples/timing integration, centre derivative providers for
all geometric paths, broader family/moving-reference coverage, branch
segmentation and authored acceptance remain outstanding.

PP4 serial path/timing bridge: AnalyticPathRefiner.refinePath now produces
JointPathSamples over the complete selected distance range from a typed
RefinementTarget provider. It preserves the pinned initial configuration,
re-solves the fixed analytic branch at each fine target, supplies
differential q-prime/q-double-prime and carries incoming curvature
separately at C1 geometric knots. Identical incoming/outgoing task
curvature reuses the differential result. A UR circular TCP fixture
provides independent exact task derivatives; all 21 refined samples
match the analytic joint curve and derivatives. It succeeds in a single
TOPP-RA call, reaches its full endpoint, and passes sampled velocity/
acceleration checks plus native trajectory-extrema position/velocity/
acceleration validation. A piecewise C1 fixture verifies outgoing zero
and incoming 0.2 rad/path-unit-squared curvature at its central knot.
Compiler-only and focused runtime pass (1,146,337 assertions). This is
a serial fixture integration, not the authored track one-pass timing
acceptance; Cartesian/numeric refinement, geometric centre derivative
providers, moving-reference/OPW coverage and production integration remain
outstanding, so PP4 and the overall plan remain incomplete.

PP4 moving-reference acceptance: shared OPW and UR fixtures now refine
selected routes with a moving rotated track, both with and without a
simultaneously rotating work frame. Independent full-model FK differences
supply task derivatives at eleven fine samples. The analytic solve keeps
all arm joints constant, holds the spline external coordinates exactly,
recovers their prescribed 0.5 path-unit rates, and cancels moving-reference
curvature to zero joint acceleration. Existing numeric-query counters
also prove these refinement checks do not invoke numeric pose IK.
Compiler-only and focused runtime pass (1,147,331 assertions). Production
integration, Cartesian/numeric refinement, branch segmentation, geometric
centre derivative providers and authored timing/performance gates remain
outstanding; this does not complete PP4.

PP4 Cartesian refinement: AnalyticPathRefiner now dispatches its fixed
refined targets to the native Cartesian sampler for XYZ, XYZ+C and
XYZ+C+A, while retaining serial sampling for OPW/UR. Cartesian task axes
remain fully solved, including axes marked external by assembly ownership;
they are not held as serial redundancy coordinates. The existing branch,
physical lift, jump, task-freedom and FK checks apply to both families.
All three rotated-base/tool-offset Cartesian fixtures now produce complete
JointPathSamples on eleven fine samples with exact task-axis motion,
differential velocity and zero straight-path curvature. Their existing
numeric-query checks prove no numeric pose IK is introduced. Compiler-only
and focused runtime pass (1,147,730 assertions). Rotary Cartesian curvature
acceptance, numeric fallback refinement, branch segmentation, geometric
centre derivative providers and production/authored gates remain open.

PP4 Cartesian rotary acceptance: XYZ+C and XYZ+C+A now also refine a
nonuniform C-axis rotation with an offset tool and rotated base. An
independent circle formula supplies exact TCP velocity and centripetal/
tangential acceleration, with nonzero angular acceleration. Eleven fine
samples preserve the selected joint curve, recover the changing C-axis
rate and 0.4 curvature, and keep the translation axes stationary despite
the moving TCP. Existing numeric-query counters still pass. Compiler-only
and focused runtime pass (1,148,029 assertions). Numeric fallback refinement,
branch segmentation, geometric centre derivative providers, production
integration and authored timing/performance gates remain outstanding.

PP4 authored pose-path adapter: PosePathRefinement supplies RefinementTarget
from PosePrimitive.derivativesAt in the group's task reference frame. At
exact joins it selects outgoing task data and retains incoming curvature;
velocity discontinuities require a stop/segment or blend rather than a
single smooth differential solve. Fixed, interpolated and free-tool-spin
centres use primitive rates. Cone projection and full-free centres are
explicitly diagnosed until their centre derivatives are implemented.
Authored PoseLine paths now pass through CandidateProblem, StructuredLadder,
this provider and AnalyticPathRefiner to JointPathSamples for all three
Cartesian families. Compiler-only and focused runtime pass (1,148,293
assertions). Join/arc/weave acceptance, cone-centre derivatives, numeric
refinement, branch segmentation and production/authored gates remain open.

PP4 primitive joins and fixed-orientation geometry: acceptance now checks
an exact tangent line/arc join, outgoing arc curvature, incoming zero line
curvature, rejection of an unblended corner and invalid path distances.
PoseLine and PoseArc supply direct analytic translation derivatives for
Fixed policy (including 3D arc tangent and curvature); rotating policies
retain their existing derivative implementation. This removes numerical
geometry differences in the common fixed-orientation process case.
Compiler-only and focused runtime pass (1,148,298 assertions). Cone-centre
rates, broader rotating/weave paths, numeric refinement, branch segmentation
and production/authored gates remain open.

PP6 contract preparation: JointPathPlanner returns complete JointPathSamples
for an authored PosePath and PathRequest. StructuredJointPathPlanner composes
CandidateProblem, native StructuredLadder and AnalyticPathRefiner with the
pose-path task provider, retaining sampling/coarse-search settings. It
checks full-range coverage and alignment of searched geometry and freedoms
with the refined task, and reports family/selection failures explicitly.
All three Cartesian authored-path fixtures exercise this contract and
produce the same positions/rates as the separately verified pipeline.
Compiler-only and focused runtime pass (1,148,562 assertions). This is
preparation: ProgramCompiler still uses its existing path lowering, and
collision filtering, unsupported-family fallback, branch segmentation,
k-best starts and selector removal remain outstanding. PP6 is not complete.

PP5 sample-filter preparation: LazyCollisionLadder searches first, checks
only selected candidates, disables colliding states with infinite costs
and retries within an explicit round budget. It integrates ArmClearance
pose and sweep checks through a concrete wrapper, with checker injection
for deterministic tests. An impossible pinned state reports the blocking
pair and sample. Sweep blockage reports its edge and pair explicitly;
edge exclusion is still required, rather than incorrectly deleting either
endpoint. Clear-route, selected-only checking, impossible-start and sweep
rejection tests pass. Compiler-only and focused runtime pass (1,148,566
assertions). Native edge exclusion, physical obstacle rerouting acceptance,
closest-clearance reporting and refined-curve checking remain outstanding;
PP5 is not complete and this is not yet wired into production planning.

PP5/PP6 collision composition: StructuredJointPathPlanner accepts an
optional ArmClearance world, contact mode and collision-round budget. It
uses lazy sample filtering for discrete selection and checks the refined
samples and joint sweeps before returning the curve. Refined collisions
are diagnosed, not silently accepted. An injected-checker UR test rejects
the first selected endpoint, verifies a different task-valid candidate in
exactly two rounds, enforces a one-round failure budget, and proves the
source problem is unchanged. Compiler-only and focused runtime pass
(1,148,571 assertions). This is injected-checker rerouting, not physical
obstacle acceptance. Native edge exclusion, closest clearance, refined
collision re-search, physical integration acceptance and production
compiler wiring remain outstanding.

PP5 native edge-exclusion preparation: the internal structured_ladder
accepts an optional transition predicate keyed by destination layer and
local predecessor/destination indices. Exclusions are applied before
transition relaxation, preserving both endpoint candidates. A native test
blocks the cheapest edge, retains its destination through another
predecessor, checks exact route/cost for stored and two-slot streamed
layers, and verifies edge-only disconnection reports an edge failure.
Native rebuild and focused structured-ladder CTest pass. Public native/
Haxe blocked-edge records, coarse index mapping, Descartes handling and
lazy sweep retry integration remain outstanding. This internal primitive
alone does not complete PP5.

PP5 coarse edge-exclusion mapping: coarse_ladder now accepts the same
source-index transition predicate. Adjacent coarse anchors map their
indices back before checking it; skipped anchor transitions remain hints.
Every fine corridor edge maps both endpoints to original candidate
indices, and widening/full-search fallbacks retain exclusions. Native
acceptance covers adjacent/skipped anchors and a narrow corridor that
removes decoys, changes local indices and still returns the exact allowed
route/cost with the corridor backend. Native rebuild and focused
structured-ladder CTest pass. Public ABI/Haxe records, Descartes handling,
lazy sweep retry, closest clearance and physical acceptance remain open.

PP5 public native exclusions: mk_search_ladder_filtered accepts validated
mk_ladder_edge records (destination sample and local source/destination
candidate indices). The original entry point delegates with no exclusions.
A deduplicated transition set reaches structured DP, mapped coarse search
and Descartes edge evaluators; the structured reference used for Descartes
failure/fallback respects the same set. Random native problems exclude a
selected edge and compare filtered Descartes and full-corridor coarse
status, failure sample and optimal cost with the structured reference;
invalid sample-zero exclusions are rejected. Native rebuild, focused
structured CTest and four-platform ABI audit pass; bindings regenerated.
Haxe blocked-edge wiring, lazy sweep re-search, closest clearance and
physical obstacle acceptance remain outstanding.

PP5 Haxe sweep retry: StructuredLadder accepts validated BlockedLadderEdge
records and calls the filtered native API. LazyCollisionLadder records
failed swept transitions using original layer-local candidate indices,
then searches again within the same round budget while preserving both
endpoint states. Selected-pose filtering and edge filtering coexist.
Injected-checker acceptance verifies a blocked sweep selects an alternate
route in exactly two rounds, native exclusions reach Haxe, invalid sample-
zero records are rejected, and fully blocked/budget cases still fail.
Compiler-only and focused runtime pass (1,148,574 assertions). Physical
obstacle branch/roll acceptance, closest-clearance reporting, refined
collision re-search and production/compiler migration remain outstanding;
PP5 and the full plan remain incomplete.

PP5 closest-pair query preparation: ArmClearance.closest returns the nearest
checked hull pair even when all pairs exceed the required margin, retaining
body names and the effective contact/arm margin. It queries full hull
distance with no margin-based early exit and reuses placed hulls per pose.
As with ConvexDistance, an iteration-limit result is a conservative lower
bound, not a certified converged exact distance. A physical prismatic
fixture checks two obstacles, nearest-pair selection, independent known
box gaps at two configurations, contact margin and empty-world behavior.
Compiler-only and focused runtime pass (1,148,580 assertions). Route/sweep
closest-clearance aggregation, physical branch/roll rerouting acceptance,
refined collision re-search and production migration remain outstanding.

PP5 sampled route clearance: ArmClearance.closestSweep aggregates full hull
queries over the same straight joint-space sampling rule as sweep(), with
finite-step/joint validation. LazyCollisionLadder.select measures only the
winning route after collision retries and attaches its closest checked
pair to LadderSelection.closestClearance. The result is sampled clearance,
not a continuous swept-volume guarantee; GJK iteration-limit bounds retain
the documented conservative semantics. Physical box acceptance verifies
an interior collision between clear endpoints, a clear sweep's known
minimum gap and invalid sampling-step rejection. Compiler-only and focused
runtime pass (1,148,584 assertions). Physical branch/roll obstacle rerouting,
refined collision re-search and production/compiler migration remain open;
PP5 and the full plan remain incomplete.

PP5 physical obstacle acceptance: an XYZ+C cell carries an offset convex
tool body past a fixed convex post with free tool spin. The cheapest native
route collides; LazyCollisionLadder with the real ArmClearance world selects
an alternate roll within three rounds. Its joint sweep is clear, TCP
position is preserved and returned sampled clearance exceeds its margin.
A second physical world blocks the pinned start and reports sample zero
plus both body names. Compiler-only and focused runtime pass (1,148,591
assertions). Phase-boundary full-suite validation, refined collision
re-search and production/compiler migration remain outstanding; no authored
weld performance or full-plan completion claim is made.

PP6 optional compiler path: ProgramCompiler now accepts JointPathPlanner
and lowerPath consumes its complete JointPathSamples directly in the
existing timing/event/feed-cap/motor-space and trajectory-validation flow.
It does not recompute joint derivatives through the old solver for these
paths. JointPathPlanner.withSolver rebuilds structured planning on worker
ManipulatorKinematics; ArmClearance.withGroup reconstructs collision
geometry/reference exclusions on the worker's independent group. XYZ,
XYZ+C and XYZ+C+A MoveL programs compile through this path and through
forked workers. Compiler-only and focused runtime pass (1,148,600 assertions).
This is opt-in integration: default planner construction, fallback/cone/
branch support, approach/retreat/k-best behavior, selector removal and the
full phase-boundary integration suites remain outstanding. PP6 and the
full plan are not complete.

PP6 serial compiler acceptance: the UR fixture now compiles an interpolated
MoveL through StructuredJointPathPlanner, differential refinement, shared
timing and task/trajectory validation, both directly and in a forked
worker. The root compiled group records no numeric pose IK calls. The
compiler validates returned joint/sample counts, exact requested distance
alignment and pinned initial configuration before accepting planner output.
Compiler-only and focused runtime pass (1,148,603 assertions). Default
migration, unsupported families/cone centres/branch transitions, free-start
entry handling, selector removal and full integration/performance gates
remain outstanding; this serial fixture is not authored track acceptance.

PP4 primitive angular rates: PoseMath.angularRates now differentiates the
same shortest-hemisphere spherical/normalized-linear quaternion
interpolation used by authored geometry. Spherical interpolation has a
constant spatial angular rate; the small-angle normalized-linear case
carries its nonconstant rate and exact angular acceleration. PoseLine and
PoseArc combine these rates with analytic translation derivatives for all
policies, removing their previous numerical pose differences. Independent
quaternion-difference acceptance covers five small/large angles, a rotated
initial frame and five interior distances. Existing structured UR compiler
and Cartesian refinement tests pass. Compiler-only and focused runtime
pass (1,148,753 assertions). Projected cone-centre derivatives, branch/
numeric support, default migration and authored performance gates remain
outstanding; authored quaternion rates do not yet supply projected cone
centre rates.

PP4 cone-centre rates: OrientationDifferential.cone differentiates the
minimal tool-Z alignment to each primitive's fixed cone axis with
second-order quaternion jets, including normalization and authored spin.
PosePathRefinement supplies these projected-centre angular rates and
curvature to refinement, including the incoming primitive at joins.
Antipodal alignment is explicitly diagnosed because minimal alignment is
ambiguous there. Independent lattice-centre quaternion differences over
25 small/large authored rotation cases verify centre pose, spatial angular
velocity and acceleration. Compiler-only and focused runtime pass
(1,148,928 assertions). End-to-end cone compiler acceptance, branch/numeric
support, default migration and authored performance gates remain open.

PP4/PP6 end-to-end cone acceptance: a UR FollowPath with a fixed authored
cone axis and changing orientation now compiles through native orientation
sampling, structured selection, spline refinement, projected-centre rates,
shared timing and compiler task-space/trajectory validation. The compiled
group records no numeric pose IK calls. Compiler-only and focused runtime
pass (1,148,930 assertions). This verifies a serial cone fixture, not all
cone/path-policy joins or authored welding missions. Numeric/branch support,
default migration, selector removal and full integration/performance gates
remain outstanding; the overall plan remains active.

PP4 numeric continuation: refinement now supports explicitly diagnosed
numeric-fallback geometry as well as native analytic families. It fits the
selected orientation/external profiles, continues from the previous
physical configuration with one numeric neighbour seed, holds external
coordinates and enforces the same limits/jumps/FK task checks. Numeric
seed IDs are not treated as persistent geometric branches. The planner
retains fallbackDiagnostic instead of rejecting every unsupported family.
An unsupported skew-wrist 6R fixture completes selected-path refinement
and preserves authored task positions. Compiler-only and focused runtime
pass (1,148,937 assertions). This does not add redundancy profiles for more
than six unknown internal DOFs; that differential case remains unsupported.
Authored RobotArm acceptance/performance, branch segmentation, default
migration and full integration gates remain outstanding.

PP4 internal numeric redundancy: numeric refinement with more than six
internal DOFs now selects six independent task-Jacobian columns and fits
selected-route splines to the remaining internal coordinates. Numeric
continuation holds those coordinates together with external axes; the
differential solve receives their prescribed rates and curvature, leaving
six unknown task coordinates. The same chart must remain regular at all
selected knots; chart transitions/rank loss are diagnosed. A seven-axis
fixture now produces complete differential JointPathSamples and preserves
its authored pose-path geometry. Compiler-only and focused runtime pass
(1,148,943 assertions). Chart-transition segmentation, authored-model and
broader derivative/timing acceptance, default migration and final gates
remain open; this is not proof of all redundant arm geometries.

PP4 seven-axis derivative/timing acceptance: independent full-model FK
perturbations cross-check linear/angular task velocity and acceleration
from the internally redundant curve. This exposed artificial angular
curvature from splines fitted to tiny numeric IK residuals in fully
constrained orientation. Refinement now uses zero orientation redundancy
for Fixed/Interpolated tasks, preserving their authored centre derivatives;
free/cone tasks retain their fitted freedom coordinates. The seven-axis
curve now passes these checks, succeeds in one TOPP-RA call, reaches its
refined endpoint and passes native extrema position/velocity/acceleration
limits. externalState also rejects internal profile indices. Compiler-only
and focused runtime pass (1,148,964 assertions). Chart/branch transitions,
default migration and authored full-plan gates remain outstanding.

PP5 refined-path retry: LazyCollisionLadder now accepts a final refined
route checker reporting a blocked sample or incoming transition. It maps
that failure back to the selected candidate/edge and retries within the
same collision budget. StructuredJointPathPlanner runs analytic/numeric
refinement inside this loop and caches the accepted curve, checking its
samples and sweeps before release. Injected refinement failure acceptance
verifies two-round edge rerouting; the integrated XYZ+C planner also
refines the physical obstacle-avoiding free-roll fixture with a clear
sampled sweep. This exposed generic enum comparison rejecting identical
free-spin policies; explicit policy/cone-parameter comparison fixes it.
Compiler-only and focused runtime pass (1,148,967 assertions). Full phase
validation, branch/chart transitions, default migration and authored
performance gates remain open.

PP5 phase-boundary gate started: all 16 native CTests pass on the current
native build. The fresh full MotionKit Haxe module is running without
focused-test environment switches. It has passed new refinement/collision
coverage, existing compiler tests, redundant-arm paths and coordinated
external axes; the asynchronous ProgramPlanner group is still running.
No full-suite pass or PP5 completion is recorded until it terminates.

### PP5 phase gate: runtime evidence and output buffering

- Native CTest passed all 16 tests. A full MotionKit runtime run under GDB completed normally with 1,220,252 assertions, covering the refined collision retries and existing program, timing, runtime and homing groups. The run included temporary diagnostic waits/tracing; those experiments have been removed.
- Redirected HashLink stdout is fully buffered unless `HL_STDOUT_FLUSH=1` is set (`haxeon/vendor/hashlink/src/std/sys.c`). Earlier runs were mistakenly classified as stalled from their last printed group and explicitly terminated. Their sampled stacks showed continuing simulation work; they are unpassed, interrupted runs, not evidence of a planner or GC deadlock.
- Logged runtime gates now set `HL_STDOUT_FLUSH=1`. A normal full gate of the restored production/test code remains to be recorded before PP5 close-out.

### PP6 compiler argument and worker ownership

`ProgramCompiler` now takes `JointPathPlanner` in the former configuration-selector argument; the extra trailing planner argument and compiler selector branch are gone. Structured compiler callers use that argument directly. `forWorker()` always creates a compiler with its own planner and planning assumptions, including when an immutable OPW solver returns itself from `fork()`. Structured planner rebinding accepts both compiled manipulator and OPW adapters.

Compiler-only validation passes. The focused C4 runtime passes 1,148,969 assertions, including direct and worker OPW, UR and Cartesian compilation. Default process-runner migration and deletion of the legacy `PathConfigurationSelector` class (still used by OPW's transport-level `solvePath()` and its tests) remain pending. This is not PP6 close-out.

PP5 normal phase gate now passes on the restored production/test code: 1,220,252 MotionKit assertions, with `HL_STDOUT_FLUSH=1`, and the preceding 16/16 native CTest pass. The run validates PP5 before the subsequent PP6 constructor/worker migration. No planner or GC deadlock was established; the earlier interrupted runs were a buffered-output observation error.

### PP6 legacy selector removal

`PathConfigurationSelector` and all Haxe imports are deleted. Standalone OPW full-orientation `solvePath()` now builds a `CandidateProblem` and searches it with `StructuredLadder`; disconnected paths identify the failing sample and distance. External-group and reduced-orientation transport calls still use the differential solver until production migration. The obsolete selector-specific three-assertion test is removed; the OPW integration test now verifies disconnected-path diagnostics alongside successful branch selection.

Compiler-only validation passes with the class absent. The focused C4 runtime passes 1,148,970 assertions (`process-path-pp6-selector-removal-haxe.log`). Default compiler/process-runner migration, joined approach/retreat sections and k-best starts remain outstanding; PP6 is incomplete.

### PP6 exact logical-axis default

`AxisJointPathPlanner` maps authored positions and first/second path derivatives directly through `AxisKinematics`, retaining motor scales, follower offsets and ratios, and incoming curvature at primitive joins. It validates pinned starts, authored geometry/freedom, reachability and per-joint jumps. `ProgramCompiler` now selects it by default for logical XYZ axis solvers; explicit planners still take precedence and worker planners are rebound independently. `PosePathRefinement` accepts full-free authored primitives, whose quaternion supplies the centre; the serial orientation lattice still diagnoses unsupported full-free sampling.

Compiler-only validation passes. The focused C4 runtime passes 1,148,990 assertions, including coupled line/arc derivatives, incoming/outgoing curvature, inconsistent follower rejection, full-free axis travel and default/worker planner selection. This is partial default migration; compiled serial-arm defaults, process preferences, joined approach/retreat and k-best entry handling remain outstanding. No full phase gate or production speedup is claimed for this increment.

### PP6 process preference costs through collision retries

`StructuredJointPathPlanner` now accepts a per-sample candidate state cost and retains it when rebinding a worker solver. Both direct search and lazy sample/edge/refined collision retries use that cost; disabled candidates still receive infinite cost. This fixes the prior composition gap where lazy clearance replaced all process preferences with zero. Process builders must supply pure, worker-safe callbacks.

Compiler-only validation passes. The focused C4 runtime passes 1,148,993 assertions, including a preferred alternative route with a clear world and a collision retry that excludes that alternative while continuing to avoid the penalized initial route. Serial-arm default migration and construction of authored process preferences remain outstanding; this supplies the common cost plumbing, not their completion.

### PP6 standalone OPW compiler default

Standalone OPW compilers now select `StructuredJointPathPlanner` without an explicit constructor argument, so `lowerPath` sends the selected/refined joint derivatives directly to timing. The existing OPW MoveL acceptance now exercises that default and its worker compilation. Explicit planners take precedence; OPW groups with external axes or a moving work frame still require authored positioning rules and remain pending. Full-free serial orientation sampling remains unsupported and diagnosed.

Compiler-only validation passes; the focused C4 runtime passes 1,148,994 assertions. This verifies the standalone OPW default and existing axis/UR/numeric structured coverage, not the complete PP6 phase gate or process-runner migration.

### PP6/PP7 alternative entry selection

`StructuredLadder.kBestStarts()` retains bounded, ordered complete routes with distinct physical starts. Each route includes the native current-state travel cost; duplicate branch/wrap representations of the same joints are excluded together. A pinned start yields one alternative. Lazy collision selection now optionally sweeps the joint entry from `request.startQ` to the selected first configuration and excludes blocked starts before retrying, preserving process costs and the shared round bound. Structured planners with a free start and a clearance world enable this sweep automatically.

Compiler-only validation passes. The focused C4 runtime passes 1,149,003 assertions, including three ordered free starts, a pinned singleton, fallback from a blocked first entry to the second route, and bounded impossible-entry diagnostics naming the physical pair and sample zero. The compiler still requires its path curve to begin at its input joints: materializing a selected free entry as a separate motion, safe retreat selection and joined approach/retreat remain outstanding. This is entry-search foundation, not PP6/PP7 close-out.

### PP6 free entry emitted as a compiler motion

`JointPathPlanner` exposes whether its configuration permits a free start and accepts a per-call pinned-start override. The first FollowPath section is selected/refined once with a free start; `ProgramCompiler` reuses that curve for timing, generates a separate joint entry when the selected start differs, and pins subsequent sections and MoveL calls. The entry uses the compiler motor-space generator when configured. Both plans keep the authored op index; entry has no path-distance progress. Explicit preceding SetOutput operations retain their order on the entry, while path-distance events stay on the process path. Zero-length entries are omitted.

Compiler-only validation passes. The focused C4 runtime passes 1,149,019 assertions, including entry/path plan count, metadata, event placement, complete joint continuity and omission when already at the selected start. Existing compiler worker, axis, OPW, UR, cone and numeric refinement coverage also passes. The lazy free-entry sweep still checks the straight joint interpolation; generated state-to-state trajectories may follow a different joint curve. Checking that actual entry trajectory and retrying blocked alternatives remains required before PP7 close-out. Safe retreat, joined approach/retreat and remaining defaults/process runners are also incomplete.

### PP7 generated entry trajectories checked and reused

The compiler supplies an entry-check callback to structured free-start selection. Each attempted entry uses the same state-to-state/motor-space generator and coupling projection as the emitted motion. `TrajectoryClearance` samples that generated joint curve at 10 ms and sweeps between those states with ArmClearance; this retains the existing sampled collision contract. A failed entry excludes its physical start and retries within the shared collision round bound. The accepted trajectory is retained and emitted, rather than generated again. Rejected/interrupted candidates and unused zero-motion entries release their native trajectories.

MotionKit and app compiler-only builds pass. The focused C4 runtime passes 1,149,124 assertions. New physical coverage proves that a curved motion with clear endpoint interpolation can hit a mid-motion post; an end-to-end Cartesian cell test rejects the cheapest blocked generated entry, selects a rolled start, and verifies the emitted alternative entry against the physical world. Existing free-entry compiler acceptance now uses a clearance world, including an already-selected zero-motion start. The earlier straight-entry limitation is addressed for compiler-driven free starts. Direct planner callers without an entry callback still request a sampled straight joint entry. Safe retreat selection/emission, joined approach/retreat, process migration and the complete phase gate remain outstanding; PP7 is incomplete.

### PP7 safe retreat integration and full gate

Structured planners accept an optional safe retreat configuration, validate and copy its joints, retain it when rebinding workers, and expose a defensive copy. The last FollowPath section includes travel to that retreat in its route cost. Lazy selection checks the generated exit trajectory after route/refinement checks; blocked physical endpoints are excluded and complete routes retried within the shared round bound. The compiler retains and emits the accepted exit after the process path, with no path progress or inherited events, and omits a zero-motion retreat. This completes PP7's generated joint entry/exit orchestration; the process builder supplies the safe configuration and clearance world.

The first full gate exposed a separate axis-default regression: pinned measured starts were compared against authored positions using a metre tolerance on physical motor joints. AxisJointPathPlanner now checks the measured start's own affine mapping in logical metres, preserving admissible measured starts and rejecting inconsistent followers. The coupled measured-start regression and the existing XYZ gantry integration pass.

Validation on the final behavior:
- Focused C4: 1,149,248 assertions, including entry/process/retreat continuity, event/progress metadata, target ownership and physical checks of both emitted connection motions.
- MachineKit compiler focus: 74 assertions, including the previously failing compiled XYZ gantry.
- Normal full MotionKit runtime: 1,220,521 assertions, exit zero (`process-path-pp7-entry-exit-full-v2-haxe.log`). The preceding failed run is retained separately and is not a passing gate.
- Native CTest: 16/16 pass.
- Compiler-only: MotionKit tests, app, machinekit/cadbridge/tests and toolpathkit/motion/tests pass.

PP6 remains incomplete: joined authored approach/retreat lines, remaining compiled-group defaults and process preferences still need integration. The final timed process trajectory also needs the configured world's clearance check; current structured refinement checks its sampled joint curve, while generated entry and exit motions now receive their actual trajectory checks. PP8–PP11 migration, authored benchmarks and final downstream runtime gates remain outstanding. No production speedup is claimed by this increment.

### PP6 final compiled trajectory clearance

`ProgramCompiler.finish()` now checks the final trajectory through its JointPathPlanner's clearance world, after motor validation and coupling projection and before creating the execution plan. This covers timed process curves and ordinary joint moves as well as entry/retreat motions; it closes the previously recorded gap between checking sampled refined joints and checking the emitted polynomial trajectory. A failure rejects the compilation and identifies the operation, physical pair, distance and required clearance. This is a final acceptance check; it does not run another ladder search after timing fails clearance.

Compiler-only validation passes. The focused C4 runtime passes 1,149,251 assertions (`process-path-pp6-final-clearance-haxe.log`). A physical post fixture proves clear endpoints can still yield a rejected interior collision and verifies a subsequent obstacle-avoiding timed path succeeds using the same compiler. The preceding full 1,220,521-assertion integration gate belongs to `f253269ab`, before this increment; no full-suite rerun is claimed here. Remaining compiled-group defaults, process preferences and joined approach/retreat geometry remain outstanding in PP6.

### PP6 shared motion and roll-change preferences

`StructuredJointPathPlanner` now accepts nonnegative per-joint motion weights and a roll-cell transition cost. The native ladder receives them in direct and lazy sample/edge/refined/entry/exit searches. Retreat travel uses the same joint weights. The planner validates and copies the vector, and worker rebinding retains both preferences. Process builders can therefore price external-axis motion differently from arm motion and penalize roll changes without importing process types into the planner.

Compiler-only validation passes. The focused C4 runtime passes 1,149,264 assertions (`process-path-pp6-weights-haxe.log`), including weighted clear-route costs, bounded collision retry, invalid preference diagnostics, a weighted physical obstacle-avoiding route, caller-vector mutation and equivalent worker refinement. This establishes shared preference inputs; authored process builders and remaining compiled-group defaults still require migration. No full phase gate or production benchmark is claimed for this increment.

### PP9 handling runner migration

`HandlingPlanRunner.create()` now supplies `StructuredJointPathPlanner` explicitly. Its authored home orientation becomes a pure candidate orientation cost, evaluated from FK so numeric fallback candidates receive the preference too. Independent external axes use the held default lattice. The old `solver.preferredOrientation` assignment is removed; handling path compilation no longer calls the legacy path-selection methods. Shared legacy classes remain because the other runners and non-process solver callers are still pending migration.

Validation:
- MotionKit/app compiler-only builds pass.
- Plan-check focus passes 3,292 assertions, including coupled-drive/runtime handling and zero numeric pose IK queries for the Cartesian handling worker.
- The authored robot-arm MuJoCo mission completes all four pick/place steps, with 0.1412808 m lift and 25.46 s cycle (`process-path-pp9-handling-draft-v2/results.json` in external scratch). Per-step planning is 0.524431, 0.494917, 0.540350 and 0.519964 s; numeric pose queries are 3,078, 1,768, 1,810 and 2,770.

This authored case is slower than PP0 (0.189–0.278 s per step and 23.46 s cycle): cycle rises about 8.5%, and numeric candidate generation costs more than the old continuation. No handling speedup or final benchmark acceptance is claimed. The measurement records base revision b90a32b92 plus this uncommitted runner patch; the committed source below has the same runner behavior. Final PP11 benchmarking must use the completed pipeline at a clean revision.

The initial authored attempt stopped on a stale staged app MotionKit library missing `mk_external_lattice_count`, before planner acceptance. Its failed log is retained separately. The already-tested workspace library was atomically staged into the app's generated native directory; no native source changes were made. The rerun passes. PP9 remains incomplete: SurfacePlanRunner, ToolpathPlanRunner, legacy deletions and the other named mission gates are outstanding.

### PP9 surface runner migration

`SurfacePlanRunner.create()` now supplies `StructuredJointPathPlanner`. The separate approach and dwell retain their authored order. The approach chooses the nearest exact FK-verified analytic branch for supported geometry; unsupported geometry retains a single-pose reaching solve with tight tolerances. This prevents a tolerance-sized approach residual from changing the pinned process start during refinement. Joined approach/retreat geometry remains PP6 work.

The first authored run exposed accumulated-length roundoff at a later patch endpoint: subtracting the primitive prefix yielded a local distance slightly above its length. `PosePathRefinement` now bounds the local coordinate after validating the global distance, matching `PosePath.waypointAt()`. A regression checks the decimal-length endpoint, its derivatives and rejection of genuinely out-of-range distances.

RobotKit and MotionKit compiler-only builds pass. C4 passes 1,149,267 assertions (`process-path-pp9-surface-c4.log`). The default-backend WallFinishing mission passes all 71 assertions: three patches, 99.5995% coverage, zero exclusion coverage, maximum tracking error 8.76e-16 m, zero numeric IK queries during measured compilation. Planning takes 5.382185, 6.131609 and 7.554938 s, with cycles 86.119952, 85.144768 and 85.145687 s. These planning times are slower than PP0's 0.91–1.01 s; no speedup is claimed.

Successful records are in external scratch `process-path-pp9-surface-draft-v2/results.json`; they identify ed61ae5ec plus this then-uncommitted patch. The failed initial endpoint run remains separately in `process-path-pp9-surface-draft`. This is focused migration validation, not a full phase gate or MuJoCo WallFinishing acceptance. ToolpathPlanRunner, shared legacy deletion, remaining mission gates and performance work are still outstanding.

### Structured planning profile and reachable periodic bounds

`PROCESS_PATH_PROFILE=1` now emits successful structured-planner phase records: family, sample/candidate counts, construction time, search/check time and refinement time/attempts. The benchmark script retains these alongside its existing run/quality records. Lazy collision refinement time is separated from search/check time; construction includes forward-bound pruning. These are planner phase measurements, not whole compiler timings.

An authored Surface profile (`process-path-pp9-surface-profile` in external scratch) showed 23,041 candidates for a 46-sample UR section. `CandidateProblem.pruneUnreachableBounds()` now removes states outside a preceding layer's per-joint envelope expanded by the existing jump limits before planner search. It is conservative: every legal edge remains inside the envelope, so no complete feasible route is removed. There is no candidate-count cap or preference-based pruning. Raw candidate construction remains available unchanged for model/ladder consumers and comparisons.

Serial refinement now passes its jump window into native periodic lifting, intersected with physical joint limits. It retains every feasible lift while avoiding construction of unreachable wraps. The authored 46-sample section retains 46 search candidates; typical refinement drops from tenths of a second to a few milliseconds. Construction still enumerates the full native wrap set before Haxe forward pruning and is now the dominant measured planner phase; moving these bounds into construction remains useful follow-up work.

MotionKit and RobotKit compiler-only builds pass. C4 passes 1,149,284 assertions (`process-path-reachable-bounds-c4.log`), including equality of optimal route cost/physical joints before and after pruning and exhaustive comparison of feasible native bounded/unbounded lifts. WallFinishing passes all 71 assertions. Profiled planning takes 1.866827, 2.153304 and 2.284093 s versus 5.362379, 5.772040 and 6.764637 s in the preceding profiled migrated run. Cycles and quality records are identical (86.119952/85.144768/85.145687 s; coverage 0.99599466; zero numeric IK queries). This improves the migrated planner by about 3x, but is still slower than PP0's 0.91–1.01 s. It does not establish weld acceptance or full phase completion.

Results are in external scratch `process-path-reachable-bounds-surface/results.json`, with 84 planner profiles and four run/quality records. They record 87e3162f6 plus this then-uncommitted patch. The preceding profile's records were retained from its raw log after adding profile recognition to the benchmark collector. Toolpath migration remains pending: its four-joint excavator geometry and destination-waypoint cutting semantics require explicit handling rather than blindly substituting six-dimensional interpolated paths.

### Native construction with predecessor bounds

The structured planner now enables bounded serial candidate construction. Before each native layer is sampled, preceding retained arm joints define the conservative jump envelope passed to periodic lifting. A pinned first layer uses the existing 1e-7 matching window. Thus native sampling avoids allocating unreachable arm wraps rather than generating all of them for later pruning. Raw `CandidateProblem` construction remains exhaustive for independent consumers and the comparison oracle. The planner still applies forward pruning after construction, including Cartesian/numeric families and external-axis jumps.

External-axis grids keep their authored physical ranges and coordinate indices. Narrowing native external limits to an arm-style jump window would invalidate a legitimate wider grid, so external cells are filtered after sampling. Tests cover moving track/work-frame rules for both OPW and UR and pinned starts with a wider authored grid, as well as exact candidate-set equivalence with exhaustive construction followed by pruning.

MotionKit and RobotKit compiler-only builds pass; C4 passes 1,149,296 assertions (`process-path-bounded-construction-c4.log`). Default-backend WallFinishing passes 71 assertions. Profiled planning is 0.807167, 0.872686 and 0.922503 s, down from 1.866827/2.153304/2.284093 s before this change and near/below PP0's 0.91–1.01 s range. Cycle times, coverage and tracking records remain identical, with zero numeric IK queries. A typical 46-sample section's candidate construction now takes 1–2 ms, retaining 46 candidates. This establishes the Surface improvement; the weld performance acceptance, MuJoCo Surface gate and full phase close-out remain unproven.

External scratch `process-path-bounded-construction-surface/results.json` retains all 84 phase records and four run/quality records, measured at fa4ab9b97 plus this then-uncommitted patch. No native ABI/source rebuild was needed: the existing lift request already accepts narrower arm limits.

### PP8 rate scheduling on the final compilation

`ProgramCompiler.pathEventSchedule` is a pure worker-safe callback invoked after a path section is timed and before its native execution plan is created. It receives whole-operation distances, section-local times, authored events and the last-section flag. Its events are mapped with the same exact time law and receive the normal validation/checks. Worker compilers retain the immutable callback. The compiler rejects events outside the timed section and handles endpoint subtraction roundoff.

`WeldingPlanRunner.launch()` now captures its rate recipe as immutable scalar values and submits the process program once. The worker's actual compilation schedules wire feed directly through `ProcessRateSchedule.timedSection()`, preserving other channels, maintenance feed on already deposited prefixes, exact overlap restoration and final feed. The former synchronous rate-only compilation, disposal and subsequent recompilation of an edited program are removed. A new weld clears the preceding rate callback before candidate verification.

MotionKit, ProcessKit and app compiler-only builds pass. C4 passes 1,149,300 assertions (`process-path-final-rate-c4.log`), including native event clocks from direct and worker compilers. `PROCESSKIT_ONLY=planning` passes welder-process (56), weld-planning (53) and rate-schedule (20) assertions (`process-path-final-rate-processkit-v2.log`). Rate tests cover recovery spanning section boundaries, internal transition rejection and final-endpoint roundoff. These are focused checks; authored runner execution and full phase gates remain pending.

PP8 remains incomplete: `WeldPathPlanner` still has its roll/entry/corner loops and candidate compile-and-verify, and its accepted candidate compilation is not yet retained for execution. This increment removes the distinct rate-scheduling duplicate in `launch()`, not those earlier compilations. Track/weldment speed, clearance, cycle and deposited-leg acceptance still require the completed migration and clean-revision benchmarks.

### Final-clock scheduling: authored gantry-welder acceptance

The authored gantry-welder MuJoCo mission passes at clean revision 1a0e9dc1c, with four runs and all ten seams welded. Cycle time is 182.2 s versus PP0's 182.3 s. Every deposited length and leg-size record matches PP0 exactly (legs 4.995715–5.015761 mm); wire error remains 0.007218779 rad and seam error is 0.00012491246 m. No clearance violation is reported. Records are retained in external scratch `process-path-final-rate-gantry-welder/results.json` and its mission log.

Per-run planning is 3.344234, 23.282064, 19.673083 and 48.681022 s (94.980403 s total), versus PP0's 96.348504 s total. These numbers measure the still-legacy planner's search/verification and do not establish the required 10x weldment improvement. The removed rate precompile occurs afterward. This acceptance verifies actual execution/deposition with final-clock feed scheduling, not completion of the weld problem-builder migration.

### Empty-route exit diagnostics

Tracing safe retreat selection exposed a duplicated exit-check block inside the failed-search branch of `LazyCollisionLadder`: an unreachable ladder with a configured exit check attempted to dereference an endpoint of its empty route. Failed search now immediately returns its native diagnostic (or the existing preceding-collision report). Exit checks still run on successfully selected/refined routes. A regression verifies the failed sample and empty route, and that neither sample nor exit clearance is evaluated without a route.

MotionKit compiler-only validation passes, and C4 passes 1,149,301 assertions (`process-path-empty-exit-c4.log`). The authored gantry-welder result above belongs to the preceding clean revision; its module does not include this independent diagnostic fix. Full phase gates and the remaining PP8 migration remain outstanding.

### PP2 full-free orientation lattice

`OrientationLattice.describe(Free)` now uses the existing native cone lattice with half-angle pi: the tool axis spans the full sphere, with independent spin about each sampled axis. The authored quaternion supplies the lattice centre without becoming a hard orientation constraint. This removes the unconditional serial full-free sampling rejection without changing the native ABI or adding another sampler path.

MotionKit compiler-only validation passes; C4 passes 1,150,514 assertions (`process-path-full-free-lattice-compiler-c4.log`). Tests verify deterministic full-sphere/spin cells, unchanged target positions, inclusion of the opposite tool axis, regular UR full-free selection/refinement with zero numeric pose IK queries, and native validated timing preserving the pinned initial joints.

This establishes regular serial sampling/refinement, not complete PP2/PP4 or remaining compiler-default migration. Antipodal orientation-chart transitions still need segmentation. Underactuated Cartesian groups need their own reachable-orientation treatment rather than assuming a finite full-SO(3) lattice contains their exact fixed/limited orientation. `ManipulatorKinematics` defaults still need preference handling and explicit external positioning rules; they remain unchanged by this increment. PP8 weld search and PP9 toolpath migration remain outstanding.

### PP2/PP4 stable free-orientation frames and pinned cell coordinates

Full-free candidate construction now anchors its rotation lattice to FK of the request's initial configuration throughout the path. Authored positions/freedoms and original quaternions remain in the problem for hard-task validation and explicit preference costs. Unconstrained authored quaternion changes therefore cannot shift orientation-cell labels or exclude a physically continuous route. Refinement uses the selected first TCP rotation as its fixed free-orientation chart centre; its angular rates come from the selected swing/roll splines, not authored angular rates. Tilt extraction uses atan2 of the axis components to avoid acos amplification of roundoff near zero swing.

Pinned native analytic starts now carry the nearest actual orientation-cell coordinates for reduced tasks rather than unconditional zero indices. Their joint configuration remains exact and all joint-jump bounds remain unchanged. Numeric fallback retains its non-lattice orientation metadata. An independent free-spin regression shifts authored roll by pi and verifies the pinned cell is roll 2 of four and its continuation remains connected.

MotionKit compiler-only validation passes; C4 passes 1,150,556 assertions (`process-path-free-chart-spin-c4.log`). Coverage includes antipodal authored full-free orientations through refinement and final native/task-space validation, equal physical curves after changing unconstrained authored rotations, independence from supplied authored angular rates, and XYZ/XYZ+C/XYZ+C+A travel with an unreachable authored rotation while retaining seeded rotary joints. The initial antipodal regression failed before selection because of incorrect pinned cell labels; its failed log is retained separately (`process-path-free-chart-c4.log`). Later focused logs correspond to the subsequent fixes and final source.

This removes artificial antipodes caused by authored orientation and establishes regular underactuated Cartesian free travel using its reachable seeded orientation. It does not prove every Cartesian rotary alternative is sampled, or replace segmentation when the selected physical orientation itself crosses the refinement chart's pole. Those transitions, remaining defaults/preferences, joined approaches, weld search migration and final phase gates remain outstanding.

### PP6 standalone six-axis defaults and request preferences

`ProgramCompiler` now defaults standalone six-axis `ManipulatorKinematics` groups without external axes or a moving work frame to `StructuredJointPathPlanner`. Supported model families use analytic candidates; unsupported geometry retains the planner's explicitly diagnosed numeric candidate fallback. External groups still require process positioning rules, and other joint counts remain pending migration.

The structured planner can bind a manipulator preference source. Each request snapshots its current posture, explicit orientation and authored-target orientation preference. State costs add squared joint displacement and squared FK orientation error to any supplied process cost, including lazy retries and retreat costs. These costs choose among feasible lattice candidates; they do not add hard orientation constraints or guarantee an exact continuously optimized preference. Invalid posture dimensions and nonfinite joints are rejected. Worker rebinding reads the forked solver's preferences and evaluates FK through its planning group, avoiding a closure over the caller's mutable solver.

MotionKit compiler-only passes. C4 passes 1,150,565 assertions (`process-path-adapter-defaults-c4-final.log` in external scratch), including default UR compilation without numeric pose IK, worker compilation, mutable preference snapshots, worker posture independence and invalid preference diagnostics. Focused external posture (3 assertions) and tool freedom (340 assertions) also pass (`process-path-adapter-defaults-posture.log` and `process-path-adapter-defaults-freedom.log`). Those two focus runs precede only the additional snapshot-validation tests; production source is identical. This is focused validation, not a full phase gate. Remaining defaults, joined approach/retreat geometry, physical chart transitions, weld/toolpath migration and all final benchmark gates remain outstanding.

### PP6/PP8 contact policy for joined process geometry

`StructuredJointPathPlanner` now accepts a pure worker-safe TCP pose contact policy in the task frame. It overrides the constant contact flag per actual configuration for selected samples, joint-edge sweeps, refined curves, generated entry/exit checks and the final timed trajectory. Worker rebinding evaluates the policy using its own planning group. `ArmClearance.sweep()` evaluates an optional configuration policy at every interior sample; `TrajectoryClearance` forwards it through its sampled sweeps. This allows one future joined weld path to enforce air margins outside its seam contact zone while preserving contact margins near the work, without process imports in MotionKit.

MotionKit compiler-only passes. C4 passes 1,150,574 assertions (`process-path-contact-policy-c4-final.log` in external scratch). Physical hull regressions distinguish air/contact margins, accept a mixed-contact route and refinement, reject a contact configuration designated as air, check swept interiors, and cover final timed motion and worker rebinding. The first fixture used an insufficient contact-zone width for its hull dimensions and failed; that log is retained separately (`process-path-contact-policy-c4.log`). The corrected fixture passes. The check remains sampled, not a certified continuous collision bound.

This is a prerequisite for joined weld geometry, not its production migration: WeldPathPlanner still has its legacy search and compile-and-verify loops. Joined approaches/retreats, closed-run global starts, branch/chart transitions and weld performance/quality gates remain outstanding. No full phase gate or production speedup is claimed here.

### PP4/PP6 refinement sections on one selected route

Inspection of compiler lowering confirms that sharp-corner timing sections currently select separate ladder routes. Global weld choice must instead span these stops, with one-sided derivatives supplied separately for timing. `AnalyticPathRefiner.refineSection()` now refines any range bounded by selected route knots, seeds it from that range's selected configuration, and retains the same global roll/external redundancy splines. Task coordinates remain global. The existing full-path method still requires the complete range and preserves pinned-start checks; section tasks supply their own endpoint derivatives.

MotionKit compiler-only passes. C4 passes 1,150,853 assertions (`process-path-refinement-sections-c4-final.log` in external scratch). Independent sections reproduce the global geometry/rates and share their physical knot. A stop-and-reverse task verifies equal corner configurations with arrival +0.75 and departure -0.75 rad/m, without a refinement task-velocity discontinuity error. A section whose endpoint is not a selected knot is rejected.

Compiler orchestration still needs to search one whole FollowPath and retain these section curves before timing; this API alone does not change production section selection. Joined weld approaches/retreats, geometric branch/chart transitions and PP8 search deletion remain incomplete. No full phase gate or authored speedup is claimed.

### PP6 one structured selection across FollowPath timing stops

`StructuredJointPathPlanner.planSections()` now builds one candidate problem and one ladder across consecutive timing sections. It validates shared frames/hard endpoint tasks and requires every stop as a sampled knot. One refiner shares roll/external splines across the complete route, returning independent local curves with one-sided derivatives. Lazy sample/edge/refined collision retries retain global sample indices, and entry/retreat costs/checks use the entire route's endpoints.

For structured planners, `ProgramCompiler` now selects/refines all sharp-corner sections of a FollowPath once before timing its first section. It retains the resulting curves while delivering each timed section through the existing worker lookahead, then releases the cache. Generated entry checks use the selected global start; safe-retreat checks use the final endpoint. Timing stops, event section ownership and whole-operation distance offsets retain their prior behavior. This intentionally moves whole-operation geometric work before its first section can be delivered. Affine Axis planning has no discrete choices and retains its existing section lowering.

The initial integration regression caught global-prefix subtraction changing a local distance by one ulp. After checking that the returned grid differs only within 1e-12, compiler caching now restores its original local sample grid; lowerPath's strict planner/timing alignment check remains unchanged. That failed log is retained separately (`process-path-whole-sections-c4.log`).

MotionKit compiler-only passes. Final C4 passes 1,150,875 assertions (`process-path-whole-sections-c4-events.log` in external scratch). Physical mixed-contact sections retain shared joints and locally timed coordinates; missing stop knots are rejected. A two-leg corner compiles to two stopped plans while its state costs receive one global nine-sample ladder. Distance events at the corner and final endpoint belong to the outgoing/final section, and worker compilation uses the same global selection. Tool freedom (340 assertions) and plan check (3,292 assertions) pass (`process-path-whole-sections-freedom.log` and `process-path-whole-sections-plancheck.log`), before only the added frame validation and event/worker regressions.

This completes global section orchestration for structured FollowPath, not all PP6 or PP8: joined approach/retreat operations, remaining group defaults, geometric branch/chart segmentation, WeldPathPlanner search deletion and authored performance/quality gates remain outstanding. No full phase gate or production benchmark is claimed.

### PP9 authored surface acceptance after global section selection

Both WallFinishing backends pass against compiled source at clean production revision f46dd49d3. Compiler-only builds of the standard RobotKit tests and the separate MuJoCo project pass; existing native outputs were used without rebuilding them.

| Backend | Planning seconds (three patches) | Cycle seconds | Numeric pose IK | Coverage | Maximum tracking error |
|---|---|---|---|---|---|
| Default | 0.823407 / 0.964375 / 0.924055 | 86.119952 / 85.144768 / 85.145687 | 0 / 0 / 0 | 0.9959946595 | 8.7595e-16 m |
| MuJoCo | 0.832309 / 0.964837 / 0.985229 | 86.120070 / 85.144929 / 85.145073 | 0 / 0 / 0 | 0.9959946595 | 5.3762e-8 m |

The default-backend mission passes 71 assertions, retaining exact cycle/quality records from the preceding bounded-construction migration and zero exclusion coverage. Planning remains near the PP0 0.91–1.01 s range. Its profile now covers complete 306/308-sample raster routes rather than separately selected corner sections. Records: external scratch `process-path-whole-sections-surface/results.json` and mission log.

The separate MuJoCo runner passes 64 wall-finishing assertions, plus its preceding simulation pose-reset checks, with zero exclusion coverage and RMS tracking error 4.6417e-8 m. Its direct-run log and extracted records are `process-path-whole-sections-surface-mujoco.log` and `process-path-whole-sections-surface-mujoco-results.json`. This closes the previously missing focused MuJoCo Surface gate, not the full PP9 phase gate.

The benchmark harness now includes `wall-finishing-mujoco`, using the separate project's module, standard test cwd and the MuJoCo native workspace libraries ahead of standard backend libraries. The new harness case was executed successfully: 64 assertions, planning 0.824284 / 0.945753 / 0.985022 s and identical cycle/quality records, retained in `process-path-whole-sections-surface-mujoco-harness/results.json`. That collection records f46dd49d3 plus the then-uncommitted harness patch; the compiled mission source is unchanged from the clean direct run.

Weld search migration, toolpath migration, joined approaches/retreats, remaining mission gates, full phase boundaries and the required weld speedups remain outstanding. No weld performance acceptance is inferred from these surface results.

### PP8 joined weld geometry problem builder

`WeldPathProblem` now builds one authored approach/seam/retreat geometric alternative without IK, collision queries, roll enumeration or retries. It retains seam offset/length separately from total air travel for later engagement/event scheduling, preserves existing WeldCorner style/weave construction, and derives task-velocity timing stops through the compiler's now-public `timingSections()` helper. Its global sample request retains every primitive boundary and stop, with configurable spacing. A copied set of seam segments provides the geometric contact-zone policy for actual TCP poses, including nearby approach and burnback lift.

The UR weld fixture now exercises the builder through one `StructuredJointPathPlanner.planSections()` selection/refinement over all three timing sections, using the physical torch/neck/table world and the problem's air/contact policy. It checks deposited length, approach/retreat extent, seam range, boundary joints, every refined TCP position and physical clearance. The joined problem uses zero numeric pose IK queries. This test pins an analytically reachable approach configuration; selection of a free entry from the measured robot state remains production migration work.

ProcessKit compiler-only passes. Focused planning validation passes welder-process (56), weld-planning (269) and rate-schedule (20) assertions (`process-path-weld-problem-planning-clearance.log` in external scratch). The earlier builder check without the physical world also passed and is retained separately. No timing, process engagement/deposition or authored weld speedup is established by this geometric fixture.

WeldPathPlanner and WeldingPlanRunner have not yet switched to the problem builder: their old search/compile-and-verify path remains pending deletion in the production migration. Closed-run global entry positions, reversed alternatives, corner alternatives, external positioning rules, retention of selected geometry for one execution compile and engagement boundaries still need integration. PP8 and the full objective remain incomplete.

### PP8 reversed travel and explicit corner geometry alternatives

Reversed travel is now a domain operation, `WeldPlan.reversed()`, moved out of WeldPathPlanner without retaining a duplicate implementation. The existing planner calls it, preserving its established push/work-angle behavior. `WeldPathProblem.reversed()` creates the opposite complete geometric problem and remaps each corner style to the same physical join in reversed seam order. It snapshots the caller's styles and wrist limits. `withCornerStyles()` builds an explicit geometric alternative without IK, entry enumeration or candidate compilation. These methods do not enumerate a restricted preset set: callers can supply independent styles at every join.

ProcessKit compiler-only passes. Focused planning validation passes welder-process (56), weld-planning (322) and rate-schedule (20) assertions (`process-path-weld-alternatives-planning.log` in external scratch). New coverage checks opposite seam order, deposited length, immutable authored order, caller style mutation, physical corner-style mapping, double reversal restoring orientations/material frames, and distinct corner geometry with unchanged length. Existing reverse-travel push-angle and the joined analytic/physical-clearance fixture still pass.

This establishes geometry alternatives, not global alternative selection or production migration. Free entry from measured state, closed-run entry position choice, external positioning rules, selected-curve execution reuse, engagement scheduling and deletion of the legacy weld search remain outstanding. Weld performance gates and full phase completion remain unproven.

### PP2/PP3 bounded FFI packets for disconnected ladder components

A new free-entry joined-weld regression exposed the FFI's 256 MiB input limit: every `mk_lattice_candidate` reserves 64 joint slots, so a six-axis periodic-wrap ladder can exceed the packet even though the shared native DP supports its state count. `StructuredLadder` now partitions only at proven graph disconnections: a gap in any joint's values over all retained layers greater than that joint's jump bound. It searches all resulting components and compares their complete routes, preserving all candidates, costs, blocked-edge indices and native final/predecessor tie ordering. Recursive partitioning handles large subcomponents. A configurable packet budget can lower allocation size but cannot exceed the FFI safety limit. An oversized connected component is diagnosed explicitly; native streaming/compact candidate transport remains necessary for that case.

MotionKit compiler-only passes, and C4 passes 1,150,894 assertions (`process-path-component-packets-c4.log` in external scratch). Forced small packets match the unpartitioned optimal cost and physical route, including a globally indexed blocked edge and its alternative route. A component that still exceeds the budget is rejected without pruning states. Native source/ABI was unchanged; no native rebuild was made.

The experimental free-entry builder API and regression are still uncommitted and their runtime is still active at the time of this record (HashLink PID 3281053, parent exec session 9925, log `process-path-weld-free-entry-planning-partition.log`). They are not a passing gate. The earlier direct run failed on the packet limit (`process-path-weld-free-entry-planning.log`). The current run has passed that guard but is slow. A two-second perf observation found about 89% of sampled CPU cycles in HashLink `gc_flush_mark`; raw data/report are `process-path-weld-free-entry.perf.data` and `process-path-weld-free-entry-perf-report.txt`. This is diagnostic evidence of allocation/GC overhead, not a benchmark acceptance or evidence that the runtime is terminal. Poll the same live process/session before continuing; do not restart it on observation silence.

Production weld migration, connected native candidate streaming, free-entry acceptance and all required weld speed/quality gates remain incomplete.

### PP2/PP8 allocation reduction and measured-state free weld entry

Component-gap detection now uses a typed float comparator rather than `Reflect.compare` (which boxes each comparison as Dynamic). It compacts only the gap-discovery values: each jump-width integer bin retains its minimum/maximum, its span is verified against the jump bound, and unsafe/large-coordinate cases fall back to the exhaustive typed sort. A verified bin cannot contain a separating gap, so all graph components remain discoverable. Every candidate and cost still reaches search; there is no candidate cap or preference-based pruning.

MotionKit compiler-only passes; C4 passes 1,150,903 assertions (`process-path-component-bin-c4-final.log` in external scratch). Packet-vs-unsplit equivalence includes small drift across a zero bin boundary, global blocked-edge remapping, and coordinates outside integer-bin range requiring the exhaustive fallback. No native source/ABI changed.

`WeldPathProblem.select()` now delegates its complete geometry to the shared structured planner. Its default start is free from the measured configuration; cell external ranges/rules, motion weights, optional posture/orientation source, generated-entry checker and safe-retreat checker remain explicit inputs. Without a supplied preference source it softly prefers authored orientation. Timing and engagement remain outside this geometric selection API.

The original old-source free-entry runtime was explicitly ended with SIGTERM after more than twelve minutes and a perf observation showing dominant GC marking. Parent session 9925 returned actual HashLink exit -15; this is an interrupted diagnostic, not a pass or a proven reachability failure. Its log/data remain retained. The revised source was compiled only after that process was verified terminal, and a new run completed successfully (session 9187, HashLink PID 3325703, exit zero). There are no remaining owned runtime jobs from these checks.

ProcessKit compiler-only passes. Focused planning passes welder-process (56), weld-planning (331) and rate-schedule (20) assertions (`process-path-weld-free-entry-planning-bins.log`). The free UR fixture retains all 481,280 candidates over 94 samples, checks its actual generated entry trajectory against physical clearance, verifies that entry reaches the selected approach start, refines all three joined sections, and makes zero numeric pose IK queries. Measured planner phases are construction 4.977786 s, search/checks 15.634417 s and refinement 0.004292 s (one refinement attempt). The pinned counterpart retains 94 candidates and takes milliseconds.

This establishes free-entry geometric acceptance on the fixture, not production weld migration or acceptable long-weld speed: approximately 20.6 s for this short joined fixture is already too slow for the 2.6 m under-15 s target. Periodic-lift construction/transport/search still need substantial work. Production search deletion, engagement scheduling, retained-curve execution, closed-run global starts, external rules and authored weld speed/quality gates remain incomplete.

### PP2/PP3 candidate transport profile

`PROCESS_PATH_PROFILE=1` now emits `PROCESS_PATH_LADDER_PROFILE` per packet, separating record packing, state-cost evaluation and the native call. The benchmark harness retains these records. Native-call time includes generated FFI marshaling as well as native search; it is not a pure native DP measurement. The opt-in timing does not change candidate inclusion, graph edges or search costs.

ProcessKit compiler-only and its focused planning runtime pass (welder-process 56, weld-planning 331, rate-schedule 20 assertions), retained in external scratch `process-path-free-entry-detail-build.log` and `process-path-free-entry-detail.log`. The free-entry fixture still retains all 481,280 candidates across 94 samples, checks generated entry clearance, and uses zero numeric pose IK. Five packets report:

| Candidates | Candidate bytes | Packing seconds | State-cost seconds | Native-call seconds |
|---|---|---|---|---|
| 105,280 | 111,175,680 | 0.490334 | 0.141254 | 0.504493 |
| 120,320 | 127,057,920 | 4.117916 | 0.130792 | 0.431130 |
| 120,320 | 127,057,920 | 2.767935 | 0.150927 | 0.424311 |
| 120,320 | 127,057,920 | 2.627516 | 0.158072 | 0.432776 |
| 15,040 | 15,882,240 | 0.045152 | 0.013598 | 0.037764 |

Construction is 3.912805 s, search/checks 12.511691 s, refinement 0.004309 s, with one refinement attempt. These are diagnostic observations, not a controlled speedup comparison or long-weld acceptance. Approximately ten seconds of packing makes candidate transport the next optimization target.

Inspection of the pinned Haxeon emitter shows that a 1,056-byte numeric candidate constructor explicitly zeros every byte and reserves 132 pointer-root slots on this 64-bit host. Array marshaling copies each record and inspects its root slots. Raw byte casts cannot safely bypass this: the runtime's `structGetRoots` rejects storage without managed roots. No emitter, runtime or submodule pin was changed. Compact primitive-array transport with native views should preserve all candidates while avoiding per-candidate record/root allocation; connected native streaming remains necessary for very long paths. Neither is implemented by this profile change.

MotionKit compiler-only passes, and the focused C4 runtime passes 1,150,903 assertions (`process-path-ladder-detail-c4-build.log` and `process-path-ladder-detail-c4-runtime.log`). This verifies existing route/cost equivalence and blocked-edge/component behavior after separating cost evaluation from record packing. No native ABI changed or native rebuild was required. PP2/PP3 performance acceptance, production weld migration and full phase gates remain outstanding.

### PP3 compact native candidate views

The exact structured DP now accepts candidate views whose joint and external-coordinate fields point into compact primitive arrays. Lattice keys, validation and joint hashing share the existing algorithms. Coarse/corridor search materializes owning records only for its selected cells and centres, while its complete source can remain compact. Existing full-record inputs retain their complete records unchanged. No public ABI or Haxe transport has changed yet.

The native runtime and focused structured-ladder test target build successfully. The focused `motionkit_structured_ladder` CTest passes. Across 100 deterministic randomized four-joint problems, compact and full-record inputs produce identical exact routes, costs, failed samples and tested-edge counts. Compact coarse search agrees with the complete reference in the tested full-corridor configuration, including blocked-edge remapping. These tests establish the view abstraction, not the long-track performance target or a production packing speedup. Compact FFI input, Haxe packing migration and connected streaming remain outstanding.

### PP2/PP3 compact FFI transport and free-entry measurement

`mk_search_ladder_compact_filtered` now accepts candidate-major primitive joint and coordinate arrays with exact length validation. Each coordinate row contains external cells followed by roll, tilt, azimuth and branch. It shares validation, costs, blocked transitions, diagnostics and Descartes/structured/coarse dispatch with the full-record API. Native search views these arrays directly; wrap/singularity metadata remains in the caller's original candidates. Haxe `StructuredLadder` now uses this API without constructing a managed full record for each candidate. Packet budgeting uses joint/coordinate/cost bytes, with the existing exact disconnected-component fallback retained.

Native runtime and structured-ladder test target build successfully; focused CTest passes. Public compact/full API comparisons cover 100 deterministic randomized problems, identical selected indices, costs, failure diagnostics and backend, blocked edges with direct/coarse dispatch, and malformed joint-array length rejection. Generated bindings pass the portable ABI audit across Linux, Windows, x86-64 macOS and ARM64 macOS (`process-path-compact-hxi.log`). MotionKit compiler-only and focused C4 pass 1,150,903 assertions (`process-path-compact-c4-build.log`, `process-path-compact-c4-runtime.log`). Forced component packet tests now use compact per-candidate sizing, preserving their actual partitioning/oversized-connected coverage.

ProcessKit compiler-only and focused planning runtime pass welder-process 56, weld-planning 331 and rate-schedule 20 assertions (`process-path-compact-process-build.log`, `process-path-compact-process-runtime.log`). The same free UR fixture retains all 481,280 candidates over 94 samples in a single 34,652,160-byte packet (including costs), instead of five full-record packets. Packing is 0.094553 s, preference-cost evaluation 0.589345 s and native call including marshaling 1.090168 s. Planner construction is 3.798700 s, search/checks 1.780278 s and refinement 0.004168 s, one attempt: approximately 5.58 s total measured phases, compared with 16.43 s in the preceding profile. Native call timing is not pure DP time. This is a single diagnostic fixture observation, not a controlled production speedup gate.

Actual generated-entry clearance, all three joined sections and zero numeric pose IK remain verified. Construction now dominates this fixture. Connected streaming/compact candidate generation, production weld migration, engagement integration, full phase gates and the named long-weld/whole-weldment performance targets remain incomplete.

### PP2 compact native sampling output

UR, OPW and Cartesian samplers now expose compact output arrays directly from the existing cell/orientation/branch/lift enumeration. Joint and wrap rows use the actual joint count; coordinate rows contain external cells followed by roll, tilt, azimuth, branch and singular bits. The existing full-record API remains available to native callers. Compact sampling avoids a temporary full candidate array and keeps deterministic order and all metadata. Haxe serial/Cartesian samplers decode these arrays into their existing `LatticeCandidate` objects. Array lengths are checked before allocation, with an explicit streaming-required diagnostic for a layer above the FFI limit.

Native runtime and candidate-sampling test target build successfully, and focused `motionkit_candidate_sampling` CTest passes. Compact/full output comparisons verify every joint, wrap, lattice coordinate, branch and singularity bit for both serial families under fixed/free-spin/cone freedoms and base/shared external transforms, and Cartesian three/four/five-axis families. Invalid compact joint/coordinate lengths are rejected. The generated portable binding audit passes all four targets (`process-path-compact-sampling-hxi.log`). MotionKit compiler-only and C4 pass 1,150,903 assertions (`process-path-compact-sampling-c4-build.log`, `process-path-compact-sampling-c4-runtime.log`).

ProcessKit compiler-only and focused planning runtime pass welder-process 56, weld-planning 331 and rate-schedule 20 assertions (`process-path-compact-sampling-process-build.log`, `process-path-compact-sampling-process-runtime.log`). The same free UR fixture retains 481,280 candidates across 94 samples: construction 0.384632 s, search/checks 1.675969 s and refinement 0.005339 s, one attempt, approximately 2.07 s total measured phases. The immediately preceding compact-search profile measured construction 3.798700 s and approximately 5.58 s total. Current packing is 0.081336 s, preference costs 0.540551 s and native call including marshaling 1.048735 s. Physical generated entry and all three refined joined sections remain checked, with zero numeric pose IK. These single-fixture measurements establish a useful allocation reduction, not the production weldment or 2.6 m performance acceptance.

The native API still counts before generating, and Haxe still materializes the whole problem. Connected streaming and the named scaling gates remain pending. Production weld migration, engagement scheduling, closed-run global start selection, whole-weldment benchmarks and full phase gates remain outstanding.

### PP8 explicit joined-weld engagement boundaries

`WeldPathProblem` now retains approach, deposition, burnback lift and retreat as distinct stopped timing-section groups. Every section carries its engagement phase; corner sections within deposition retain the Weld phase. Global seam-end and burnback-end distances and the lift pose are explicit. Burnback uses the execution runner's lift distance/speed. Group boundaries are retained even when neighboring tangents and speed caps agree, so process stops are not inferred solely from geometric discontinuities. All groups still participate in one global ladder selection.

This also fixes a short-approach geometry mismatch: execution can lift beyond its requested retreat endpoint and return toward the work. The joined builder now preserves that reverse travel. When the retreat coincides with the lift it omits the zero-length final motion. Existing approach/seam/retreat geometry alternatives and physical contact policy remain intact.

ProcessKit compiler-only passes (`process-path-weld-phase-boundaries-build.log`), and focused planning runtime passes welder-process 56, weld-planning 350 and rate-schedule 20 assertions (`process-path-weld-phase-boundaries-runtime.log`). Coverage verifies phase order, burnback speed/distance, all engagement boundaries on the shared sample grid, coincident and shorter retreats, shared refined joints, physical clearance and generated free entry. The free fixture retains 481,280 candidates over 94 samples with zero numeric pose IK: construction 0.376106 s, search/checks 1.726473 s, refinement 0.005381 s. These are geometric acceptance checks; timed engagement/output integration is not established by them.

WeldingPlanRunner still uses its existing production path. Retaining selected section curves for one execution compilation, replacing the legacy weld search, closed-run global entry selection, engagement event integration and the authored performance gates remain outstanding.

### PP6/PP8 retained selected curves for execution timing

`SelectedJointPathPlanner` now adapts globally selected section curves to the existing compiler interface. It snapshots joint curves and authored task data, requires a pinned execution start, and rejects a changed frame, primitive geometry, grid, hard freedom or start instead of running a fallback selection. It verifies retained joints with execution FK and continuity bounds. Grid differences within 1e-12 are aligned to the compiler's exact distances without resampling joints/derivatives. Actual generated/timed trajectory checks delegate to a checking planner, including its pose-dependent contact policy. Worker rebinding retains private read-only snapshots and rebinds checking kinematics; callers receive copied curves.

A structural JSON signature covers the known Line/Arc/Weave primitives, alongside sampled hard-task and derivative comparisons. No serialization dependency or Haxeon change was introduced. The first compile attempts exposed unavailable `haxe.Serializer.run` and `Type.getClassName` in the pinned compiler; the final implementation uses supported JSON and explicit primitive kinds.

MotionKit compiler-only passes (`process-path-selected-curves-build.log`). Final focused C4 passes 1,150,975 assertions (`process-path-selected-curves-runtime.log`). Tests verify copied-return isolation, changed start/grid and free-start rejection, and main/worker compilation into stopped execution plans with the selected physical endpoints. A checking-planner state-cost counter stays zero, proving no candidate reselection during either compilation. The initial runtime assertion incorrectly required two compiler blocks; lookahead batches the two paths into one block. The corrected regression checks the two emitted plans and zero endpoint velocities, which directly establishes stopped-section behavior.

This supplies execution reuse infrastructure, not production weld migration. WeldingPlanRunner/WeldPathPlanner still need to retain the global selection, consume it with engagement outputs, compile once, remove the legacy search and pass authored weldment/long-track performance gates. Full phase gates remain outstanding.

### PP8 complete selected-weld engagement compilation

`WeldPathProgram` now constructs an engagement program from a joined problem and its retained section curves. It emits safe initial wire/arc states, voltage, the selected joint entry, and FollowPath operations for the approach, deposition, burnback and retreat. Arc establishment is awaited before the start dwell/deposition; crater dwell and wire-off precede burnback. Arc-off is an event at the completed burnback lift, including when no nonzero retreat remains. Section operation indices retain the mapping needed for execution progress. Construction does not time, solve or submit motion. Process phases and quantity/end rates are snapshotted.

`ProgramCompiler.withJointPathPlanner()` preserves configured limits, timing, per-joint continuity, couplings, controller period, assumptions, motor constraints and a forked plan check while installing the retained-curve adapter. `WeldPathProgram.compile()` invokes that compiler once, using the geometric contact policy for generated entry/final trajectory checks and scheduling deposition quantity against each final timed section. It does not compile again to build rate events.

ProcessKit compiler-only passes (`process-path-selected-weld-build.log`) and final focused planning runtime passes welder-process 56, weld-planning 452 and rate-schedule 20 assertions (`process-path-selected-weld-runtime.log`). The physical free UR fixture compiles all four retained sections, checks their exact selected endpoints and zero endpoint velocities, retains one ignition wait and both dwells, and verifies arc-off at the burnback endpoint. Integrating the emitted wire rates over their actual plan-clock intervals reproduces authored quantity per seam length within 1e-6. Selection and compilation use zero numeric pose IK. This is a checked compilation artifact, not a submitted mission or whole-weldment benchmark.

The initial test compile used the wrong package for StartTolerances; the corrected source builds and passes. WeldingPlanRunner/ManipulatorMotion still need production submission of this retained compilation and interruption/recovery integration. WeldPathPlanner's legacy search, closed-run global starts and production acceptance remain outstanding.

### PP8 runtime adoption of checked compilations

`CompiledProgram.takeBlocks()` now transfers ownership once; disposing the original artifact after transfer does not free runtime-owned plans. `ProgramPlanner.fromCompiled()` adopts complete aligned blocks, path progress metadata, barriers and notes without creating a worker or recompiling. It retains increasing unused plan IDs and exposes the next unused ID through the existing queue contract. The original worker-planning path remains available for ordinary programs.

`ManipulatorMotion.runCompiled()` validates idle readiness, joint count, unused IDs and a neutral speed override before adoption. It submits the checked plans through the same executor and start checks as normal motion. The existing plan clock and process events remain fixed; a running precompiled queue rejects a speed-scale change requiring retiming. Rejected overrides no longer change the motion's stored override before the queue accepts them.

MotionKit compiler-only passes (`process-path-compiled-runtime-build.log`). The new focused compiled-runtime group passes 32 assertions (`process-path-compiled-runtime.log`), covering actual simulated execution through an input wait/dwell, process on/off events, endpoint arrival, zero additional compilation metrics and no extra planning worker. Disposing the transferred artifact leaves queued motion valid; a second transfer and previously used plan IDs are refused. Existing worker-planner lookahead and manipulator motion checks pass in the same focused run. A normal worker-planned motion also succeeds immediately after the precompiled program, proving ID advancement and lifecycle continuity. The new regression is included in the full suite for the next phase boundary.

This is runtime submission infrastructure; WeldingPlanRunner still needs to submit the selected weld artifact and integrate its phase progress/recovery state. Legacy search removal, closed-run global starts and authored weld speed/quality gates remain incomplete. No full phase completion is claimed.

### PP8 selected-weld progress and barrier identity

Manipulator progress now exposes its active host barrier after a block's plans complete. Existing operation/distance/guarantee fields are unchanged. This distinguishes an input wait from a dwell instead of reporting only operation -1.

`WeldPathProgram.progress()` maps its section operation indices and adopted compilation metadata to explicit approach, ignition, pooling, deposition, crater fill, burnback, retreat and completion states. Deposition coordinates accumulate only Weld section lengths; approach/lift/retreat travel never advances authored seam distance. Ignition and pooling report zero, crater/burnback/retreat report full seam extent. An inactive cursor alone does not establish completion; the caller must supply confirmed execution completion. This provides the progress needed to classify faults and compute recovery backoff for a selected program with multiple section operations.

ProcessKit compiler-only passes (`process-path-weld-progress-build.log`), and focused planning runtime passes welder-process 56, weld-planning 463 and rate-schedule 20 assertions (`process-path-weld-progress-runtime.log`). The checked selected-weld compilation verifies ignition/pooling/crater barrier mapping and deposited versus air/lift progress, including inactive and confirmed-completion cursors. MotionKit compiler-only passes (`process-path-weld-progress-motion-build.log`), and compiled-motion runtime passes 33 assertions (`process-path-weld-progress-motion-runtime.log`), observing actual input-wait and dwell barriers in simulated execution while retaining ownership, clock and ordinary-worker behavior. No native ABI/source changed.

WeldingPlanRunner still needs to activate ProcessRun around a selected compilation and use this mapper for launch/fault/recovery handling. Legacy search deletion and closed-run/corner global alternatives remain unresolved, as do authored speed/quality and full phase gates.

### PP8 activation of an already prepared process program

`ProcessRun.activatePrepared(startDistance)` now activates a caller's checked program without constructing new geometry/events. Initial activation must start at zero; recovery activation must match the current interruption/backoff boundary within 1e-12. It shares readiness, paused-feed, device readiness and stopped/held recovery checks with `takeProgram()`. Rejected activation leaves the process state unchanged. The ordinary builder now uses the same activation path after successfully constructing its program. Prepared activation retains the existing interruption, recovery and completion lifecycle.

ProcessKit compiler-only passes (`process-path-prepared-activation-build.log`). Final focused runtime passes welder-process 66, weld-planning 463 and rate-schedule 20 assertions (`process-path-prepared-activation-runtime-final.log`). New coverage includes activation before preparation, incorrect initial distance, duplicate activation, recovery while motion is running, backoff mismatch, valid stopped recovery and safe completion. Existing program/re-strike checks continue to pass.

The first focused runtime exited with SIGSEGV before completing the welder checks (`process-path-prepared-activation-runtime.log`). A debugger reproduction located an enum comparison against the unstarted null process state in `availableStart()` (`process-path-prepared-activation-backtrace.log`). An explicit null guard now rejects the unstarted process before comparing enum values. The corrected source was rebuilt and the final run exited zero; the failed diagnostic is not a passing gate. No native/compiler changes were made.

The production WeldingPlanRunner launch path still needs to use prepared activation, retained submission and selected phase progress. Legacy weld search deletion, closed-run/corner global choices and authored performance/full phase gates remain outstanding.

### PP8 selected compilation through WeldingPlanRunner

`WeldingPlanRunner.runSelected(problem, curves)` now connects the staged global selection to real runner execution. It compiles the retained program once before device preparation, obtains the first unused runtime plan ID through the new idle-only `ManipulatorMotion.compilationPlanId()`, activates the prepared ProcessRun when ready, and submits the existing compilation through `runCompiled()`. Selected progress mapping drives seam travel/post-weld classification. Prepared artifacts are disposed on abort/preparation failure and released after transfer without double-freeing runtime-owned plans. Common preparation/recipe construction is shared with the existing entry point.

ProcessKit compiler-only passes (`process-path-selected-runner-build.log`). Focused planning runtime passes welder-process 66, weld-planning 467 and rate-schedule 20 assertions (`process-path-selected-runner-runtime.log`). The free UR fixture now executes through a SimulatedRobot and the actual WeldingPlanRunner preparation, ignition, deposition, burnback and completion lifecycle. Runtime-fired arc events drive the supplied electronic arc feedback. The runner completes, leaves the arc off, needs no restart and reports zero additional motion compilation/numeric pose IK at launch. Selected compilation retains the physical cell clearance checker. The test does not simulate deposited bead geometry or prove an authored mission speedup.

The staged API consumes caller-selected curves; its planningSeconds covers retained compilation/preparation, not the preceding caller selection. Default `run(requested)` still calls the legacy planner. Recovery still builds through the existing ProcessRun path and needs migration to a newly selected retained recovery problem. This intermediate API is not final compatibility or completion of PP8: default selection, recovery, legacy search deletion, closed-run/corner global choices and authored performance/quality gates remain outstanding.

### PP8 recovery geometry in original seam coordinates

WeldPathProblem.recovery(distance) now slices the authored pose path and builds its approach at the slice's actual start pose. It retains original seam extent and restart distance separately from remaining deposition length. This avoids regenerating corner turns or resetting weave phase from a shortened WeldPlan. Out-of-range and completed-seam restart positions are rejected.

ProcessKit compiler-only passes (`process-path-recovery-geometry-build.log`); focused runtime exits zero with welder 66, weld planning 477 and rate schedule 20 assertions (`process-path-recovery-geometry-runtime.log`). Added checks compare remaining path positions/orientations with the corresponding original coordinates. This is recovery geometry preparation, not runtime recovery migration: selected-curve matching still needs support for sliced primitives, engagement/rate scheduling must use the original-coordinate overlap, and WeldingPlanRunner must select and compile recovery from stopped state. Default planner replacement and the remaining PP8 acceptance gates remain outstanding.

### PP6/PP8 retained compilation of exact path slices

The exact primitive interval wrapper now lives in MotionKit as PoseSlice. ProcessPathSlice uses it to preserve source geometry and parameterization. SelectedJointPathPlanner recognizes slices recursively, comparing both interval boundaries and the known source primitive's structural geometry; unsupported source types remain rejected. Slice construction rejects nonfinite boundaries and derivative evaluation rejects out-of-range distances.

ProcessKit compiler-only passes (`process-path-slice-compile-build.log`). Focused runtime exits zero: welder 66, weld planning 478, rate schedule 20 (`process-path-slice-compile-runtime.log`). Added coverage globally selects a sliced recovery problem and compiles its retained sections with physical clearance checks, with zero numeric pose solves. This establishes recovery curve compilation, not recovery execution: restart engagement, original-coordinate rate overlap and runner submission are still pending, alongside default planner migration and all remaining phase acceptance requirements.

### PP8 retained recovery engagement and overlap scheduling

WeldPathProgram accepts an explicit original-seam interruption coordinate for recovery. It restrikes at WeldArcModel.MIN_WIRE_SPEED, omits the initial pooling dwell, retains crater/burnback/retreat, and schedules maintenance feed over the covered prefix before restoring timed deposition. Each Weld section receives its own remaining overlap extent; progress and completion report original seam coordinates. A sliced problem without explicit recovery engagement is rejected, as are invalid interruption coordinates.

ProcessKit compiler-only passes (`process-path-recovery-engagement-build.log`); final focused runtime exits zero with welder 66, weld planning 482 and rate schedule 20 (`process-path-recovery-engagement-runtime-final.log`). Tests inspect compiled barriers and native timed rate events, require restoration before the endpoint, and verify original-coordinate progress/completion. A test initially referenced a nonexistent durationNs property; the corrected comparison uses ExecutionPlan.durationSeconds. This proves recovery artifact engagement, not runner recovery submission or deposited-bead acceptance. WeldingPlanRunner integration, default planner replacement, global alternatives and remaining authored/full phase gates remain outstanding.

### PP8 selected-run recovery submission

WeldingPlanRunner now retains the selected WeldPathProblem and uses the retained pipeline for its recoveries. After the motion stops and the device clears, it reads ProcessRun.preparedStart(), slices the original authored seam, selects the remaining joined approach/deposition/burnback/retreat from measured stopped joint positions, compiles one recovery engagement artifact, activates the same ProcessRun at that backoff boundary, and submits via runCompiled(). Recovery selection/compilation are included in the runner's cumulative planning metrics. Old transferred compilation metadata is released when replaced; failure/abort/new runs clear selected state.

ProcessKit compiler-only passes (`process-path-runner-recovery-build.log`). Final focused runtime exits zero: welder 66, weld planning 487, rate schedule 20 (`process-path-runner-recovery-runtime-final.log`). The simulated selected runner now executes both an uninterrupted weld and a weld with one injected mid-deposition arc loss. Recovery completes, activates exactly BACKOFF before the interruption in original seam coordinates, leaves the arc off, and records zero worker planning/numeric pose solves. Feedback is electronic test feedback, not a deposited-bead mission. Generated entry and final timed motion receive compilation clearance checks; lazy generated-entry rejection during recovery selection still needs integration so another entry can be selected before compilation.

Default run() remains on WeldPathPlanner's legacy search; selected-run recovery does not complete PP8. Global closed-start/corner alternatives, legacy deletion, production reporting, authored performance/leg-size/collision/cycle acceptance and full phase gates remain outstanding.

### PP7/PP8 lazy generated-entry checks during recovery selection

ProgramCompiler.generateEntry() exposes the same stopped transition generator used by its FollowPath lowering, including drive limits, motor-space generation, coupling projection and stationary controller-period holds. It validates finite aligned joint configurations and returns a caller-owned trajectory. Selected-run recovery now generates and checks that actual transition in the ladder's entry callback, using the same pose-dependent contact policy and sampled physical clearance contract. A rejected entry can therefore select another route before the single retained execution compilation.

ProcessKit compiler-only passes (`process-path-recovery-entry-build.log`); final focused runtime exits zero: welder 66, weld planning 488, rate schedule 20 (`process-path-recovery-entry-runtime-final.log`). The sliced recovery fixture deliberately rejects its first generated entry and verifies another entry is checked before successful retained compilation. Uninterrupted and injected-arc-loss selected runner simulations still complete. This is focused recovery validation; default legacy planner replacement, global alternatives, authored acceptance and full phase gates remain outstanding.

### PP8 default runner selects and retains the joint path

WeldingPlanRunner.run() now builds the joined WeldPathProblem, performs global structured selection with lazy generated-entry clearance checks and current cell preferences, and compiles/submits through the retained pipeline. Initial planning metrics include selection and compilation. The runner's legacy ProcessRun.takeProgram()/worker-recompile launch and old single-FollowPath progress bookkeeping have been removed; recovery uses the same selection helper. Runtime no longer invokes WeldPathPlanner.plan(). Selected reports preserve checked sample count and end joints while explicitly marking continuous selection; MissionPlayer reports a globally selected joint path instead of inventing constant per-segment rolls.

Final ProcessKit and app compiler-only builds pass (`process-path-default-weld-build-final.log`, `process-path-default-weld-app-build-final.log`). Final focused ProcessKit runtime exits zero: welder 66, weld planning 489, rate schedule 20 (`process-path-default-weld-runtime-final.log`). The uninterrupted simulated weld now calls ordinary run() and verifies its selected report; explicit selected execution with injected arc loss still passes. During cleanup an assignment was removed from the wrong constructor; compilation caught it and the corrected final sources pass.

This is a production runner migration with temporary remaining geometry limitations, not final PP8 acceptance. It currently selects the authored start and AROUND corner geometry; global free closed-run start, reversed and corner alternatives remain to integrate. The standalone WeldPathPlanner and its legacy tests/CAD planning still exist and must be replaced/deleted. Unsupported model-family proof, authored weldment/track performance, leg-size/margin/collision/cycle gates and full phase/downstream suites remain unproven. No speedup or unchanged authored mission acceptance is claimed.

### PP8 authored track failure exposes frozen external axes

At clean revision 1bcbc7fa8, the authored track MuJoCo gate fails before arc-on: first approach layer has no reachable candidates. The sampler's omitted external ranges hold the rail at its seed. Actual terminal exit is 1; no run or quality records were produced (`process-path-default-track/results.json`, `track-weld.log`). Its sole ladder profile records 1,342 samples, 145,195 candidates, 12,196,380 packet bytes, packing 0.03782 s, preference 0.26854 s and native-call 0.00560 s. This failed selection does not prove any planning speed or quality gate.

Default runner selection now supplies every external joint's complete finite compiled planning range, sampled with spacing at most half its jump bound. No range is narrowed to a heuristic window and no candidate-count cap is introduced. Nonfinite external bounds require a diagnostic. ProcessKit and app compiler-only pass (`process-path-weld-external-ranges-build.log`, `process-path-weld-external-ranges-app-build.log`); focused ProcessKit runtime exits zero with 66/489/20 assertions (`process-path-weld-external-ranges-runtime.log`). Those runtime fixtures have no external joint and do not establish track correctness. The corrected authored track gate still must run, and its resulting lattice size/performance may require the outstanding streaming implementation. All remaining phase and acceptance requirements stay open.

### PP2 unsupported-family seed reuse after external holding

NumericBranchIk now eliminates exact duplicate solve seeds after applying held external coordinates. Neighbours that differed only in those coordinates previously caused identical numeric queries for each cell. Every distinct resulting configuration remains; the first original seed index is retained. JSON keys are only buckets: exact coordinate comparisons guard against key collisions, so no approximate seed pruning or candidate cap is introduced.

MotionKit compiler-only passes (`process-path-numeric-seed-reuse-build.log`); focused C4 runtime exits zero with 1,150,977 assertions (`process-path-numeric-seed-reuse-runtime.log`). The external-cell test supplies three neighbours collapsing to one held configuration, verifies exactly one numeric query and the first original branch identity. This reduces duplicate fallback work, not the unresolved RobotArm family proof or analytic performance gate.

The authored track gate at 1bf8fb1a6 was started separately before this edit (`process-path-external-track`). At this closeout its original runtime PID 3540931 and harness session 33952 remain live, with no run/quality records yet. Do not restart it on an observation timeout or report it as passing. It uses the preceding app module and therefore cannot measure this seed-reuse change. The next continuation must poll the same handle and inspect its actual terminal result before deciding the next benchmark action. Remaining migration and acceptance requirements stay open.

### PP8 compare authored and reversed geometric problems before timing

StructuredJointPathPlanner exposes the objective of its last successful complete ladder route, cleared at each new selection. WeldPathProblem.selectWithCost() returns that objective with the selected sections and problem; its existing select() delegates to it. Default WeldingPlanRunner selection now evaluates the authored geometry and its one reversed-travel alternative with the same measured start, lattice, preferences and generated-entry/clearance checks. It retains the cheaper feasible selection (authored direction wins exact ties), then compiles only that choice. If neither direction is feasible, both diagnostics are retained. Recovery keeps the initially selected travel direction and original seam coordinates.

ProcessKit compiler-only passes (`process-path-weld-direction-build.log`); focused runtime exits zero with welder 66, weld planning 490 and rate schedule 20 assertions (`process-path-weld-direction-runtime.log`). Added coverage selects both directions against the physical fixture and verifies finite shared-ladder objectives. Existing default-run and injected recovery execution tests pass. This does not add global closed-start or per-corner geometry choices, replace the standalone legacy planner, or satisfy authored speed/quality and full phase gates.

The preceding authored track process (PID 3540931, session 33952, module at 1bf8fb1a6) remains live after re-polling; no result or quality records exist yet. Continue observing that same handle rather than restarting on timeout. It predates numeric-seed reuse and reversed selection, so its eventual results apply to that earlier revision.

### PP2 candidate-construction progress and obsolete track closeout

With PROCESS_PATH_PROFILE=1, CandidateProblem now emits its family/unsupported diagnostic before sampling and progress after completed layers at one-second intervals or completion. Records include completed/total samples, retained candidates, numeric-query count and elapsed construction time. The benchmark harness retains both new record types; required run/quality records remain mandatory. Without the opt-in flag there is no new output.

MotionKit compiler-only passes (`process-path-build-progress-build.log`); profiled focused C4 exits zero with 1,150,977 assertions (`process-path-build-progress-runtime.log`). Its log contains 79 start and 79 progress records, parsed successfully, including the numeric-fallback fixture's five completed samples, 37 candidates and 91 numeric queries. Harness Python syntax validation passes; its generated validation cache was removed.

The earlier track run at 1bf8fb1a6 was still live after nearly eight minutes with no selection/run/quality records. Its unsupported-family neighbour/cell sampling predates the tested exact-seed deduplication and the new construction diagnostics. After confirming PID 3540931's exact app-module command, it was deliberately terminated as an obsolete diagnostic run, not restarted on an observation timeout. Harness session 33952 is now terminal: runtime exit -15, harness exit 1, zero records and missing run/quality (`process-path-external-track/results.json`). Debugger attachment had failed with a ptrace rejection, so no live stack trace was obtained. This is an incomplete authored gate, not performance or quality acceptance. No owned benchmark/compiler/runtime job remains live at this closeout. Rebuild the current app before the next authored diagnostic so the seed reuse and progress changes are actually included. All unresolved original requirements remain open.

### PP2 explicit orientation lattice for numeric fallback candidates

The current authored diagnostic at 85a656751 identifies numeric-fallback for TrackWelder: its RobotArm wrist lines do not intersect for OPW and j4 violates UR's parallel-axis pattern. Construction completed only four of 1,342 samples in 49.911 s, retaining 17,853 candidates after 97,650 numeric queries. Layer totals grew from 466 at sample two to 3,097 at three and 17,853 at four. Reduced numeric solves from every neighbour were producing additional arbitrary free-spin states instead of sampling the declared orientation lattice. These are actual construction records, not projected total runtime or acceptance results.

CandidateProblem's fallback now samples OrientationLattice cells, solves each cell with Fixed orientation, and preserves its roll/tilt/azimuth coordinates exactly as the analytic samplers do. Distinct numeric seeds and solutions are retained; there is no count cap or approximate pruning. Pinned starts remain exact and use the nearest authored orientation-cell coordinates. This corrects the reduced-task candidate model; it does not establish a supported analytic RobotArm family or guarantee finite solution count for genuinely redundant unsupported groups.

Final MotionKit compiler-only passes (`process-path-fallback-lattice-build-final.log`); focused C4 runtime exits zero with 1,151,083 assertions (`process-path-fallback-lattice-runtime-final.log`). Added skew-wrist reduced-task coverage verifies nonempty states, explicit roll indices and FK orientation agreement with each declared cell. Existing numeric continuation, held-axis, analytic and compiler checks pass.

After collecting the growth evidence, the obsolete diagnostic PID 3567932 was deliberately stopped with SIGTERM following exact command verification. Harness session 64574 is terminal: runtime -15, harness 1, four diagnostic records, missing run/quality, wall 208.702 s (`process-path-track-current-diagnostic/results.json`). No deposited-weld quality or planning-speed gate passed. No owned jobs remain live. The current app still needs rebuilding for this lattice change before another authored gate; remaining global geometry choices, standalone legacy removal, all authored acceptance/full phase gates and the original PP1 proof stay unresolved.

### PP1/PP8 corrected authored lattice still misses track planning gate

The current app was rebuilt successfully at 48a08f3a5 (`process-path-finite-track-app-build.log`) and the track MuJoCo diagnostic used that module. It reports the actual unsupported-family reasons: OPW wrist lines arm/j4–j6 do not intersect, and UR j4 violates the parallel-axis pattern. Explicit orientation sampling retained 201 states at layer one (3,472 numeric queries, 1.82149 s) and 661 cumulative states at layer two (56,544 queries, 29.19087 s). Thus construction alone has conclusively exceeded the under-15-second planning requirement after only two of 1,342 layers. Finite orientation cells correct the candidate model but do not make multi-seed numeric fallback meet the authored performance requirement; no final total is extrapolated.

After the measured construction gate failure, the exact command of PID 3587281 was verified and that diagnostic was deliberately terminated. Harness session 38744 is terminal: runtime -15, harness 1, three diagnostic records, missing run/quality (`process-path-finite-track/results.json`). This establishes a planning-time failure, not deposited leg, clearance, cycle or complete execution results. No owned jobs remain live.

The user has been asked which RobotArm model to target: preserve its 35 mm offset wrist and add a suitable solver, or change it to the documented spherical wrist. No geometry change is authorized by an unanswered preference request; retain the model meanwhile. The original goal remains active: supported authored-family proof and track performance still need implementation, alongside global closed-start/corner choices, standalone legacy deletion, other runner migration and all remaining full phase/acceptance gates. This evidence does not justify a smaller completion target or fallback-only acceptance.

### PP0a remove the superseded offset-wrist solver work

Per Revision 2026-10-06 and the user's resolved geometry decision, removed the
entire offset-wrist implementation: `OffsetWristGeometry`/`OffsetWristProbe`
(forward extraction, inverse slices, heuristic scalar roots and probe caching),
`offset_wrist_polynomial.h` (coefficients and scalar resultants), both research
scripts (`offset-wrist-polynomial.py`, `offset-wrist-coefficients.cpp`, including
polynomial elimination, projective charts, certificates and interval machinery),
and `OFFSET_WRIST_INVERSE.md`. Removed the offset fixtures from KinematicsTests
and the authored offset selector/checks from ProjectSourceTests. Existing OPW
fixtures and `arm-analytic` checks remain to validate the redesigned spherical arm.
Superseded research progress entries were removed; old external experiment logs
are historical evidence only and are not retained implementation or a planned backend.

Validation at removal: source-reference search finds no remaining offset prototype,
selector or diagnostic references outside this historical removal list/revision.
`git diff --check` passes. No runtime/phase gate is claimed: geometry, size classes,
configuration labels and every RobotArm user re-baseline still need PP0a work.
The first PP0a commit removes these artifacts; subsequent work follows PP0a then
PP1a's EAIK parity/speed/Emscripten decision before the revised downstream plan.

### PP0a spherical wrist clevis

Added registered `ArmWristFork`: its pitch input references the rotor face at half
the j5 module length while its hand output lies on the wrist-centre axis. The
physical clevis spans the pitch housing and supports j6 without inheriting the
old 35 mm lateral displacement. RobotArm replaces its hand tube with this clevis;
existing servo modules, gearboxes, drivers and flange remain the source parts.
Updated the straight-pose x expectation from 35 mm to zero. This increment retains
the existing straight-up zero pose and dimensions; PP0a's industrial zero,
size classes, labels and user re-baselines are not yet implemented.

App compiler-only exits zero (`process-path-spherical-clevis-build.log`). Actual
`PROJECT_SOURCE_ONLY=arm-analytic` runtime exits zero after generating and decoding
the authored 38-component arm; OPW extracts the compiled model and passes 100
analytic round trips (`process-path-spherical-clevis-runtime.log`). This is the
previously unmet authored OPW proof, not all eight labelled branch coverage,
mechanical interference/BOM checks for all sizes, re-baselines or a full phase gate.
Full suites remain required at PP0a close-out before the EAIK spike.

### PP0a assumed industrial classes and horizontal forearm zero

RobotArm now accepts `IndustrialArmClass` (Reach700/Reach900/Reach1300, default
Reach900). `IndustrialArmReference` declares assumed source-link dimensions and
assumed industrial angular limits, without supplying hand-written OPW parameters.
The default class preserves the existing link lengths/reach needs. The elbow
connector establishes upper-arm-vertical/forearm-horizontal (-Y) zero. All joints
retain right-hand rotation about their declared physical axes (j2/j5 +X, j3 -X).
The shifted elbow starting coordinate preserves the former physical ready pose.
Fixtures have not been moved without measured reach evidence.

App compiler-only and actual authored arm-analytic runtime exit zero; 100 OPW
round trips still pass with the changed zero/limits
(`process-path-industrial-zero-build.log`, `process-path-industrial-zero-runtime.log`).
The example compiler and focused geometry runtime also exit zero: all three classes
pass structural diagnostics, vertical upper arm/horizontal forearm, common wrist-axis
intersection and six compiled actuator checks; default zero/ready FK and drive/mass
checks pass (`process-path-industrial-classes-build-compiled.log`,
`process-path-industrial-classes-runtime-final.log`). The first test build had a
nullable actuator field compiler error; an initial runtime then read pre-export
actuators. Both were corrected before the final passing run, not counted as green.

This does not establish all-eight labelled inverse branches, class joint-limit
interference/drive-load envelopes, every cell's reach, all-user re-baselines or a full
phase gate. Configuration labels/turns and mission pinning remain next within PP0a,
followed by its remaining geometry/mission/full-suite acceptance before PP1a.

### PP0a shared configuration labels and candidate pins

Added `SixAxisConfiguration`: generic shoulder front/back, elbow up/down, wrist
flip/no-flip and six physical turn counts using principal interval [-pi,pi).
OPW and UR native branch conventions are mapped explicitly in this shared class;
these are not claimed as vendor configuration codes. Geometric-only pins leave
turns free; pins with six turn counts select a physical lift. OPW/UR analytic
results now carry labels, external-group adapters preserve the arm labels, and
native serial sampler candidates derive them from their six internal coordinates.
Cartesian/numeric fallback candidates remain explicitly unlabelled.

`CandidateSamplingOptions.configuration` filters every candidate layer against
the pin and rejects unsupported backend pinning. Exact-start candidates retain
the selected label, and StructuredJointPathPlanner's start-option override preserves
the pin. Profile construction diagnostics include its readable label.

MotionKit compiler-only and final focused C4 runtime exit zero: 1,152,123 assertions
(`process-path-config-labels-build-complete.log`, `process-path-config-labels-runtime-final.log`).
New checks cover all eight OPW convention slots, physical turns at +/-pi and beyond
one revolution, geometric/exact-turn pin semantics, the different UR bit mapping,
labelled OPW lifts and actual native candidate layers retaining a chosen branch/lift.
The initial new-file build hit the pinned parser's `>=` token at a generic assignment;
spacing fixed it before successful builds. Existing Cartesian pinned-start fixtures
still pass, without inventing a six-axis label.

This implements IK/candidate labels and sampling pins, not yet authored program or
mission pin fields, full refined-path pin enforcement or all-eight labelled authored
RobotArm branch acceptance. Those remain PP0a work before class load/interference
checks, all-user re-baselines and the full phase suite. PP1a has not started.

### PP0a refinement configuration pins

CandidateProblem now retains its hard configuration constraint, and
AnalyticPathRefiner applies it to each analytic re-solve as well as the selected
geometric branch. This prevents proximity to a seed on another periodic lift
from overriding an authored physical-turn pin.

Compiler-only and focused C4 runtime passed (1,152,126 assertions):
`process-path-refinement-pin-build.log`, `process-path-refinement-pin-runtime.log`.
The regression starts refinement from a different legal wrist revolution with
a jump bound large enough to admit both lifts, and verifies the pinned lift wins.
This covers refinement re-solves; it does not establish continuous timed-curve
pin acceptance. Program/mission propagation and the remaining PP0a gates remain
open, and PP1a has not started.

### PP0a authored program and mission configuration pins

The shared SixAxisConfiguration type now lives in MotionKit core kinematics,
allowing MotionProgram.configuration without a dependency on the robot adapter
package. Programs snapshot their pin. ProgramCompiler binds a separate planner
for each pinned compilation, filters pose-target joint moves through labelled
IK, and rejects incompatible physical starting states and generated motion.
Worker compilers preserve the constraint with their own solver. Unpinned programs
remain unaffected by previous pinned compilations.

JointPathPlanner.withConfiguration preserves sampling/clearance policies;
structured planning combines compatible geometric/turn constraints, retained
selection validates its stored joint states, and axis-only planners reject pins.
Generated execution states are checked at controller ticks and polynomial
segment boundaries. This remains a sampled geometric contract, not a continuous
branch certificate.

Scene mission steps optionally carry configuration {shoulder, elbow, wrist,
turns}; the scene codec validates and round-trips it without importing MotionKit.
MissionPlayer passes it to pick/place programs, joint moves and each weld pass.
Weld selection, retained compilation and interruption recovery carry the same
pin. Rate scheduling preserves the pin when it reconstructs a program. The pin
covers the entire step/program, including entry and return; incompatible starts
and unsupported kinematics fail explicitly rather than silently ignoring it.

Final MotionKit, app and ProcessKit compiler-only passes succeeded
(`process-path-pins-final-{0,1,2}-build.log`). Focused C4 passed with 1,152,135
assertions (`process-path-pins-final-motion-runtime.log`), including pinned
Cartesian/pose-target/joint compilation, worker propagation, conflicting start
and turn rejection, retained curve validation and compiler reuse. ProjectKit
scene tests passed with 146 assertions (`process-path-mission-pins-codec-build-final.log`,
`process-path-mission-pins-codec-runtime.log`). The first codec-test compile needed
explicit nullable-field locals; the final build/run passed.

Focused ProcessKit planning runtime also exited zero: welder 66 assertions,
weld planning 490, rate scheduling 20 (`process-path-pins-final-process-runtime.log`).

All-size authored RobotArm branch acceptance, physical limit/load checks,
all-user re-baselines and the full PP0a phase gate remain open. Mission runtime
re-baselines have not been claimed by these compiler/codec checks. PP1a has not
started.

### PP0a all-size authored analytic branch acceptance

RobotArmAnalyticTests compiles each authored Reach700/900/1300 mechanism through
AssemblyPreview, the scene codec and AssemblySimulationBridge, then extracts OPW
parameters from that model. It supplies no hand-written OPW values and retains
production joint limits. For each class, 1,000 deterministic reachable joint
vectors check analytic FK against independent RobotKit model FK, verify every
returned IK branch's position/orientation and bounds, and require the original
physical joints to be among the solutions. Every returned solution carries the
expected OPW shoulder/elbow/wrist label and physical turn counts.

All three classes expose all eight labelled solutions at the same reachable
target within real limits. The fixed target sequence produced 253 such targets
for Reach700, 254 for Reach900 and 258 for Reach1300. Each class also pins each of
the eight branch/lift configurations in an actual native candidate ladder,
selects a complete route and checks that analytic refinement retains the pin.

Final compiler-only and focused runtime exited zero:
`process-path-arm-eight-build-final.log`, `process-path-arm-eight-runtime-final.log`.
The initial nested example package did not discover the entry module; the check
now lives in MachineKit's normal test source tree with a focused manifest
`machinekit/tests/haxeon.industrial-arm-analytic.json`. An initial direct preview
bridge lacked resolved scene mass data; round-tripping through SceneArtifact's
codec supplies the same material/inertia data as a generated project. These
setup failures precede the final green checks and are not acceptance evidence.

MachineKitSmoke registers this acceptance check for the full phase suite.
Physical interference at limits, all-class drive/load/BOM acceptance, all-user
mission re-baselines and the complete PP0a phase gate remain pending. PP1a has
not started; this focused run does not replace the phase gate.

### PP0a all-size physical acceptance and travel limits

RobotArmPhysicalTests now checks every size's BOM quantities, complete mass and
inertia rollup, six servo/gearbox drives, derived speed and peak torque caps, and
absolute mechanical limits after compilation. It builds the same saved scene and
clearance hulls as the app. Ready, industrial zero, every joint endpoint and
one-axis travel from ready (sample spacing <=0.05 rad) keep the existing welding
3 mm air margin. This samples those excursions, not every combination of joints;
actual planned routes still require their clearance checks.

The original assumed travel was physically unsafe. Exact CAD intersections
confirmed pedestal/forearm overlap at the shoulder upper stop, pedestal/tool
interference at the elbow lower stop, and a small-size wrist-body/j6 overlap.
A 5-degree clearance scan established the connected clear interval around ready.
Use class-specific assumed shoulder upper/elbow lower/wrist pitch limits:
Reach700 90/-35/+/-115 degrees; Reach900 125/-45/+/-120;
Reach1300 135/-55/+/-125. Other joint limits, geometry and drive recipes are retained.

Rotary gravity is not accounted for by DriveLoads' sliding-axis steady-force
helper, so this acceptance separately differentiates compiled link gravitational
potential to check continuous static holding torque. Across the clear samples,
shoulder demand is 24.07/33.01/57.60 Nm against 135.28 Nm continuous. All six
joints pass their continuous rating; these are static sampled loads, not dynamic
trajectory or thermal acceptance. Total authored masses are 44.16/44.65/45.83 kg,
with 29 aggregated BOM lines and no unaccounted mass/inertia.

Final focused physical compiler/runtime passed:
`process-path-arm-physical-build-final-limits.log`,
`process-path-arm-physical-runtime-final.log` (739/759/769 sampled poses).
Analytic acceptance was rebuilt and rerun after the limits changed:
`process-path-arm-analytic-build-final-limits.log`,
`process-path-arm-analytic-runtime-final-limits.log`; 1,000 targets per class,
all-eight simultaneous branch targets 338/269/261, and all 24 configuration pins
still pass. Initial probe logs intentionally exposed the unsafe old limits; an
initial test compile needed a typed actuator array before successful builds.
The physical acceptance is registered in MachineKitSmoke for the phase gate.

All-user re-baselines and the complete PP0a gate remain open; PP1a has not started.


### PP0a user posture port and stable retained-task orientation

Updated fixed, mobile and track welder authored ready poses and numeric preview
seeds to the industrial shoulder/elbow zero while preserving their physical
posture. Retained execution exposed a quaternion self-comparison error: acos of
a rounded unit quaternion dot product produced a nonzero angle above the strict
metadata tolerance. PoseMath now uses the relative quaternion atan2 angle, and
tool-axis comparison uses cross/dot atan2, preserving small real rotations.

Compiler-only app, MotionKit and ProcessKit builds passed. Focused tool freedom
passed 343 assertions (including rounded self-comparison and tiny rotation), C4
passed 1,152,135, and process planning passed 66 welder, 490 planning and 20 rate
schedule assertions. Handling completed all four steps with zero numeric IK
calls and a 23.42 s cycle. The fixed welder now executes its first three runs
with zero numeric IK calls, but its fourth run cannot select a complete route.
It is not an accepted complete re-baseline; bounded candidate construction and
physical reach/limits remain under investigation. All-user re-baselines and
the PP0a phase gate remain open; PP1a has not started.


### PP0a production weld routes, shared grids and coordinated rail re-baselines

Recentered the fixed welding table and workpiece 30 mm towards the industrial
arm. The previous far-side seam approached poses outside physical reach, even
with diagnostic joint limits widened. Native diagnostics were removed; physical
travel and clearance margins remain enforced.

Checked welds prefer a geometric air entry/retreat along the CAD seam's declared
open side (twice the recipe's approach distance), with direct geometry as the
fallback. Both travel directions still use the shared structured selection and
retained compilation. Missing open-side metadata cannot invent an air route.
Selection also checks final joints with the air margin. This fixes entry sweeps
through the upright between individually valid weld runs.

Cartesian gantry axes are solved by their analytic head, not enumerated as
serial-arm external axes. C/A reduced-task differential refinement now projects
onto the hard tool axis and accounts for physical uncommanded spin in angular
acceleration. Independent finite-difference poses with extra varying tool spin
recover all five joint polynomial derivatives. XYZ/XYZ+C and full-task
refinement keep their previous equations. PoseSampling owns the common spatial
and curvature grid density for selection and execution; a woven retained curve
now compiles on exactly the grid selected for it.

The track coordinated-path check explicitly supplies the rail's complete finite
range, retaining the station-holding default of the handling runner. Its elbow
assertion uses the industrial zero. All six station steps and the 2.6 m
coordinated path pass (0.126 mm error, 0.645 rad posture margin, 0.00412 rad maximum
joint step).

App, MotionKit and ProcessKit compiler-only builds pass. Focused C4 passes
1,152,175 assertions; ProcessKit passes 66 welder, 508 planning and 20 rate
schedule assertions. The fixed whole weldment completes all ten seams on both
backends in 103.5 s, with zero numeric IK calls and no clearance violation
(MuJoCo maximum seam error 0.031 mm). Its broader selector subsequently exposed
the woven grid mismatch; the corrected quality selector exits zero for woven
7 mm and three-pass 10 mm welds on both backends (6.998 mm and 9.999–10.002 mm
legs). A fresh complete selector run remains required at the phase boundary.
The arm-free gantry control exits zero: all ten seams, 178.1 s cycle, zero
numeric IK calls, no clearance violation, 0.125 mm maximum seam error.

Track/G17 exits zero: 2600 mm seam, 2.2 m rail travel, 0.628 rad posture margin,
0.00372 rad maximum joint step, 383.4 s cycle, 4.969 mm leg, no clearance violation
and 0.126 mm maximum seam error. Its planning is still 88.204 s for 1429 poses,
with zero numeric IK calls. This is functional acceptance, **not** the required
under-15-second planning result. Timing runs overlapped other checks and are not
isolated performance measurements.

Re-baseline reason: **industrial spherical-wrist RobotArm**. Accepted control,
quality and track logs live in external scratch with the
`process-path-industrial-baseline-*` prefix. Mobile users, a fresh complete fixed
welder selector, and the complete PP0a phase gate remain open. PP1a has not started.


### PP0a offline station planning and phase gate progress

MobileWeldStations now verifies seams and successive passes with execution's
shared structured selection, then compiles the retained timed curves with the
same clearance checks. It no longer invokes the legacy numeric roll search.
The offline API submits no device command. Its regression verifies complete
curves, zero numeric IK calls and the final air margin.

App and ProcessKit compiler-only builds pass. The updated full ProcessKit suite
passes, including 511 planning assertions. MotionKit's full suite passes
1,223,466 assertions, CadBridge 173 and Toolpath motion 3,034. MotionKit native
CTest passes 16/16. The standard RobotKit native runtime builds with virtual and
serial device backends enabled, and CTest passes 17/17. Disabled-device builds
exposed existing unsupported configuration defects; those are not counted as
passed. The initial MachineKit gate exposed unnamed wrist-fork bodies; the
crossbar and each cheek now have stable body tags, with the full gate rerunning.

The fresh complete fixed-welder selector passes both backends, recovery and
woven/multi-pass quality checks. Mobile driving, displaced-work frames and
joint-owner handoff pass both backends. Mobile weld mission generation now
completes, but execution fails at step 7 (goTo), 218.03 s, because navigation
passes the path end with reverse disabled. That mission is not an accepted
re-baseline. The prior interrupted legacy-generation run is not a pass either.
External accepted baseline records retain the reason **industrial
spherical-wrist RobotArm**. PP0a remains open; PP1a has not started.


### PP0a acceptance and mobile endpoint recovery

The complete MachineKit gate passes, including stable wrist-fork names,
1,000 compiled-model FK/IK targets per size, all eight configurations, and
all-size physical/BOM/drive checks. App, MotionKit, CadBridge, Toolpath motion,
ProcessKit and RobotKit compiler builds pass. Full runtime suites pass;
RobotKit world tests include 5,431 assertions. Native MotionKit CTest passes
16/16 and standard RobotKit runtime CTest passes 17/17.

The remaining mobile failure came from lateral error at the final navigation
segment: 65 mm beyond the end and 62 mm sideways, with a goal almost exactly
beside the body. A forward-only differential base now turns toward the endpoint
outside the final path corridor. Inside the corridor it still rejects backward
overshoot; bases without in-place rotation retain the rejection. Two turning
regressions and the existing straight-overshoot test pass. Failure reports
include the navigation truth pose, target, progress and commanded speed.

The complete mobile weld mission exits zero on both deterministic and MuJoCo
backends: two stations, all ten seams, 271.4 s cycles, 4.9–5.0 mm bead legs,
correct 40/180 mm extents and clear stow. Every accepted industrial re-baseline
is recorded externally with reason **industrial spherical-wrist RobotArm**.
PP0a is complete. PP1a is next. The 88.204 s track planning measurement remains
functional evidence only; the under-15-second planning target is still open.


### PP1a pinned C++ foundation and OPW fixture parity

Pinned EAIK at `3d973f6b7e7c87ca32928ec5b7eb5e50d956a7f5`, including
its IK-Geo submodule at `fea1d2e7e3fa4c5e3777c37b0af0e0612b3a13e9`.
Both BSD-3-Clause licenses and source scope are recorded in native
THIRD_PARTY.md. The opt-in `MK_BUILD_EAIK_SPIKE` enters only CPP/src,
uses MotionKit's existing Eigen and excludes Python/wheels/upstream tests.
Production backend selection is unchanged while acceptance is incomplete.

The native Release spike builds and its CTest passes: 1,000 fixed-seed reachable
targets for each published fixture, IRB2400/KR6/R2000/TX40. EAIK contains
7,384/7,564/6,708/8,000 valid OPW solutions respectively, with every joint
within 1e-9 rad after wrapping. Independent OPW/EAIK FK agrees within
1e-9 m and 1e-9 rad, and repeated all-solutions calls are deterministic.
EAIK explicitly marked least-squares alternatives are excluded from exact
solution comparisons; this does not discard any valid OPW solution.

Commands: `cmake -S motion/native -B build/pp1a-eaik -G Ninja
-DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON -DMK_BUILD_EAIK_SPIKE=ON`,
`cmake --build build/pp1a-eaik --target motionkit_eaik_spike --parallel 4`,
and `ctest --test-dir build/pp1a-eaik -R '^motionkit_eaik_spike$'
--output-on-failure`. Logs: external scratch `process-path-pp1a-eaik-*`.

These are fixture checks, not compiled RobotModel acceptance or speed results.
Compiled RobotArm/Cobot H/P extraction, singularity/search-case checks,
Emscripten compilation and the two 100,000-target uncontended timing runs remain
pending. No R ratio or backend-adoption outcome is claimed. PP1a remains open.


### PP1a compiled-model acceptance and backend decision

[EAIK_SPIKE_RESULTS.md](EAIK_SPIKE_RESULTS.md) records the complete evaluation.
All three compiled RobotArm sizes and all four Cobot sizes pass 1,000 regular
and five independently compiled wrist-singularity targets, deterministic
all-solutions calls and FK tolerances of 1e-9 m/rad. Every valid OPW solution
for the industrial models is contained within 1e-9 rad after wrapping.
Native CTest passes 17/17. Emscripten 6.0.9 builds the C++ core/spike, and its
four-fixture/unsupported-family runtime check passes with exception handling
enabled. This pinned EAIK has no general 1-D search backend: unknown 6R
families explicitly refuse, and no search-case timing is invented.

The accepted single-thread, native Release run has 100,000 fixed-RNG reachable
targets per arm. OPW/EAIK medians are 2.861/3.641 us for the default RobotArm
and 2.987/3.606 us for IRB2400. Worst R = **1.27263 <= 2**. The accepted run
used a core without an SMT sibling, with 1.677677 s elapsed / 1.677440 s CPU.
Later runs with measurable competing CPU activity are not used for acceptance.
Adding independent singularity records after the accepted timing run did not
change the sampled benchmark targets or either timed backend implementation.

Decision: **adopt EAIK as the single supported 6R backend**. The spike is
accepted; production adoption remains open: implement the compiled-chain/base
adapter, preserve physical configuration labels/turns in candidate sampling,
then remove OPW and the handwritten UR solver and run the adoption phase gate.
Production execution has not been switched by the spike. The overall plan and
the under-15-second track-planning target remain incomplete.


### G17 acceptance correction and required diagnostic order

Industrial re-baselining records the new mechanism's functional behavior; it
must not replace PP8's original performance/posture acceptance thresholds.
The current 383.4 s cycle is 146.8 s (62.0456%) longer than PP0's 236.6 s.
It exceeds the 248.43 s cap by 134.97 s. Its 0.628358847 rad posture margin is
0.147062968 rad below the required 0.775421815 rad. Both are open regressions,
separate from PP0a's industrial geometry/physical acceptance. No G17 or PP8
performance acceptance is claimed by the successful industrial mission run.

A current-backend diagnostic records the retained program's entry/dwell,
approach, weld, burnback and retreat durations to explain the cycle increase.
Existing PROCESS_PATH_PROFILE records candidate construction, native ladder
packing/cost/search, refinement and combined collision checks; weld compilation
now reports its elapsed time and per-phase execution clocks. That diagnostic
is not a post-adoption benchmark. After PP1a production adoption is complete,
run a dedicated track profile before additional planning changes and preserve
these original gates. PP1's current row already records industrial RobotArm
resolved and EAIK adoption/OPW-UR removal pending.


### G17 cycle diagnosis (current OPW backend)

The diagnostic retains the original acceptance limits above. It changes no
planning or execution policy. At the authored 11.46053 mm/s feed, 2600 mm
would take 226.866 s. The actual weld takes **378.031832 s**; entry/dwell,
approach, burnback and retreat total **4.927457 s**, with approximately 0.441 s
of remaining dispatch/barrier overhead in the 383.4 s mission. The regression
is in the weld time law, rather than slower air moves. Recipe travel speed is
a cap, and the wire schedule follows the actual time law to preserve bead size.
Historical PP0 has no per-section clocks, so its exact phase-by-phase delta
cannot be recovered from the recorded 236.6 s aggregate alone.

Native lowering/validation identifies **joint 0, the external track**, as the
binding acceleration constraint. The initial 41,600-stage weld law lasts
246.994455 s and its lowered trajectory peaks at **2.261261 m/s²**, against
**0.739547499 m/s²** allowed. Twenty local smoothing retries increase the law
to 271.907069 s but still leave a 1.423792 m/s² peak. The fallback uniformly
stretches it by `sqrt(1.423792 / 0.739547499) * 1.002 = 1.390298065`, producing
378.031832 s and an accepted 0.736598171 m/s² peak. Arm velocity checks pass
throughout; slower arm speed caps are not the demonstrated cause. The remaining
question is why candidate/refined rail motion develops these acceleration
peaks, and how to avoid them without relaxing physical limits or correctness
checks. The changed 2.2 m rail / 0.628 rad posture selection remains a separate
posture regression requiring resolution.

Instrumentation under `PROCESS_PATH_PROFILE=1` now reports native timing
validation attempts, compiler clearance/configuration/task-space/plan checks,
retained compilation wall time, and section execution clocks. The detailed current-backend run uses the completed PP1a evaluation but still
uses production OPW; it is not an EAIK production benchmark. The run exits zero, reproduces the 383.4 s cycle and 0.628358847 rad margin,
and measures **88.161742 s overall planning**. Wall times are observations,
not an uncontended performance acceptance run:

| Planning work | Seconds |
|---|---:|
| Candidate construction, both seam directions | 4.437 |
| Search/checks, both directions (inclusive of packing/cost/native call) | 13.722 |
| Refinement, both directions | 0.177 |
| Retained program compilation | 69.807 |
| Native time-law generation inside compilation | 46.570 |
| Compiled-trajectory clearance inside compilation | 20.556 |
| Execution-plan creation inside compilation | 0.849 |
| Task-space checks inside compilation | 1.253 |
| Drive/load plan checks inside compilation | 0.464 |
| Remaining compilation preparation/disposal | 0.115 |

Each direction builds 977,992 candidates over 1,424 samples. Native search calls
take 1.080 and 1.127 s, still slightly above PP3's 1 s target. Packing totals
0.416 s and state costs 3.792 s; the other 7.308 s of search/check time includes
clearance and other wrapper work and must not be called pure native search or
pure collision. The compilation subrows are included in 69.807 s, not added
to it. Its weld time-law generation alone is 46.403 s, and its weld trajectory
clearance is 20.236 s. Zero numeric IK does not remove either cost.

The first optimization investigation should target the refined rail path's
acceleration peaks and repeated full lowering/validation, then compiled
trajectory clearance. Optimizing only the approximately 1.1 s native search
cannot reach the 15 s overall target. Preserve all physical limits and original
cycle/posture gates. Repeat this same split after production EAIK adoption;
the accepted PP1a spike does not switch the production backend.

Detailed log: external scratch `process-path-g17-detailed-diagnostic.log`;
compiler log: `process-path-g17-detailed-build.log`. The earlier, less detailed
run (`process-path-g17-cycle-diagnostic.log`) measured 91.189 s overall planning
and 71.958 s retained compilation, consistent with this split.


### PP1 production EAIK adoption phase gate

EAIK is now the sole supported 6R inverse backend. The adapter builds H/P and
flange rotation from the compiled joint chain, composes the live upstream base
and moving work frame, and enumerates legal physical turns. Native sampling
uses geometric shoulder/elbow/wrist labels (bits 2/1/4), independently of
EAIK's result order. Industrial label mapping was checked against the former
solver on 3,000 targets before deleting OPW, its vendor, and handwritten UR.
At spherical wrist poles, analytic seed-preserving wrist recovery precedes
the exact 1e-9 m/rad FK filter; there is no numeric polish. Unsupported generic
6R decompositions reject explicitly and use the already explicit numeric
fallback where requested. This does not certify arbitrary future 6R chains.

The adoption phase gate passes: native Release CTest **15/15**, canonical FFI
audit on Linux/Windows/macOS x86-64/arm64, Emscripten exact-inverse and full/compact
candidate sampling runtimes, seven compiled RobotArm/Cobot sizes (1,000 regular
plus five wrist-singularity targets each), and MachineKit's full test-haxeon
script. Compiler-only builds pass for app, MotionKit, ProcessKit and its
planning module, RobotKit, CadBridge and Toolpath motion tests. Full runtime
gates pass: MotionKit **1,223,400 assertions**, ProcessKit (including **511**
weld-planning assertions), RobotKit, CadBridge (**173**) and Toolpath motion
(**3,034**). The final two native validation/deduplication edits additionally
pass rebuilt CTest, the full MachineKit script and both rebuilt Wasm runtimes.
The earlier full MotionKit runtime predates those two native-only edits.

The optional 100,000-target report uses GCC 13.3 Release, one thread pinned to
CPU 16, the original fixed seed and 1,000 warmups; FK and target allocation
are excluded. Other system work is not excluded, so it is an observation,
not uncontended acceptance. Raw core / production exact-filter adapter
median (p95), in microseconds: RobotArm900 **3.502 (3.788) / 13.145 (13.689)**;
IRB2400 **3.397 (3.776) / 13.112 (13.615)**. These are unlabelled inverse calls,
not end-to-end candidate construction or comparisons against retained OPW.
The timing report does not gate adoption. Evidence: external scratch
`process-path-pp1-production-*`; the exact-filter benchmark source and
reproduction commands are in EAIK_SPIKE_RESULTS.md.


### PP8 post-production-EAIK G17 profile (before PP-D12)

The dedicated run exits zero with PROCESS_PATH_PROFILE=1 and no other owned
checks running. General system contention is not excluded. Overall planning
is **95.588453 s**, with **zero numeric IK solves**, 1,429 checked poses and
the same selected 2.2 m track travel / **0.628358847 rad** arm margin. The
mission cycle remains **383.4 s**; 2600 mm is deposited with 4.969494 mm mean
leg, 0.125531 mm maximum seam error and no clearance violation. These are
functional results; the original **15 s / 248.43 s / 0.775421815 rad** gates
remain unmet. EAIK adoption does not resolve PP8's performance or posture.

| Planning work | Seconds |
|---|---:|
| Candidate construction, both directions | 12.710 |
| Search/checks, both directions (inclusive of packing/cost/native call) | 13.782 |
| Refinement, both directions | 0.223 |
| Retained program compilation | 68.854 |
| Time-law generation inside compilation | 45.866 |
| Compiled-trajectory clearance inside compilation | 20.144 |
| Execution-plan creation inside compilation | 0.862 |
| Task-space checks inside compilation | 1.357 |
| Drive/load plan checks inside compilation | 0.470 |
| Remaining compilation preparation/disposal | 0.154 |

The residual 0.019 s outside these top-level categories includes runner
preparation/reporting. Each direction again builds 977,992 candidates over
1,424 samples. Native searches are 1.122 / 1.103 s; packing totals 0.381 s,
state costs 3.798 s, and remaining inclusive search/check work 7.378 s.
The latter is not a pure collision measurement.

The initial weld law is again 246.994455 s with rail peak 2.261261 m/s²
against 0.739547499 m/s² allowed. It repeats 20 smoothing retries followed
by uniform stretch to **378.031832 s**; other execution sections total
4.927457 s. The binding constraint and posture regression are unchanged.
Candidate construction rose from the OPW observation's 4.437 s to 12.710 s;
this comparison is observational, not uncontended solver acceptance.
Per the required order, implement PP-D12 first, then inflated geometric
clearance, and profile each before optimizing candidates or search wrappers.
Logs/parsed records: external scratch `process-path-pp1-production-g17-profile.log`
and `.json`.


### PP4 / PP-D12 drive-aware refinement and phase gate

Production weld requests now carry planned feeds and compiled drive acceleration
limits into refinement. A native ProxQP sparse banded QP replaces unconstrained
redundancy interpolation for those requests. It optimizes redundant coordinate
values and first derivatives; local equalities make the Hermite cubics C2.
Bernstein polygons bound every span's position, velocity and acceleration at
its feed, including the conservative feed-gradient term. The objective retains
the ladder route, penalizes integrated curvature, follows a feasible seed and
adds a linearized posture objective. Arm position/velocity/acceleration rows
are linearized around exact IK, with up to three re-linearizations and exact
branch/configuration/jump/task-space/drive rechecks on the complete fine grid.
A straight seam parallel to a physical prismatic axis supplies a constant-arm
track-follows-tool seed on the selected branch, with the best legal posture.
It does not select a separate timing or planning algorithm.

The QP uses at most 25 mm between control knots and retains every timing stop;
G17 uses 114 controls / 456 variables for the full joined geometry, followed
by 1,424 exact fine-grid checks. One global banded solve preserves identical
positions at shared stops. The explored full-grid QP was too expensive and was
terminated; it is not acceptance evidence. A later reversed alternative hit
the initial iteration budget, then exposed a 0.36 nm negative rail-bound
roundoff. The final solver has a bounded 500/50 outer/inner budget and reports
iteration exhaustion separately from infeasibility. A uniform affine
normalization puts the cubic Bernstein polygon inside exact physical bounds
while preserving C2 and derivative consistency; exact IK/drive rechecks follow
that correction. Both G17 directions now solve and are collision-checked,
rather than silently dropping the reversed alternative. Simple impossible
position/drive boxes reject before iteration; infeasible pinned feed reports
the binding coordinate and a necessary sustainable feed scale.

Weld-section timing explicitly forbids retry smoothing or uniform stretch.
Native timing metadata reports a binding joint/derivative and sustainable
scale if lowering violates a drive. Other motion retains its existing timing
contract. Native tests cover strict acceptance and rejection, physical bounds
throughout cubic spans, coupled linear bounds, pins and infeasibility; Haxe
tests cross-check derivatives by finite differences and numerical-bound
normalization. No numeric IK polish, relaxed drive limits or schema change is
introduced.

Phase gate passes: native CTest **16/16**, four-platform canonical FFI audit,
full MachineKit script, compiler-only app/ProcessKit/RobotKit/CadBridge/Toolpath
motion builds, and their runtimes. Full MotionKit passes **1,223,799 assertions**
before the final native convergence/bound-normalization adjustments; final
rebuilt native CTest and C4 (**1,152,511 assertions**) cover those adjustments.
ProcessKit passes including **511** planning assertions; CadBridge **173**,
Toolpath motion **3,034**, and RobotKit's full scenarios/world pass. Emscripten
QP and strict path/timing runtimes pass under Node. The large path fixture
needs a 1 MiB test stack and growing test heap; those link settings apply to
that executable, not the production core.

Evidence: external scratch `process-path-pp4-qp-*`. The accepted G17 profile
below includes the final physical-bound normalization and both alternatives;
the earlier forward-only diagnostic is not the final benchmark.

### PP8 profile after PP-D12 (before geometric clearance certificate)

With PROCESS_PATH_PROFILE=1, G17 exits zero: **42.856509 s planning**, zero
numeric IK, **232.5 s cycle**, **0.778094423 rad** margin, **2.557556349 m**
track travel and **0.591757714 m/s²** peak track acceleration. Both original
cycle/posture gates pass: <=248.43 s and >=0.775421815 rad. The entire
226.882787 s weld time law accepts on **attempt 0**, with factor 1, under the
strict no-retry/no-stretch contract. This closely matches the 226.866 s
nominal 2600 mm feed time. The optimizer retains about 42 mm of arm travel
rather than forcing the seed's constant posture; its margin remains above
the original gate. Bead extent is 2600 mm, mean leg **4.998147 mm**, maximum
seam error **0.027251 mm**, with no clearance violation.

| Planning work | Seconds |
|---|---:|
| Candidate construction, both directions | 12.332 |
| Search/checks, both directions (inclusive) | 13.285 |
| Refinement, both directions | 0.907 |
| Native QPs inside refinement | 0.137 / 0.183 |
| Retained program compilation | 16.315 |
| Time-law generation inside compilation | 2.110 |
| Compiled-trajectory clearance inside compilation | 12.055 |
| Execution-plan creation inside compilation | 0.788 |
| Task-space checks inside compilation | 0.804 |
| Drive/load checks inside compilation | 0.432 |
| Remaining compilation preparation/disposal | 0.125 |

Each direction still constructs 977,992 candidates. Native search calls take
1.069 / 1.097 s; packing totals 0.365 s, state costs 3.780 s, and the remaining
inclusive search/check work 6.973 s. The final profile ran around focused
verification and is observational, not an uncontended timing acceptance.
Planning still fails the **under-15-second** gate. PP5's single geometric
clearance check is next; only after its profile should wrapper/candidate
optimization begin. Logs and parsed data: external scratch
`process-path-pp4-qp-g17-accepted-profile.log` and `.json`.


### PP5 revision 7: continuous geometry certificate (phase gate complete)

The refined quintic joint curve now carries immutable clearance evidence.
`JointPathPolynomial` matches native quintic Hermite interpolation (including
incoming curvature at section boundaries). Bernstein subdivision bounds all
interior joint configurations. Each midpoint hull query reserves its full
interval motion plus 1.01 times the requested lowering tolerance. This extra
one percent also bounds coefficient changes when the compiler realigns a
retained section's distance grid. Evidence compares whole polynomial
coefficients, not just endpoint positions, and public-array mutation invalidates
reuse. Evidence is scoped to its actual collision world and contact policy.

`ClearanceMotionBounds` uses the compiled kinematic forest and the exact hull
corners queried by GJK. Revolute displacement is bounded by angle times reach;
prismatic displacement by travel. Reach includes fixed mounts and the complete
prismatic neighborhood. Compiled affine terms propagate every coupling's
absolute gain, including multi-source followers. Relative pair clearance
reserves **both** bodies' displacement. A moving work frame's translation and
rotation also enter the TCP neighborhood used for contact permission.

Contact permission near a weld seam is shrunk by the TCP displacement bound:
distance to a fixed seam segment is 1-Lipschitz. An arbitrary contact callback
without a conservative neighborhood guard retains timed checking. Timing
backends without a declared native lowering bound likewise retain their check.
The native TOPP-RA path skips dense timed clearance only after the matching
geometric certificate passes. Generated entry moves and holds continue to be
checked. Compiler-side coupling projections currently retain timed checking;
compiled group followers are already included in the certificate's bounds.

`PROCESS_PATH_VERIFY_CLEARANCE=1` is a phase acceptance audit. It restores the
old timed-clearance check and compares actual lowered joint values with the
quintic at distances from the native time law. At a 100 ms cadence plus endpoints
it places the same hull corners in the fixed root frame and verifies observed
displacement against the analytical bound. Sampling is an audit of the bound;
the continuous proof comes from the interval and triangle-inequality bounds.

Initial focused C4 validation passes **1,152,623 assertions**, including a
quintic with clear endpoints and an interior collision, rejection solely from
lowering-margin inflation, mutation and grid-realignment checks, and 100
rotary/prismatic/multi-source follower neighborhoods with a moving work frame.
This precedes the moving-body classifier amendment that checks every compiled
coupling term. Full phase and whole-weldment gates remain pending.

### PP8 profile after the PP5 geometry certificate

Normal G17 run `process-path-pp5-g17-profile.log/.json` exits zero:
**32.260002 s** planning, zero numeric pose queries, 1,429 checked task poses.
Cycle is **232.5 s**, posture margin **0.778094423 rad**, rail travel
**2.557556349 m**, 2,600 mm bead, 4.998146645 mm leg, 27.251 micrometres maximum
seam error, and no clearance violation. Strict weld timing still takes its
first attempt with factor 1 and peak rail acceleration **0.591757714 m/s²**.
The original cycle/posture gates pass; **under 15 s planning still fails**.

| Stage | Seconds |
|---|---:|
| Candidate construction, both alternatives | 12.201922 |
| Inclusive search and clearance, both alternatives | 14.656183 |
| Drive-aware refinement, both alternatives | 0.860873 |
| Retained program compilation | 4.528420 |

Within search, native calls take 2.181750 s, packing 0.376276 s, state costs
3.619269 s, and continuous geometric certificates 4.826586 s. These are parts
of the inclusive search value, not additional top-level time. Within retained
compilation, time laws take 2.133576 s, clearance **0.093137 s** (generated
entry/holds; covered path sections are microseconds), execution-plan creation
0.785016 s, task-space checking 0.957554 s, and load checks 0.437057 s.
The PP4 retained compilation value was 16.314596 s, with 12.055303 s of dense
timed clearance. This profile is observational; a focused C4 check overlapped
the initial source compilation. No search/candidate optimization has been made
before the PP4 and PP5 profiles.

G17's separate acceptance audit has checked the weld's 2,270 sampled lowered
configurations: maximum joint error 5.80225e-12, maximum observed hull
 displacement / analytical bound 5.74480e-6. Across the approach and retreat
sections the observed ratio is at most 3.22793e-5; reserved maximum single-hull
lowering displacement is **5.81275 micrometres**. The audit VM and whole-weldment
phase evidence are not yet closed out at this entry.


### PP5 revision 7: acceptance and full phase gate

G17's acceptance-audit VM exits zero (`process-path-pp5-g17-audit.log`).
Its cycle/posture/deposition records match the normal 32.26 s run. Audit
planning is 45.757923 s because it intentionally restores dense timed checks;
this is not the ordinary planning measurement.

The first whole-weldment audit exposed a feasible roll-only QP that the
500-iteration solver budget rejected. Both captured directional problems are
feasible in an independent linear feasibility diagnostic. With a deterministic
**5,000-iteration** budget they converge in **874 / 1,440 iterations**, taking
64 / 91 ms in the isolated native reproduction, at the same 1e-8 absolute
solver tolerance. Actual-unit constraint checks are unchanged. No drive limit,
planned feed, branch rule or timing acceptance was weakened. A captured
34-knot/943-row production problem is now a native regression fixture, checking
all local bound values after solution. Host and Node/WASM tests pass it.
The temporary input-dump instrumentation was removed.

The final whole-weldment audit exits zero, including both backends, single-seam
arc-loss restart, no-arc refusal, crater fault, displaced work, four-sided post,
7 mm weave and 10 mm multipass quality checks. Both whole missions weld all
**10 seams in 4 runs**, cycle **99.9 s**, with no clearance violation; MuJoCo
maximum seam error is **31.7767 micrometres**. Deposited lengths remain
40/40/40/40/180/180/40/40/40/40 mm. Leg sizes pass the existing quality gates.
Evidence is `process-path-pp5-weldment-final-audit-profile.log/.json`.
Across that complete check, **6,486** sampled lowered configurations pass the
hull displacement audit: maximum joint error **3.07209e-10**, maximum measured
hull displacement / reserved analytical bound **8.49912e-5**. The weldment's
maximum reserved single-hull lowering displacement is **4.80275 micrometres**.
The conservative pair allowance is the sum of each body's bound.

This whole-weldment profile includes acceptance audit costs. MuJoCo per-run
planning is **2.419804 / 2.097711 / 4.914602 / 12.071084 s**; test-backend values
are **2.749885 / 2.069645 / 4.981815 / 12.006781 s**. It establishes functionality
and the clearance bound, not a clean ordinary-planning speedup. The G17 normal
profile, PP4 profile and these complete phase records precede all subsequent
candidate/search optimization.

The full phase gate passes on the final code:

- `machinekit/scripts/test-haxeon`: complete smoke suite, exit zero
  (`process-path-pp5-machine-phase.log`).
- Compiler-only: app, MotionKit, ProcessKit, RobotKit, CadBridge and ToolpathKit
  Motion; each exits zero (`process-path-pp5-*-final-phase-compiler.log`).
- MotionKit full runtime: **1,223,914 assertions**, exit zero.
- ProcessKit full runtime: exit zero, including **511** weld-planning assertions.
- CadBridge full runtime: **173 assertions**, exit zero.
- ToolpathKit Motion full runtime: **3,034 assertions**, exit zero.
- RobotKit full runtime: exit zero, including **5,431** world assertions and the
  excavator suites. Runtime logs are `process-path-pp5-*-phase-runtime.log`.
- Native final build and **16/16 CTests** pass
  (`process-path-pp5-native-phase-build.log`, `process-path-pp5-native-phase-ctest.log`).
- Node/WASM QP suite passes, including the captured production fixture
  (`process-path-pp5-wasm-qp-build.log`, `process-path-pp5-wasm-qp-runtime.log`).

No schema or native ABI changes were needed in this phase. Unsupported opaque
contact policies, other timing backends and compiler-side coupling projections
retain their existing checks. The production weld path's bounded native
lowering uses the continuous geometric certificate; generated entry/hold
motions keep timed checking. PP8's under-15-second G17 planning target remains
unmet and the whole-weldment ordinary-planning gains still need measurement.


### PP8 candidate and search optimization after the PP4/PP5 profiles

These changes begin only after the production EAIK, drive-aware QP and
continuous-clearance phase gates and their profiles above. They preserve the
complete candidate lattice, physical turns, branch pins and strict timing.

- Native sampling generates one immutable owned batch, then reads its compact
  arrays. It replaces the previous count / compact-size validation / fill
  sequence that solved every layer three times. The old public APIs remain for
  native bit-for-bit candidate parity tests. Batch storage has an explicit
  256 MiB payload limit; over-limit input fails rather than truncating candidates.
  The owned Haxe handle closes on success, empty output and exceptions.
- Orientation preferences cache one FK witness per sample/orientation cell for
  the exact analytic families. Each native branch has already passed its 1e-9
  FK witness; branch, external-cell and turn variants share the same orientation.
  Physical posture and custom state costs remain per candidate. The explicit
  numerical fallback uses the uncached implementation. Focused tests compare
  cached/per-state costs within 1e-8 and compare selected costs/reachability.
- Lazy collision selection reuses the endpoint checks it has just performed
  under the same world/contact policy. Every interior sweep sample remains.
  Continuous certification subdivides an uncertified interval directly, removing
  the extra midpoint-only query. Interior-collision and inflation-only rejection
  regression tests still pass.
- Continuous hull displacement uses fixed reach coefficients over the whole
  curve's Bernstein joint envelope, expanded by 1.01 times the lowering tolerance.
  Every affine follower term contributes; prismatic travel bounds enlarge
  upstream rotary reaches. Moving-work TCP permission includes both root reaches
  and the work-frame angular coefficients. The same exact GJK hulls are inflated.
  Tests audit actual corners and moving-work TCP displacement in 100 coupled
  rotary/prismatic neighborhoods. The full authored acceptance audit is pending.
- Native graph buckets use compact coordinate keys with a full-capacity fallback
  and one predecessor link per candidate, replacing per-bucket vectors. Explicit
  lowest-predecessor tie breaks remain. Randomized exhaustive, filtered, streamed,
  compact/coarse and six-external fallback tests pass.
- Native batch lifts write directly into compact storage using the shared lift
  ranges and unchanged mixed-radix order. Candidate/full-API parity passes.
- Display configuration/turn arrays are materialized on request from retained
  branch/joint evidence. Tests compare deferred labels against the eager labels.
  Analytic sampling no longer copies numerical fallback predecessor seeds.
  Reachability pruning compacts the same retained order in place.

Intermediate G17 profiles are observational, not a final isolated benchmark:

| Change applied | Planning seconds | Native calls, forward / reverse seconds |
|---|---:|---:|
| PP5 accepted baseline | 32.260002 | 1.09 / 1.09 |
| Single candidate batch | 28.119671 | 1.127775 / 1.076327 |
| Orientation costs and repeated-query removal | 20.714157 | 1.232059 / 1.070892 |
| Deferred labels and fixed reach envelope | 16.672732 | 1.096396 / 1.035140 |
| Linked native buckets and direct compact lifts | 15.699683 | 0.735590 / 0.708596 |

All these complete G17 runs exit zero and retain **232.5 s cycle**,
**0.778094423 rad margin**, **2.557556349 m track travel**, zero numeric IK,
2,600 mm deposited length, 4.998146645 mm leg and no clearance violation.
Weld timing is still attempt zero, factor 1, peak rail acceleration
**0.591757714 m/s²**. Under-15-second acceptance is not yet claimed from these
intermediate runs. Evidence logs in external scratch use the prefixes
`process-path-pp8-{batch,wrapper,envelope,compact}-g17-profile`.
The latest focused C4 run passes **1,152,986 assertions**; the native focused
candidate, structured-ladder and joint-lift tests pass. Final whole-weldment,
lowering audits and the full phase gate remain pending.


The focused G17 run after sharing EAIK's label/FK witness and removing
sampled-route clearance ahead of continuous refined-curve clearance exits zero:
**14.148954 s planning** (`process-path-pp8-once-g17-profile.log/.json`).
Both complete geometric alternatives are still searched and refined, each
retaining 977,992 candidates. Native calls take **0.720066 / 0.684709 s**.
The continuous certificate now drives lazy collision rejection for paths with
an explicit neighborhood guard; opaque policies retain sampled checks. Generated
entry/exit and unsupported lowering paths retain their existing checks.

| Stage | Seconds |
|---|---:|
| Candidate construction, both directions | 4.065181 |
| Inclusive search and continuous clearance, both directions | 4.901274 |
| Drive-aware refinement, both directions | 0.762196 |
| Retained compilation | 4.407513 |

Within inclusive search: packing **0.393644 s**, state costs **0.118666 s**,
native calls **1.404775 s**, continuous geometry **2.651437 s**. These are parts
of inclusive search, not additional time. The weld's continuous proof makes
3,900 queries per direction rather than PP5's 5,200; sampled-ladder clearance
is no longer duplicated ahead of the actual refined-path certificate.
Cycle, margin, physical timing, deposition and clearance remain the values
above. The earlier focused C4 check finished while the example was compiling;
this is not yet the final isolated post-phase performance measurement.

Node/WASM candidate, structured-ladder, EAIK, captured QP and path suites pass.
The first WASM structured-kernel run exposed a test build defect: inline kernel
instantiations in the test lacked `-fexceptions`, although the native core
already enables it. Enabling it for that test translation unit makes its
intentional invalid-input catches work; all five suites exit zero afterward.
The core's production exception policy is unchanged.


### PP8 optimization: full phase and authored lowering audit

The full phase gate exits zero on the candidate/search optimization code, before the Cartesian timing and shaft-envelope follow-up below:

- MachineKit's complete smoke suite passes (`process-path-pp8-machine-phase.log`).
- Compiler-only app, MotionKit, ProcessKit, RobotKit, CadBridge and ToolpathKit
  Motion pass. Final app/MotionKit builds after MachineKit use
  `process-path-pp8-{app,motion}-final-phase-compiler.log`; other manifests use
  `process-path-pp8-*-phase-compiler.log`.
- Full MotionKit runtime: **1,224,277 assertions**; ProcessKit includes **511**
  planning assertions; CadBridge **173**; ToolpathKit Motion **3,034**;
  RobotKit includes **5,431** world assertions and all excavator suites.
  All runtimes exit zero (`process-path-pp8-*-phase-runtime.log`).
- MotionKit native build and **16/16 CTests** pass; the standard native runtime
  with virtual/serial devices enabled builds and passes **17/17 CTests**.
  Evidence uses `process-path-pp8-{native-phase,runtime-native}-*.log`.
- Node/WASM candidate, structured search, EAIK, captured refinement QP and
  path suites all exit zero (`process-path-pp8-wasm-final-runtime.log`).

The new fixed-envelope certificate passes G17's restored dense timed checks
and **2,316** lowered-configuration audits: maximum joint error
**1.03228e-10**, maximum measured hull displacement / reserved bound
**3.22793e-5**. Its weld alone checks **2,270** configurations, maximum joint
error **5.80225e-12**, maximum hull ratio **5.74480e-6**. Both G17 audit and
whole-weldment audit VMs exit zero.

The complete fixed-welder audit covers both ten-seam missions/backends,
arc-loss restart, no-arc refusal, crater fault, displaced work, four-sided post,
7 mm weave and three-pass 10 mm quality. Whole missions retain **99.9 s cycles**,
all **10 seams**, no clearance violation, and MuJoCo maximum seam error
**31.7767 micrometres**. Across all cases **6,486** audited configurations stay
inside the bound: maximum joint error **3.07209e-10**, maximum hull ratio
**8.49912e-5**. Logs/JSON are
`process-path-pp8-{g17,weldment}-audit-phase-runtime` in external scratch.
These runs intentionally restore timed checking; their planning times are
not ordinary performance measurements.

The EAIK adapter now stores immutable original axes/displacements/terminal
rotation and shares its label chain walk with the FK witness, using the same
normalized rotation axes as the library's FK. A successful spherical-pole
repair still runs the separate FK gate after changing the joint vector.
The **1e-9 m/rad** witness threshold is unchanged; no numerical IK polish or
handwritten inverse solver is introduced. Full all-size/configuration/singular
adoption checks pass as part of the phase gate.


### PP8 post-phase measurements and Cartesian timing follow-up

The post-phase G17 measurement exits zero but takes **16.735432 s**, so
under-15-second acceptance is **not established** by the earlier 14.148954 s
run. Candidate construction is **4.233663 s**, inclusive search/clearance
**5.108571 s**, refinement **0.772284 s**, retained compilation **6.604267 s**.
Native search remains **0.715882 / 0.743220 s**. Compilation varies most:
time laws **2.535547 s**, execution checks **1.339106 s**, task checks
**1.627228 s**, load checks **0.781914 s**. Original G17 cycle/posture/drive
limits remain unchanged and pass. Evidence:
`process-path-pp8-isolated-g17-profile.log` in external scratch. This was
isolated from this session's checks; other worktrees can still use the host.

The ordinary fixed-robot whole mission exits zero on both backends with
99.9 s cycles and all ten seams. MuJoCo planning totals **9.976716 s**
(1.401263 / 0.892979 / 2.211389 / 5.471085); deterministic totals
**10.517770 s**. The accepted industrial-arm baseline totals **14.654091 s**,
so its tenfold target is **1.465409 s** and remains unmet. The large speedup
against the original pre-industrial PP0 arm is not substituted for that
accepted baseline. Evidence: `process-path-pp8-isolated-weldment-profile.log`.

Gantry acceptance exposed a latent PP4 zero-redundancy regression. Approach
speeds are caps, whereas serial-arm weld speeds must already be physically
feasible after drive-aware refinement. `PathDriveLimits.fixedFeed` now records
that distinction per outgoing span. Air spans may slow during timing while
prescribed process feeds keep exact feasibility checks. The user explicitly
chose to preserve the Cartesian gantry's existing corner slowing. Cartesian
selection therefore treats process speeds as drive-limited caps and retains
its prior physical time-law behavior; G17's redundant serial-arm weld still
requires zero timing retries/stretch. No drive limit or corner geometry is
changed. This does not claim fixed-feed redundant refinement for Cartesian
corners.

The gantry also exposed excessive CL-D5 inflation for long rotating shafts:
using their full axial length as the rotary lever reserved about **891 µm**.
The fixed envelope now uses the maximum perpendicular distance of actual
convex-hull corners to the first rotary axis below only fixed attachments.
Upstream joints retain their full reach bound; an intervening prismatic joint
retains the generic bound. This geometric rule applies to any rigid hull,
not a recipe or screw special case. Inflation falls to about **11.16 µm**.
A metre-long, 8 mm wide shaft coupled at 2,000 rad/m passes fifty measured
corner-motion audits; the coupled/moving-work audits and air-feed tests also
pass in the focused C4 run. Follow-up complete missions/audits are recorded below.


The ordinary Cartesian gantry mission now exits zero: four runs, ten seams,
**171.3 s cycle**, no clearance violation, leg sizes **4.952–5.033 mm**,
maximum seam error **0.124938 mm** and wire-angle error **0.0174445 rad**.
Planning is **5.581879 / 11.610937 / 21.881244 / 30.091866 s**, total
**69.165926 s**. This run overlaps validation work and is functional evidence,
not an isolated acceptance timing. The industrial gantry control totals
**105.891511 s**, so the tenfold target **10.589151 s** remains unmet.
Evidence: `process-path-pp8-shaft-gantry-profile.log`. The shaft improvement
reduces typical straight-span clearance queries from 127 to 7; difficult
corner spans still require conservative subdivision.


The tighter shaft envelope passes restored dense timing checks on G17 and
the gantry. G17 audits **2,316** configurations, maximum joint error
**1.032279e-10**, maximum hull displacement/bound **3.443720e-5**; its strict
226.882787 s weld remains attempt zero with factor one. The gantry audits
**1,266** configurations over 78 trajectories, maximum joint error
**1.763065e-10**, maximum hull ratio **2.929252e-5**, and retains the same
171.3 s cycle/quality. These audit VMs exit zero; their deliberately restored
dense checks are excluded from performance claims. Evidence uses
`process-path-pp8-shaft-{g17,gantry}-audit-runtime.log`.

All six follow-up compiler-only manifests pass. ProcessKit's full suite,
CadBridge (173 assertions), ToolpathKit Motion (3,034 assertions), and
RobotKit's full suite pass after the timing/envelope changes. The new
request-policy assertion also verifies that Cartesian feeds remain caps,
while serial-arm deposition keeps its fixed-feed mask. Earlier native,
Node/WASM and MachineKit phase gates above cover the unchanged native and
assembly code; they were not rerun during live shared-library use.


The follow-up full MotionKit runtime exits zero with **1,224,352 assertions**
(`process-path-pp8-shaft-motion-runtime.log`), including the new air-cap and
long-shaft displacement regressions. No fixed-feed G17 gate was relaxed.


The complete follow-up robot-weldment audit exits zero on both backends,
including all ten-seam missions, arc-loss restart, no-arc refusal, crater
fault, displaced work, four-sided post, 7 mm weave and three-pass 10 mm welds.
Across **301 trajectories / 6,486 configurations**, maximum joint error is
**3.072091e-10** and maximum measured hull displacement/bound is
**1.099208e-4**. Both whole missions retain **99.9 s cycles**. Final 10 mm
legs are **10.001961 mm** (MuJoCo) and **9.999189 mm** (deterministic), with
three strikes per mission. Evidence:
`process-path-pp8-shaft-weldment-audit-runtime.log`. No dense audit timing is
used as an ordinary planning benchmark.


### PP8 final ordinary G17 measurement for this increment

After all this session's checks finish, the single ordinary G17 rerun exits
zero in **14.004148 s**: candidate construction **4.048935 s**, inclusive
search/continuous clearance **4.936894 s**, refinement **0.734542 s**,
retained compilation **4.271015 s**. Native calls are
**0.733547 / 0.717760 s**, packing **0.367360 s**, state costs **0.118529 s**.
Both alternatives retain 977,992 candidates. Numeric IK count stays zero;
checked poses stay 1,429. This run meets the under-15-second target, while
the earlier 16.735432 s post-phase result remains recorded as timing
variation rather than discarded or silently re-baselined.

Cycle **232.5 s**, margin **0.778094423 rad**, track **2.557556349 m**,
maximum rail acceleration **0.591757714 m/s²**, weld attempt zero/factor one,
2600 mm bead and **4.998146645 mm** leg all retain the accepted values.
Evidence: `process-path-pp8-final-g17-profile.log`. Broader PP8 acceptance
remains open, including industrial whole-mission tenfold speedups and the
remaining migration/geometry work; no PP9 work starts in this increment.


The final ordinary fixed-robot whole mission also exits zero on both
backends after this session's checks finish. MuJoCo planning totals
**9.739783 s** (1.323382 / 0.983281 / 2.233223 / 5.199897), deterministic
**9.814784 s** (1.458305 / 0.914176 / 2.179637 / 5.262666). Both retain all
ten seams, **99.9 s cycles**, and no clearance violation. MuJoCo maximum
seam error remains **31.776692 µm**. The accepted industrial baseline's
**1.465409 s** tenfold target is still unmet. Evidence:
`process-path-pp8-final-weldment-profile.log`. All validation VMs have exited;
this increment leaves unrelated `nativekit/` and lodepng work untouched.


### Revision 8 baseline correction

Revision 8 supersedes the previous industrial-baseline interpretation. The
whole-weldment tenfold gate compares against the original PP0 planner.
Robot MuJoCo **293.70 s → 9.739783 s** (**30.15×**, target ≤29.37 s) and
test backend **229.15 s → 9.814784 s** (**23.35×**, target ≤22.92 s) both
**meet the target**. The industrial PP0a numbers already used this pipeline
and are useful diagnostics, not another tenfold acceptance baseline.

For the gantry, use the recorded PP0 planning samples
**3.429472 / 23.115319 / 20.144919 / 49.658794 s**, total **96.348504 s**,
rather than the alternative Phase E baseline. Its latest functional total
**69.165926 s** is **1.39×**, so the ≤**9.634850 s** target remains open.
The earlier industrial-target conclusions above are historical and superseded
by this explicit correction.


Revision 8's pre-saving G17 five-run baseline is **14.386827 / 14.838290 /
14.555788 / 14.204653 / 14.286545 s**, median **14.386827 s**, all runs exit
zero with unchanged cycle/posture/quality and zero numeric IK. The host was
**not quiet**: other worktree builds/VMs overlapped early runs and a persistent
Node test used a core throughout. This is a five-run diagnostic, not a claim
of quiet-host acceptance. Snapshots and all five logs are retained under
`process-path-revision8-g17-baseline-*` in external scratch.


### Revision 8 saving 1: rank directions before fine refinement

`WeldingPlanRunner` ranks both geometric alternatives with a sparse ladder,
then performs fine selection/refinement only for the cheaper direction.
Failure of its fine search, drive refinement or continuous clearance falls
back to the other direction. Air-clearance alternatives retain their prior
ordering and exception handling. Coarse state costs are weighted by nearest
fine-grid samples, retaining the objective's density around tight corners.
The physical jump limit is unchanged: disconnected sparse ladders densify
both directions together (20 / 10 / 5 / 2.5 / 2 mm). Entry/exit feasibility
and sparse clearance participate in ranking; fine refinement and its
continuous certificate remain authoritative.

Initial audit prototypes found and fixed two discrepancies on robot whole
mission run 1: enlarging coarse jump limits admitted a cheap disconnected
route, and omitting entry checks favored a blocked start. The adopted coarse
pass retains the jump limit and the same entry/exit policy. With
`PROCESS_PATH_VERIFY_DIRECTIONS=1`, the complete fine two-direction reference
now agrees on **29 accepted selections**: G17 **1**, full robot-welder suite
**24**, gantry whole mission **4**. Both robot backends retain all ten seams,
99.9 s cycles, restart/no-arc/crater/displaced-work/post/weave/multipass
quality; G17 remains 232.5 s / 0.778094423 rad; gantry remains 171.3 s.
There are **two allowed fallbacks**, whole mission run 2 on both robot
backends: coarse prefers reverse, its drive QP fails at the requested feed,
and forward succeeds, matching the full reference. No accepted coarse
choice disagrees. All audit VMs and the full ProcessKit suite exit zero.
Evidence: `process-path-revision8-direction-final-{g17,welder,gantry}-audit.log`
and `process-path-revision8-direction-final-process-runtime.log`.

The ordinary saving-1 G17 diagnostic exits zero in **10.255984 s**, with one
fine lattice/refinement (977,992 candidates / 1,424 samples) rather than two.
Coarse alternatives each use **146 samples**, taking **0.608178 / 0.458022 s**.
Fine build **1.996473 s**, inclusive search/clearance **2.437081 s**, refinement
**0.398557 s**, retained compilation **4.350713 s**. Zero numeric IK; cycle,
posture and weld quality are unchanged. This overlaps validation on a busy
host and is not the final quiet median. Evidence:
`process-path-revision8-saving1-g17-profile.log`. Full boundary validation
follows saving 2; no native implementation changed for saving 1.


### Revision 8 saving 2: continuous compiler task and execution bounds

`JointCurveTask` bounds the actual refined quintic, rather than assuming
that exact IK endpoints certify its interior. Bernstein controls bound the
linearized FK residual; rigid-chain Taylor remainders, authored arc curvature
and the validated 1.01× lowering deviation bound the remainder. Orientation
has its own angular bound. Unsupported geometry, variable position tolerances,
motor projection/couplings, other timing backends and inconclusive bounds
retain dense checks. The compiler builds fresh evidence for each section.
The report records `BOUND` with a continuous upper bound, not a sampled peak.

Execution validation retains exact peak values, times and joints. Strict
Bernstein derivative signs eliminate unnecessary extrema solves; continuous
hulls below an already established exact maximum or worst position score
eliminate dominated solves. Inconclusive bounds use the original solver.
`PROCESS_PATH_VERIFY_EXECUTION=1` restores the original extrema calculations;
200 monotonic/nonmonotonic fixtures compare every reported check against it.

Restored dense task/execution audits exit zero for G17 and both robot
whole-weldment backends: **6 / 148 certified sections**, **233,489 / 179,214
samples**, no bound violations. G17's long weld alone checks **229,485**
samples against a **0.000011067 m** positional bound and **0.001319747 rad**
angular bound. Cycle/posture remain **232.5 s / 0.778094423 rad**; both robot
backends retain ten seams and **99.9 s** cycles. Evidence:
`process-path-revision8-task-{g17,welder}-audit.log`.

Native validation passes **16/16 CTests**, including the report API and
execution parity. The Node/WebAssembly gate now also passes **16/16**, beyond
the previous five planner suites: validation/generator fixtures require a
1 MiB test stack and exception-enabled tests; the native thread-ownership
fixture stays native because the Node target has no pthread worker pool.
Production trajectory exceptions are enabled consistently with MotionKit.
Compiler and full boundary runtime results follow below.


The ordinary saving-2 G17 profile exits zero at **10.014669 s** planning,
retained compilation **3.833809 s**. The long-weld certificate costs
**0.037157 s**, task-report publication **0.000058 s**, execution-plan creation
**0.288078 s** and plan-load checks **0.574533 s**. This overlapped boundary
validation; comparison with saving 1's 10.255984 s is diagnostic, not a
controlled timing claim. Evidence: `process-path-revision8-saving2-g17-profile.log`.

The gantry whole-weldment restored-check audit also exits zero: **78
certified sections / 117,092 dense samples**, no bound violations.
All ten seams retain **171.3 s** cycle time, the existing corner slowing and
clearance/quality acceptance. Evidence: `process-path-revision8-task-gantry-audit.log`.


The saving-2 phase boundary passes: full MachineKit; all six compiler-only
manifests; full MotionKit **1,224,712 assertions**, ProcessKit, CadBridge
**173**, ToolpathKit Motion **3,034**, RobotKit world **5,431** plus excavator
**37**; native MotionKit/TrajectoryKit **16/16**, RobotKit **17/17**, and Node
**16/16** CTests. The first full MotionKit attempt found its obsolete sampled-
only telemetry assertion; it now verifies either an actual continuous bound
or ≤1 ms sampling, and the complete suite exits zero. Logs use
`process-path-revision8-boundary-*` in external scratch.

The requested ordinary gantry profile exposes a **regression**, not a speed
acceptance: **5.743426 / 14.354799 / 13.116461 / 67.567942 s**, total
**100.782628 s**, versus the preceding 69.165926 s diagnostic. Both overlap
other checks. Coarse direction screening alone costs **52.037091 s**; fine
inclusive search/checks **35.878027 s**, of which geometric clearance is
**22.572931 s**. Retained generated-motion clearance adds **11.612527 s**.
Candidate construction **0.008116 s**, refinement **0.046051 s**, time laws
**0.763298 s**, execution-plan creation **0.130805 s**, task certificates
**0.052270 s**, task publication **0.001412 s**, and plan-load checks
**0.215133 s** are small. These stages overlap where explicitly inclusive.
Run 4 repeats an already feasible reverse screening five times while the
forward direction has an unreachable sample at every density, costing
about **39 s**. That repeated clearance is the immediate fix to pursue;
more G17 tuning is not justified. Cycle/corner slowing/quality remain
unchanged. Evidence: `process-path-revision8-saving2-gantry-profile.log`.


### PP12 integration acceptance

Revision-8 saving 2 commits as `906879343`. Local main `9918d76b1` is
merged at this boundary (68 previously missing commits). The two content
conflicts preserve both the configuration pin and mobile registration/stow
behavior, including diagnostic failures. Imported probe code is being
ported from numeric discovery to EAIK on supported arms; bounded sensor
corridors retain their starting geometric configuration and physical jump
checks. Unsupported chains keep their explicit inverse backend.

The first integrated MotionKit/ToolpathKit runs expose an endpoint-clock
mismatch: main's endpoint IDs include an owner and epoch, while gantry
switch publishers used constant domain strings. Simulated/device trip
switches now publish the actual endpoint clock ID; device capture history
resets on a new epoch. Homing continues to reject incompatible/stale data.
A stale test endpoint constructor also now supplies its owned clock.
The added trip-switch regression verifies matching observation clocks and
timestamps before reset, after shared-session reset and after robot reset;
the clock-observation suite passes **36 assertions**.

Integration acceptance passes on both mobile mission backends: **2 stations,
10 seams and checked clear stow**, in **748.8 s** on the test backend and
**793 s** on MuJoCo. These are integrated mission cycle times, including
touch registration, not planning-speed measurements. Registration restores
its starting posture. The physical wire-contact replay also passes with
**5.33e-16 m** sensor/FK discrepancy and rejects the colliding posture.
Every PP0a baseline selector exits zero: arm, cobot, mobile, track-arm,
track-weld, gantry, gantry-yaw, gantry-welder and welder. G17 retains its
**232.5 s** cycle and **0.778094423 rad** posture margin; gantry welding
retains **171.3 s**, ten seams and existing corner slowing.

All six compiler-only manifests and their runtime suites pass: app,
MotionKit (**1,224,712 assertions**), ProcessKit, CadBridge (**173**),
ToolpathKit Motion (**3,034**) and RobotKit (world **5,431**, excavator
**37**). Imported contact-search-motion, contact-registration, contact-clock
and weld-probe suites pass. The final boundary also passes the native app
build, native MotionKit/TrajectoryKit **16/16** CTests, native RobotKit
**17/17** CTests, and full MachineKit including its example builds.
Evidence uses `process-path-revision8-main-*` and
`process-path-revision8-merge-final-*` in external scratch.

This integration leaves `gantries` ready to sync with local main; landing
on main remains a separate action. The measured repeated gantry direction
screening regression and PP3/PP9 close-outs remain follow-up work.

The user confirms a quiet host is unavailable now. The five-run G17 result
remains explicitly **non-quiet**; quiet-host timing acceptance stays open
without blocking functional integration or further authorized work.


### PP10 adopt materia-collision (2026-10-09)

`materia.robot.collision.CollisionClearance` (collision plan CL4a, on a
`NativeCollisionWorld`) is now the only clearance world; `ArmClearance` and
its parity suite are deleted. The steps, behaviour changes and suites are in
`collision/plans/COLLISION.md` ("PP10: process planning on
materia-collision"). The PP8 benchmarks, same host, back to back, one run each
(not quiet-host timing), against the `ArmClearance` build of `f3da28dea`:

| Case (one run each) | `ArmClearance` at f3da28dea | materia-collision | Quality |
|---|---:|---:|---|
| G17 track weld, MuJoCo | 9.177 s | 7.475 s | identical: 232.5 s cycle, 0.778094423 rad margin, 4.998 mm leg |
| Robot welder, MuJoCo, runs 1–4 | 1.578 / 1.910 / 4.645 / 9.400 s | 0.720 / 0.735 / 1.413 / 2.072 s | identical: ten seams, 99.9 s |
| Robot welder, test backend, runs 1–4 | 1.699 / 1.776 / 4.596 / 9.318 s | 0.774 / 0.620 / 1.555 / 2.146 s | identical: ten seams, 99.9 s |
| Gantry welder, MuJoCo, runs 1–4 | 27.799 / 104.381 / 89.996 / 261.273 s | 4.094 / 14.529 / 11.330 / 33.406 s | identical: ten seams, 159.8 s |

Every quality record is identical. G17's geometry certificate takes 0.168 s
(`PROCESS_PATH_GEOMETRY_CLEARANCE`, six sections). Handling (23.42 s cycle,
four steps) passes on materia-collision; it was not rerun on the baseline. With
`PROCESS_PATH_PROFILE=1` the runner can fail to parse a record when two
threads print at once (seen on the welder); the runs above are without it.


### PP3 close-out and gantry welder speed (2026-10-14)

Worked directly (no Codex), in the `gantries` worktree on branch `process-paths`, fast-forwarded to
local main `b190f9126`.

**Physical step radii instead of a fixed one cell.**
- What was wrong:
  - A same-branch ladder edge could move each external coordinate and the roll by at most one
    lattice cell per sample.
  - The weld planner spaces its track grid at half the joint-jump limit, so that rule let the track
    move only half as far per sample as the exact jump check allows.
  - The cone axis (tilt 0) connected only to azimuths 0, 1 and n−1 of the first ring, although every
    azimuth there is the same tilt step away.
- The fix: `mk_ladder_request` carries `external_radius[]`, `roll_radius`, `tilt_radius` and
  `azimuth_radius`, each at least 1. `CandidateProblem` derives them from the joint jumps the search
  already enforces, so the lattice never excludes a pair the jump check accepts:
  - an external coordinate moves at most its jump plus any per-sample range shift:
    ⌊(jump + |Δlower| + points·|Δcell|) ÷ min cell⌋;
  - two configurations within their jumps differ in tool orientation by at most the sum of the
    revolute jumps (composed rotations add at most their angles). Roll and tilt radii divide that
    budget by their cell angle. Azimuth uses the chord between axes on the first ring, with every
    azimuth past a right-angle cone.
  - The cone axis connects to every azimuth of the first ring.
  - The coarse corridor scales the radii with its lattice and sample strides.
  - Decision: the earlier close-out text said v_max × Δt. The joint jump is the limit the search
    actually enforces (and is itself drive-derived), so deriving the radii from it is exact. A
    separate speed rule would either duplicate it or exclude pairs the jump check accepts.
- Native tests:
  - the brute-force oracle uses the radii, and its 100 random trials alternate radius 1 and 2;
  - new cases: a two-cell track move (rejected at radius 1, found at radius 2, and kept by the coarse
    pass), the pole rule both ways, the azimuth radius away from the pole, and radius 0 rejected.

**Descartes removed.**
- `small_ladder` already ran the structured DP first and then Descartes, so it is gone and every
  search is the structured DP.
- Deleted: `descartes_instantiations.cpp`, `motionkit_descartes_core`, `vendor/shims`, OpenMP
  lookup, and the `descartes_light` submodule.
- `mk_ladder_result.backend` is 1 (structured) or 2 (corridor).
- `motionkit/haxeon.json` now lists `native/src` as one input so header-only edits trigger rebuilds.

**Corridor gap: not applicable.**
- No production caller passes `CoarseSearchOptions`. Every production search is the exact
  full-graph DP, so the corridor's gap affects no weld.
- The corridor is kept as an opt-in candidate filter feeding the same DP, not a second search. Its
  radii now scale correctly.
- The one approximate production step is the welder's sparse direction ranking, already audited
  (`PROCESS_PATH_VERIFY_DIRECTIONS`, 29 of 29 agree).

**Gantry welder.** Three causes, each fixed at its root:
1. **Direction screening repeated a settled direction.**
   - When one direction had a disconnected or unreachable sparse ladder, both were re-ranked at every
     density.
   - Now each direction densifies alone, and only while a jump or sweep disconnects it. A feasible
     ranking is kept.
   - A path point with no candidate before jump pruning ends that direction's densification, because
     the candidate options do not depend on spacing.
   - When both are feasible at different densities, the sparser one is re-ranked at the finer
     spacing, so the costs compare.
   - Run 4's screening fell to 0.32 s; it was about 52 s in the revision-8 profile.
2. **Trajectory clearance proofs bounded each interval by the whole motion's peak joint speed.**
   - `TrajectoryClearanceProof` now also takes each joint's true range over the interval (the
     Bernstein hull of the polynomial segments restricted to it) and uses the smaller bound.
   - Test: 200 random polynomials of degree 1–7 lie inside their hulls, and sub-interval hulls never
     widen.
   - The depth-limit test now uses a 2.4 rad base swing, because the exact range closes the old
     0.4 rad move in one interval.
3. **Per-call displacement bounds used the hull's distance from the link origin as the rotary
   lever.**
   - Found with a temporary trace: the deepest intervals were `switchTriggerYRight` against
     `screwYRight`. The Y screws are coupled at about 2,000 rad/m, and their half-length served as
     the lever, reserving about 16 mm for micrometre motion.
   - PP8 had fixed this for `ClearanceMotionEnvelope` only.
   - `ClearanceMotionBounds.hull` now applies the same rule (perpendicular lever to the first rotary
     axis below fixed attachments; upstream joints keep their reach), and
     `CollisionClearance.displacementBounds` uses it.
   - Tests: the per-call bound for the 2 m shaft coupled at 2,000 rad/m is below 12 µm, and 50
     audits against exact hull motion pass. The existing 100 coupled audits run through it too.
- `PROCESS_PATH_TRAJECTORY_CLEARANCE` profile records report each proof's queries, seconds and
  whether it closed.

**Numbers** (same host, one run each, not quiet):

| Case | main `b190f9126` (materia-collision) | Now | Quality |
|---|---:|---:|---|
| Gantry welder, MuJoCo, runs 1–4 | 4.09 / 14.53 / 11.33 / 33.41 s (63.4 s) | 0.54 / 0.96 / 1.99 / 3.35 s (**6.84 s**) | identical: ten seams, 159.7 s cycle, 5 mm legs, no clearance violation |
| G17 track weld, MuJoCo | 7.48 s | **6.65 s** | identical: 232.5 s cycle, 0.778094 rad margin, 2.5576 m travel, 5 mm leg |
| Robot welder, MuJoCo, runs 1–4 | 0.72 / 0.74 / 1.41 / 2.07 s | 0.29 / 0.13 / 0.31 / 0.60 s (**1.33 s**) | ten seams, legs 4.9–5.0 mm; cycle **98.2 s** (was 99.9 s) |
| Robot welder, test backend | 0.77 / 0.62 / 1.56 / 2.15 s | 0.28 / 0.12 / 0.27 / 0.55 s (**1.22 s**) | same |

- The robot welder's cycle moved from 99.9 to 98.2 s because the wider step radii admit routes the
  one-cell rule excluded.
- Targets met:
  - gantry welder ≤ 9.63 s (now 6.84 s);
  - robot welder ≤ 29.37 s / ≤ 22.92 s (now 1.33 / 1.22 s, about 220× PP0);
  - G17 < 15 s (now 6.65 s, single non-quiet run).

### PP6 external-axis search option; default-planner blocker found (2026-10-14)

`CandidateSamplingOptions.searchExternals`.
- An external axis without an explicit range searches its whole planning range on a grid anchored at
  the seed, half a jump apart, or one turn for an unlimited rotary axis. Holding at the seed stays the
  default for station-holding moves (the handling runner).
- The weld planner uses the option instead of its own copy of the rule.
- Planner option copies (`withPinStart`, `withConfiguration`) keep every field.
- Refinement adopts a pinned start rather than re-solving the authored first pose. The start already
  meets that pose within tolerance; the re-solve moved it by that residual (4.9 µrad).
- Results unchanged on G17, the robot welder and the gantry welder. The redundancy suite passes (773)
  and ProcessKit passes.

**Making the structured planner the default for external-axis and positioner groups (planned) was
tried and backed out.**
- On `testCoordinatedExternalAxes` (rail + 6R + turntable, a 32-sided circle), the external lattice is
  half a jump apart (0.25 rad), but each side needs 0.196 rad of turntable. The turntable alternates
  0.25 / 0 and the arm absorbs the rest: 1.64 rad of arm motion against 4.77 rad of turntable, where
  the test requires under a tenth.
- G17 does not show this: the drive-aware QP refines its externals continuously. Without drive data,
  refinement fits an interpolating spline through the quantized lattice values, so the staircase
  stays.
- Defaulting now would regress any program compiled without drive data. MissionPlayer's arm programs
  are an example; today they get `RedundancyResolver`'s continuous solution.

**Needed first: a de-quantizing refinement mode (PP-D11's second implementation).**
- The ladder chooses the cell; the continuous solution lies within half a cell of it.
- Minimize curvature (and, where present, the drive terms) subject to |x(sᵢ) − routeᵢ| ≤ cell/2, a
  pinned start, joint limits and the existing linearized arm rows.
- Use the banded QP solver with band bounds in place of the current route/seed weights.
- Then make the structured planner the compiler default for every non-swivel serial group.
- `RedundancyResolver` then serves only the discrete-pose `solvePath` API and seven-axis swivel arms
  (until the SEW lattice). `ExternalAxesParameterization` can go once `solvePath` for external groups
  also uses the ladder plus this refinement.

### PP6 default planner for external axes (2026-10-14)

The design is PP-D13. What changed:
- **Native:** `mk_refinement_cost`, a squared linear form on a knot's values or rates, added to
  `mk_refine_redundancy`. A new native test recovers a constant-rate turntable from its 0.25 rad
  staircase within 1e-3.
- **De-quantizing refinement:** `ConstrainedRefinement` (renamed from `DriveAwareRefinement`) and
  `AnalyticPathRefiner.constrain` without drive data. Covered by half-cell bands, joint-rate and
  preference costs, adaptive knots, and linearization at the last feasible curves.
- **`CandidateProblem`:**
  - the weighted continuation that places searched external grids;
  - the free-spin lattice centred on the preferred spin;
  - `externalCells`, and the lattice centre per layer;
  - the floor radius bound.
- **`StructuredJointPathPlanner`:**
  - `forGroup`, the default planner: searched externals, external motion at 0.1;
  - `planSamples`;
  - entry and exit rechecks on refined end states;
  - the failure message names the sample.
- **`ProgramCompiler`** plans every non-swivel `ManipulatorKinematics` group with external axes, and
  every EAIK group, through `forGroup`. Seven-axis arms keep `RedundancyResolver` and
  `SwivelParameterization` until the SEW lattice.
- **`ManipulatorKinematics.solvePath`** (external groups) and **`EaikKinematics.solvePath`** use
  `planSamples`. `ExternalAxesParameterization` is deleted.
- **`JointPathPreferences`:** costs per metre; posture over arm joints only. `HandlingPlanRunner`
  states its spin preference on the solver.
- **Tests:**
  - `testCoordinatedExternalAxes` passes on the default planner. Its rail + 6R + turntable circle
    turns the turntable while the arm stays within a tenth of it.
  - `testExternalPathPosture` now states the per-metre objective on a 0.5 m stationary path, where
    the preference outweighs unwinding. On a 5 cm path the weighted optimum unwinds only part way,
    which is expected.
  - `testConeAndRedundancy` passes on the ladder: track + XYZ + C, C ±0.2 rad, a free spin reaching
    the preferred 0.2 rad limit.

**Numbers** (single unprofiled runs, loaded host):

| Case | Before | Now | Quality |
|---|---:|---:|---|
| G17 track weld | 6.65 s | 7.11 s | same cycle 232.5 s; margin 0.790 rad (was 0.778); travel 2.546 m |
| Robot welder MuJoCo | 1.33 s | 1.32 s | identical: ten seams, 98.2 s cycle |
| Robot welder test backend | 1.22 s | 1.69 s | identical |
| Gantry welder | 6.84 s | 7.53 s | identical: ten seams, 159.7 s cycle |

All within the PP8 targets.
- **G17:** about 0.5 s goes to the continuation over 1,424 samples. The route changed slightly
  because the track grid now follows the continuation, and the posture margin improved.
- **Welders:** these are single runs under load 7–9. Their routes are unchanged, but the timing
  differences have not been re-measured on a quiet host.

### PP9 toolpath runner and remaining deletions (2026-10-14)

- **`ToolpathPlanRunner` is not migrated.** Its only users are the excavator skills (dig, grade,
  dump): a 4-DOF arm whose tool yaw is fixed by the bucket's position (swing = atan2(y, x)).
  - A FollowPath interpolates orientation between waypoints, so its interior poses are unreachable
    for that arm.
  - No `OrientationPolicy` says "yaw follows the swing", and full orientation over-constrains it.
  - The runner keeps its per-waypoint joint moves until there is a policy for a rotation that is
    free about a base axis. That policy, and blended joint moves in the meantime, are the user's
    call.
- **Point-by-point path IK stays** for solvers with no redundancy to choose:
  - exact maps (`AxisKinematics`, CoreXY, logical axes);
  - non-redundant `ManipulatorKinematics` groups without external axes and other than six joints
    (the excavator, five-axis arms), which hold the seed's branch.
  - Every six-joint arm and every group with external axes uses the ladder.
- **`RedundancyResolver` and `SwivelParameterization` stay** for seven-axis swivel arms until the
  SEW lattice ("Later").
- `PathConfigurationSelector`, Descartes, OPW and `ExternalAxesParameterization` are deleted.

### Final benchmark table (2026-10-15)

Against PP0's original planner, after the unified refinement and limit clearance (PP-D13). Single
unprofiled runs on a loaded host (load 7–9 from other sessions); G17 was not re-measured as the median
of 5 quiet runs.

| Case | PP0 | Now | Target | Quality |
|---|---:|---:|---:|---|
| Robot welder, MuJoCo | 293.70 s | 1.54 s | ≤ 29.37 s | ten seams, legs 4.9–5.0 mm, cycle 97.7 s (was 98.2 s) |
| Robot welder, test backend | 229.15 s | 1.60 s | ≤ 22.92 s | same |
| Gantry welder, MuJoCo | 96.35 s | 8.19 s | ≤ 9.63 s | ten seams, 5 mm legs, cycle 159.7 s (PP0 182.3 s) |
| G17 track weld, MuJoCo | 161.04 s | 8.45–10.12 s | < 15 s | 2.6 m, 5 mm leg, margin 0.879 rad (≥ 0.775), cycle 232.7 s (≤ 248.43 s; PP0 236.6 s), travel 2.499 m |

G17's range is three runs on the final code (8.45, 9.43, 10.12 s), beside other sessions' MachineKit
suites. Before limit clearance the same host gave 7.1–8.1 s, so clearance appears to add 1–2 s (load confounds it).
The gantry welder ran 7.27 s before limit clearance on its two wrist joints.

Wall finishing and arm handling were not re-timed here. The full suite runs their missions.

