# OM-R1 results

Results record for J0 → J2 → J7 → J4/J5 → J6. Commits retain investigation history.
Frozen results are scoped to their named source, SDK, native provider and model;
they are not hardware qualification or current-main qualification by inheritance.

## Top open item — conservative publication reserve

Piece 1 retains the correct, conservative router reserve: 11.612/10.283 s nominal
for 2600 ZV/3150 unshaped, versus TOPP-RA 4.100338090 s. Do not redesign admission
on this branch. Ablation `2d14b53d5` gives the following added seconds:

| Cause | 2600 | 3150 |
|---|---:|---:|
| Jerk-limited unshaped source | 0.654479 | 1.677545 |
| Source shaping | 0.515244 | 0 |
| Numerical margin/lowering | 0.002099 | 0.000699 |
| One-second versus ten-second windows | 0 | 0 |
| Shared hold/override reserve | 5.169671 | 3.677296 |
| Held-restart reserve, including interaction | 1.167266 | 0.824130 |
| Executor minus combined source | 0.002902 | 0.002992 |

Combined source is 11.609097556/10.280008434 s. Larger windows alone recover no
time; hold and override share a certificate and cannot be charged twice. Source
regression matches 5,272/5,779 prior instants exactly. Evidence:
`build/om-r1/j6-reserve-cost-ablation/{RESULTS,COST_BREAKDOWN,DEFAULT_REGRESSION}.json`.
After landing: separately assigned three-day clock-admission task, beginning with
a one-page design and deletion/addition estimate. No implementation started.

Braking following 0.078744/0.099402 mm is owned by the router machine study
(computed, unmeasured Y mode near 27 Hz), not a Piece 1 landing gate.

## Piece 1 integration — qualified scope and remaining blockers

Merge `9e87c0977` integrated main `1fe40d055`; the final small merge
`e98ae51c3` integrates `0427ad666` (17 additional main commits, no hand conflicts).
SDK repairs are rebased onto Materia's pin `71021fc8`; tested tip `ba9ca159`
also contains UI-only upstream `66f9ebb3`. Final drift validation is compile-only.
Shared SDK main subsequently advanced to `6cfdbe01`, with an unpinned platform
API rewrite: it is not an ancestor of the tested tip. Importing that rewrite was
rejected as outside this landing. Coordinate the SDK dependency before any shared
fast-forward; no shared checkout was changed.

The SDK driver passes **592/592**, plus HashLink/C++/profiler integrations.
The top-level script stopped at dependent-app integration errors, subsequently
repaired; dependent app compilation passes (3217 sources), and the separate
Wasm/Wasmtime completion passes. Fresh native checks pass MotionKit **28/28**,
RobotKit/trajectory CTest **24/24**, protocol **90/90**, virtual device **45/45**.
Rust runs directly and serially (virtual tests 94.12 s), avoiding its existing
CTest timeout. Logs: `piece1-71021-sdk-tests.log`,
`piece1-final-dependent-projects-after-wire.log`, `piece1-final-sdk-wasm.log`,
`piece1-final-native-tests.log`; provider: `piece1-final-native-provider.json`.

Formatting classification: 128 original overlapping paths were formatting/import
only; 30 included content, based on formatting merge-base inputs with main's
formatter and allowing unused-import removals. The PoseGeometry rename was also
format-only. Hand resolutions: `app/src/Main.hx`,
`projectkit/src/materia/assembly/AssemblyDefinitionCodec.hx`,
`robotkit/device_virtual/src/lib.rs`; SDK: `DesktopUiHost.hx`.
All 185 branch-touched Haxe files were formatted; cleanup covers 383 manifests.
Evidence: `final-format-merge/{classification,resolution}.json`.

