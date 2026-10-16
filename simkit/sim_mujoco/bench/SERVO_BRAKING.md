# Bounded servo braking diagnostic

Build `nativekit_sim_mujoco_servo_braking_probe` explicitly. It runs an isolated
one-DOF rotor with no contacts, gravity, socket, thread or joint constraints.
Its initial velocity is 0.6864514779427751 rad/s, taken from the refused cabinet
stop. Damping is 0.2 N m/(rad/s), torque is bounded to +/-0.012 N m, and the
target velocity is zero. Each case runs for two simulated seconds.

```sh
cmake --build simkit/build-assembly --target nativekit_sim_mujoco_servo_braking_probe --parallel 2
simkit/build-assembly/sim_mujoco/nativekit_sim_mujoco_servo_braking_probe
simkit/build-assembly/sim_mujoco/nativekit_sim_mujoco_servo_braking_probe 8.636477520317598e-7
```

The optional positive finite argument adds an inertia to the default matrix:
Euler/implicitfast/discrete, inertias 1e-8/1e-7/1e-6/6e-5 kg m^2, timesteps
0.1/0.025 ms, and two controller representations. Default output has 48 JSONL
records; the additional cabinet inertia produces 60. Nonfinite state, engine
warnings, unexpected constraints and torque-bound violations fail the probe.
Failed energy/rest checks in the scalar oracle also fail it. Existing affine
actuator failures are diagnostic records, not an automatic passing acceptance
test; inspect `dissipative`, `rested`, `energyIncreases` and `reversals`.

## Scalar reference

The physical ODE is `I * dw/dt = -clip(D*w, -Fmax, Fmax)`. Its solution slows
linearly while saturated, then decays exponentially. It cannot reverse or gain
kinetic energy without external forces. The probe computes this continuous
solution independently.

The second representation supplies the exact scalar backward-Euler force:
first compute `w_next = w / (1 + h*D/I)` and clamp `-D*w_next` to the same torque
bound. A constant motor force over the step applies that impulse. This is an
oracle for a known isolated scalar inertia; it does not implement a general
robot actuator or a correction for coupled contact dynamics. No production
backend, gain, inertia, joint limit or engine pin is changed.

## Observed pinned-engine behavior

The native cabinet fixture reports CAD spindle inertia
8.636477520317598e-7 kg m^2 and feed mass 0.06925010602547277 kg. These are
derived model properties, not supplier measurements or the complete coupled
effective inertia. `app/tests/assembly-fastening` exports them to
`build/tool-parameters.json` while checking native binding/reset lifecycle.

At this spindle inertia and 0.1 ms, the existing affine saturated actuator
alternates between +0.68645148 and -0.70300388 rad/s. It has 20,000 reversals,
10,000 kinetic-energy increases and no rest after two seconds. The scalar
backward-Euler representation reaches rest with no energy increase or meaningful
reversal, and peak torque 0.00568312 N m, below the same 0.012 N m ceiling.
At 0.025 ms, implicitfast and discrete reach rest but still cross zero once;
Euler continues oscillating. The oracle remains dissipative without that reversal.

Pinned `b8f6aa6d` skips velocity derivatives for force-clamped actuators in
`actuatorDerivSkip`. In this saturated one-DOF case, implicitfast and discrete
therefore reproduce the explicit Euler response. This isolates a numerical
mechanism capable of preventing the cabinet spindle's bounded stop. It does
not prove the cause of the cabinet's clamp overload.

The reference engine and isolated factorized-NoSlip engine must be compared
on identical input matrices. NoSlip is inactive in this contact-free fixture.
The next engine correction needs a coupled bounded implicit actuator solve,
with force/impulse reporting consistent with the applied step. Adding arbitrary
rotor inertia, reducing the authored gain or removing torque clipping is not
established by this diagnostic. The scalar oracle alone does not qualify an
engine change or a cabinet joint.

## Coupled and externally loaded diagnostic

Build `nativekit_sim_mujoco_servo_coupled_probe` explicitly. This is deliberately
outside CTest: the pinned engine fails the independent backward-Euler oracle.
The diagnostic does not enable the experimental engine or change the pin.

Two coaxial rotors have inertias `Ip=4e-6` and
`Ic=8.636477520317598e-7 kg m^2`. A bounded velocity servo acts on their relative
joint. For the coupled mass matrix `[[Ip+Ic,Ic],[Ic,Ic]]`, its exact step is:

