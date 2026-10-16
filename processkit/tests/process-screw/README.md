# Clocked screwdriver process

The shared simulated screwdriver has an explicit `processClocked` planning
option. It integrates program angle and speed on the session clock and reports
modeled torque. Actual screw identity, pickup, geometric engagement, member
attachment and process faults still apply. This option rejects physical-thread
or physical-tightening settings; it supplies no measured clamp/braking evidence.
The explicit scene `process_model` mode selects it.

The fixture disables native spindle effort, then checks successful tightening
and named-member attachment independently of shaft motion. Missing screws,
damaged lead-in, angle outside its window, stripped joints and unseated parts
must fail. It writes no evidence bundles.

Run `haxeon workspace test --workspace materia.workspace.json --only processkit-process-screw --no-test-cache`.
This shared code is owned by the screwdriving worktree.
