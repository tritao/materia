# Hot-wire controller contracts

Verified 2026-10-16 for foam-cutter FC6. Mach3/LinuxCNC and configured
all-linear grblHAL/FluidNC import and bounded G93 export are implemented.
Configured Marlin foam mode uses its ordinary F instead of G93.
Hardware/plugin qualification remains separate from the interpreter's
documented language.

## Mach3 first

[Using Mach3Mill, revision 1.84-A2](https://www.machsupport.com/wp-content/uploads/2013/02/Mach3Mill_1.84.pdf),
sections 10.1.1, 10.1.6, 10.7 and 10.7.28:

- X/Y/Z and optionally A/B/C are linear axes. U/V/W alias A/B/C;
  they are not additional independent coordinates. Reject simultaneous aliases.
- G94 refers to the programmed linear XYZ(ABC) path. A configured rotary
  coordinate changes feed interpretation, so axis type must be explicit.
- G93 specifies reciprocal minutes; each feed block needs its own F.
  G0 is unaffected.

Implementation decision: use X/Y for the left tower and Z/A for the right,
with A configured linear. Reserve rotary B for indexed-table work (FC13).
This is our declared mapping, not a claimed factory default. Prefer G93 posts:
for a desired span duration `seconds`, emit `F = 60 / seconds`. Keep the
controller mapping configurable. Do not interpret U/V as independent LinuxCNC
coordinates when importing a Mach3 program.

## LinuxCNC

[CNC machine overview, feed rate](https://linuxcnc.org/docs/stable/html/gcode/machining-center.html#sub:feed-rate)
and [G93/G94/G95](https://linuxcnc.org/docs/stable/html/gcode/g-code.html#gcode:g93-g94-g95):

- With XYZ motion, G94 feed measures XYZ distance and other axes follow.
- With XYZ stationary and UVW moving, feed measures UVW distance.
- G93 specifies reciprocal minutes, requires F on each feed block and does
  not change rapid moves. Returning to G94 requires a new feed rate.

Implementation decision: map towers to XY/UV. The importer must handle the
UVW-only fallback, not treat every stationary-XY move as zero duration.
Do not use a four-dimensional norm or the faster face for LinuxCNC G94.
For authored CAM feed limits at both faces, export G93 from the desired
duration instead. Regression fixtures must distinguish the two conventions.

## Output configuration

S is a configured spindle/output command, not universally watts or
a normalized fraction: posts need an explicit full-scale mapping and matching
controller configuration. Paired arcs must only be posted where the selected
dialect can express both sides; otherwise sample to a stated chord tolerance.

## grblHAL and FluidNC

Source contracts are pinned to grblHAL/core
[`4ec1ae44b857a70d2f9298344feac4b43ed0eb6b`](https://github.com/grblHAL/core/tree/4ec1ae44b857a70d2f9298344feac4b43ed0eb6b)
(2026-10-15) and bdring/FluidNC
[`99923182d4db5f1c1a6a60bd585f4eb8bafc7098`](https://github.com/bdring/FluidNC/tree/99923182d4db5f1c1a6a60bd585f4eb8bafc7098)
(2026-10-12), reviewed 2026-10-16. They describe firmware language and
planning, not qualification of a particular driver board.

Both planners measure the complete configured axis-vector length in G94;
G93 instead scales the inverse feed by that length. See
[grblHAL planner](https://github.com/grblHAL/core/blob/4ec1ae44b857a70d2f9298344feac4b43ed0eb6b/planner.c)
and [FluidNC planner](https://github.com/bdring/FluidNC/blob/99923182d4db5f1c1a6a60bd585f4eb8bafc7098/FluidNC/src/Planner.cpp).
This differs from LinuxCNC's XYZ/UVW priority. `GrblHal` and `FluidNc` default
to XY/UV in `HotWireSettings`; G94 uses the four-dimensional norm, G93 uses
reciprocal minutes, and G0 uses the configured rapid limits.

All four mapped grblHAL axes must be configured linear. Its optional rotary
correction changes mixed-axis G94 semantics, so rotary flags must be clear.
Build the required axis letters; `AXIS_REMAP_ABC2UVW` can expose UVW on
smaller builds. `LATHE_UVW_OPTION` must be disabled: its UVW words are lathe
increments, not independent tower axes. Keep experimental path blending
disabled. See the pinned
[configuration](https://github.com/grblHAL/core/blob/4ec1ae44b857a70d2f9298344feac4b43ed0eb6b/config.h)
and [word parser](https://github.com/grblHAL/core/blob/4ec1ae44b857a70d2f9298344feac4b43ed0eb6b/gcode.c).

FluidNC fixes ABC as rotary letters. The post therefore permits only
XYZ/UVW, and treats U/V as independent axes rather than Mach3 aliases. Its
[axis types](https://github.com/bdring/FluidNC/blob/99923182d4db5f1c1a6a60bd585f4eb8bafc7098/FluidNC/src/Types.h)
put U/V after XYZABC; configure the logical UV axes and any intervening
axes. [GCode.cpp](https://github.com/bdring/FluidNC/blob/99923182d4db5f1c1a6a60bd585f4eb8bafc7098/FluidNC/src/GCode.cpp)
converts inches for linear axes, supports G93/G94 and accepts compatibility
G61 without enabling exact stops. Both families require a static spindle/PWM
output with the declared S scale; dynamic laser power modes are excluded.

Neither compatibility G61 establishes our bounded exact-stop contract. These
posts emit `G4 P0` after **every** motion instead. The pinned
[grblHAL dwell](https://github.com/grblHAL/core/blob/4ec1ae44b857a70d2f9298344feac4b43ed0eb6b/motion_control.c)
and [FluidNC dwell](https://github.com/bdring/FluidNC/blob/99923182d4db5f1c1a6a60bd585f4eb8bafc7098/FluidNC/src/MotionControl.cpp)
drain queued motion even for zero seconds. Shared lowering preserves this
as a path boundary, without passing an invalid zero timed dwell to MotionKit.
This prevents the next chord from changing a junction before the previous
queue has reached rest.

G4 P uses seconds. FluidNC truncates the single-precision P×1000 product to
signed integer milliseconds. grblHAL rounds up to its `DWELL_TIME_STEP`,
50 ms by default; the final `HotWireSettings` argument supplies a different
1–255 ms build value. Import models those conversions. Export checks the
resulting delay against its time tolerance and refuses unrepresentable
requests. grblHAL delays are bounded to 65,534 ticks so the smallest
documented counter cannot wrap; FluidNC delays must fit signed milliseconds.
See grblHAL's
[delay loop](https://github.com/grblHAL/core/blob/4ec1ae44b857a70d2f9298344feac4b43ed0eb6b/nuts_bolts.c).

## Marlin foam mode

Pinned Marlin revision
[`e3ea376ea7ff31bfe63949858d8176a97be05daf`](https://github.com/MarlinFirmware/Marlin/tree/e3ea376ea7ff31bfe63949858d8176a97be05daf)
(2026-10-16). `FOAMCUTTER_XYUV` uses internal X/Y and I/J pairs; their public
letters are configured with `AXIS4_NAME` / `AXIS5_NAME`, with rotation flags
disabled. Its
[move-distance function](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/module/motion.cpp)
uses the larger pair distance. This is neither LinuxCNC priority nor the
four-dimensional grbl norm. The
[dispatcher](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/gcode/gcode.cpp)
has no G93/G94 feed-mode handlers: a post must encode each chord's desired
time as its ordinary F. G61 is saved-position restoration, and M30 deletes
an SD file; this family must not reuse the current G61/M2/M30 headers/endings.
Its [G4](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/gcode/motion/G4.cpp)
uses P milliseconds or S seconds and synchronizes first.
Its [G0/G1 implementation](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/gcode/motion/G0_G1.cpp)
also depends on `G0_FEEDRATE` / `VARIABLE_G0_FEEDRATE`: with no special G0
rate it shares the ordinary F; a fixed G0 rate can override that F. The
settings declare that build contract, and preserve explicit
rapid feeds in the motion binding. G20/G21 require `INCH_MODE_SUPPORT`.

`HotWireFlavour.MarlinFoam` requires a `MarlinFoamSettings` in the final
`HotWireSettings` argument. Declare the initial feed (m/s), the firmware
startup S, and one of `SharedFeed`, `FixedFeed(speed)` or
`SeparateFeed(initialSpeed)` to match the G0 build. Configure
`FOAMCUTTER_XYUV`, both nonrotating I/J axes (default public U/V), no extruder,
`INCH_MODE_SUPPORT`, an ordinary static spindle output with the declared S
scale and `HAS_RESUME_CONTINUE`. Disable `CNC_COORDINATE_SYSTEMS` and clear
temporary G92 shifts; guide-zero datums must match the configured axis zeros.
This reader's coordinate subset uses native
coordinates; CNC work offsets, saved-position commands, motion-mode omission
and inline/dynamic laser commands are refused. It requires one G/M command
per line, with explicit G0/G1 on each motion.

The three rapid modes preserve Marlin's shared, fixed or separate modal
feeds. Imported G0 retains its positive feed in the IR; wire lowering honors
that feed subject to the physical guide cap. `MarlinFoamSettings.startupS`
also matters: an ordinary M3 without S uses the configured startup value,
rather than reusing the preceding S. See the pinned
[spindle handler](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/gcode/control/M3-M5.cpp).

The post writes G21 and G90 on separate lines, ordinary F for each chord,
G4 P0 after every motion, and M5/M400 at termination. It emits no G93/G94,
G54, G61, M2 or M30. `HotWirePostSettings.rapidGuideSpeed` supplies a G0 rate
for shared/variable G0 builds; a fixed-G0 build uses its declared rate and
refuses a conflicting requested rate. Cutting F is the larger tower chord
distance divided by its share of the original station-curve duration.

G4 P parses integer milliseconds, while S parses binary32 seconds then
truncates to milliseconds; S overrides P when both occur. The pinned
[parser](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/gcode/parser.h)
defines those conversions. Imports model them, and posts refuse delays
outside their time precision. Unparameterized M0 and M1 both execute the
same [wait-for-user handler](https://github.com/MarlinFirmware/Marlin/blob/e3ea376ea7ff31bfe63949858d8176a97be05daf/Marlin/src/gcode/lcd/M0_M1.cpp):
both import as unconditional pauses. An IR optional stop cannot be faithfully
exported and is refused. Timed/message pauses are outside this reader's subset.

## Import API

Use `CncDialect.HotWire` and pass explicit `HotWireSettings` as the fourth
`CncController` argument. Settings name the flavour, both guides' actual XYZ
at zero tower coordinates (metres), the full-scale S value, its watts per
wire at nominal hot resistance, and seconds per G4 P unit. Mach3 permits
seconds or milliseconds to match its configured dwell option; LinuxCNC uses
seconds. The four letters default to XY/ZA or XY/UV respectively and can be
configured. All mapped tower axes must be linear on the controller.

S defaults to a voltage fraction, so watts scale with its square. Select
`HotWirePowerScale.Power` only for a controller configured to map S directly
to watts. This mapping estimates power at nominal resistance; it does not
create current or temperature feedback. M3 enables the output, M5 disables
it, and a subsequent S updates an enabled output. No heater wait is invented.

`CncCompiler.compileHotWire(source, controller, initialFourAxes)` accepts
four initial tower coordinates. `compileDetailed` dispatches hot-wire files
with four zeros and refuses its point-machine start/travel arguments. Use
the installed wire motion binding for travel and spring preflight. The
returned setup has its station planes at the guides, a zero work origin and
the declared installed wire offsets. Its paired geometry includes the guide
zero datums, so the same kinematics recovers the original tower coordinates.

G54–G59 offsets are four-vectors set on `HotWireSettings`. Import resolves
them into machine points; G53 omits them. Unsupported geometry or controller
commands produce line diagnostics, and the refused line changes neither
modal state nor output operations. The RS274 families support G0/G1, G4, G20/G21,
G90/G91, G93/G94, G53, G54–G59, M3/M5, M0/M1 and M2/M30. Mach3/LinuxCNC also
take G61/G64 (see "Corners" below). Arc import, G92 and homing commands are
refused until their complete paired semantics are implemented. Marlin uses the separate subset documented above.

## Export API

`HotWireWriter.write(program, controller, initialFourAxes, options)` emits
millimetres, absolute coordinates and an initial M5. The RS274 families use
G54/G93; Marlin uses the per-chord F contract above. Mach3/LinuxCNC
start in G61; grblHAL/FluidNC use the explicit motion flushes above. Supply
the actual four tower coordinates at the program's first point; a path that
does not begin there, or has a later discontinuity, is refused. The post adds
no approach. Authored setup origins and machine moves resolve into physical
guide intersections, then subtract the configured four-axis G54 offset.
Guide-zero datums, declared wire count/order and transverse offsets must
match the controller configuration. Material planes must be parallel to the
tower planes.

`HotWirePostSettings` supplies the geometric tolerance (default 10 µm),
segment budget, optional output-settling seconds and relative decimal time
tolerance (default one part per million). A waiting power operation needs an
explicit settling value; the post emits that delay as G4, separately from
CAM's preheat dwell. This is a configured open-loop delay, not measured
temperature readiness. M3/M5 S use the settings' nominal-resistance power
mapping. Program and optional stops remain M0/M1, and termination switches
power off before M2.

Paired arcs become synchronized straight tower chords. Subdivision bounds
the arc error at both original faces and both guides, including amplification
when extrapolating beyond the foam. The post refuses exhausted budgets,
collapsed feed chords and decimal coordinates, S or F that cannot represent
the requested geometry/power/time closely enough. Every G1 has its own
inverse-time F; each chord retains its share of the original nominal
station-curve duration. G0 retains the controller's rapid semantics.

### Corners

A hot wire that stops melts a pocket as wide as the material's largest kerf,
so a faceted curve cut with an exact stop at every facet is scalloped. A
move's `tolerance` is how far either tower may leave the corner at its end to
keep moving, and each family gets the strongest mode it can honour:

- LinuxCNC takes it in the program: `G64 P<mm>`.
- Mach3's G64 has no P word. Its corner tolerance is the "CV Dist Tolerance"
  of the machine's own configuration, declared as `HotWireSettings.cvTolerance`.
  The post selects G64 only where that distance is within the move's tolerance.
  Enter the same value in Mach3's general configuration, or it is not honoured.
- grblHAL, FluidNC and Marlin state no bounded corner error, so every motion
  still drains the planner.

Rapids and moves with a zero tolerance are G61. The import carries the same
tolerance back into the program, and playback rounds the corners within it.

G61 or explicit planner flushes make this a geometrically bounded post. Sampled curves can
take longer after acceleration limits and chord-boundary stops; G93 alone
does not promise elapsed execution time. In the shared wire lowering, the configured
rapid speed now caps the physical guides, independent of whether the IR
describes material faces or tower planes. Cutting feeds retain their stated
station-speed semantics.

For standard LinuxCNC XY/UV mapping the post writes the actual guide-plane
locations in `(AXIS,XY_Z_POS,...)` and `(AXIS,UV_Z_POS,...)` comments after
G21. [AXIS foam mode](https://linuxcnc.org/docs/stable/html/gui/axis.html)
uses these for preview separation; its
[comment handler](https://github.com/LinuxCNC/linuxcnc/blob/master/lib/python/rs274/glcanon.py)
converts the values according to active G21/G20 units. Configure `FOAM = 1`
in AXIS; other axis mappings receive no misleading XY/UV preview comments.
