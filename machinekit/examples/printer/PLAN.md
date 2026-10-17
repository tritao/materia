# 3D printing plan

Materia designs, slices, simulates and executes a CoreXY print, and exports the same assembly/job to Klipper.
The next machine is a Cartesian pellet printer with print-then-trim capability. Units are SI internally.
This ledger records each item's design, current decision and useful acceptance numbers. Detailed experiments,
failed attempts and run chronology belong in commit messages; historical evidence remains in git history.
“Complete locally” does not imply published or landed.

## Execution and publication contract

- Continue in the DATA1 `3d-printing` worktree. Preserve unrelated work and do not modify the dirty main checkout.
- No push. Publish HashLink `2fc282253fed199cafee0b9707ed14dee74c7b86` and NativeKit
  `08409c696f304069e646c295afc6847b59dc96cb` before Haxeon `384a0bf2ff4800baeb7325f64fc72a96858c87a8`,
  then Materia. NativeKit and Haxeon's base `7e7a1a8e` are inherited main prerequisites; coordinate their owners.
  Haxeon's own fidelity commits are `2953c2b5` and `384a0bf2`; the ref is `fidelity-byte-storage-rebased`.
  HashLink's own commits are `a46147dd` and `2fc28225`, on `fidelity-external-bytes-rebased`.
  TOPP-RA `558a3404cfd5839ad3539d07e4b5cbd361812848` is unchanged from main and already published on
  `materia`; it retains original forward controls atop cleaned `11a85f364`, with Release/Debug verification.
  The retired `materia-tr2-free-end` branch receives no new commits.
  Future fork changes build on `materia`, with upstreamable subjects/bodies, and remain for the user to push.
- Scope is frozen: finish the checkpoint, commit all own work and stop/report. No PL1, new features or further
  changes to other examples' behaviour. Verify workspace without test cache, unsharded MachineKit, MotionKit
  native/Haxe, printing, every app project-source case, editor and full cube; report the branch's own commits.
- The verification base is local main `7b406da44f0f2b8c199d8f0f7e51f2ff30a605a2`. Coordinate any further
  main advance with the main-repair candidate run; do not silently change this snapshot. Preserve main's
  async simulation Stop, reference-arm, screwdriving and sheet-metal behaviour. Old merge/prototype history is
  consolidated; the reach certificate is regenerated, not hand-merged. Do not merge main or move local main.
- The previous PL0 smoke pass is historical evidence, not proof of the final checkpoint after current changes.

## Architecture

The MachineAssembly and print job own configuration; exporters derive their outputs from them. ToolpathKit
stores deposited bead area rather than a filament E coordinate. Filament diameter and screw calibration belong
to the machine/material. Extrusion is a distance-driven process joint written after geometric IK, not a pose axis.
Heater loops and faults run on the device; the simulator has an explicit thermal plant. Deposition uses the physical
nozzle into the same StockKit model used for CAD comparison and later milling. Moonraker uses documented network
interfaces; no Klipper/Moonraker source is copied. Generic assumed mechanics remain labelled as assumptions.

## Core printer (AM)

- **AM0 / AM0b — complete locally.** Isolated worktree, source/build separation and baseline diagnosis.
  Changes unrelated to the printer remain separately identifiable; never infer success from an old main baseline.
- **AM1 — complete locally.** Modal deposition, filament moves, heat, fan, layer, feature and object markers in
  the toolpath IR. Preserve provenance and safe process states through lowering/restart.
- **AM2 — complete locally.** Marlin/Klipper parsing and writing, absolute/relative extrusion, G92, temperature
  waits, fan, retraction and markers. LinuxCNC behavior remains covered by its existing tests.
- **AM3 — complete locally.** Slice exact CAD planar sections into perimeters, skins, rectilinear infill,
  travel and retraction; holes/islands remain geometric. Mesh import/supports are later work.
- **AM4 — complete locally.** Printing benchmark records slicing, lowering, planned time, CPU/wall time,
  segment counts and memory, with a look-ahead estimate. Performance claims require matched measurements.
- **AM5 — complete locally.** Short/curved/non-planar corner handling and bounded numerical timing windows
  carry attained speed across interfaces. Current gate: cube 870.1 s plain / 881.7 s shaped, 35,216 / 55,847
  segments; gear 1047.9 s / 165 sections; zero boundary lowerings. These are pre-TR3 acceptance numbers.
