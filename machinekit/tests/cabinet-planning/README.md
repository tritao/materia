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

These are geometry and reach checks, not certification of a full robot path,
tool change, contact placement or the combined controller sequence. The
existing contact-placement campaign remains the seating physics gate.

Run `haxeon workspace test --workspace materia.workspace.json --only cabinet-planning --no-test-cache`.
