# Real-time simulation preview

The desktop editor should play a prepared cell at real speed, with the actual physics, wired
controllers and collision checks, while staying responsive. This was part of sheet metal SM14
until 2026-10-16. It moved here because the limits are shared: the bending, tending and
welding cells all run through the same MuJoCo session, CollisionKit queries, route planning
and app frame loop, so the work belongs to those packages, not to one cell.

Packages involved: `app` (preview, mission player, frame loop), `simkit` (MuJoCo session),
`collisionkit` (narrow phase, bounds), `motionkit` (route search and certification).

## Contract

- **Preparation** (route search and certification before Play) is reported separately: visible
  progress, cancellable, a bounded failure outcome. It is not counted against real time.
- **Playback** at 1× over a full uninterrupted cycle: simulated elapsed time tracks wall time
  within 5 %.
- **Rendering** sustains 30 frames/s; 95th-percentile UI response below 100 ms. Pause, Step,
  Reset and Stop stay responsive.
- **State shown:** named preparing / planning / executing / waiting-for-input / failed states,
  simulated and wall elapsed time, playback ratio.
- **No substitutes:** the accepted physics timestep, collision margins, geometric checks and
  controller behaviour stay as they are. No animation-only playback, skipped physics,
  disabled checks or fast-forward presented as real time. A stale route is never executed:
  if the actual state needs a new route, the cell holds safely and shows why.
- **Measured honestly:** on the reference workstation with heavy jobs paused or their load
  recorded, the build/backend and monitor power state recorded. A headless cycle, a lifecycle
  test or a screenshot is not acceptance. Rendering rate and physics progress are separate
  checks, so frame rate cannot hide slow simulation.

## Known so far (2026-10-16, from SM14 work)

- P1 bending cell on the desktop: about 30 frames/s, but 50.96 simulated seconds in 179.99 wall
  seconds (0.28×), still in the bend step. An earlier run reached 0.20×.
- A forming-phase profile is dominated by native collision and BVH work under actuator input
  calculation and `mj_step`. `cbc144087` reuses fresh collision state across actuator input
  updates; `7b95e1e68` prunes non-dynamic body pairs; `2d0281a28` allocates narrow-phase solvers
  only for queried pairs.
- A long wait on P2's first `moveVia` spent 42–48 % of CPU in CollisionKit. Relative collision
  bounds cut one transfer search from 23.06 to 3.89 wall seconds with the same route.
- A powered-off (DPMS) monitor throttles GTK frame delivery to about one frame per two seconds;
  with the display awake the preview renders 30–45 frames/s, about 60 on a virtual display.
- A split-step MuJoCo candidate kept states identical but slowed the moving-base fixture
  (1.57/1.73 s to 1.96/2.47 s), so it was not adopted.
- The preview shows `rebuild pending` during runs; its invalidation cause is not known.

## Steps

**RP0. Reference benchmarks.** A headless benchmark that steps a prepared cell through the
normal player and reports steady-state physics/controller throughput per phase (free motion,
forming, regrip), and a desktop harness that records frame times, UI latency, simulated/wall
time and peak memory with the load and display state. Reference scenes: the P1 bending cell,
the machine-tending cell and the robot welding cell. Explain `rebuild pending`.

**RP1. Physics throughput at or above 1×, headless.** Profile-driven: redundant geometry, pair
traversal, world construction and allocation, only where measurements show them. Every change
compares states and engineering results with the reference (bend angles, follow error,
contacts) and checks the other reference scenes for regressions.

**RP2. Preparation off the UI thread, checked route reuse.** Route search and certification run
in the background. A prepared route records what it depends on (robot and tool geometry, cell
geometry revision, tooling, payload geometry and attachment, measured bend state, start
configuration, collision policy) and is invalidated when any changes. Routes for the expected
successive states are prepared before Play where possible and their assumptions checked at
execution.

**RP3. Desktop pacing.** Rendering decoupled from physics stepping; the named states, elapsed
times and playback ratio on screen; controls responsive under load.

**RP4. Performance regression.** A full-cycle check through the normal preview execution path
that reports misses instead of passing silently.

**RP5. Acceptance.** P1 bending cell, then P2, P3 and P4 once sheet metal SM14f lands, then the
continuous P2→P3→P4 batch (SM14g), then the tending and welding cells, each meeting the contract.

## Desktop trace report

`app/tools/preview-performance-report.py` summarizes the existing `PREVIEW_DESKTOP` output
from the normal desktop capture path (`--simulate --capture-dir=PATH`). It keeps pause/reset
segments separate and reports simulation speed, rendering rate and maximum frame gap. Supply
the tested scene, build, backend, display state and concurrent load; use `unknown` for facts
missing from historical captures.

```sh
python3 app/tools/preview-performance-report.py capture.log \
  --scene bending-P1 --build REVISION-debug --backend MuJoCo \
  --display-state awake --load idle --output report.json
python3 -m unittest discover -s app/tools -p test_preview_performance_report.py
```

The report always leaves acceptance unverified: this trace does not measure UI input latency,
preparation duration, engineering equivalence or full uninterrupted mission completion. A
`stopped` sample can mean Pause and is not a completion certificate. Headless phase benchmarks
and the complete desktop harness remain RP0 work.

## Progress

| Step | Status |
|---|---|
| RP0 | partial: frame-callback instrumentation and checked-in desktop trace report (six regression tests); full-cycle, input-latency and headless phase harnesses open |
| RP1 | open: 0.28× in forming on the P1 cell |
| RP2 | partial: route search reports progress and prepared previews install in the background; validity-keyed route reuse is not done |
| RP3 | open |
| RP4 | open |
| RP5 | open |