Post-merge integration repairs preserve main's detents/rest wire IDs9/10, place
jerk at11 (schema12), and round-trip all three (`0621650b3`, `35347c044`). Three
incorrect Footprint/Dimension relocation matches were corrected (`515c36b64`).
The sheet-router declares its newly reached MotionKit/ToolpathKit dependencies
(`707cbef2f`, `76f42896c`). `9989459fc` resumes an idle, rest-finished owner
without waiting for a nonexistent native Held token; ordinary feedback settling
still owns retirement. MotionKit passes **1,454,712** assertions and actual CNC
controls pass; ten comparable moving-cycle records are unchanged.

The rebased UI checks pass key-scope, layout-defaults, properties and settings.
Editor-resize fails “Resize metrics differ from fresh layout” on both the branch
and exact 71021 compiler/UI control with matching providers. Historical full
framework exit 217 also reproduces on main; neither assertion was weakened.
Nullable-flow repairs separately applicable to main: root `7d5d6af43` snapshots
viewport/scene; SDK `1e81efa4` captures desktop runtime/session and smoke-test
selections; `bf38cb34` initializes property drafts into a non-null local.
No compiler flow check was weakened. UI evidence: `logs/piece1-final-ui.log`,
`sdk-71021-control/editor-resize-result.json`.

The bounded app selection passes 8/11 after the idle-owner fix. Core's unsupported
closure diagnostic and background build-progress assertions reproduce on actual
main `1fe40d055`. Sheet-router's missing modules are fixed; branch then refuses
collision geometry capacity, while main fails earlier at its assembly-metadata
ceiling. These are distinct failures, not an identical-reproduction claim.
Main enclosed-mill passes (73.05 s cut); branch refuses missing explicit jerk for
mill/x (and the unsourced X/Y/Z drive set). Its generic 400 V amplifier has no
current-loop bandwidth. A labelled 1 kHz engineering assumption is awaiting user
direction; no jerk default or optional check was introduced.
Logs: `piece1-final-main-baselines-results.json`, `piece1-current-main-*.log`,
`piece1-idle-hold-app-results.json`. The earlier full sweep is 38/54; its 16
failures are preserved, not all attributed to main and not rerun as a full sweep.

## J0 — continuous jerk certification

Shipped continuous axis jerk and C2 seam checks before relying on jerk timing
(`b843decc7`). Joint jerk includes geometry and the full scalar chain rule.
The stopped-clock repair was independently integrated by main repair as
`0473eb831`; reconcile it rather than importing the entire branch as that fix.
Physical drive V/A/J limits and native inverse tolerances were not raised.

Baseline before J0:

| Suite | Assertions / cases | Wall time | Peak RSS |
|---|---:|---:|---:|
| MotionKit | 1,242,164 assertions | 268.71 s | 864,828 KiB |
| Native MotionKit | 21/21 cases | 11.54 s tests; 65.4 s build | 1,344,520 KiB build |
| Toolpath core | 220 assertions, including 69 bead | — | — |
| Toolpath motion | 18 motion / 2 accuracy / 12 machining / 2,971 scenario assertions; 72,072 PA checks | 68.97 s | 2,203,920 KiB |

The initial straight screen gave TOPP-RA contour/residual 0.0727548/0.0852831 mm
at 3.553760064 s; jerk-limited motion gave 0.0112012/0.0083113 mm at
4.434962870 s (+24.8%). This was not curved-panel acceptance.

Physical clock admission (`d5e64314a`, `b907fec7b`, `04c26344f`) uses explicit
per-coordinate modal allocations. The derivation is in ONLINE_MOTION.md: 1 nm
per event, `error <= 2 |Δa|/ω_min²`, including simultaneous all-mode XY gains.
Frozen 2600/3150 Cartesian allocations are 6.49348287689e-6/7.63581998126e-6
m/s²; shaft radians and Z require their own mappings. At A=3, ratio=1, the RKD6
binary32 c2 spacing is 2.38418579102e-7 m/s². Endpoint/coefficient/clock arithmetic
must fit the allocation or refuse. At most four actual ticks use absolute jerk
integral plus seams; no signed cancellation. Longer claimed V/A/J remain strict.
First-refusal audit: 24/24 router refusals and the 3.33333333360e-8 m/s² stopped
seam fit; this alone does not prove accepted whole trajectories.