- **AM5b — complete locally.** Three TOPP-RA rounding fixes (upstream #302), micrometre-path timing,
  motor-derived axis rates and reduced planning/simulation overhead. Earlier matched runs found planning
  4.6–7.3 times cheaper and the full cube about 14 times faster than real time; these are historical measurements.
- **AM6 — complete locally.** Real CoreXY assembly, Z support, extrusion, hotend, bed, fans, homing and probe.
  Refuse non-rotation placement frames; ground placed members and check post/bed-wing clearance with `printer-frame`.
- **AM7 — complete locally.** Device heater control, cold-extrusion guard, watchdog/runaway faults and
  explicit simulated plant. Heater tuning, sensor and ADC/power data are required, not inherited defaults.
- **AM8 — complete locally.** Plan the extruder from deposited path distance and its flow/drive limits;
  retraction/prime, pressure advance and device execution are included. Physical simulation uses the same program.
- **AM9 / AM9b — complete locally.** Additive stock and actual-nozzle deposition, CAD volume/extent/hole
  comparison, app job/player/panel and faster simulation. Keep physical checks distinct from deterministic replay.
- **AM10 — complete locally.** Generate Klipper config and G-code from the model, including transmission,
  direction, resolution, heater and shaper data. Unknown hardware information must prevent hardware export.
- **AM11 — complete locally.** Moonraker upload/start/status and live twin, with shared event-pump networking.
  Preserve absent status values, lifecycle/fault behavior and IPv6; nested dependency readiness is below.
- **AM12 — complete locally.** ZV/MZV/EI shaping, including lag/tail, process-event time mapping and boundary
  certification. MuJoCo belt dynamics ring near 52 Hz rather than the former erroneous 5 Hz; gate checks physical
  attenuation and model/tuning agreement. Shaping consumes its share of the total path-deviation budget.

## Review follow-ups (RF)

- **RF1 — complete locally.** RKD6 revision 16 represents E as a float step base plus a local residual;
  exact-base domain is 2^53 steps, with explicit soft-f64 cost on Cortex-M4F. No integer-wire claim.
  Start-of-print tick reduced from 538 to 23 ms. Pre/post-shape merges share one deviation budget.
- **RF2 — complete locally.** Every nonzero coupling stiffness is compliant, derived from transmission
  geometry/material with assumption provenance; zero alone means rigid. Shared spring model drives simulation,
  planning, observation and shaping. Mill compliance attribution and independent prediction are under RF12; rapid
  compliance clearance is RF14.
- **RF3 — complete locally; retain the dynamic stretch reserve.** Deposit from the physical nozzle, with
  SmallTab and short cube in MuJoCo. Pulley/carriage deviation is distinct from motor hold and bed sag.
  `STRETCH_MARGIN=1.1` is still empirical, not a certified error bound. RF12(1) removes its old justification
  (constant stiffness at one pose), but does not establish the existing single-step overshoot formula for repeated
  acceleration reversals, coupled modes or finite-step replay. Removing 1.1 requires a forcing-response derivation
  or a demonstrated bound for these workloads, rather than silently shrinking the tolerance. RF14 already uses
  an absolute-impulse-response bound for arbitrary bounded forcing; assess that formulation here, accounting for
  position-varying stiffness. Recorded RF15 SmallTab: 835 um deviation / 919 um permitted, 118.1 mm^3 deposited.
- **RF4 — implemented locally; publication remains user-controlled.** NativeKit HTTP and WebSocket
  message/text mode replace a second networking implementation; share the pump and retain cancellation/ownership.
  NativeKit origin is `https://github.com/tritao/nativekit.git`; the current inherited pin is `08409c69`.
  CI ClangFormat 18.1.8 passes all 223 selected files; native transport/PTY and GPU checks pass, with privileged
  joystick input skipped. Haxeon `384a0bf2` adds external-byte GC pressure and execution-thread allocation counters
  on main's `7e7a1a8e` prerequisite. Format, 56 unit groups and Bytes/FFI stress pass; 553/554 contracts pass.
  `bytes-stream-float` fails with `BytesInput.hx:8:22: E1020: Unknown type "Bytes"`, reproduced with main's
  compiler, standard library and native runtime. This inherited failure belongs to main repair; no workaround here.
  Publish exact refs in the contract above; preserve backup refs until landing.
- **RF5 — complete locally.** One coupling projection and separate `PathSampler`, `TimedMotionTransforms`,
  `PlanCertification`; distance-drive columns follow IK for every solver. Preserve refinement, one-sided curvature,
  process discontinuities, entry/retreat E, clearance-proof invalidation and held process state in transitions.
  Full MotionKit suite passed 1,329,624 assertions at completion; printer gate passed.
- **RF6 — complete locally.** Complete controllable intervals and the reachable forward pass determine actual
  interface speeds, including nonzero lower bounds. No fixed share of an optimistic upper bound. TR2 supplies
  free-end forward solving; TR1's failed interpolation experiment does not weaken continuous validation.
- **RF7 — complete locally.** One polynomial merge in trajectory_core, typed failure causes and original-row
  retry only for merge-attributable failures. Timing/path/link budgets are derived; clock and unrelated-limit
  failures cannot be hidden by retry. Keep accumulated shaping/merge error inside the authored path budget.
- **RF8 — complete locally.** Drive-resolution admission at startup and along paths; device/simulation use
  matching nearest-step rounding. Physical re-baseline and full motion suite passed; no arbitrary homing epsilon.
- **RF9 — complete locally.** Export Klipper's worst-direction Cartesian acceleration from the coupled axes.
  Existing printer max_accel did not change because its own axis limits are tighter.
- **RF10 — complete locally except the explicitly retained TR1 reserve.** Required HeaterTuning and one policy,
  model-owned thermistor front end, pressure-advance reserves from drive limits/K, turn regression, affine adaptive
  grid and continuous path-budget merges replace unexplained constants. Clock representability belongs to device
  conversion, without a clock-sliver heuristic. Heater defaults cannot stand in for unknown installation data.
- **RF11 — complete locally.** Profile-owned purge prime, one BeadSection, correct startup retraction,
  material specification, scene/job adapter, startup feed hold and kind-based peripheral input. Preserve absent
  Moonraker status fields and issue heater faults once. Generated build files are excluded from history.
- **RF12 — complete locally.** Position-dependent belt/screw stiffness with certified travel minima and backend
  updates; nut/bearings/shaft in series; energy-based settling; measured resonance acquisition/calibration.
  Damping ratio remains the authored quantity: hysteretic loss gives zeta=eta/2 without load knowledge.
  SFU1605/400 mm example: 66.4 N/um shaft alone, about 43 N/um with nut/support bearings; assumed catalogue
  stiffnesses remain labelled. Shaping must cover the travel-dependent mode range. Kinematic fan-out relations
  omit physical constitutive laws, consistently with constant stiffness; a native regression covers gantry setup.
  Mill X/Y/Z tracking versus fresh main: .03956/.10933/.06839 versus .02384/.01478/.05993 mm. Main's unstated
  damping made screws ideal; RF2/RF12 exposes their compliant response with declared zeta=.03. Independent CAD/
  command-only two-body prediction: .04112/.09816/.06240 mm, roughly 4–10% gap; Y peaks at the measured 51.00 s.
  Native ideal-screw counterfactual: .03593/.01933/.06492 mm, so compliance adds 3.6/90.0/3.5 um: it dominates Y,
  with smaller contributions on X/Z. The remaining 12.1/4.6/5.0 um against main accompanies the changed certified/
  clearance trajectory (118 versus 78 plans);
  no gains, tolerance or example changed. RF15 replaces the unit-incorrect solver-cost allowance. RF3's dynamic-error
  derivation remains separately open.
- **RF13 — implemented and verified on main `7b406da44`.** All 13 Physical/mixed selections pass, including
  four cobots, force nominal/offset, housing normal/damaged on Physical/Test, and paired routers. Modeled motors hold their own shafts;
  preserve absolute physical references, independent pulse counters and takeover/brake rules. Authored servo gains or
  explicit bandwidth tuning supply a hold; drive defaults alone do not. Declared reducer stiffness acts in series,
  with consistent damping and motor/output encoder compensation; no catalogue proxy. Mill policy: explicitly assume
  30 Hz, zeta=1, K=J*(2*pi*f)^2, C=2*zeta*J*2*pi*f; full reflected inertia tunes the loop across compliant screws,
  while shaft inertia bounds integration. This frequency is the nominal second-order parameter, not measured loaded
  bandwidth; 4 kHz is the separate driver sampling rate. Steppers retain their torque-angle spring and static load lag.
  Rapid clearance consumes the same effective `MotorHold` spring, including declared bandwidth and reducer stiffness;
  defaults alone add no hold. Reflect shaft stiffness only through the remaining coupling path, and count a directly
  actuated axis's rotor once. Independent direct/geared/screw regressions cover these coordinate and model boundaries.
  All positional drives consume one unquantized analytic plan sample. Generic drives retain their ten-Hz error gains
  and static law, adding reference velocity/acceleration feedforward. Independent constant-speed prediction: old lag
  3.2331 mm, measured 3.2281 mm; corrected residual below 1e-12 m. Cross-reference reaction -m*L*a=-0.2 N measures
  -0.2 N; generic error feedback never becomes another drive's reference. Maximum ideal impedance and follower-load
  allocation stay together. MuJoCo's split actuator/constraint solve must resolve the light shaft's fast relaxation,
  including its overdamped pole; cache that requirement on topology/gain changes, only for ideal transmissions.
  Independent critical two-body response predicts 99.9500 mm, measures 99.9501 mm; ideal relation residual falls from
  1.638 mm to 0.10 nm. Gains and tolerances are unchanged. The former .789 -> 1.131 mm track-weld increase was an
  unresolved numerical mode at 5 ms, not real rack compliance: 8x finer integration gives .00766 mm; resolved production
  integration plus coherent references gives .0000358 mm. Track positioning is .0907 mm. Overhead's old 2.338 mm error
  contains 2.334 mm of arm lag; independent command-history integration predicts about 2.20 mm (sampled/local-Jacobian
  approximation). Current path/endpoint errors are .0143/.0214 mm. Main's mounted-supply mass correction
  (2.3328 -> .864 kg) changes the load-derived timing; the same 2.86749 m path ends positioning at 19.73 versus
  19.81 s. The matched error shifts are +1.604/+4.671 um, not a new control change. Gantry weld error is .0198 mm; a start 1.374 um
  below zero is inside its declared 19.635 um nearest-step half-cell. Canonicalize only the IK seed; preserve physical
  observations, authored ranges and certified/runtime bounds. CNC homing uses the same half-step rule only for the
  compiler initial coordinate: +.191 um at the router Z stop is within its declared .3125 um half-cell; target travel
  stays strict. Both routers, bench and enclosed mills pass; paired router checks retain their real comparison baseline.
  Native SimKit 9/9 and runtime 26/26 pass on identical native/control source; stop-admission
  regression rejects beyond-cell seeds and out-of-range authored grids. Four cobots pass with bit-identical tracking;
  their full scope peaks at 2.53 GiB with one compiler worker (future job allowance 3 GiB, plus the unchanged
  ten-percent-RAM + 2 GiB reserve). No budget reduction was used for this verification.
  Bench/brake checks select `materia.bench.project.json`, not main's different reference mill. Correct motor-hold
  clearance adds one checked feed window (118 plans, 78.02 s versus 117 plans, 72 s); X/Y/Z peaks are
  .04396/.03076/.09902 mm against .15 mm; K=3.6001/3.6896/6.9634 N m/rad,
  C=.03820/.03915/.07388 N m s/rad. Independent reduced two-body prediction from CAD and the earlier 72 s command
  polynomials gives .04214/.02577/.10894 mm (X/Y/Z), about 4/16/4% below that run's .04396/.03076/.11360 mm; it includes the declared
  variable screw stiffness, damping, gravity compensation and effort limits, not fitted observations. The CAD
  spring-frequency bound gives 44 steps per 10 ms in this reduced model; finer-step predictions expose the
  discretization contribution, so these are approximate physical predictions, not an exact full-arm oracle.
  Bed sag predicts 1.021 um, measures 1.02 um at 10/2.5 ms through 100 s; original
  1 um and tighter .1 um creep bounds pass. Physical tab measures 837 um against 919 um; independent force/stiffness
  and damped overshoot predict about 836 um. Ideal/Test omit physical motor integration; dynamic contact/stop floors
  apply only to dynamic layers. Physical track-weld verification costs about 133 s wall versus about 13 s with the
  unresolved integration; Kinematic/Ideal omit this physical substepping. Force entry peaks at 6.048 N versus the
  matched main baseline's 7.493 N and hands the offset fastening to its 16.5 Nm qualified driver. Stopping displaced
  the insertion datum: about .23 mm after the phase-log observation, or .34 mm from the earlier captured control
  sample. The following compression command adds only about 1 um laterally; reusing the stopped position as a new
  registration left the bit axis .572 mm off-centre versus the unchanged .5 mm qualification. Preserve the observed
  insertion location through braking, retaining stopped axial depth/orientation for the checked engage move;
  actual stopped observation and derived target remain separate. Observed engage TCP is about .420 mm off-centre
  and the qualified tightening completes. Contact/plant units and the physical offset case pass. No example,
  force/travel/time limit, gain or qualification bound changes. Evidence: `simkit/plans/rf13-verification.json`.
- **RF14 — complete locally.** Fixed-stock CNC rapids reserve cutter envelope plus absolute compliance response,
  backlash, one step and RF13's modeled motor-hold displacement. Close portions become exact-stop feed moves; risky travel without
  a cutting feed refuses. Damped bounded-force gain is coth(pi*zeta/(2*sqrt(1-zeta^2))) below critical damping,
  otherwise 1; undamped compliance refuses a finite bound. This fixed-stock pass does not certify moving blanks.
  Belt/screw routers: zero rapid contacts/holder collisions/stalls; 306.2/324.8 s machining with RF13.
  Belt displacement reservation [8445,11356,54] um; screw [54,54,54] um. Accuracy allowances were not borrowed
  from a leftover-stock percentage. Bench with RF13: 78.02 s, 3872.4 mm^3 removed / 3.3 leftover / 6.4 gouge,
  with zero rapid/holder stock contacts and unchanged acceptance bounds.
- **RF15 — complete locally.** Observation precision is relative position representation roundoff, not MuJoCo's
  dimensionless solver cost tolerance. MuJoCo reports eight mjtNum epsilons (1.776e-15 for double), scaled at the
  runtime boundary by max(1,abs(limit)); rigid core reports zero. This does not bound physical soft-stop compression
  or integration error. Rated-effort stop tests still fault without modeled allowance; tests cover both signs
  and coordinate scales 1e-3, 1, 1e3. Backend/runtime/MuJoCo suites passed at completion.

## Next after landing

Simulation fidelity levels ([SF0–SF6](../../../simkit/plans/FIDELITY.md)) -> PL1–PL12, with TR6 alongside
PL2/PL11. Resume TR1 whenever planner work resumes. Later features remain parked unless the user pulls
stock-printer features such as bed mesh or pause/runout forward.
[Online motion](../../../motionkit/plans/ONLINE_MOTION.md) is independent and may run in parallel with FIDELITY
and PL: Ruckig for free/reactive motion; path stops stay on TOPP-RA/TR3; jerk on paths remains research.

## Remaining planner work (TR)

- **TR1 — evaluated; adoption deferred.** Keep collocation and `interpolation_margin=0.8` for nonlinear paths
  (affine paths use 1). The 0.8 factor is an empirical 20% reserve on the acceleration constraints, also used in
  adaptive-grid selection, originating in the curved Paint regression. It is not a universal interpolation-error
  theorem. Polynomial lowering and strict continuous validation against the caller's original limits bound accepted
  results; a failed check is refused or retimed according to the endpoint contract. Interpolation without reserve
  failed the 135-degree / 50 um corner: 12.5106619431 versus 12.5 m/s^2, with zero adjustments required.
  Removing or reducing 0.8 needs a continuous error bound/refinement and Paint/corner/printing acceptance, not
  endpoint checks alone. Preserve this reserve while finishing TR3.
  Payoff: up to ~20% higher cornering acceleration; removal needs a continuous interpolation-error bound with
  refinement plus Paint/135-degree corner/printing acceptance.
- **TR2 — complete locally.** Free-end forward solving returns the actual reached speed, not the interval upper
  endpoint. API is in cleaned fork `11a85f364`; future upstream submission/publication remains user-controlled.
  Upstream hungpham2511/toppra#302 (degenerate stages) is open; repoint the submodule upstream when it merges.
  Submitting TR2 upstream is the user's decision.
- **TR3 — adopted locally; publication remains user-controlled.** One compiler produces owned timed windows in order;
  whole-program timing drains the same stream. Lazy exact-stop sections and indexed drive slicing permit early
  execution. Publication preserves pressure advance, shaping, moving-cut position/velocity/acceleration checks,
  source/event maps and one final tail. Two executors queue a moving successor and retire consumed state.
  Authored stops settle; asynchronous starvation stops safely. Feed override/runtime retiming remain deferred.
  Safe/optimistic native profiles compare original LP controls as well as squared speeds; closed input needs only
  its actual terminal solve. Revision tokens reject stale/foreign/double retirement. The integer clock retains
  controls and fractional tails; representation refinement never changes its stages or physical tolerances.
  Bernstein interval velocity/acceleration and both curvature-join sides certify the strict constraints. Eligible
  stopped affine moves use a certified chord and integer-clock triangle/trapezoid. Keep the shared solver leased
  across adjacent passes and prove the default geometric merge budget once per immutable section; custom factories
  retain their per-chunk contract. Each pending native window owns its immutable interval table until retirement:
  solver switching reuses it, without the former two-entry LRU's repeated proofs. Retention follows the existing
  section sample/pending-window budget, not total program duration. Resident CAD/program input is counted separately.
  Matched CPU-5 gear/cube planning: exact b8 native baseline 12.97/10.04 s; strict whole-section single window
  (no prefix proofs/publication cuts) 19.06/13.83 s; current streaming whole drain 21.03/14.20 s. Thus strict
  certification contributes 6.09/3.79 s, with streaming adding 1.97/.37 s (10.3/2.7%), rather than attributing
  the entire historical increase to streaming. The earlier 2.2% compared two drains that both paid streaming.
  Bounded gear costs 22.91 s in 886 publications (20.2% over strict single-window, 8.9% over the whole
  drain), with 569212 KiB RSS and the same clock; its additional cost is publication/filter work.
  Gear backward CPU: b8 .755 s, strict single window 6.533 s, streaming 7.673 s; interval preparation nested
  within backward/forward is 3.444/4.499 s for strict/streaming. Streaming proof construction itself is 3.43 s;
  initial retention costs .36 s and solver-rebind copies .71 s. The previous LRU built 228 tables: window-owned
  tables build 175, once per immutable window; switching passes copies results, and a genuinely new constrained
  problem still needs new proofs. Matched streaming gear improves 22.70 -> 21.03 s; all 602 per-plan Float and
  integer clocks remain bit-identical. Whole gear/cube peak RSS is 550916/476652 KiB; the diagnostic strict
  whole-window gear needs 2047400 KiB, so it is a cost baseline, not a replacement for bounded windows.
  Short planning entry points at b8/current: six-axis jog median .124/.123 ms, stored three-waypoint tending
  transfer timing 1.007/.989 ms (200 samples each, CPU 5, same Haxe sources). The transfer uses its certified
  route and a free-space oracle: these numbers exclude collision search and runtime submission. Motion clocks
  are identical; neither entry point uses the path-stream machinery.
  Checkpoint CPU-3 bounded/whole CPU: cube 15.36/13.86 s, gear 22.51/20.51 s. Matched 1x/4x/8x cubes
  reach first motion in 11.1/12.4/10.9 ms with peak process RSS 512764/524000/552144 KiB. Bounded/whole clocks agree:
  cube 874355978950 ns and six-layer gear 808918423491 ns; the strict single-window baseline agrees too.
  Matched 1x A/B against pre-split `08d61e739` (four alternating pairs, identical harness/compiler, matching native providers)
  separates executor submission, runtime admission and observed movement. Median CPU/wall ms, earlier -> landing:
  submission 3.79/4.85 -> 3.69/4.76; admission 6.40/7.45 -> 6.21/7.28; observed movement 6.40/7.45 -> 8.78/10.92.
  First-command latency is the planner acceptance metric and has not regressed. RF13's observer/counter behavior
  reports movement at clock zero; landing reports it at the next 10 ms tick. Process CPU during the extra owner step also counts concurrent
  planning; first-command certification has not grown. This deterministic-backend trace does not prove servo lag.
  Keep both submission/admission and movement fields in the harness; no planner or tolerance change is warranted.
  Earlier merge/lowering work preserved all 541 historical plan clocks and 655 reports: exact-degree polynomial
  operations, absolute-sum error enclosures with the original exact fallback, on-demand candidate rejection and
  reused lowering compositions. Matched gear/cube CPU improved 13.73/10.89 -> 12.30/9.64 s before stricter
  certification; those older clocks differ from TR3 because the physical constraints were subsequently corrected.
  The table-ownership change passes all 21 native tests and the printing gate. Checkpoint coverage includes
  workspace no-cache, unsharded MachineKit, MotionKit native/Haxe, printing, all app cases, editor and full cube.
  Tending's 75% target also fails main (73.9768%; landing 73.9872%); no tending behaviour changes belong here.
  Force search is 7.49589 N versus fresh main 7.49383 N, with the 25 N bound unchanged.
  Nine mobile-welder selectors also fail fresh main: three probe-clearance/IK errors are byte-identical;
  registration fits leave retained zero Z/roll/pitch bounds (cutoff Z: main/landing 54.12/53.84 um; mission
  -29.71/-27.56 um; later energy probe 35.36733/35.36721 um); the pack mass/CAD-inertia check fails identically.
  These are inherited app-gate failures, not a green app gate or a reason to change examples/tolerances here.
  Synthetic merged-contour startup audit: five alternating profiled 1x/4x/8x samples, unchanged compiler,
  spans 41/185/377 and grid nodes 217/973/1981; first-plan readiness median 7.62/18.12/34.01 ms.
  Median stage wall ms: geometry/IK .459/2.278/4.924, native geometry .068/.227/.481,
  grid .328/1.440/2.896, once-per-section merge proof .493/2.148/4.337,
  interval tables .420/1.936/2.872, backward including tables 1.174/5.201/6.910,
  forward .051/.407/.997, lowering .501/.936/2.027, continuous validation .638/1.041/2.117.
  Haxe/native transfer includes native geometry/grid; nested timers must not be added twice.
  Growth is approximately linear over the immutable section; no planner/tolerance changes warranted.
  The 4x/8x clocks remain exactly 7233959764/14456821148 ns, matching the previous whole/replay audit.
  These are synthetic contours, not real cubes.
  Raw stages/provenance: `simkit/plans/fidelity-first-plan-profile.json`. Stop optimizing this fixture;
  reopen for a real program exceeding 100 ms first-plan latency, or real-time preview replanning on every edit.
- **TR4 — removed.** Optional parallel window preparation showed no repeatable gain: matched gear elapsed
  serial 21.171 s, one helper 17.212 s, two helpers 20.871 s; peak RSS 631444/722380/736220 KiB.
  Keep one retained-window timing implementation and cooperative single-threaded execution. Remove the pool,
  its optional environment switch and duplicate worker-mode runs; retain the serial path/retained-window corpus.
- **TR5 — complete locally.** Versioned degenerate-stage replay/generated corpus and shared Seidel workspace
  reuse across problems. Matched full-print allocation comparison found about 70% fewer allocations; this does
  not imply a timing/RSS gain or allocation-free initialization of differently shaped problems.
- **TR6 — planned with PL2/PL11.** Torque constraints from inverse dynamics for the heavy gantry, including
  moving mass coupling and gravity on Z; linear axis acceleration rows alone do not establish motor feasibility.

## Pellet printer

PL0 is complete locally; PL1–PL12 have not been implemented. Do not start PL1 before the requested verified
checkpoint and user report. Keep assumed drive/thermal/calibration data explicit; no hardware-interface claim.
Previous PL0 full unsharded MachineKit smoke: exit 0, all 85 named groups completed, including P1–P5 press brake,
routers, CoreXY, printer/Klipper, tending and recipes. Evidence: `build/pl0-corexy-fixed-machinekit.log` and
`build/pl0-corexy-fixed-coverage.json`. This pass predates current TR3 changes.

**PL0 reference facts and assumptions.**
- Rechecked the [manufacturer catalogue](https://www.iemai3d.com/index.php/pellet-3d-extruders/) and its
  [P10 kit parameter sheet](https://www.iemai3d.com/wp-content/uploads/2026/09/Pellet-Ext-P10-ExtruderControllerHopper-DryerCompressed-Air-Source-Components.pdf)
  (PDF metadata dated 2026-09-10). The dryer mass is 40 kg; 25 kg is capacity. Per-zone heater loads and the controller
  command protocol/pinout remain unspecified. Its three heater-controller ratings do not establish actual heater
  loads. The 950 W controller and 2.1 kW head totals are not a zone-power allocation.
- The listed controller needs more than 450 L/min inlet air, while the kit compressor lists 180 L/min. Rating conditions
  and duty cycle are not given; do not assume the pair meets continuous demand. PL10 needs explicit air-supply data.
- [The robot-system P10 sheet](https://www.iemai3d.com/wp-content/uploads/2026/09/Pellet-P10-KUKA210-TDS.pdf)
  qualifies maximum throughput for high-speed PLA with a 10 mm nozzle. The derived 2.78 g/screw-turn value is a
  reference-condition estimate, not a calibrated material/nozzle flow law. Screw-flow parameters remain PL3 inputs.
- **Recorded simulation assumption:** command screw angle/speed through an abstract simulated servo. No step/dir,
  analog or fieldbus interface is claimed for the vendor controller; electrical export needs a verified drive profile.
  Zone powers, sensors, drive resolution and flow calibration remain explicit unknowns rather than heater defaults.
  No vendor contact was sent. [Support-material terms](https://www.iemai3d.com/index.php/support/) request authorization;
  no reusable CAD grant is established here, and vendor CAD/PDF files are not added to project history.
- **Ideas-only references:** [ORNL/SPR-2022/2669](https://info.ornl.gov/sites/publications/Files/Pub186519.pdf)
  studies temperature-based layer timing and exponential cooling fitted for CF/PC. This is a technical report with
  government-report notices, not an imported software dependency; its fitted material constants are not defaults for
  our machine. [CuraEngine's timing discussion](https://github.com/Ultimaker/CuraEngine/wiki/Inserts) covers including
  minimum-layer waits in planned time; its [engine source licence](https://raw.githubusercontent.com/Ultimaker/CuraEngine/main/LICENSE)
  is AGPLv3. No code or assets are copied from either reference. Our CAD slicer and thermal model remain our own.

**PL1 design and acceptance constraints.**
- Build the head as an includable `MachineAssembly`, following the existing assembly composition API rather than
  hiding the motor/reducer/screw in a single rigid component. Expose the carriage mount and nozzle tool frame;
  keep the screw's process joint distinct from the motor's shaft joint. The shaft joint must be supported by
  its own `ServoMotor` member (RF13), with the 50:1 reduction represented exactly once.
- `AssemblyInventory.massProperties` sums member masses. The 10 kg catalogue head mass is therefore a budget
  for the complete purchased head, not an extra 10 kg housing beside a separately counted motor, reducer and screw.
  Allocate positive member masses with their assumptions recorded; reject a configuration whose remaining housing
  budget is non-positive. Keep gantry adapters and the trim spindle outside that head budget. Test total assembled
  mass as well as individual parts. Centre of mass and inertia distribution remain assumptions, not vendor facts.
- Existing `Gearbox` has an envelope-derived declared mass and assumed input inertia; existing generic servos
  have assumed winding, encoder and torque-speed data. Reusing these requires an explicit mass allocation and
  assumption provenance, not relabelling a generic model as a verified P10 drive. The catalogue's 1.91 Nm maximum
  is not evidence for continuous torque, and 60 rpm at the screw with 50:1 reduction requires 3000 rpm at the motor
  but does not establish its full torque-speed curve. Preserve these distinctions in the executable model.
- Keep the three barrel zones independently addressable. Do not substitute the filament printer's 40 W cartridge
  defaults or interpret the controller's channel ratings as installed heater power. Simulation thermal parameters
  and screw mass-per-turn calibration must be explicit assumptions/inputs; hardware export needs a verified drive
  and I/O profile. Optional cached vendor display geometry must not determine kinematics, mass or tool frames.
- Acceptance must exercise assembly inclusion, motor-shaft ownership, reduction direction/rate, the complete-head
  mass budget, nozzle/tool-frame placement, recipe reconstruction and independently addressed zones. These checks
  supplement the full MachineKit baseline; they do not replace it. PL1 starts only after the requested checkpoint.


**Decisions.**
- PL-D1. Cartesian gantry, not CoreXY. The head (10 kg plus a spindle) dominates the moving mass, belts are too soft over
  1 to 1.5 m, and milling needs stiff drives both ways. Y is a beam driven at both ends (two servos on racks, kept square:
  `GantrySpec.dualY` and its racking tolerance), X a carriage on the beam (rack and pinion or ballscrew), Z a ballscrew
  on the gantry. Servos throughout, with motor-derived limits.
- PL-D2. The screw is the extruder joint of AM-D3, driven by path distance through mass per screw turn, with its motor's
  limits through the reducer. Its flow responds over seconds (melt pressure), so the plan gets a screw-flow model in the
  simulation (lag, ooze, pressure) and a feed-forward term in the planner (pressure advance at this scale). Starts and
  stops are planned out where possible (continuous paths, coasting, wipes) because retraction barely works.
- PL-D3. The layer-time window is a planning constraint: a layer printed too fast slumps, too slow does not bond. A
  per-layer thermal model (bead size, length, convection, material) gives the window; the planner slows a short layer
  or the program waits. It is checked in simulation, not only asserted.
- PL-D4. Hybrid from the start: the slicer prints oversize by a trim allowance, the CAM trims the printed stock to CAD
  with the router's milling stack, on the same dexel stock the deposition fills.
- PL-D5. The extruder controller is a device peripheral: our device drives the screw (step and direction to its servo
  driver, if the vendor confirms) and the heater zones' targets; the vendor box's own heater loops are modelled, not
  replaced, unless we take over the heaters (then AM7's heater module runs three zones).
- PL-D6. Cell equipment (dryer, compressor, conveying) is ProcessKit sequencing and scene geometry, not motion.

**Test parts.** A tall thin-walled box 600 x 300 x 400 mm with a single bead wall (layer time and slump); a mould-pattern
segment printed oversize and trimmed (hybrid accuracy); a ribbed panel (sparse infill sized to the bead).


**Steps.**
- PL0. **Complete locally, 2026-10-16.** Survey and worktree: confirm the P10's drive interface and controller I/O with the vendor (or record an
  assumption); licences of the STEP files; references for large-format slicing and layer-time control (ideas only,
  licences checked); baseline suite.
- PL1. `PelletExtruder` part (`machinekit.printing`): screw, barrel zones, reducer, servo, feed throat, nozzle set, mount
  plate and tool frame, mass from the specification, assumed values marked; vendor STEP as optional display geometry
  from `materia-cache`. Controller, dryer and compressor as cell equipment parts.
- PL2. The machine: the gantry assembly (dual-driven Y on racks, X, Z ballscrew), vacuum table, the P10 and a trim
  spindle beside it, homing, a Start-page entry; motor-derived limits including the moving mass of the head.
- PL3. Screw-flow model: melt-pressure lag and ooze in the simulation (first order to begin with, parameters per
  material and nozzle, assumed), deposition rate from it, and a test that the deposited flow follows a step in screw
  speed with the modelled lag.
- PL4. Planning the screw: feed-forward on the screw joint from the flow model, start and stop handling (coast, wipe,
  prime), a check that the deposited bead width stays within tolerance along a path with speed changes.
- PL5. Thermal layer model: per-layer cooling from bead size, length and convection; the layer-time window per material
  as data; layer temperature at the next layer's start recorded per layer.
- PL6. Layer-time control in the planner: slow a layer that is too short (down to a floor), then wait; fail a program
  whose layers cannot meet the window. Test on the thin box: every layer in its window.
- PL7. Slicer for large beads (`camkit.additive`): single and double bead walls, continuous spiral and minimal-start
  paths, sparse infill sized to the bead, the trim allowance, layer-time awareness (reorders or merges regions).
- PL8. Deposition at this scale: bead footprints in the dexel stock at 5 to 15 mm beads, slump as a function of layer
  temperature from PL5 (a simple model), checks of volume, bounding box and wall thickness.
- PL9. Hybrid trim: CAM roughs and finishes the printed stock to CAD with the router's milling stack, the extruder
  parked or retracted, tool change to the spindle; check the trimmed part against CAD within tolerance.
- PL10. Cell: dryer and compressor as equipment, pellet conveying and hopper level as signals, the print-then-trim cycle
  in ProcessKit, heater and feed interlocks (a cold barrel never turns the screw, an empty hopper pauses).
- PL11. Input shaping and gantry dynamics: the gantry's structural modes in the simulation (beam bending, rack
  compliance), shaping tuned to them, residual vibration and the head's deviation checked at print speeds.
- PL12. End to end: the thin box and the mould segment printed, cooled, deposited and trimmed in the app; numbers
  recorded (print time, layer temperatures, slump, volume, trim time, accuracy).

**Later.** Robot-arm or track-arm deposition (non-planar), the L35 class with a melt pump and closed-loop melt pressure, an IR camera in the simulation, real hardware.

**Order.** PL0 -> PL1 -> PL2 -> (PL3 -> PL4) and (PL5 -> PL6) in parallel -> PL7 -> PL8 -> PL9 -> PL10 -> PL11 -> PL12.
PL8 and PL12 use Kinematic for full-size parts and Physical on short representative sections
([fidelity levels](../../../simkit/plans/FIDELITY.md)).


## Later features

Bed mesh/contact probing, independent Z tilt and skew correction; pause/filament change/runout/cancel-object/
power-loss recovery; STL/3MF and mesh slicing, supports, variable width and multimaterial; verified real-board
heater/TMC configuration; robot-arm/non-planar deposition, WAAM and larger melt-pump pellet systems. These remain
explicit future scope, separate from the checkpoint and PL0–PL12 acceptance.

Model-based deflection compensation for motor-encoder arms requires declared drive/reducer data and calibration;
it is later feature work, outside this branch.
