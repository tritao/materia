# Online motion and jerk

J7 times exactly affine process paths through the existing TR3/certification/
lowering/integer-clock/device chain. Piece 1 printers and non-affine machines
retain TOPP-RA; J3 is deferred. Ruckig handles free state-to-state motion and
scalar path timing where specified. Printer adoption of J7 is Piece 2.

Packages involved: `motionkit` (generator, certification, lowering), `robotkit` (runtime submission,
stops), `app` (MissionPlayer force search, jog), `machinekit` (example acceptance).

## Division of responsibility

| Job | Planner |
|---|---|
| Timing a given path (print, toolpath, seam, certified transfer), including feed hold, starvation and stops on that path | J7 for exactly affine machines; Piece 1 printer/non-affine TOPP-RA; J5 published stops where jerk-certified |
| Free motion to changing targets: jog, teleop, force-search approach, visual or seam-tracking corrections, stopping free motion from any state | Ruckig |
| Jerk on long paths | OM-R1 (required since 2026-10-20) |

- **Stops on a path stay on the path.** Feed hold, stream starvation and stop requests during a process path
  currently brake with TOPP-RA's controllable sets and TR3's safe-stop windows; J5 adds jerk-limited braking
  on the scalar path parameter. Ruckig never takes a
  process path off its geometry (no bead, seam or cut leaves its path to stop).
- **Certified routes retain their geometry.** J7 and J3 time the admitted path; J5 uses Ruckig only on its
  scalar parameter. Joint-space Ruckig is used where motion has its own collision admission (free space,
  small corrections inside a checked envelope).
- **One downstream pipeline.** Ruckig output is piecewise polynomial; it goes through the same continuous
  certification against the caller's original limits, polynomial lowering, integer clock and device
  compilation as TOPP-RA output. No second execution path.
- **TOPP-RA fork scope.** Fork changes remain robustness, speed and streaming within TOPP-RA's formulation,
  upstreamable where generic. State-to-state generation and jerk are not added to the fork.

## Decisions

- OM-D1. Ruckig community edition (MIT), vendored as a submodule like TOPP-RA. Ruckig Pro (commercial:
  waypoints, intermediate positions) is not used; anything needing waypoints is a path and goes to TOPP-RA.
- OM-D2. Limits come from the same sources as path timing (motor-derived joint limits, motor-space rows where
  applicable); jerk limits are explicit per drive, with provenance like other assumed drive data.
- OM-D3. Multi-axis moves use Ruckig's time synchronization; phase synchronization (straight line in joint
  space) when the collision admission assumes a joint-space line.

## Steps

**OM0. Survey.** Every place that currently hand-builds short reactive motion or stops free motion
(force search's streamed chunks in `MissionPlayer`, jog, starvation stops of free motion, any retargeting),
with its current behaviour, limits and tests. Record jerk/acceleration at the drives for each as the baseline.

**OM1. Vendor and wrap.** Ruckig submodule; a MotionKit online generator taking current state (position,
velocity, acceleration) and target state with limits; output as polynomial segments; continuous certification
against the original limits; typed failure reasons. Native tests including mid-motion replanning with nonzero
acceleration (no acceleration jump at the replan).

**OM2. Runtime integration.** Submission through the existing executor and integer clock; retargeting replaces
the unexecuted suffix atomically with revision tokens, like TR3 window retirement.

**OM3. Stopping free motion.** Jerk-limited time-optimal stop from any state for jog and free moves; process-path
stops are unchanged (TOPP-RA/TR3). Test both, including that a stop during a process path stays on the path.

**OM4. Force search.** Replace the hand-built streamed chunks with the online generator; same limits and
tolerances, force-search result unchanged within its existing bound, smoother drive acceleration recorded.

**OM5. Live retargeting.** Jog/teleop from the editor and a seam-tracking correction inside a checked envelope;
latency and drive jerk recorded.

**OM-R1. Research: jerk on paths.** TOPP-RA's per-stage LPs are convex only up to acceleration. Evaluate
jerk-limited path timing (third-order TOPP variants, iterative convexification, or certified post-smoothing
against our current pressure-advance/shaping/lowering chain) on the printer corner, Paint and weld seam cases.
Named post-smoothing candidate: MoveIt 2's Ruckig smoothing (Ruckig between consecutive timed waypoint states,
slowing segments until jerk limits hold). It does not preserve geometry between waypoints, so on process paths
it is admissible only with a continuously certified deviation bound taken from the process tolerance (bead
width, seam tolerance, cutter allowance), recertification against the original limits, and measured added
time and drive jerk versus no smoothing. TOTG is not a candidate: TOPP-RA covers it and keeps exact geometry,
general constraints and streaming. Adopt only with continuous certification and measured benefit at the drives;
otherwise record the result.