## J2 — curvature-continuous geometry

Shipped tolerance-bounded G2 blends (`58ac3f5f7`); unavoidable curvature jumps
run from/to rest when a transition cannot fit. Authored process geometry retains
its admitted deviation bound. No joint-space shortcut executes a process path.
J2 is included in the curved J6 fixtures below, not accepted from straight probes.

## J7 — affine look-ahead and rapids

Shipped affine joint/motor-row bounds, jerk-limited look-ahead and shared
polynomial lowering (`40bd7ab40`). Selection requires `affineMap()`.
J1 rapid timing folds into this route. Straight composition is direct degree <=5;
curves use bounded modest-degree pieces. No production degree-25 composition.
Long translated straight/tiny-arc cancellation fixtures remain in the suite.

| Matched case | J7 | Reference | Difference / decision |
|---|---:|---:|---|
| Quarter arc, synthetic J=20 | 0.471364355 s | Jerk-feasible 0.468002441 s | +0.718%; passes 5% gate |
| Same arc, jerk-ignoring TOPP-RA | 0.471364355 s | 0.376479983 s | Information only; jerk cost is real |
| Tiny printer corner | 0.075951007 s | Jerk-feasible 0.074980274 s | +1.295% |
| Matched historical gear cycle | 1057.997236899 s | TOPP-RA 1052.145867332002 s | +0.556136% |
| Matched historical gear planning CPU | 8.66 s | TOPP-RA 30.91 s | 3.569x faster |
| Final matched gear, PlanChecks enabled | 1062.566324743 s / 72.88 CPU s | TOPP-RA 1055.492241191 s / 150.77 CPU s | +0.670217% cycle; CPU lower |

Arc single-call CPU/RSS: J7 1.182 ms/5,440 KiB; TOPP-RA 0.860 ms/6,080 KiB;
offline reference 180.255 ms/5,600 KiB. This is not a throughput measurement.
Historical gear J7 emits 49,442 segments; worst-window relative speedup was
2.776x. Piece 2 adoption requires planning CPU below matched TOPP-RA, cycle within
1%, worst-window >=2x, no accuracy regression, no new PlanCheck findings or
joint/motor limit violations. These historical numbers do not close the current gates.
Original AM5b targets (10x planning, 0.5% cycle, 5% shaping overhead) remain open.
Printer shaping stays off by default. These historical J7 measurements are not
current Piece 1 qualification or proof that Piece 2 gates pass.

## J4 — shaping and router policy selection

Shipped ZV/ZVD scalar shaping, carried history and continuous certification
(`8179c1933`, `0e76a789a`, `a5968f320`, `86308d7a5`). Finite complete-history
search conditionally selects ZV for 2600 and unshaped for 3150:

| Preserved policy | Pure J4 cycle | Worst error | Added time/move vs TOPP-RA |
|---|---:|---:|---:|
| 2600 ZV | 5.270061293 s | 0.038807599 mm | 106.338473 ms |
| 3150 unshaped | 5.777883161 s | 0.038190305 mm | 152.504097 ms |

The preserved X/Y scalar policy jerk limits are377.421336525/57.813922335m/s³
(2600 ZV) and134.712359862/14.708999946m/s³ (3150 unshaped).
These are the fastest passing choices in the tested finite set, not a global
optimum. Straight-only tuning failed at 0.069 mm on curves, so the policy screen
uses curves and carried handover history. Full published-control results follow.

