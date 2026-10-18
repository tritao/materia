# Ideal dynamics and declared acceptance (SF3)

**Ideal.** MuJoCo resolves an Ideal request once at construction. Body mass,
geometry, friction, contacts and force-limited effort/flow sources remain. Scalar
position/servo sources become joint constraints instead of authored PD laws;
transmission springs and helix compliance become rigid constraints. Gains and
spring laws remain in the original model data. Numerical constraints retain the
solver's timestep floor and residual; Ideal is not exact polynomial replay.
Position sources prescribe motion without asserting motor torque capacity. Force
search, tracking error, brake capacity, sag and shaping acceptance remain Physical.
Virtual step-counter devices are unsupported in Ideal: there is no hidden
quantization path or fallback to Physical/Test. No default gains are invented.

**Ownership.** The topology creates inactive source constraints and caches their
indices. Target mode activates/deactivates them; effort/flow modes release them.
Solver-max impedance belongs only to Ideal. Physical's existing constraint policy,
servo laws, constitutive responses and device behavior stay unchanged. The RF13
follow-up (physical holds/impedance/follower-load changes) remains separate.

**Declarations.** `SimulationCheck(name, minimum, actual)` binds an individual
property to its producing session; `session.acceptance` supplies the session's
immutable actual level. The explicit semantic relation is Physical -> Ideal ->
Kinematic; Test satisfies only Test. Unknown levels fail. Every result records
minimum and actual levels; enum integer ordering is never used.

`SimulationAcceptance.run` surrounds a harness case. `SimulationRequirement.Model` means
simulation-free model/data acceptance, and rejects world/session/replay-kernel
construction. `AtLeast(level, diagnosticComparison)` requires matching evidence before returning.
Scopes are thread-local, nest with parent validation, and restore on exceptions.
Mixed cases explicitly permit Test comparisons, which are separately recorded and
cannot satisfy an engineering minimum. World-only typed façade checks are covered,
not only sessions. Native C++ test fixtures keep their explicit world descriptors.

**Project source.** Every registry case and generated pick/place matrix case has
an explicit declaration. Groups expand to their members' declarations. Existing
mixed execution, device, tracking and force cases retain their actual backends and
tolerances; no blanket lowering is performed. `kinematic-stock` isolates shared
stock/FK/collision geometry at Kinematic; `ideal-contact` checks a gravity-supported
rigid object at Ideal. Analytic arm/gantry/cobot checks consume the canonical model
and mounted TCP without constructing device worlds. They are Model checks, not a
claim about observed tracking. `printer-stiffness` checks the constitutive data and
analytic envelope, so is Model; integrated printer stretch/sag/shaping stay Physical.
Moonraker transport/mirror checks are also simulation-free Model/contract evidence.

**MachineKit.** Smoke groups inspect CAD, assembly, compiler and model data. Each
group runs under an explicit Model declaration, as does the outer entry point and
its focused switches. A future simulation check must leave that boundary and
supply its own declared session. Names such as `RobotArmPhysicalTests` describe
physical model data, not evidence from an integrated world.

**Checks.** Native regressions exercise gain-independent Ideal holding and release,
a soft authored transmission represented rigidly, contact-supported falling, and
bit-identical capacity-limited pneumatic results across Ideal/Physical. Session
status/reset retains Ideal layers. Haxe checks cover all 16 level combinations,
missing evidence, Model/Physical mismatches, diagnostic non-promotion, exception
restoration, and actual-level result labels. Physical native suites and the Haxe
binding smoke remain regression gates. Existing mixed programs are not converted
to Ideal solely because their names mention grasp/contact: force and settling
assertions require splitting first. [Cross-level reference checks](FIDELITY_CONSISTENCY.md) cover SF4; [editor selection and scrubbing](FIDELITY_EDITOR.md) cover SF5's
initial print-job adapter. Full-part performance acceptance remains SF6.
