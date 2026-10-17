# Fidelity acceptance (SF6)

**Scope.** SF0–SF5 and the stock-printer portion of SF6 are implemented. The
landing replay keeps main's tending behaviour and certificates; the experimental
layout and its 119 s scanner interlock failure are moved to the
[tending follow-ups](../../machinekit/examples/machine-tending/PLAN.md#follow-ups-separated-from-simulation-fidelity).
PL fixtures and PL8/PL12 remain future work. No pellet feature is included here.

**Printer geometry.** The full 20 mm Kinematic cube passes the device cube's
shared oracle: unchanged 2% feed-volume, 200 µm outer-bound, 300 µm hole-diameter
and 200 µm hole-center limits. Planned time is **905184361181 ns**, excluding two
explicitly assumed zero-time input waits. Deposited/fed/retained volumes are
2809.744535 / 2810.049723 / 2789.490464 mm³. Bounds are
[99.999203, 99.945000, −0.004931] to [120.000737, 119.995669, 20.008392] mm;
the fitted hole is 6.029698 mm across and 21.381545 µm off-center. Joined export
and live chunk publication give exactly the same geometry, clock and 346907 beads.

| Rebased full cube | Wall (s) | CPU (s) | Process peak RSS (KiB) | Enclosing cgroup peak (bytes) |
|---|---:|---:|---:|---:|
| Kinematic joined export | 150.97 | 189.50 | 1994008 | 2033401856 |
| Kinematic live headless chunks | 158.77 | 335.17 | 4045188 | 4149403648 |

Publication uses the ordinary 0.25 s contour cadence and real SceneKit uploads,
without viewport drawing/frame pacing. There are 500 final chunks, 13056408
vertices and 470030688 retained stock-stream bytes. `vertices=0` in chunk-only
mode means no joined export was requested. SceneKit also owns upload copies;
RSS includes allocator retention. Chunking does not establish constant large-part
RSS. These runs share machine load and differ in work; their times are
observations, not controlled speedup claims.

**Device/Physical checks.** Full Test/device cubes on fresh main and the branch
both finish in 1043.3 simulated seconds with identical geometric results:
2788.5 mm³ retained, 2809.1 mm³ deposited, 2810 mm³ fed; integer-micrometre
bounds [99989,99990,−7] to [119998,120000,20010], hole 6013 µm across and
7 µm off-center, 86485 beads. This execution clock includes device/thermal work
and is not the Kinematic plan clock. Test/Physical short prints pass; the rebased
Physical short-cube nozzle deviation is 853 µm within the unchanged derived
bound. The complete printing gate also passes through the no-test-cache workspace.

**Physical identity.** SHA-256 over naturally consumed immutable native joint
position/velocity/effort, body pose/velocity and fixed-step clock samples is
bit-identical between fresh main and the branch for force search, all four cobot
sizes, track arm, track welding, overhead arm, gantry welding and short printing.
The probe forwards existing reads, adds no state queries and changes no model.
Counts and digests are retained in the [comparison ledger](fidelity-suite-comparison.json).
At this checkpoint Physical's existing impedance/control policy was preserved and RF13 was separate.
RF13 is now active on this branch; these earlier identity results do not certify that integration.

**Verification.** The [current paired ledger](fidelity-suite-comparison.json) and
[runtime record](fidelity-runtime-verification.json) report fresh controls against
fresh main `ed685b2d803e8e7fe6b4924ca071f436bc56eaef`, separately from the
measurement harness's source head. The linear landing base is `434f9340e`:
it differs from that measured main only by the assembly-presentation plan; all
production source/submodule blobs match. The frozen SF0 ledger is unchanged. Failures
are accepted only with matching fresh-main exceptions/semantic traces; this is
not an uninterrupted green workspace claim. Later main changes are not silently
mixed into these controls. Historical comparisons against old runtimes/eager
collision are not substituted for fresh-main evidence.

**Limits.** Kinematic replay does not claim thermal/contact-dependent cycle time,
force, sag or tracking acceptance. Those checks retain their declared Physical
(or explicit diagnostic Test) execution. Other process adapters remain explicit
unsupported cases until implemented. PL1 and unrelated example behaviour are out
of scope; pellet full-size geometry/short Physical acceptance depends on PL fixtures.

**Inherited failures.** Every row below fails identically on fresh main; the paired
ledger retains the case names, both source heads, exact exception text and semantic
traces/digests. Counts include separately selected cases that reach the same fault.
No failed case is treated as a pass.

| Main-identical issue | Cases |
|---|---:|
| Unsupported closure diagnostic oracle | 1 |
| Test screwdriver finger/housing collision at 9.97 s | 4 |
| Arm hierarchy/root-body oracle | 1 |
| Installed mill Z-brake count oracle | 3 |
| Tending certificate input fingerprint mismatch | 14 |
| Router timing op 9: distanceToTime error −1 | 2 |
| Hobber drive/guarded-door count oracle | 1 |
| Hobber scene missing removed field | 2 |
| Background-launch Start-page visibility oracle | 1 |
| Mobile probe has no checked reachable normal orientation | 4 |
| Mobile registration outside retained pose-error bounds | 3 |
| Mobile pack mass/inertia handoff oracle | 1 |
| Test screwdriver grasp not confirmed at 157.62/157.69 s | 2 |
| BK12 support envelope: 32 solids instead of one | 2 |
| Missing component role parameter | 3 |
| Router mass: expected 37.0125733863, got 36.4927570605 | 1 |
| Mill screw nut/table overlap: 14.492166911 mm³ | 1 |
| Shaft connector no longer resolves to its face/edge | 1 |
| Obsolete free-text material rejection oracle | 1 |
| Stepper face dimension: 57 versus 57.3 | 1 |

The no-cache workspace has five failed actions: hobbing-cam crashes on both builds
at null in `ProgramCompiler.resolveTarget:996` with matching source stacks; four
MachineKit shards reach the certificate, material-rejection or router-mass issues
above. The independent 91-group runs cover beyond the unsharded suite's first
failure. Editor coverage is 35 branch/32 main groups, with the same two errors:
unchanged top/status render subtrees and a generated project without a source
baseline. All three added fidelity groups pass. Native SimKit has 64 passes and
one unavailable-uinput skip; all 18 MotionKit native executables pass. The runtime
record contains the complete gate and control evidence.