```
F = clip(-D*vB/(1+h*D*(1/Ip+1/Ic)), -Fmax, Fmax)
vA_next = vA - h*F/Ip
vB_next = vB + h*F*(1/Ip+1/Ic)
```

Each of 216 configurations runs 1,000 steps and checks that solution, angular
momentum, decreasing kinetic energy, torque bounds, actuator accounting and
relative rest. The matrix covers Euler/implicitfast/discrete, Newton/CG/PGS,
dense/sparse, NoSlip 0/1/8, islands on/off and 0.1/0.025 ms timesteps.
Another 108 cases drive a rotor against a joint limit, then command stop.
They require actual external constraint reaction and torque saturation, and
check the bounded end-velocity force law and acceleration/force balance.
They do not establish thread or contact retention.

The isolated default-off bounded-servo prototype passes all 324 configurations;
maximum velocity error in the free coupled fixture is below 3.9e-11 rad/s and
maximum force error across both fixtures is below 2.8e-12 N m. Its scalar
braking matrix also passes all 60 energy/rest records. The preceding factorized
engine fails the coupled velocity oracle on its first configuration, a retained
negative control. The new prototype is not production-qualified: staged API,
force/acceleration field consistency, inverse dynamics, derivatives, eligibility
changes, fallback, reset and actual cabinet/contact behavior still need audits.

## Accounting and integration follow-up

`nativekit_sim_mujoco_servo_api_probe` checks smooth force/acceleration and
constraint-RHS consistency, actuator sums, actual force balance and the bounded
end-velocity law. Its 108 configurations cover the same three integrators,
three solvers, dense/sparse, NoSlip 0/1/8, with/without an additional explicit
motor on the same joint. They also exercise repeated constraint solves,
forward/inverse agreement, copy/reset, control clamping, changing controls
between step1/step2 and independent analytic transition derivatives. Public raw
stages are compared for Euler/implicitfast; discrete uses its full/split paths,
whose internal actuation stage refreshes its effective metric.

The accounting candidate passes all 108. It keeps implicit actuator force in
`qfrc_actuator_implicit`, separate from the explicit smooth baseline and external
constraint force. The earlier `f82bc845` prototype fails the smooth-baseline
oracle and is retained as a negative control. The scalar and coupled/loaded
diagnostics remain passing; these are reduced fixtures, not cabinet acceptance.

`nativekit_sim_mujoco_servo_damping_probe` adds independent passive dampers to
both coupled joints and compares one applied step to an exact bounded 2x2
backward-Euler solution. It reports every case and exits nonzero on any failure.
Discrete passes all 36 cases; Euler and implicitfast each pass 18 and fail 18,
with maximum velocity error 0.269661 rad/s and end-velocity force error
0.0104346 N m. The constraint solve and subsequent integration use different
effective inertia for these additional dampers. That defect is preserved as an
open engine gate. Earlier discrete-only thread retention failed separately;
these numbers do not justify switching the cabinet integrator or adopting the
candidate. Both new probes remain explicit diagnostics outside CTest.

## Consistent metric follow-up

The damping probe now covers 324 configurations, adding damping supplied by
another actuator or a fixed tendon. Its independent 2x2 solution preserves each
integrator's existing implicit classes: Euler keeps only joint damping implicit,
and discrete+PGS keeps tendon/actuator rank couplings explicit. All cases still
require the bounded servo to agree with the actual end velocity.

The updated experimental engine passes all 324, with maximum velocity error
below 1.1e-15 rad/s. Euler/implicitfast use the same effective velocity metric in
the constraint solve and integration, without importing discrete spring terms.
For discrete rank couplings, NoSlip now uses full effective inverse-Jacobian
rows when bounded servos are present; the preceding backbone approximation
failed eight expanded cases. Both intermediate failure matrices are retained.

The API probe now adds passive joint damping and passes 216 cases, including
independent analytic derivatives for the damped 2x2 operator. The 324 previous
coupled/loaded cases, 60 scalar records, ten thread/contact regressions and four
shared physical screwdriver fixtures also pass. These results do not qualify a
complete cabinet, large-model cost or all unsupported fallbacks. The production
engine pin remains unchanged. Evidence is preserved under
`/media/joao/DEV/materia-builds/cabinet-assembly/evidence/bounded-servo-metric-20261016`.

## Fresh inverse dynamics