Drive provenance: **assumed, unselected** 400 V-class 750 W/80-frame low-inertia
servo, rated/peak torque ~2.4/7.2 N·m, rotor inertia 1.0–1.5e-4 kg·m²;
current-loop bandwidth 1–3 kHz. Rack 100 mm/rev; Y/X gear ratios 5/7.5;
reflected inertia from SR4 moving masses. Torque-rise and dynamic-error terms
are separate; current-loop torque lag uses a stated 10% rated-torque allocation.
The frozen J4 study assumed X/Y drive jerk ceilings are 6230.492165/3741.51618731306
m/s³. Modal tuning can bind below drives. These are not measured drive ratings.
Modes are computed, unmeasured, from frozen structure `33637d0f1`, governing
~24–27 Hz; sweep frequency ±15% and damping 0.5–3%. SR6-C drive selection and
tap-test results replace assumptions and require retuning. No hardware policy
installation is claimed by the Cartesian fixture.

## J5 — published stops, executor override and Held restart

Shipped publication-time certified jerk-limited ready stops, executor clock
scaling and normal-planner restart from certified Held. Production wiring uses
`PublishedPathClockSettings` (`ccc623e17`); ready-stop/source ownership is in
`e4588c755`, serial ownership in `a7ae5d410`, cumulative geometry in `bb553089a`,
and per-piece reserve in `1c76679bb`. Scalar and joint V/A/J certificates remain.
HOLD has no host preparation on its request path. Override is filtered 0<k<=1,
including k-dot/k-double-dot; above-programmed requests cap at 100%. Restart
retains executor k once, rather than also scaling its source law.

`56ab8315d` qualifies CNC controls through device conversion: an actual
1.145673 ms phase rounded to 1.146 ms and raised jerk 19.665 -> 88.795 m/s³
against 20. Publication now relocates the boundary through the common degree<=5
continuous merger within the original geometry budget; original source and final
wire limits are both certified. Dependent shaft budgets use declared ratios.
Refill includes usable primary plus stop support. Held restart retains its exact
candidate while the owner adopts the physically proved Held token.

| Gate | Result | Evidence / scope |
|---|---:|---|
| Dense serial requests | 34,568 cases; HOLD 8 ms / override 11 ms worst | `logs/j6-current-provider-phase-sweep.json` |
| Fractional phases | 6,440 requests, 25 µs offsets; same maxima | `logs/j6-current-fractional-phases.json` |
| Fresh-process oracle | 352 dense / 32 fractional matches | Same frozen sweep provider |
| Drift sweep | 14,340 requests; 9 ms maximum | Earlier frozen provider |
| Physical stopping / Held report | 180 / 182 ms | Distinct from request-to-braking onset |
| CNC hold/resume | Host 6.26 s / virtual device 6.49 s | Published fixture; link-loss stop also passes |
| Feed API boundary cases | 90,298 serial assertions | `82ef6c620`; six cycles unchanged |

Sweep transport: 1 ms owner, one-second windows, width60, 2 Mbaud,
0.1/2 ms one-way delay. These are deterministic simulations, not Linux scheduling
claims. The API15/37 refresh passes the same dense and fractional maxima; see the
current qualification table. The last feed API suite took 7.20 s wall, 7.72 CPU, 216,328 KiB RSS;
focused time-law suite passed 10,870 assertions. CNC UI now offers 5–100%; API
accepts every finite positive value, rejects invalid values and caps above100%.
Both actual mill missions and screw/belt router cases now pass; see final qualification.

A pending serial Held restart retains later override requests until adoption;
shaped/unshaped cases preserve geometry/events and reach 40% feed. Cycles
7.896/7.926 s; `logs/j6-pending-override-cycle-comparison.json`.

S0 removed the named on-demand stop/resume/retime APIs, moving-bridge retry path,
legacy speed-scale plumbing, tests-only `mk_path_change_speed` (`facb3a5fd`),
and unused J3 filter (`4da33eb5b`). Sampler dead controls removed in `09d641e1f`.
The five named wiring/removal commits add 730 and remove 2,738 non-Markdown
code/test/build lines: **net -2,008**. The merged source audit confirms all named
legacy APIs are absent; unrelated navigation safety scaling remains. Evidence:
`build/om-r1/logs/j6-s0-removal-audit.json`.

