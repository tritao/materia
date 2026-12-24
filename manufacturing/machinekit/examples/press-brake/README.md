# Sheet metal press brake

Open `materia.project.hxon` from Materia's Start page. The preview shows the assumed
40 t, 1600 mm WC67Y-style machine alone. Its ram, tooling and backgauge are ordinary
assembly members; edit joint coordinates to inspect their motion.

Open `materia.controllers.project.hxon` to inspect the SM13 controller assembly: the press,
a cobot with the mounted four-cup vacuum tool, its pedestal, air supply and separate press/robot
cabinets. Simulation starts with safety unarmed. The cabinets exchange the measured press image
and robot requests through physical signal wires. The tool keeps vacuum through a commanded
stop and clears it on emergency stop.

This controller probe has no blank or handling mission. Open `materia.cell.project.hxon` for
SM13's complete one-bend P1 simulation: source pickup, measured backgauge registration, ram
following, physical springback and outfeed placement. The cell uses a Reach1300 arm on a
450 mm riser at 550 mm stand-off. The latest accepted pre-rebase cycle took 61.60 s with
0.609 mm maximum follow error, a 90.024° released angle and no unintended contacts.

SM14 adds draft jobs `p2`, `p3`, `p4` and `p1-clamp-regrip` to that project. Full multi-bend
physical acceptance is in progress. P2–P4 share an assumed gooseneck punch and 100 mm V12 die
block. Table transfers require gravity support and checked tool access; press transfers retain
stock ownership under the clamp until the new vacuum seal is confirmed.

The current P2 desktop preview can wait a long time on its first transfer while runtime
routes are checked. It is a development preview; real-time performance is not accepted yet.
The remaining SM14 plan in `core/cadkit/plans/SHEET_METAL.md` requires explicit background
preparation and progress, responsive Pause/Step/Reset controls, 1× physical playback and
measured performance over the complete P2–P4 batch, in addition to the physical bend checks.

Open `materia.stock.project.hxon` to inspect an authored P1 blank resting on a trial support
table. Simulation loads the sheet graph as physical wall/bend bodies; display and clearance
follow their measured geometry, and reset restores flat stock while retaining its root identity.
The blank starts side A up. The separate cell project supplies automatic pickup, registration and bending.

- `Y1` is downward ram travel, 0–100 mm. The torsion bar couples `Y2 = Y1`.
- `depth` positions the independently guided mechanical depth stop, 0–100 mm downward.
- `X` is backgauge distance behind the punch line, 0–500 mm.
- `R` raises the fingers from the lowest installed die top, 0–120 mm.

The default tooling is a 150 mm straight punch row over a 200 mm V12 die row.
`PressBrake` also accepts a typed `ToolLayout`; holders derive their height from
the installed punch and die heights, preserving an assumed 80 mm open tool gap.
The cylinders have 100 mm rated stroke. Installed tooling does not permit every
combination of ram and backgauge coordinates: full ram travel can drive the punch
through the die, and raised fingers at X = 0 can strike the punch holder.
The planner checks operating strokes; service travel is checked without tooling.

`PressGeometry.of(press)` rebuilds planning dimensions from connector poses,
part bounds and joint limits. All geometric machine members participate in planning collision
checks through compiled assembly FK; the independent depth setting is held at the program
stop position during a stroke. Installed punches and dies use the analytic tool-row checks.
Cylinder bodies, moving rods, frame envelopes,
servo ratings and the 40 t capacity are explicit assumptions pending vendor
drawings. Its assumed 48 V servo bus uses the low-voltage winding family,
32 A phase-RMS amplifiers and a 30 A DC source with a 1.5 kW regenerative
shunt. Assembly rebuild checks their simultaneous peak demand; the mechanical
torque-speed curves are unchanged. Frame and demo envelope checks do not rate the tools or certify a
bend sequence. Tool contact and bend-order collisions are checked by the later
single-bend and sequence-planning steps.

Both ram cylinders drive joints between their barrels and moving rods through a shared
closed-centre valve block. Its pressure feed and tank return, and each cylinder's
A/B hoses through two distribution blocks, are assembly service connections included in the BOM. Regulated
pressure is derived from the two 160 mm bore areas to limit their combined
extension force to the assumed 40 t frame capacity.

The reference flow setup is 80/8/70 mm/s approach/working/return, changing at
68.5 mm extension: an explicitly assumed 80 mm gap, 1.5 mm blank and 10 mm
clearance. `PressBrake` accepts a `CylinderPhaseSpeeds` for other setups; it
never infers thickness. Agreeing valve coils close the centre.

The frame is one welded C-frame with a vertical bed plate, ram guide pads and
rear gauge beams, service platform and depth-stop columns. The hydraulic
tank carries its pump, motor and valve; the electrical cabinet carries two trays
for the supply and amplifiers. Curtains sit on welded side brackets. Named seats
locate the parts. Generic assembly integrity checks support, material interference
and sampled press travel in the standalone press and assembled cell.