`nativekit_sim_mujoco_servo_inverse_probe` creates a second inverse input using
only state, controls and acceleration, without copying forward force caches.
Its 162 configurations include another joint's position/velocity actuator under
negative clamp, no clamp and positive clamp. At engine `9a38016a`, all primed
cases pass but 60 fresh cases fail (maximum force error 0.007099 N m).
The follow-up derives force-clamp state directly for supported memoryless
scalar affine joint actuators. All 162 cases then pass, with maximum error below
2e-18 N m; API, damping and coupled/loaded checks remain passing. It does not
establish inverse behavior for delayed, dynamic, plugin or nonlinear actuators.

The four previous probe matrices also pass at `9a38016a` with factorized NoSlip
disabled. That comparison covers 216 API, 324 damping, 324 coupled/loaded cases
and 60 scalar records. The default-off bounded-servo comparison remains separate.

## Actuator block addressing and native integration

The control-slot probe has 648 cases: 324 require bounded control after a
multi-input PID, and 324 require conservative fallback after an SO3 actuator.
The baseline incorrectly reads limits by actuator id and fails 108 supported
cases. Lookup now uses the actual control address; gear lookup uses the actual
force-output address. All 648 pass. SO3 does not become supported by this fix.
The existing 162 inverse, 216 API, 324 damping, 324 coupled/loaded cases and
60 scalar records remain passing.

The bounded-servo-OFF build also reproduces the earlier factorized engine's
60 scalar and 9,216 fixed contact/friction records byte-for-byte. This does not
qualify all fallback trajectories.

The frozen `9a38016a` full cabinet trial reproduced the earlier clamp/stop
refusal exactly. Native integration was bypassing the new solver: SimKit creates
a motor plus servo per joint under an aggregate joint cap, while the prototype
rejects that shared-cap combination even with a zero motor command. The prior
four passing native screwdriver fixtures thus exercised compatibility, not the
new bounded solve. A native small-inertia braking regression and correction of
the mutually exclusive actuator representation are required before another
cabinet qualification claim. The production capture did match all 28,047
accepted drive frames and the rejecting frame; no operation completed.

## Native single-drive integration

`nativekit_sim_mujoco_native_servo_probe` goes through NativeKit's public world,
joint and command APIs, using the cabinet spindle inertia. Its 36 cases cover
Euler/implicitfast, auto/dense/sparse, NoSlip 0/1/8 and 0.1/0.025 ms steps.
Each checks the independent bounded backward-Euler velocity, braking to rest,
then effort/coast/servo transitions and reported effort bounds. It does not
claim that a final-state effort query is the previous step's applied impulse.
All 36 paired-actuator cases fail; the frozen negative control reproduces that
output byte-for-byte. One affine drive per joint passes all 36, maximum velocity
error below 3.3e-14 rad/s. The native test is registered with CTest only when the
experimental bounded-servo engine is enabled.

The adapter resets every gain/bias term on mode changes and preserves position,
velocity, flow and feedforward laws and force limits. Its candidate native suite
passes 12 tests. The pinned engine passes 11 tests and all four shared physical
screwdriver fixtures; those four reports are byte-identical to the earlier
reference. No engine pin changes.

With the bounded solve actually active, the shared loaded fixture at eight
substeps times out. A diagnostic leaves acceptance unchanged and compares
applied per-tick contact windows against final-state evaluation: applied mean
clamp stays 46–51 N, while evaluated clamp periodically reaches zero and axial
speed oscillates above the qualified rest limit. All four cases pass at 16,
32 and 64 substeps, including loaded stop/withdrawal and refused controls.
The loaded 32/64 results agree within 0.01% in retained clamp and 0.077 micrometre
in depth. These are reference-fixture convergence results, not cabinet
qualification; the eight-substep failure remains preserved.

`nksim_mujoco_world_get_actuator_stats` reports compiled experimental support
separately from actual bounded rows in the latest constraint evaluation.
It neither steps nor refreshes physics. The native probe now requires one row
in servo mode and zero in effort/coast mode, and verifies that reading the
diagnostic preserves rotor feedback. The diagnostic API test also runs against
the pinned engine (compiled support false), and checks handle, backend, size
and owner-thread validation. Cabinet traces retain these counts so a fallback
cannot be mistaken for qualification of the experimental solve.

The live-world reader requires the physics owner thread. Hosted consumers use
`nksim_mujoco_snapshot_get_actuator_stats` or the retained-session-frame wrapper
`nksim_mujoco_frame_get_actuator_stats`. The owner publishes immutable metadata
inside the ordinary snapshot, keeping engine-specific fields out of the core
C ABI. Tests cover concurrent readers, retained lifetimes and mode changes;
the original world reader still rejects foreign-thread access.
