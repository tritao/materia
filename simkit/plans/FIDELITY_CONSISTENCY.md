# Cross-level geometry consistency (SF4)

**Decision.** Compare geometry at every sampled clock against an independent
reference and an explicit physical/numerical deviation budget. Matching a loose
application acceptance limit alone is insufficient. These synthetic reference
scenes have fully authored masses, springs and initial conditions; they do not
assign missing drive data to real machines. No backend behavior, plan clock or
existing tolerance changes.

**Free fall.** `CrossLevelGeometryTests` evaluates a KinematicSession's continuous
quadratic pose at integer nanoseconds and compares the body geometry returned by
Ideal and Physical sessions at the same 100 clocks. A 1 kg body starts at z=1 m,
at rest, under g=9.81 m/s², without contacts. For semi-implicit Euler the signed
vertical deviation is exactly g·t·h/2, where h is the physics substep. Both signed
prediction and transverse coordinates are checked, with a floating-point budget
proportional to substep count and coordinate magnitude. The test repeats with
h=1 ms and 0.5 ms; it must resolve the halved numerical deviation rather than
merely remain below a fixed limit. The registered `cross-level-geometry` case
explicitly permits Kinematic evidence and observes all three engineering levels.

**Accelerating transmission.** The native MuJoCo suite compares both body poses
of two 1 kg sliders to the same rigid commanded trajectory x=F·t²/(4m), F=20 N.
The authored spring permits relative displacement δ, with
δ''+(2K/m)δ=F/m. Let h be the substep, r²=(2K/m)h²/4, θ=2 asin(r),
and δs=F/(2K). At substep n, semi-implicit Euler predicts
δn=δs[1−cos(nθ)+tan(θ/2)sin(nθ)]. The center is the continuous
reference plus F·t·h/(4m). Each observed body must match this independent discrete
solution within accumulated floating-point roundoff, as well as the continuous
geometry envelope δs[1+1/sqrt(1−r²)]/2+F·t·h/(4m). Transverse coordinates and
body/joint geometry agreement are checked at every tick. Zero authored damping
makes the oscillator prediction exact; no fitted tracking margin or servo law is
involved.

| K (N/m) | h (ms) | Peak geometry error (mm) | Derived envelope maximum (mm) |
|---:|---:|---:|---:|
| 400 | 0.5 | 26.386314 | 26.500313 |
| 1600 | 0.5 | 7.499334 | 7.750313 |
| 400 | 0.25 | 25.138814 | 25.375078 |

**Coverage.** These periodic reference checks cover rigid inertial motion and
compliant transmission motion, including time alignment, geometry readback,
stiffness scaling and timestep scaling. The existing canonical Kinematic stock,
FK and collision tests remain separate geometry-consumer checks. Existing native
rotated-frame FK, sag and belt-frequency regressions remain required. This is
not a new continuous collision proof, a whole-printer tracking certificate or a
claim that every application in the frozen SF0 ledger has been compared across
levels. Real-machine comparisons need their own authored servo, quantization,
contact and compliance budgets; RF13's physical holds remain a separate follow-up.

**Acceptance.** Free fall's maximum signed deviation is 0.981 mm at h=1 ms
and 0.4905 mm at h=0.5 ms, identically for Ideal and Physical (prediction agrees
within floating-point roundoff). All three native MuJoCo/session/runtime suites
pass, including the three transmission variants above. The named Haxe case and
adjacent Ideal contact/Kinematic stock cases pass. The full printing gate passes; no full-workspace or all-application reclassification is
claimed by this reference-scene change.

**Repeat.** The native references run in the ordinary MuJoCo test executable;
Haxe references run through the project-source harness with
`PROJECT_SOURCE_ONLY=cross-level-geometry` (or as part of its complete registry).
