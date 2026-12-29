# Hot-wire CAM

`FoamJob` builds a paired-station `ToolpathProgram` from closed profiles or a
CAD solid. Geometry, feeds, wire diameter, kerfs and clearance use metres;
power is watts per wire and preheat is seconds. CAD parts use millimetres.

```haxe
var settings = new FoamCutSettings(
  0.01, wattsPerWire, wireDiameter, preheatSeconds, rootKerf, tipKerf);
var job = new FoamJob(setup, initialLocalStations, settings);
var program = job.fromSolid(part, "wing").finish();
```

The setup supplies a `WireFrame`, block bounds, safe Z and fixtures. Profiles
use that frame's local XY at its two ordered Z stations. The reference cutter
uses local U along work X, local V along minus work Z, and the wire along
work Y. Stock, fixtures and CAD parts share work coordinates; `workOrigin`
translates them into the machine. Frame origins are metres, including the
conversion made internally when sectioning CAD.

Initial points must describe the actual wire at both material stations in
local coordinates. The builder checks its clearance before issuing motion.
Station planes must enclose the block along the wire. Allow waste beneath a
tapered part: tower extrapolation can put a guide below the part's lowest
point. Installed travel, drives and spring limits are checked when the
program reaches the machine's motion binding.

`profile(section)` repeats a section at both stations. `ruled(a, b, sync)`
pairs two profiles; sync points name segment starts on the original profiles.
`fromSolid(part)` extracts profiles and checks their correspondence against
nine independent intermediate CAD sections. Those CAD deviation bounds cover
the checked planes. Emission retains exact paired lines/arcs and operation
provenance. Failed operations leave the job unchanged.

Uniform per-face compensation happens before tower extrapolation.
`FoamOffset` uses CAD planar offsets; `FoamCompensation` restores synchronized
features after new joins and seam changes, refusing collapsed anchors. Null
kerfs use the physical diameter. Explicit zero traces the nominal profile;
positive thermal kerfs must cover the wire diameter. Material-dependent compensation is selected explicitly as below.

`FoamKerfField` evaluates local material-dependent compensation targets using
ToolpathKit's `materia.toolpath.foam.WireKerf`/`HotWireMaterial`. Supply effective cutting power per metre,
physical wire diameter and a path speed at each query. The query projects each
face velocity normal to the instantaneous wire, applies wire tilt and the
shared clamped kerf law, and returns independent half-kerf outward offsets in
the station planes. Calibration provenance stays on the borrowed material.
Effective cutting power is a separate calibrated/modelled quantity from the
supply's total watts per wire. Supplying authored feed gives a nominal forecast;
actual timed speed is needed to predict acceleration effects.

`FoamKerfTrace` bounds a piecewise linear approximation of this field on each
exact paired line/arc. Interval bounds cover wire slope, projected velocity and
clamped kerf; interpolation bounds then cover every point of each accepted
chord at both faces. Correlated straight motion is retained so constant offsets
need no subdivision. Chords retain source-span fractions and an error bound;
exhausted cell/depth budgets refuse instead of returning a partial result.
This is a geometric approximation bound on the nominal-speed field, not a
thermal accuracy guarantee.

`FoamCutSettings.forMaterial` selects variable compensation in `FoamJob`:

```haxe
var field = new FoamKerfField(material, effectiveWattsPerMetre, wireDiameter);
var settings = FoamCutSettings.forMaterial(feed, wattsPerWire, preheatSeconds, field);
var program = new FoamJob(setup, initialLocalStations, settings)
  .fromSolid(part, "material-wing").finish();
```

`FoamVariableCompensation` joins the bounded body traces at convex corners by
interpolating their radii around the original vertex. Re-entrant corners trim
intersecting branches. It validates closed station boundaries against exact
nominal lines/arcs: clearance protects the retained section, and nonadjacent
crossings, endpoint contacts and collinear overlaps refuse the result. Original
feature pairs are restored through `FoamProfileAlignment`, shared with uniform
compensation. Segment and calculation budgets refuse unresolved jobs.

This is compensation at nominal requested feed. Re-pairing the offset profiles,
acceleration and corner transients can change local speeds and heat load;
reconciliation with compiled timing and thermal playback remain necessary for
an accuracy claim. Corner radii interpolate the adjacent nominal kerfs, without
claiming a transient dwell melt-back model. The material's maximum kerf protects
fixtures and cold retracts throughout the job. Board slicing uses the material
law at its horizontal, parallel-wire feed to determine finished thickness and
comb pitch. Stationary face pivots need a separate compensation rule and refuse.

Route selection tries outward normals and cyclic seams. A continuous-station
interval check certifies lead centerlines against the compensated contour,
including twisted and concave parts. Swept convex-hull separation and bounded
arc chords check the whole wire against stock and fixtures, extrapolating to
fixtures beyond the material faces. Possible intersections or unresolved
clearance refuse the operation; calculation budgets never silently truncate
checks. The supplied thermal kerf radius also protects power-off retraction.

Each operation switches power off for its approach, waits for the requested
voltage to settle, then dwells outside stock for the explicit preheat period.
It cuts the lead, closed contour and exit lead before switching power off and
retracting. Output settling does not establish physical wire temperature.
Supply `preheatSeconds` from a measured setup or the wire thermal model;
`FoamCutterHeating.preheatSeconds` derives a forecast from the example's
installed wire and supply. Its free-air loss remains an assumption pending
calibration. A forecast is not measured controller feedback.

For several installed wires, give the setup a `WireSet` of fixed transverse
offsets in wire-frame metres, with the commanded base first at zero. Derive
these with `WireBinding.installedSet(frame)` when a machine binding is
available. Lowering requires the same count, order and offsets as the actual
comb, and a heater binding for that number of parallel wires. Every spring
is checked against the shared four-axis motion; clearance checks sweep every
wire, including cold approaches and retractions.

`FoamBoards(setup, initial, settings, finishedThickness).program` emits one
horizontal slicing pass. Installed vertical pitch must equal finished
thickness plus the uniform kerf. Six wires at 50 mm pitch with a 0.5 mm kerf
therefore produce six 49.5 mm boards, with waste above the last wire.

`FoamCopies(setup, initial, settings, root, tip, passOffsets).program` repeats
closed profiles for each wire and indexed pass. Pass offsets use local UV,
with zero axial component. It checks conservative bounds of every other
target copy against each wire and its leads, refusing overlapping layouts.
Power-off stops between passes require removal of finished copies. The
reference 150 × 120 × 1200 mm cornice fits twice at 180 mm wire pitch; three
passes at base heights 2, 362 and 722 mm make six full-size copies inside a
1.1 m block. Six such profiles cannot fit simultaneously on the reference
250 mm comb range.