**OM-R1 is now required (2026-10-20), driven by the sheet router.** The router's motion-error screen
(`machinekit/examples/sheet-router/fem/README.md`, commit 1ba79b551) shows the tool error comes from
TOPP-RA's acceleration steps, not from structural frequency. On the 26 Hz gantry, TOPP-RA contours give
0.073 mm contour / 0.085 mm rapid-to-cut residual. A 40 Hz structure still gives 0.084 / 0.037 mm.
Jerk-limited motion gives 0.011 / 0.008 mm. Deliver:
- Jerk-limited path timing for process paths (CNC contours first), keeping exact geometry, or certified
  post-smoothing with the deviation bound above.
- An optional per-axis input shaper (ZV/ZVD) stage in the same certification and lowering chain, tuned from
  measured modes. ZVD on TOPP-RA gives 0.026 / 0.004 mm for 38 ms per move and holds under ±15% frequency
  error; ZV does not.

Acceptance: the router's governing-pose contour and transition cases at ≤ 0.05 mm motion error with the
added cycle time reported, plus no regression on the printer corner, Paint and weld seam cases. The router's
SR13/SR16 control steps depend on this.

**OM-R1 breakdown.** Axis jerk along a path is `q''' = q'·s''' + 3·q''·s'·s'' + q'''(s)·s'^3`. It has two
independent sources, and each needs its own fix:
- **Timing (`s'''`).** TOPP-RA stages have constant path acceleration, so `s''` jumps at every stage join. No
  TOPP-RA constraint can bound this.
- **Geometry (`q''` jumps, `q'''`).** Circular corner fillets and G-code line–arc joins step in curvature. Axis
  acceleration then jumps by `κ·s'^2`, whatever the timing.


Steps:
- **J0. Measure.** Add axis jerk to continuous certification and the plan report. Record baselines on the
  router contour, printer corner, Paint and weld seam cases.
- **J2. Curvature-continuous corners.** `CornerBlender` emits G2 blends (clothoid pair or the existing
  `QuinticBlend`) within the same tolerance budget instead of circular fillets. Unavoidable curvature steps
  (line–arc joins from G-code) get a short in-tolerance clothoid transition. Where no transition fits, the junction speed cap is zero: a nonzero curvature step at nonzero speed
  cannot have finite continuous jerk. Retain the authored geometry and time both sides from/to rest.
- **J7. Affine jerk-limited look-ahead (main affine route).** Select this route exactly when
  `KinematicsSolver.affineMap()` returns an `AffineJointMap` (Cartesian, CoreXY, routers and gantries).
  This takes over printer AM5b item #10 (original specification: `f780c6b8f`).
  - Derive constant straight-piece velocity, acceleration and jerk bounds from its direction against every
    joint row and motor-space row, including CoreXY motor bounds on `|vx ± vy|`. On arcs include
    centripetal acceleration `v²/r`, centripetal jerk `v³/r²`, and the axis-row bounds.
  - Plan J2's curvature-continuous blended path with backward/forward look-ahead using jerk-limited braking
    distances for junction speeds. Use closed-form seven-segment S-curves or 1-DOF Ruckig on path distance.
  - Streaming windows look ahead into the next window's slow spots; safe-stop tails remain rest-feasible
    as TR3 requires. J1's rapid and exact-stop straight timing folds into J7 unless required earlier.
  - Keep affine straight pieces linear in path distance and compose directly with the time law (at most
    degree five), without a quintic-Hermite path fit. For arcs/blends subdivide into short modest-degree
    output pieces or retain exact arcs; do not expand degree-25 monomial compositions in production lowering.
    Include long high-speed straight and translated tiny-arc cancellation fixtures. If any high-degree
    composition remains, report its basis, coefficient range, certification/lowering CPU and segment count.
  - Emit the same polynomial segments through continuous certification (including J0 jerk), lowering,
    integer clock and device compilation. Torque, stall-margin and deviation PlanChecks stay unchanged.
  - Use a continuously certified jerk-feasible reference for the same geometry and physical limits.
    J7 acceptance is within 5% of the converged offline Ruckig-on-distance reference; report its
    search/grid limitations and retain TOPP-RA timing separately for information. Record cycle time, planning
    CPU and peak memory against TOPP-RA, including the printing gate. Piece 2 printer adoption requires:
    planning CPU below matched TOPP-RA, cycle within **1%**, worst-window throughput **>=2x**,
    no accuracy regression and no new PlanCheck findings or joint/motor limit violations. Original AM5b #10 targets (**10×** planning including worst 10 s window, **0.5%**
    cycle, **5%** shaping overhead) remain an open performance follow-up and do not block landing.
    Historical shaping overhead is **5.730492%** (current cube **5.658398%**);
    the benchmark reports the missed original target. Printer shaping is opt-in and off by default.