## J6 — curved executed acceptance

Commits `0878cf440`, `c33cd4a20`, `980f5c37c`. The full chain includes J7, J4,
published windows, <=100% override, hold and normal-planner resume through the
actual Cartesian host executor. 186 histories / 167,958 uncertainty cases pass
the **geometric contour, handover and rest-residual** 0.05 mm screen.

| Bed / policy | Contour mm | Handover mm | Rest residual mm | Nominal / 100% restart / override+restart s |
|---|---:|---:|---:|---|
| 2600 ZV | 0.027043 | 0.000802 | 0.015287 | 11.612 / 12.225 / 12.235 |
| 3150 unshaped | 0.031770 | 0.001774 | 0.012079 | 10.283 / 10.896 / 10.906 |

Matched geometry TOPP-RA is 4.100338090 s, ignoring jerk. Added nominal time is
682.878/562.060 ms per authored move (11 including entry). Pure J4 source cycles
are above; conservative publication reserve accounts for substantial extra cost.
This is not unavoidable jerk cost or a timing-optimality claim. Nominal process
CPU is 3.16–4.80/2.89–3.74 s; peak RSS 216,556/211,456 KiB. These include startup
and identity audit, not isolated planning CPU. Peak nominal XY speed is
0.121707/0.121707 and 0.189902/0.167931 m/s versus authored 20 m/min.

**Total elastic following during braking does not meet 0.05 mm:** worst
0.078744/0.099402 mm. It is overwhelmingly tangential Y lag at the governing
computed ~27 Hz mode, rather than geometric contour error. At the governing
3150 full-feed stop: total 0.0994016, along-feed 0.0993987, normal 0.0007652 mm;
mode 2 contributes about 0.09197 mm. A stricter total-following requirement needs
changed drive/structural stiffness or a slower/differently shaped stop and a fresh
combined-history screen. No new mechanism was added to hide this failure.

J4-compatible exports (CSV, metadata, manifests and hashes; loader verified):

- `build/om-r1/j6-executed-pose-grid/INDEX.json`: 90 histories, 18 XY poses at z200 mm; 36 runs / 696,174 assertions; 81,270 modal cases. Restarts 75%.
- `build/om-r1/j6-executed-phase-grid/INDEX.json`: 64 histories, central/governing poses, request phases 250/500/750/1000 ms; 57,792 modal cases. Restarts 75%.
- `build/om-r1/j6-full-feed-resume/INDEX.json`: 32 histories, central/governing poses, phases 0/500 ms; eight runs /181,168 assertions; 28,896 modal cases. Restarts 100%.
- `build/om-r1/j6-acceptance-summary.json`: combined numbers and report hashes.
- `build/om-r1/j6-full-feed-resume/braking-following-diagnostics.json`: dominant-mode/along-feed diagnosis.

Forty modes are retained at governing poses, twenty plus static residual elsewhere.
All-pose higher-mode convergence, actual router device binding and hardware/modal
measurement are not established. These exports are not selected-drive qualification.

Export integrity: all186 histories /558 CSV, metadata and manifest files match
recorded hashes (`logs/j6-acceptance-export-integrity.json` under `build/om-r1`).
This verifies frozen artifacts, not a new modal-model qualification.

## Rejected approaches

- Joint-space waypoint Ruckig on process contours: does not preserve admitted geometry.
- Degree-25 monomial composition: avoid conditioning/cancellation and excessive certification cost.
- Straight-only jerk tuning: curved history failed at 0.069 mm.
- Fixed25×acceleration/20m/s³ hardware placeholders: no per-drive provenance.
- Ruckig velocity hump clipping/fork: hump is physical; retain certified starting-state/jerk invariant and scalar checks.
- Request-time host stop preparation, bridge reserves and retries: replaced by publication-time ready stops.
- Pointwise tolerance loosening for multi-tick wire conversion: captured jerk violation required boundary relocation instead.
- Signed short-cell jerk cancellation: opposite spikes must accumulate absolute change.
- Quieting TOPP-RA accepted-roundoff warnings as a CPU fix: main repair measured no speed benefit.
- Enclosed quadratic crossing coefficient hull: 28/28 native tests passed, but the single gear run was 137.33 CPU s; no demonstrated speed benefit, patch retained outside production.

