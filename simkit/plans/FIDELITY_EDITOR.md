# Editor fidelity and geometry scrubbing (SF5)

**Transport.** Sensors exposes Kinematic, Ideal and Physical preview selection,
a separate Preview action and the actual active level. Play always closes any
geometry preview and requests Physical dynamics; selecting Kinematic does not
change Play into animation. The explicitly selected Test backend retains its
diagnostic label. Ideal/Physical Preview requires MuJoCo; unsupported devices or
processes are rejected by the existing backend contracts. Pause, Step, Reset and
Stop operate on a geometry preview when one is active. Play from a paused Ideal
session rebuilds it as Physical. Background preparation, pending-state detection
and installation carry fidelity as part of their configuration. Active labels
come from the installed session, even while another configuration is pending.

**Geometry.** The initial project adapter supports generated print jobs. It uses
the same assembly conversion, material/mass overrides, device planning model,
PrintingMotionBinding, drive checks, shaping, parser and lowering as physical
print execution. Shared PrintMotionDefinition contains the parser/lowering;
there is no second planner or alternate G-code approximation. AssemblyRobot's
shared modelData conversion constructs data, not runtime devices. Canonical
KinematicGeometry poses the geometry-centered CAD parts with the same link and
part-center transforms as physical presentation. The SF2 KinematicDeposition/PrintingStock consumers now
publish deposited material through the same runtime mesh parts as physical
printing. PrintProgramGeometry shares bounds, layer heights, feature colours,
ray-budget policy and stock construction with the physical player. Preview constructs no dynamics
world, virtual controller, heater, homing or contact observations. Floating bases,
closures, coordinated cells and other process kinds without a timed adapter are
explicitly unsupported. This does not advertise a geometry substitute for their
physical preview.

**Clock and scrubbing.** KinematicPreview owns the ordinary ProgramPlanner and
KinematicProgramReplay, using the same lookahead policy as ManipulatorMotion.
It evaluates certified native polynomials at their nanosecond clocks and retires
consumed windows. Pumping has a 4 ms cooperative budget and 128-sample cap;
a single native operation can still exceed that budget. The slider covers the
visited time range; Preview continues planning/replaying toward the end. Seeking
backward cancels that cursor and restarts the same compiler from the authored
reference; it retains no whole-program plan history. The authored program,
compiler geometry and CAD still consume their normal memory. No claim of constant
backward-seek latency is made. Scene changes and leaving Simulate close the
preview; object editing is disabled while previewing. Viewport snapshots and
telemetry carry Kinematic and the geometry clock rather than claiming a physics
step.

**Material clock.** Deposition commits at a 2.5 ms grid anchored to the program
clock, plus exact plan endpoints, events and process boundaries. A scrub stop
between these instants updates the CAD pose exactly and shows the material's
own last committed clock (at most one grid interval behind); it does not change
the deposition cadence. Elapsed material time includes skipped display-only
samples. Forward scrubs keep the same stream; backward scrubs discard the stock,
flow/retraction state and contour worker before replaying from the authored
reference. Only the current generation can publish meshes. Stop restores the
original CAD geometry. Completed/paused previews publish the final contour even
when no further motion frame is due. Mesh refresh retains the physical player's
0.25 s cadence and the cooperative budget's existing native-operation caveat.

**Inputs.** Dwell, event instants and window endpoints retain the SF2 contract.
An input wait blocks geometry replay. The operator can explicitly choose
“Assume input satisfied now (0 s wait)”, alongside the required channel/value.
This is an operator assumption for geometry, not a simulated heater/contact
measurement or prediction of process cycle time. Backward replay asks for the
assumption again; observations are not silently cached or fabricated. No feed
override, runtime retiming, forces or tracking acceptance is added to geometry
preview. Collision overlays remain sampled geometry, not a continuous proof.

**Checks.** Cursor regressions cover exact interior sampling, backward replay
parity, input blocking, explicit release, invalid seek times, disposal and
background fidelity propagation. Generated-printer acceptance exercises the
project adapter, CAD pose restoration and Play's actual Physical-session
admission after a geometry preview. The ordinary editor suite, physical printer
checks, cross-level references and printing gate remain regression checks.

**Verification.** Default AppTests pass, including exact 50 ms seek/backward
sample parity, input waits and finite destinations across acknowledgement, actual
Ideal/Physical application rebuilds and pending-level labelling. Nine distinct
project-source cases pass: printer-preview, printer-stiffness, printer-project,
printer-shaping, printer-mirror, printer-frame, ideal-contact,
cross-level-geometry and kinematic-stock. The final generated-printer case
records both Kinematic and Physical evidence. The full printing gate passes;
its benchmark sources/native providers are unchanged. Full-workspace and every
other application's cases were not repeated for this editor change.

**Material verification.** Rewinding resets material and contour ownership;
irregular forward scrub stops reproduce the same material timestamps, volume and
bead count. The complete editor suite, replay contracts and Physical short-tab
comparison pass. Full-cube geometry and measurement scope are recorded in the
[SF6 printer acceptance](FIDELITY_ACCEPTANCE.md).