- **J3. Non-affine time-law filter.** Arms, welder, tending, Paint and non-planar printing keep TOPP-RA. Where jerk matters, filter s(t) with a twice-applied causal moving average of width
  `T >= 2 A_s / J_s` for a source with `|s''| <= A_s`. This keeps the tool on the same geometry.
  - The two boxes have triangular kernel `h`, with `max(h)=1/T` and `integral |h'|=2/T`.
    Hence `|s'''_filtered| <= 2 A_s/T`; a reversal from `-A_s` to `+A_s` attains that bound.
    The former `A_s/J_s` draft width could admit twice the scalar jerk and is not an implementation target.
  - Derive the scalar allowance from the complete joint chain rule:
    `q''' = q_s s''' + 3 q_ss s' s'' + q_sss (s')^3`. Bounding scalar jerk alone does not
    certify curved/non-affine joint motion; retain the joint and path/feed certificates.
  - Anticipate speed caps using a certified transport distance. With a global source speed bound
    `V_s, max`, every contributing source position lies within `T V_s, max` of the filtered position:
    the Lipschitz bound integrates `|tau-u|` against the triangular kernel, whose maximum over
    `u in [0,2T]` is `T`. A local instantaneous `s' T` is not this global bound. Use tighter certified
    position-dependent transport where available; retain the complete `2T` history for execution.
  - Certify velocity, acceleration and jerk continuously; the existing stretch is the fallback.
  - Streaming carries centroid delay `T` and full support/tail `2T`. TR3 safe stops include the complete
    filter history and tail. Implementation and cycle/CPU evidence remain pending after J5.
- **J4. Shaping.** Add ZVD to `InputShaper`. Allow shaping on s(t) (geometry-exact; equal to per-axis shaping
  on straight lines) as well as per axis. Tune from measured modes.
  - Optimise router jerk against the **worst** damping/frequency corner, per bed, rather than
    installing the conservative finite-move modal bound as a fixed planning value. Raise J toward
    a stated 0.04 mm design target (0.05 mm budget), capped by the sourced drive limit.
  - Compare cycle time at worst-case error <=0.05 mm for unshaped optimised J, ZVD with higher J,
    and ZV only if it passes the full ±15% frequency/damping sweep. Include higher modes and
    shaping tail time. Recommend the fastest passing policy separately for each bed.
  - Report the current-jerk worst-case contour/residual corner before optimisation. Re-tune all
    selected values after SR6-C tap-test/drive measurements; computed modes remain unmeasured.
- **J5. Publication-time braking and executor feed scaling (approved redesign).**
  - Every published window carries its ready, jerk-limited, continuously certified
    path stop and complete shaping history. TR3 safe-stop feasibility includes this
    stop. On hold the executor/device selects it at the next owner tick; no host
    planning, bridge solve, retry anchor or lowering occurs on the request path.
  - Hold onset is request-to-device braking activation **<=10 ms**, measured over
    every owner-tick phase with production windows and dispatch. Report stopping
    time separately. Preserve exact geometry and the scalar V/A/J certificate.
  - Overrides **0 < k <= 1** scale the executed path clock. A jerk-limited filter
    moves k to its target. Certify the complete chain rule, including k-dot and
    k-double-dot, with an explicit derivative reserve: constant-k scaling alone
    (v k, a k², j k³) does not certify changing k. Request-to-effect **<=50 ms**
    across all window phases. Revision tokens retire obsolete window work.
    Apply the override once: compile nominal feed and retain executor k across
    publications and Held restarts; do not also scale the resumed source law.
  - Overrides above 100% are capped at **100%** for this landing; report the cap.
    Resume from certified Held uses the normal planner with Ruckig on s.
  - Remove superseded on-demand stop preparation, moving-bridge splice reserves,
    retained generating-limit tables and retry anchors once unused. Keep applicable
    geometry, shaping, scalar-certificate, ownership, cancellation and resume tests.
  - Work with either ns polynomial device execution or servo-rate evaluation of
    time law/geometry. The RKD6 execution-model decision remains router SR16 work.
