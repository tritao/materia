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

`continueProcess()` transfers an already picked and geometrically engaged screw
to `ClockedTighteningProcess`, which adopts the same model and sampled entry
geometry. Tightening advances on the caller's planning clock, with no native
ticks. On acceptance and modeled rest, release commits the actual screw's
attachment transform to its named fixture; the native session applies that pose
if physics resumes. A planning fixture can consume the same transform immediately.
This bounded continuation requires a stationary work frame. Changed work,
duplicate/premature handoffs, NOK release and stale owners after reset are
refused. Backout requires a separate recovery primitive.

The small fixture covers continuation success and damaged, angle, stripped and
unseated faults, preserving the existing native-clock cases. It checks that
native time stays fixed through the process and that a later native tick applies
the committed attachment pose. This does not qualify cabinet paths or a physical
thread helix.

`ProcessScrewdriverHandoff` preserves one runner/output contract across this
transition. It refreshes the physical entry before adopting the model, then
keeps native physics frozen through modeled release and withdrawal. Selecting
the next program returns control to the caller's contact owner, which must map
the tool configuration at rest. The cabinet sequence covers this adapter with
actual CAD driver/screws and a missing-second-screw refusal.

Run `haxeon workspace test --workspace materia.workspace.json --only processkit-process-screw --no-test-cache`.
This shared code is owned by the screwdriving worktree.
