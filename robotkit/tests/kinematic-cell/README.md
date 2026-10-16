# Kinematic cell planning

`KinematicCell` owns a continuous collision scene, pose-preserving attachments
and its planning clock. It takes a CollisionKit world and authored convex
solids; it does not run contact dynamics. The existing `ToolChangeTransaction`
owns lock feedback, tool identity, output safety and runtime selection.

Translation paths retain attitude and conservatively inflate each moving body
by the full edge displacement. This catches obstacles between samples and
includes attached payloads. A blocked edge leaves the last accepted pose and
time intact. Rotation is explicitly refused; robot IK and certified joint-path
motion remain the caller's responsibility. This fixture does not qualify
cabinet reach, paths, latch hardware or the complete assembly sequence.

The test checks a continuous two-tool exchange, stationary outgoing tool,
capture refusal, attachment-cycle refusal and a thin obstacle between distant
endpoints. It runs in milliseconds and writes no artifacts.

Run `haxeon workspace test --workspace materia.workspace.json --only robotkit-kinematic-cell --no-test-cache`.