- **J6. Acceptance.** Rerun the router dynamic-error screen on real multi-axis contours with arcs and blended
  corners, replacing the straight-edge probe. Target ≤ 0.05 mm, with cycle-time cost reported. The printer,
  Paint and weld cases must not regress.
  - J5 operator-latency gate: worst-phase feed-hold braking onset **<=10 ms** and feed-override effect
    **<=50 ms**, measured in simulation with production streaming-window sizes and revision-token retirement.
    Report both worst cases explicitly alongside the router error/cycle-time and machine regression evidence.

Not candidates for process paths:
- per-axis Ruckig on contours (leaves the geometry);
- MoveIt-style Ruckig waypoint smoothing without a certified deviation bound.

All outputs are polynomials that go through the existing certification, lowering, integer clock and device
compilation; there is no second execution path. Per-drive jerk limits need real values (OM-D2) instead of the
`25 × acceleration` placeholder. Implementation order: **J0 -> J2 -> J7 -> J4/J5 -> J6**. J1 folds into J7 unless needed earlier;
J3 applies only to non-affine machines and must land before their jerk-dependent acceptance checks.

**Order.** OM0 -> OM1 -> OM2 -> OM3 -> OM4 -> OM5; OM-R1 independent. Starts after 3d-printing lands;
independent of `sim/sim/plans/FIDELITY.md` and the pellet printer, so it may run in parallel with them.

## Approved two-piece landing (2026-10-25)

Piece 1 lands the current conservative router J7 implementation. Do not start
clock-admission redesign on this branch. The 2600 panel remains 11.612 s:
shared hold/override reserve adds 5.169671 s and Held restart adds 1.167266 s.
The reserve breakdown is recorded in OM_R1_RESULTS.md (`2d14b53d5`).
Braking-following error of 0.079/0.099 mm is a router-study machine issue
(computed, unmeasured Y mode near 27 Hz), not a landing gate.

Printer production timing returns to TOPP-RA for Piece 1. J7 printer adoption
remains Piece 2: CPU below TOPP-RA, cycle within 1%, worst-window throughput
at least 2x, and no accuracy regression, including the six local counterexamples.
Any printer J7 selection lands disabled. Paint and weld retain TOPP-RA.
Piece 1 printer acceptance is no regression against matched main on the TOPP-RA
default; the absolute 2x worst-window gate belongs only to Piece 2. Record
interleaved CPU ranges and printed cycle times. Extra timing sections must have
an explicit correctness justification or be removed from the TOPP-RA route.

Finish S0 only, merge main and the rebased haxeon fixes, and run the merged
MotionKit, MachineKit, app-player, printer and router suites once. Report the
merge SHA, SDK tip, assertion counts and any failure output before landing.
The coordinator performs the shared-main and shared-haxeon fast-forwards;
this branch does not touch those checkouts or push.

After landing, separately assigned work is: clock-admission redesign (three-day
budget; one-page design and deletion/addition estimate before implementation),
printer J7 adoption, and S1–S5 one phase at a time. The open-ended goal ends.

## Current status and remaining gates

Acceptance evidence precedes further production cleanup (user-approved 2026-10-23).
The curved-panel screen is complete conditionally; final integration is not accepted.
Measured results, immutable export paths and limitations are in
[OM_R1_RESULTS.md](OM_R1_RESULTS.md). Investigation history remains in git.