- Pointwise-only TOPP-RA jerk admission: real exceedances remain; user approved explicit UNCHECKED scope matching main.

## Piece 2 — printer adoption

J7 remains the intended printer replacement. Gates: CPU below matched TOPP-RA,
cycle within 1%, worst-window throughput >=2x, no accuracy regression or new
PlanCheck findings/limit violations. Historical worst-window 1.764795x fails 2x.
Original AM5b #10 goals (10x planning, 0.5% cycle, 5% shaping overhead) remain open.

TOPP-RA reaches 11,581,130 versus 3,676,214 rad/s³ on joint 7: **3.15x** at segment
time zero. This real unchecked exceedance is an additional reason for J7 adoption,
not clock roundoff. Evidence: `logs/piece1-printer-owner-limit-gdb.log`.

All six location-matched J7 counterexamples remain open: elastic error
0.16055–0.25751 mm versus TOPP-RA 0.06773–0.08645 mm, XY matches within
0.27–0.65 µm. Captured X/Y backlash is zero. J7 tangential acceleration
13.35–18.74 m/s² dominates; reference absolute tangential acceleration is
0.0124–0.0402 m/s². Reconstruction matches exported polynomials/compliance to
roundoff. This is bounded counterexample evidence, not whole-print equivalence.
Evidence: `logs/j6-location-check-comparison.json`,
`logs/j6-printer-counterexample-decomposition.json` (all under `build/om-r1`).
No limits, geometry or checker thresholds were changed to pass these gates.

## Merge qualification

Results retain exact source/SDK/provider identities. The bounded run qualifies
merge `9e87c0977` plus named integration fixes through `9989459fc`, SDK `ba9ca159`.
Final merge `e98ae51c3` receives compile-only validation as directed; it does not
relabel earlier runtime measurements. All paths below are under build/om-r1.

| Suite | Assertions/cases and timing | Evidence |
|---|---|---|
| SDK | 592/592; remaining integrations completed separately | logs/piece1-71021-sdk-tests.log; piece1-final-sdk-wasm.log |
| UI | 4/5 focused; editor-resize also fails exact main 71021 | logs/piece1-final-ui.log; sdk-71021-control/editor-resize-result.json |
| MotionKit | 1,454,712; ten compared moving cycles unchanged | logs/piece1-idle-hold-motionkit.log; piece1-idle-resume-control-cycle-comparison.json |
| Native | MotionKit 28/28; runtime/trajectory 24/24; Rust 90/90 + 45/45 | logs/piece1-final-native-tests.log |
| MachineKit | Earlier full 76/91; 15 failures reproduced on main | logs/piece1-ad9-machinekit-failure-classification.json |
| ProcessKit/weld | 868; compile/run 37.70 s | logs/piece1-final-packages.log |
| ToolpathKit | 222; motion 22, accuracy 2, machining 12, scenarios 4722 | logs/piece1-final-packages.log |
| ProjectKit | 413; compile/run 19.91 s | logs/piece1-final-packages.log |
| Haxe router sampler | Unchanged 5.270061293/5.777883161/4.100338090 s | piece1-final-sampler-regression/summary.json |
| Native router sampler | Affine/TOPP-RA/Ruckig 2.141421360/2.037400329/2.141421356 s | logs/piece1-final-native-sampler-report.json |
| Small/compact VMC | Both cuts, hold/pause/feed cases pass; steps 34962/17833/17833 and 37031/18911/18911 unchanged; 537.20 s runtime | logs/piece1-final-mill-run.log |
| App players | 8/11 affected cases pass; core/background main failures; sheet-router distinct failure paths; enclosed-mill sourcing pending | logs/piece1-idle-hold-app-results.json; piece1-final-main-baselines-results.json |
| Printer material |117.9 mm³ retained,159.5 s with hold/resume; main nominal control117.9 mm³,153.6 s (different requests) | logs/piece1-idle-hold-app-printer-project.log; prior comparison below |

