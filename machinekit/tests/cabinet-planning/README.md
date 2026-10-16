# Cabinet planning geometry and reach

This fast fixture builds the cabinet's existing authored collision solids
through `AssemblySimulationBridge.collisionPieces` and `CadKinematicCell`.
It needs no BRep rendering or physics engine. A gauge must pass the actual
controller/support/backplate bores; an offset gauge must hit material. Moving
the controller preserves the prepared supports and the planning clock.

`CabinetPlanningRobot` uses the actual Reach850 arm, its source joint limits
and the fitted screwdriver's mount-to-TCP transform. Both controller socket
frames pass full-frame IK and independent FK checks. Unreachable and invalid
targets must preserve the last accepted arm coordinates.

The normal fixture also checks actual full-robot reference clearance, pickup
approaches and carried-screw air paths for both controller screws through the
existing conservative `CollisionPlannerSpace` joint-edge certifier. Screw
geometry changes from a fixture to a carried payload and back to observed
stationary geometry between the two operations. New obstacles invalidate
clearance even after pickup; nonfinite/out-of-limit coordinates are refused.
Shared `JointScrewdrivingMotion` plays each certified joint curve in the actual
full CAD state. Held screws follow carrier FK; the first seated screw stays
fixed during second-screw travel. Each endpoint passes independent full-cell
socket FK. New scene observations invalidate outstanding playback before the
next sample, preserving accepted coordinates and clock. The reference air
clock uses 1 rad/s joint speeds and no acceleration model; it excludes the
physical/process/tool-change durations.
These checks run in about 30 seconds, including CAD generation, with no physics
engine or per-attempt artifacts.

The post-pickup poses and completed first-screw pose are declared planning
boundaries in this fixture. They do not count as vacuum, physical pickup,
thread-engagement or tightening evidence. The contact pickup/retract primitive,
tool change, physical handoff and process continuation still need coupling in
one controller sequence. The existing contact-placement campaign remains the
seating physics gate. The certificate applies to joint interpolation, not to
a different Cartesian trajectory played between the same endpoints.

Run `haxeon workspace test --workspace materia.workspace.json --only cabinet-planning --no-test-cache`.