| Step | Status and acceptance |
|---|---|
| J0 | Continuous axis jerk/seams (`b843decc7`), explicit drive provenance and machine-coordinate clock admission. TOPP-RA's approved exception stays explicitly jerk-unchecked; V/A enforced, J7 flags refused (`56aaf27ad`). |
| J1 | Folded into J7. |
| J2 | G2 tolerance-bounded blends/rest at unavoidable curvature steps (`58ac3f5f7`); TOPP-RA keeps tangent blending (`a2b7dd6a2`). |
| J7 | Affine route (`40bd7ab40`); quarter arc +0.718% against jerk-feasible reference, within 5% gate. Printer adoption remains Piece 2. |
| J3 | Non-affine filter deferred; unused prototype removed. No non-affine jerk acceptance implied. |
| J4 | Conditional finite-search policies: 2600 ZV, 5.270061293 s / 0.038807599 mm; 3150 unshaped, 5.777883161 s / 0.038190305 mm before publication reserve. Retune after SR6-C. |
| J5 | Published ready stops, capped executor override and normal-planner Held restart; worst-phase HOLD 8 ms / override 11 ms in frozen serial simulation. Hardware timing unqualified. |
| J6 | Frozen 186 histories / 167958 uncertainty cases pass contour/handover/rest residual (worst 0.031770 / 0.001774 / 0.015287 mm). Braking following 0.099402 mm is a router-study issue, not a Piece 1 gate. Bounded runtime qualification is recorded; final-drift compile and the enclosed-mill sourcing/SDK coordination remain open. |

## Curved acceptance scope

The preserved policies run through J7, J4, published windows, hold/resume and<=100%
override in the Cartesian host executor. The grid includes 18 frozen XY poses,
arc/blended corners, request phases and 100% restarts. Nominal/hold-resume/override+
hold-resume:2600 **11.612/12.225/12.235 s**;3150 **10.283/10.896/10.906 s**.
Jerk-ignoring matched TOPP-RA is **4.100338090 s**. Added nominal time versus TOPP-RA is
**682.878/562.060 ms per authored move**. The results record separates source jerk,
shaping and reserve; do not call all of it unavoidable jerk cost.
The stricter braking following excess is mostly tangential Y lag near the computed
27 Hz mode. Report it rather than extending motion mechanisms to hide failure.

J4-compatible histories, manifests and hashes are ready for the router session:
`build/om-r1/j6-executed-pose-grid/INDEX.json`,
`build/om-r1/j6-executed-phase-grid/INDEX.json`,
`build/om-r1/j6-full-feed-resume/INDEX.json`.
Combined record:`build/om-r1/j6-acceptance-summary.json`.

## General physical clock admission