MachineKit's 15 failures reproduce on its frozen main control with matched
suppliers and an external casting-shop manifest root; not repaired here. Tending
rejects stored certificates in both builds, but new hashes differ, so this does
not establish identical inputs. The casting-shop source-root repair shipped on
this branch is already present in the newer main1fe control.

`aa3b161a9` materializes passive-follower jerk from absolute leader ratios while
preserving explicit caps/provenance; unknown terms stay unknown. `db3a56d0c`
raises definition metadata to an explicit 8 MB budget: a valid 400-component mill
needs 2,636,809 bytes; the 1000-component ceiling plus 20% reserve needs 7.91 MB.
Roundtrip/refusal tests retain binary64 coordinates and motion limits.

## Open follow-ups and landing conditions

- Complete final-drift compilation, resolve enclosed-mill drive sourcing and
  coordinate the diverged SDK main before shared fast-forward. Keep the sheet-router
  metadata/collision capacity failures explicit. No unrelated repair or full app
  resweep is authorized by this bounded qualification.
- Main core/background assertions, UI editor-resize and the 15 frozen MachineKit
  failures remain recorded baseline failures, with the scopes above.
- The coordinator performs shared Haxeon-main then parent-main fast-forwards.
  No shared-checkout mutation, push or landing from this session.
- After landing: separately assigned clock-admission design/implementation,
  Piece 2 printer adoption, and S1–S5 one phase at a time.
- Non-affine J3 remains deferred; no non-affine jerk acceptance is implied.
- Split path.cpp into look-ahead/lowering/admission/stop modules after landing.
- Router SR16 resolves ns polynomials versus servo-rate evaluation before RKD6;
  SR6-C replaces assumed drives/computed modes and retunes the policies.
- Corrected rack/mount model and hardware are router-study qualifications, not
  claims of the frozen Cartesian exports. Higher-mode/all-pose convergence and
  actual router device binding remain unqualified.
- Independent StockKit exceptional mesh-worker exit race remains open;
  core2048861, `logs/j6-belt-core-gdb.txt`. Passing ordinary missions do not close it.

## Build-space retention

Piece 1 cleanup removed **8.419 GiB** of superseded bytecode, compiler outputs,
working caches/native scratch and old J4 samples, plus **279 MiB** stale successor
source scratch. Largest groups: J5 production 1.474 GiB; two merge snapshots
1.310/1.309; J4 search 1.036; old frozen bytecode 0.981; Cargo scratch 0.590;
printing-control scratch 0.342. Reports/configuration/patches/manifests remain.
Byte-identical retained J6 exports share storage, saving **0.851 GiB** across
133 paths; paths and SHA-256 contents are unchanged. Main control, current
qualification binaries, executed pose/phase grids and full-feed resume are kept.
Root recovered to **12.3 GB free**, own build approximately **13 GiB**.
File-level inventories: `build/om-r1/logs/piece1-space-prune.json`,
`piece1-stale-successor-source-prune.json`, `piece1-retained-export-dedup.json`.

Final cleanup additionally removed 270,920,809 bytes of completed SDK outputs and
superseded mill bytecode, plus 295,641,538 bytes of regenerable inverse-repair source
scratch. Reports, revision manifests, patches, native providers, main controls and
all J6 exports remain. Inventories: `logs/piece1-final-completed-output-prune.json`,
`piece1-final-source-scratch-prune.json`. Root remained above 4 GiB.