Apply the physical rule from `d5e64314a` / `b907fec7b` generally, removing narrower
exceptions it subsumes. Physical drive limits do not change. Allocate **1 nm**
(1/50000 of the router's 0.05 mm budget) per acceleration-step event. Include
undamped overshoot: `error <= 2 |Δa| / ω_min²`. With multiple modes, use
`G_axis = Σ ||residue[:, axis]|| / ω_mode²` and
`Δa_allow <= min(1e-9 ω_min²/2, 1e-9/[2(G_x+G_y)])` for simultaneous XY steps.
Computed/unmeasured 33637d0f1 modes, frequency ±15% and damping 0.5–3%, give
**6.49348287689e-6 / 7.63581998126e-6 m/s²** for 2600/3150 respectively.
Other machines/coordinates need their own modal/unit mapping and provenance;
these Cartesian values cannot be reused as motor radians.

Physical allocations are distinct per native coordinate, separate from numerical
C2 tolerances. `ClockStepCoordinate` carries identity, units, coefficient quantum
and provenance; `ClockStepAdmission` snapshots indexed rows, with null rows left
on ordinary checks. Named compilers reject reordered/missing identities. A quantum
larger than the allocation refuses. The native limits layout and nested clock
reserve changed; MotionKit, Trajectory and runtime must be rebuilt together.
The policy belongs to the compiled machine blueprint, not a generated window.
The shared TrajectoryKit policy reaches planner limits, runtime source admission,
decoded-wire admission and terminal-rest checks. Retarget the <=4-tick count to
the actual executor quantum; transform acceleration units for actuator/tick-time
rest certification. No policy is synthesized for unknown machines. API15/37 and
the new complete runtime blueprint layout require matching rebuilt providers.

Admission must account for the executed coefficient resolution. RKD6 revision16
uses binary32 c1..c5 in local seconds; at A=3 m/s², ratio R=1, the c2 spacing
corresponds to **2.38418579102e-7 m/s²**. Bound complete endpoint arithmetic and
clock rescaling too. If executed resolution exceeds the physical allocation,
refuse the binding/representation. An explicit physical acceleration-step budget
is binding even when `J × executor_tick` is larger: neither that generic clock
allowance nor a separate continuity comparison tolerance is added to the budget.
For groups of at most **four executor ticks**,
bound total absolute jerk integral and acceleration seams by the physical step
allocation; opposite spikes cannot cancel. Keep strict V/A on short groups and
strict pointwise V/A/J on all longer spans. Retain combined modal-history checks
for repeated events; the per-event allocation alone does not prove a whole run.

## S0 production landing gates

Architecture review S0 (`579a9d004`, SIMPLIFICATION.md) is the approved scope;
S1–S5 remain after landing.

- J7 production executors use `PublishedPathClockSettings`; players do not pass
  `PathControlSettings`. HOLD calls executor.hold; certified override calls
  executor.setFeedOverride capped at 1; resume uses restartHeld and the normal planner.
  Piece 1 TOPP-RA printers use ordinary executor hold/resume and reject non-100%
  override with “needs J7 timing”, covered by an actual player regression.
  Certified printer override returns with Piece 2 J7 adoption.
  Piece 1 TOPP-RA plans carry jerkUnchecked: no jerk certification, including
  polynomial interiors; V/A remain enforced. J7 published plans reject that flag.
  Keep only a cheap unclaimed jerk summary on the TOPP-RA route.
- Remove superseded on-demand control types/compiler/planner/executor/runner
  methods and speedScale plumbing. Retain geometry, shaping, scalar certificate,
  ownership, cancellation and resume tests on the published route.
- Remove tests-only mk_path_change_speed and unused path_time_filter.hpp until J3.
- Report the actual net code/test/build line delta after integration, rather than
  summing overlapping preliminary checkpoint counts.

The named S0 wiring/removal commits have net -2008 non-Markdown code/test/build
lines (730 added, 2738 removed). Keep geometry, scalar-certificate, ownership,
shaping and resume coverage. Bounded runtime validation passes the recorded scope; final-drift compile and explicit integration blockers remain. Historical
checkpoints and exact audit scope are in OM_R1_RESULTS.md.

## Integration and landing

1. Preserve the general sourced physical-admission rule and strict longer-span
   limits. No local clock-derivative/horizon redesign on this branch.
2. Rebase required SDK fixes onto current Haxeon main, format and test the result.
   Merge main into this worktree, reconciling projection/stopped-clock fixes and
   preserving both sets of regression tests. Capture exact commits/providers.
3. Run merged MotionKit/native, MachineKit, app players, printer, Paint/weld,
   ToolpathKit, mill/router missions and router sampler checks with one worker.
   Keep the resource guard and 4 GiB disk floor; never rebuild OCCT.
   Final-merge qualification follows the 2026-10-29 bounded set: compile affected
   projects, MotionKit, RobotKit/trajectory native, SDK, printer/router, MillMission
   and app cases affected by content resolutions; do not repeat the full app sweep.
   Use one heavy job and measured peak + 2 GiB reserve; on an earlyoom kill,
   report available RAM, restore 4 GiB reserve and retry once.
   Final drift is one small merge followed by compile-only validation.
4. Piece 1 unchecked TOPP-RA runs main's stages: keep J7-only C2 refits, jerk
   work and certificate bookkeeping on the checked route. Trace the layer-2
   refusal first, then run three fresh interleaved pairs. Accept median CPU
   within 5% of main and record the residual; otherwise list and remove remaining
   branch-only stages from this route, without other tuning. Record cycle and
   section counts. The prescribed single profile is complete; the absolute 2x
   throughput gate remains Piece 2 only.
5. Final merge e98ae51c3 integrates main `0427ad666`; tested SDK `ba9ca159` is based on
   the requested `71021fc8` pin. Live SDK main `6cfdbe01` contains an unpinned platform
   API rewrite and is not an ancestor: coordinate that dependency before any FF.
   Enclosed-mill explicit drive bandwidth/jerk sourcing remains pending; no default.
   Report merge SHA, rebased SDK tip, assertions/cases, failures, cycles, motion
   errors, latency, CPU and remaining limitations before landing. The coordinator
   performs shared Haxeon-main then parent-main fast-forwards. No shared-checkout
   changes or push here. Delete the branch only after coordinated landing as directed.

After landing: separately assigned three-day clock-admission task with a one-page
pre-implementation design/deletion estimate; Piece 2 printer adoption; S1–S5 one
phase at a time. Split path.cpp after landing. Non-affine J3 and original AM5b
10x CPU / 0.5% cycle / 5% shaping targets stay open. Router SR16 resolves ns
polynomials versus servo-rate execution before RKD6 freeze; SR6-C replaces assumed
drive/computed-mode data and requires retuning. Detailed evidence and current
qualification status belong in [OM_R1_RESULTS.md](OM_R1_RESULTS.md).
