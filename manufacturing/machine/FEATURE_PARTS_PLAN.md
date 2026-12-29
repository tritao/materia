# Feature parts plan (FP0–FP9)

Every modelled part becomes a **recorded feature document in its own
frame**, placed from an **explicit machine skeleton**. Code stays the only
source of a machine; the editor gets a real feature tree, named design intent,
persistent face identity for drawings/CAM/inspection, and (last) parameter
overrides.

**End state: one modelling API, and it records.** `DocumentBuilder` (passed
explicitly, never ambient) is how parts are authored; `materia.cad.modeling.Part`
remains only as the evaluated result type and as kernel helpers inside feature
evaluators. The immediate `Part`/`Solids`/`PosedParts` authoring API is deleted
when its last part moves.

## Why

The 2026-11-11 review of how machines are written (flexspline hobber as the
sample):

- **What works and stays.** Dimensions are derived from engineering rules
  (`HobberXCarriage.xCarriageHalfWidth()` sizes the plate from the guide
  block's bolt spacing, edge rule and stock increment), parts carry
  connectors, BOM lines, mass basis, routes and bolted faces, checks run
  on every build, and a machine is a readable diff. A Fusion/FreeCAD-style
  feature tree as source of truth would lose all of that and bring back hidden
  dependencies and fragile references.
- **What doesn't.**
  1. Geometry carries no intent: 72 `HobberPartGeometry.box(x0,x1,y0,y1,z0,z1)`
     calls in `machine/hobber/`, i.e. six unexplained numbers per solid.
  2. Parts are authored in one shared "native" frame (`HobberFrame.PART_DATUM_Z`,
     `partAt(0,0,PART_DATUM_Z)`), so a part's shape is also its position in the
     machine; nothing is reusable or readable in isolation.
  3. `HobberLayout` is a lazy global (53 public fields, `HobberLayout.get()`
     in 47 files): every part reaches into it, so dependencies are invisible.
  4. The editor can't show what a part is made of, only the final solid.

## What already exists

- `materia.cad.parametric.recording.DocumentBuilder`: code that records a
  serializable feature document (named dimensions, sketches, extrude, pocket,
  face-placed holes incl. counterbore/countersink, patterns, booleans,
  fillets, groups and labels). Used today only by `cad/examples/modeling`
  and the pendant.
- The pendant (`materia.machine.pendant.PendantDocuments`, `PendantCasePlate`)
  already ships recorded documents as scene `histories` plus a
  `SceneSourceMap` of top-level steps; the editor (`app.editor.PartHistories`,
  `TimelineModel`) shows the rows, highlights each step's faces and rolls a
  part back. That wiring is pendant-specific.
- Definitions/instances with input **overrides**, and `MachineKitRecipes`
  exposing every `ComponentType` as an editable recipe.

So this plan is mostly **adoption and generalisation**, not a new CAD system.

## Two APIs today, one at the end

| | Immediate (`Part`, `Solids`, `PosedParts`) | Recorded (`DocumentBuilder`) |
|---|---|---|
| A call | runs OCCT now, returns a solid | adds a feature node with parameters |
| Result | a shape | a feature graph + the shape it evaluates to |
| Knows its steps / which step made a face | no | yes (timeline, topological names) |
| Editable without code / saved | no | yes (`DocumentCodec`, recompute) |
| Users | all of MachineKit and the machines | CadKit examples, pendant |

Code reruns either way, so the document is not needed for regeneration. It is
needed for intent (tree, face highlights), for **stable references** that
drawings, CAM setups, mates and inspection points must find again, and for
editor overrides. Keeping both APIs means two caching paths, two face-identity
stories and parts that silently lack history; an ambient recorder under `Part`
(build123d style) would be a hidden global again and would record the
coordinate boxes rather than intent. Hence: one explicit recording API.

## Principles

- **Code is the source.** The editor never authors new topology on a machine
  part. Free-form feature authoring stays for one-off parts (the sketcher).
- **Derivation stays in code; geometry is recorded.** A derived value enters
  the document as a named dimension whose value code computed. It is shown
  as derived (with its rule), not as a free number.
- **Each part in its own frame**, at a datum that means something for that part
  (a plate's seat face, a bar's bore axis). The skeleton says where that datum
  sits in the machine.
- **No hidden globals.** The skeleton is a value passed in; a recipe that
  builds a part without its machine passes the reference skeleton explicitly.
- **Behaviour-preserving until the editor phase.** FP3–FP6 change structure,
  not the machine: the solids, holes, BOM and checks must match the baseline.
- **No escape hatch.** An operation with no feature type gets one; the
  builder's `unsupported(...)` is a test hook, not an authoring path.
- **No ambient builder.** The builder is an argument, like the skeleton.
- No back-compat layers: old helpers are deleted when their last user goes.

## Phases

### FP0 — Baseline and gap audit

- Snapshot every hobber made part (the 12 `HobberMadePart`s, `HobberCarriageRib`,
  `HobberChipCover`, `HobberYPart`, `HobberZBellowsPart`, both mineral castings):
  machine-frame volume, bounds, face count, mass, route holes, fastening faces,
  BOM line. Store as a checked-in fixture plus a comparison test
  (`FeaturePartEquivalence`).
- Record the current hobber open time (cold and warm, open-time cache on) and
  check-suite wall time, so later phases have a budget.
- Audit `HobberPartGeometry` / `Solids` operations against `DocumentBuilder`:
  box from bounds, `cylinderSpan`/`boreX`/`boreY`, `prism`/`radialPlate`,
  `couplingWindow`, `holeTool` along an arbitrary direction, `withHoles`
  over a `RouteHole` list, many-tool `Solids.cut`/`union`. List each gap.

**Gate:** equivalence test green on today's code; gap list written into this file.

**Results (2026-11-11, branch `feature-parts`, from main 0fa7f2c16):**

- `tests/hobber/haxeon.feature-parts.json` → `FeaturePartEquivalence`;
  fixture `tests/hobber/fixtures/feature-parts-baseline.tsv` (`--write` to
  regenerate). 1188 records: 421 member poses, 121 designed parts (15 made,
  2 castings, 31 cast inserts, 4 ribs, 7 chip covers, 2 Y parts, 60 Z bellows
  sections), 462 route holes, 156 fastening faces, 28 pinned faces. All in
  the machine frame. Compare mode is repeatable (0 differences, 0 topology
  notes). Spot checks: X carriage 21.43 kg, bed casting 1171.17 kg, column
  72.83 kg (match the casting package).
- Budget: `new FlexsplineHobber()` 23–39 s depending on machine load (open-time
  cache warm), snapshot 4–10 s, whole compare run ~51 s incl. compile.
  Hobber check suite at the start: 3303 assertions pass, 18m55s wall incl.
  compile under shared load. Editor open time is not measured here; FP1f adds the per-part timing line
  that the suite checks.
- Gap audit (detail in FP1):
  - builder: box from bounds, cylinder on an axis, frame placement, n-ary
    booleans (kernel already has `cad_cut_many`), holes by frame with fit;
  - `DocumentCodec` has a closed list of feature types: domain features
    (castings, joint holes) need a registry (FP1a);
  - castings already have a named, serialised feature model
    (`materia.casting.CastingFeature`: lightening, service opening,
    interface/insert recess, clearance; Cut box/cylinder, Prism, Insert):
    one registered step each, not boxes (D3);
  - holes have three descriptions (`RouteHole`, `BoltedFace`/`PinnedFace`,
    `HoleFeature`) (FP1d); parameters have two systems (FP1c);
  - size of the full migration: about 2,600 immediate-API calls in about 420
    files outside CadKit (MachineKit library ~1,950 / 304 files, MachineKit
    examples ~457 / 70, machines ~185 / 44). FP8/FP9 are a long tail.

### FP1 — Foundations

Make the base layers right before any part moves, because every later part is
written against them. Order: FP1a → FP1b → FP1c; FP1d–FP1g in parallel after
FP1a. Not CadKit-only: FP1c and FP1d change MachineKit (`ComponentType`,
`BoltedFace`, `ManufacturingRoute`).

**FP1a — Open feature-type registry.** Done: `FeatureTypeRegistry` +
`FeatureCodec`; a registered type saves as `{id, type, data, references}`
with the common fields; unknown types are rejected, naming them. Sheet metal
moved onto it (`materia.cad.sheetmetal.SheetFeatureTypes`, registered by CadKit on
first use); its payload moved from `sheet` to `data`, so documents are now
schema v17 (v16 rejected). SheetMetalSmoke 7643 assertions, unchanged.
The unlanded sheet branches (`sheet-metal`, `sheet-metal-sm13-integration`)
now need this when they are rebased (decision deferred 2026-11-11).

**FP1b — Frames in documents.** Named datum frames already existed
(`ReferencePlaneElement`: a full `Plane`, saved, undoable, a datum
dependency that invalidates downstream features when it moves). Added
`PlaceFeature`: one step that moves a solid from its own frame into a frame,
optionally relative to a datum; origin x/y/z are length parameters bindable
to named dimensions, orientation is exact x-direction and normal vectors (no
angles: placements are mostly axis permutations, and an angle round trip
would break exact equivalence). Builder: `datum(name, plane)`,
`place(source, x, y, z, xDirection, normal, ?datum)`, `placeIn(source,
plane, ?datum)`; `Dimension` also takes `Int` literals. `PosedParts.moved`
maps 1:1 (same `Location` placement operation). Deferred: datum frames whose
own origin is bound to named parameters (needs element-owned parameters);
not needed while skeleton inputs live in code (D2), needed for FP7.

**FP1c — One parameter system.** `ComponentType` recipes
(`ComponentParameter`/`ComponentValues`) and documents (`NamedParameter`) are
two systems bridged by `MachineKitRecipes`. A recorded part's recipe inputs
*are* its document's named parameters. Each is tagged **editable**,
**derived** (with its rule as text) or **fixed** (stock, catalog) and carries
its `ValueBasis`. FP7 reads only these tags.

**FP1d — One hole description.** Done (first half): `materia.cad.parametric.HoleSpec`
describes the hole, not the tool: mouth at x/y on a face frame, depth,
through, kind, thread, fit, nominal, a stable name (`J3.h2.clearance`) and an
optional head-side recess (counterbore) with its own name. `HolesFeature`
owns the cutter rule (1 mm lead-in, 1 mm run-out past a through exit).
`MachinedCut` is gone; joints derive `HoleSpec`s, and
`MachineComponent.machined` cuts with `HolesFeature.tools`, the tools a
recorded `holes` feature cuts. Geometry unchanged; the hole table no longer
counts the run-out on 28 tapped through holes of the hobber (16 -> 15). Builder: `holes(target, specs)`. Left for FP2: the
route table (`RouteHole`, `derivedRouteHoles`), drawings and
`MachinedPackageExport` read the specs back from the part's document;
slots join `HoleSpec` when a recorded part first needs one.

**FP1h — Clean-ups found in review (2026-11-11).**
- One feature vocabulary: retire `box`, `cylinder`, `transform` and
  `rotation` in favour of `box-between`, `cylinder-along` and `place`
  (editor and example uses included; old documents are not kept), and move
  the remaining built-ins out of `DocumentCodec`'s branch chain onto
  `FeatureCodec`s in `CadKitFeatureTypes`, so every type is one class and
  one codec.
  Done 2026-11-11 (first half): `box`, `cylinder` and `transform` retired,
  each an exact subset of `block` (minimum-corner), `cylinder-along` (+Z)
  and `place` (no turn); the builder keeps `box`/`cylinder`/`translate` as
  shortcuts that record those, and the features have matching factories
  (`BlockFeature.corner`, `CylinderAlongFeature.upZ`, `PlaceFeature.offset`).
  `rotation` stays: its editable angle is not something `place` (exact
  vectors) does. Documents are schema v18. Face names are unchanged (same
  primitives), so the naming goldens hold. Built-ins onto codecs, first
part: wire, polyline, loft, sweep, offset, shell, project, grid, linear and
polar patterns and hole are registry codecs (`ModelingFeatureTypes`); their
payload is under `data` like every registered type. Second part: the rest
(sketches incl. constrained, extrude, pocket, revolve, fillet, chamfer, face,
mirror, rotation, boolean, datum and level features, definition output, tool
collection, imported STEP) are `SolidFeatureTypes` codecs, so `DocumentCodec`
has no type branches and no notion of built-in types: every type, CadKit's
own included, is one class and one registered codec. Done.
- BOM: one helper for the "Assumed made part" engineering metadata the
  hobber parts repeat (done: `EngineeringMetadata.assumed(source)`, 88 uses
  across MachineKit, its examples and the hobber); `ScrewLinearModulePart`'s stock and route as a
  function of its recipe values, so its requirements do not build a part
  (done: `routeFor(spec, role)`).

**FP1e — Placed primitives and n-ary booleans.** From the hobber count:

| Hobber uses | ~Count | Builder today | FP1e adds |
|---|---|---|---|
| `box(x0,x1,y0,y1,z0,z1)`, `Part.box` | 45 | `box(w,d,h)` + `translate` | **box from bounds**, one feature, named extents |
| `cylinderSpan`, `cylinderAlong*`, `boreX/Y` | 18 | `cylinder` + `translate`/`rotate` | **cylinder between two stations on an axis** |
| `Solids.cut(body,[tools])`, `Solids.union([...])` | 33 | binary booleans; `ToolCollectionFeature` in codec only | **cut/union over a labelled tool collection**, one step, one `cad_cut_many` |
| `prism`/`radialPlate`, `revolve` | 4 | `polyline`+`extrude`, `revolve` | nothing |

**FP1f — Evaluation cost.** A recorded part's result cached in the open-time
cache keyed by its encoded document; per-feature results reused within a
recompute when inputs are unchanged; one timing line per part, so the FP0
open-time budget is checked by the suite, not by hand.

**FP1g — Face-naming contract.** Every feature type (built-in and registered)
declares stable names for the faces it creates (`front-window.floor`,
`blockL1.h3.bore`). Recorded parts fail the naming audit on unnamed faces
(today 34 weak recipes). This is what drawings, CAM setups and inspection
points reference.

Done 2026-11-11 (recorded parts): every recorded hobber part names every
face strongly and once, asserted by the equivalence gate. CadKit naming:
pieces of a split face of revolution are named by angular sector in the
surface's own frame (`cyl.side{u90}`), pieces still alike are told apart by
the faces that bound only them once those are named, and a ruled loft
through more than two sections names each band (`side`, `side2`, ...).
MachineKit names cast-in anchors by insert and role, casting prisms by id.
MachineKit naming audit: 34 -> 20 recipes with weak names (pillow block
off the exempt list); the rest are catalogue/study parts, not recorded.

**Gate:** CadKit and MachineKit suites; every new feature and registered type
round-trips through `DocumentCodec` and recomputes after a dimension change;
sheet metal unchanged on the registry; pendant and hobber equivalence (FP0)
unchanged.

### FP2 — Recording on `MachineComponent`

Done (first half, 2026-11-11): recording is part of the component contract,
not a subclass or a facet. `MachineComponent.record(builder, detail)`
returns the part's body (null = not recorded yet); `geometry()`,
`machinable()` and `hasGeometry()` come from it, the derived holes are a
last `Fasteners` step (`PartRecordings`), and the recipe's numeric inputs
must be the document's editable named parameters (and the other way round).
`AssemblyPreview.scene` attaches every recorded part's history and one
source row per top-level step with its faces. Any existing class
(`HobberMadePart`, castings, catalogue parts) adopts it by overriding one
method. `PartRecordingTests` covers it.

Done since: caching (FP1f: solid, history and datums per recording key);
the pendant records its plate, shell and board (PanelSolid recorder,
PanelPartSource), and its parallel immediate-API case builders and
PendantDocuments are gone. Left: one history per shared definition rather
than per first occurrence.
Until FP9 a component either records or overrides `geometry()`; at FP9 the
`geometry()` override point goes and `record` is the only way to make
geometry (enforcement needs that rename, not reflection).

### FP3 — Hobber skeleton

Done (structural half, 2026-11-11): `HobberLayout` is `HobberSkeleton`, its
global accessor `reference()` (the reference machine's skeleton).
`FlexsplineHobber` takes an optional skeleton (`skeleton`, reference by
default) and passes it to every `HobberUnit`, which no longer fetches the
global; the units use their own. Equivalence unchanged.

Per part, not up front: about 170 `reference()` calls remain in part
classes' static helpers and tests. Each part takes the skeleton explicitly
(and its mount frame from it) when it is recorded in its own frame (FP4,
FP5), because recording rewrites those helpers anyway; converting them now
would mean rewriting every part twice. Gate moved to the end of FP5: zero
`HobberSkeleton.reference()` outside `FlexsplineHobber` and recipe
construction.

### FP4 — Pilot: `HobberXCarriage`

Done 2026-11-11 (waits for the review point below):
- Records in its own frame, `HobberSkeleton.xCarriageSeat()` (deck
  underside, centred between the rails and along the deck); the skeleton
  gained `xDeckFront` (the bare 60). Steps: Stock group (plate.length
  derived from the skeleton, plate.halfWidth derived from the block bolt
  rule, plate.thickness fixed by 20 mm ground stock, front/rear/right as
  expressions; "Ground plate"), "Front window" (one cut-many step), and
  "Fasteners · Derived holes" from the joints.
- Its own recipe (`machinekit.hobbing.x-carriage`, no inputs: every
  dimension is skeleton or stock), part number unchanged; `HobberMadePart`
  takes `ownRecipe` so it carries none of the shared recipe's values, and
  defers to the recording for geometry.
- Its bolted and pinned faces are still worked out by the shared helpers in
  the part datum frame and moved into its own frame (`movedBy`); those
  helpers become skeleton-frame functions in FP5.
- Equivalence: only the carriage's own pose changed (its origin moved to the
  seat); its solid, mass, holes, faces and BOM line, and every other part,
  match in the machine frame (inertia round-off ~1e-12 on parts placed
  through it).
- Interfaces from the recording: the carriage declares datum frames in
  `record` (four guide-block lands, the column-sole pads) and builds those
  bolted faces from them (`MachineComponent.recordedDatums`); the nut-block,
  rib, chip-cover and bellows faces come from other parts' helpers and keep
  `movedBy` until those parts are recorded.
- Recordings are cached: solid, history (with step rows) and datums per
  `recordingKey` (recipe key, material, detail, machining and the part's
  `recordingContext`, e.g. its skeleton).
- The equivalence test also asserts the carriage's history steps and their
  faces (a silent override mismatch once left it unrecorded).
- Not yet seen in the editor (the review step below).

**Review point:** you look at the new `HobberXCarriage.hx` and the editor tree
and decide go/no-go for FP5. If it doesn't read better, stop here and keep only
FP1–FP3.

### FP5 — Roll out across the hobber

Pattern per part (from the pilot): its own recipe (inputs = its own design
choices; layout- or stock-given values recorded as derived/fixed), recorded
in its own frame at a frame the layout gives, datums for its interfaces, and
faces whose holes and roles come from the shared helpers placed with
`BoltedFace.at(datum)` / `PinnedFace.at(datum)`. `HobberRecording` bridges
layout shapes still given in the part datum frame. Gate per part: only its
own pose changes in the equivalence, and its history steps are asserted.

Done 2026-11-11: group 1 (drive bars, scale seats, Z scale arm, coolant
port, carriage ribs). Timeline: a union owns its parts as sub-steps.
Group 2: chip tray (inputs = the table it fits; CadKit `polygon` profile),
electrical panel (cut-plate route added); the unused GE-enclosure panel
removed (shared recipe v7). The X chip covers (sides, lids, skirt) record
as CadKit sheet metal: a mild-steel 2 mm sheet base from a fixed polygon
sketch, edge flanges with R2 bends; tool ports and the skirt's nut
clearance are sheet cuts in the blank (so the flat pattern carries them),
and the skirt's far lip is three flanges either side of its two notches
(the old box cut left an unmakeable sliver of bend there: −118 mm³, the
only geometry change). Everything else matches the old solids exactly.
CadKit gained named edge selection for flanges and hems (wall + outline
identity, `DocumentBuilder.sheetFlange`, saved as `edges`) so recording
code never picks faces, and `DocumentBuilder.polygonSketch` /
`circlesSketch`. Joint holes too are cut in the blank: CadKit `sheet-holes`
takes the same `HoleSpec`s and finds, at evaluation, each wall a hole
crosses square (a hole stopping inside a wall is an error); the shared
derived-holes step uses it whenever a part's body is sheet metal.
Group 3 and 4: outboard carrier, spindle seat, Y module base and carriage,
B motor cradle, Z saddle. Along the way: CadKit `cut-all` is its own
feature on the native multi-tool cut (a boolean against a compound of
overlapping tools silently cut nothing); the timeline credits a face to the
top-level step containing its creator (nested sub-steps); the eRob lists
its mounting cutout as named cylinders and can record them in a host
(`recordMountingCutout`); the skeleton's sweptDeckRelief and the parts'
static geometry builders are removed as their parts record them.

Step 5 done: mineral castings record one step per casting feature
(MachineKit registers casting-body, casting-cavity, casting-anchors,
casting-receivers with CadKit), shared by every casting in MachineKit.

Z bellows done: MachineKit's `WayCoverSection` records (plate, skins, wiper
pad and slide lips as rings; flanges get the shared derived-holes step), so
every way cover in every machine records; the hobber's custom flanges add a
"Trimmed to host face" step. `PartRecordings.recipeInputs` declares a part's
numeric recipe inputs as its editable parameters for parts whose shape comes
from a plan. Exact equivalence (60 sections).

Left in FP5: faces some parts still take from
other parts' helpers in the part datum frame (the carriage's nut-block, rib,
cover and bellows receivers) move to datums as those helpers are reworked.

In order, simplest first, one commit per part, each gated by FP0 equivalence:

1. drive bars, scale seats, Z scale arm, coolant port, carriage ribs;
2. chip tray, chip covers, enclosure panel, electrical panel;
3. spindle seat, motor cradle, outboard carrier, Y parts, Z bellows parts;
4. Z saddle;
5. mineral bed and column: each `CastingFeature` (lightening, service
   opening, interface/insert recess, clearance) becomes one registered step
   (FP1a) evaluated by the existing casting geometry, in `MineralFoundation`,
   so every casting in MachineKit gains a tree at once.

### FP6 — Delete the hobber native frame; freeze the immediate API

- Once nothing uses them: `HobberFrame.partAt/sourcePose/PART_DATUM_Z`, the
  coordinate-box helpers in `HobberPartGeometry`, `HobberPartGeometry.shifted`.
- The immediate authoring API is **frozen**: no new users. A source check
  (test or lint) lists remaining `Part.box`/`Solids.*`/`PosedParts.moved`
  call sites outside CadKit evaluators; the list may only shrink.
- Update `machinekit/README.md`, `docs/concepts/modelling/cad-documents.md`
  and `machine-components.md` ("In Materia" tables) and add a short
  "writing a part" guide.

Done 2026-11-11 (freeze and docs): `tools/checks/check-immediate-geometry.py`
counts immediate-API call sites per Haxe file outside CadKit against
`tools/checks/immediate-geometry-baseline.json` (3785 sites in 511 files); a file may
lose sites, never gain them, and `--write` tightens the baseline. Docs:
`docs/concepts/modelling/writing-a-part.md`, the two "In Materia" tables and
the MachineKit README. Left: deleting the hobber native-frame helpers, which
waits for the layout to move onto skeleton frames.

### FP7 — Editor parameter overrides

- A recorded dimension is **editable** (an input with a range), **derived**
  (read-only, shows its rule) or **fixed** (stock, catalog).
- Editing an editable dimension writes an instance override into the project
  file; the part restages through the existing definition/instance path, and
  a failed recompute or a failed check shows the error and keeps the
  previous geometry.
- Skeleton inputs are editable the same way and restage the whole machine.

**Gate:** edit carriage thickness and a skeleton rail centre in the editor;
undo/redo; reopen the project and the overrides are there; invalid input is
rejected with the feature named.

Dimensioned outlines are the override surface for profiled parts.
`materia.cad.parametric.recording.Outline` draws a closed outline point to point
with every edge and rounded corner named, and records it as a fully defined
constrained sketch dimensioned like a part drawing: shared corner points,
horizontal and vertical edges, one horizontal or vertical distance from the
first point for each distinct x and y (`<edge>.x`, `<edge>.y`), and rounds as
arcs of dimensioned radius (`<round>.radius`) tangent to both edges. Swept by
`turned` or `extruded`, each face is named after its edge
(`DocumentBuilder.sweptFace`), so editing a dimension or adding a groove
renames nothing. A turned part (shaft, nut barrel, pilot) is one revolved
half-section rather than a union of cylinders. Rounds join a horizontal and a
vertical edge (main's arcs keep their drawn angles).

The sketch solver gained signed horizontal and vertical distances for this,
ported from the `sketching` branch (sketcher S1–S10, Oct 2026). That branch is
not merged: it is ~14k lines of code (plus ~30k of committed build output),
3,000 commits behind, written against an older document version and
overlapping main's sheet-metal sketch regions. It is a parts bin: port a piece
when a part or the editor needs it (next likely: walking large dimension edits
without flips, fully-define diagnosis, the in-editor sketch tools).

### FP8 — MachineKit library and other machines

- MachineKit's own parts (catalog components, shared bases, structural,
  motion, covers) move to `RecordedPart`, base classes first so their
  subclasses follow. Catalog parts get trees and named faces too.
- Machines move when next worked on (sheet router, lathe, gantries, cnc
  router), not as a sweep. New machines and parts start recorded.
- Each move shrinks the FP6 call-site list.

Started 2026-11-12: `MillCasting` (bench mill base, column, saddle, table,
head) records its body, pads, cores, gutters and clearances; masses are
identical (the test's expected base and column masses were stale since the
gutters and the Y-bearing bay). Recorded parts' Envelope detail has no derived
holes (an envelope is the outer clearance volume). Freeze baseline 3785 ->
3743.

2026-11-12, later: the bench mill's own parts (cross saddle and table, Z
carriage and head, spindle drive carrier and guard, BT30 cartridge, motor and
drawbar study hardware, flat end mill), the shaft couplings and the HMI
devices (OLED module, push button, rotary switch, emergency stop, hand wheel)
record; dead mill variants were deleted first (the driveless spindle head,
the non-compact drawbar cylinder, the saddle's side pockets). CadKit gained
`strokeText` and face-detail features (cosmetic threads, knurling, scales,
displays), so details are steps of the history. `MachineKitNamingAudit` has
no allowlist and passes for every recipe. Freeze baseline 3785 -> 3347.

2026-11-12, later still: servo and stepper motors (both vendor NEMA 23
bodies, from a lines-and-arcs outline sketch), the lead-screw, ball and SFU
nuts (threaded bores carry the nut's thread) and `SteppedShaft` record. The
shaft is one turned dimensioned outline: sections, shoulders, root fillets,
chamfers, threaded ends (marked with their threads), ring grooves and
undercuts; keyways are milled after. A shoulder fillet rounds the root only,
and a shoulder takes a fillet or an undercut, not both. Freeze baseline
3347 -> 3235.

2026-11-12 night: the turned panel devices, drawbar tapers, pan heads and
the hobber chip tray skirt draw outlines (`HmiPart.turned` and index face
names gone); screw support units and motor mounts record their nominal
drawing (a maker's pinned CAD still imports: pinned assets need a recorded
feature that references the asset by digest rather than embedding STEP
text); the bench mill's remaining parts (Y nut mount, Z motor stand, servo
cage, spindle cartridge and ER20 holder, ball-nut bracket, Z bearing plate,
belt motor plate, drive seats and adapters, covers, pedestal, guards,
fixture adapter, hatch, tray, panel) record; the vacuum table records with
one pocket per zone's groove grid. `unionAll` takes one solid. Connector
frames moved from `Solids` to `AssemblyFrames` (`axial`, `rearward`): they
were counted as geometry, so the true baseline was 2460, not 3015.
Mounting faces and axis motors describe their host's holes as `HoleSpec`s
(`MountingHoles`: pilot or bore, clearance or tapped bolts) instead of
closures that built solids; a recording host cuts them with
`DocumentBuilder.holes` (nut blocks do), checks build tools from the same
records. Recipe inputs resolve omitted defaults. Freeze baseline 2406.

2026-11-13: pinned supplier assets (F1a): a recorded step names a supplier
file by library and SHA-256, verified and cached at evaluation; the motor
mounts and the HG carriages record that way (the HG library is now
hash-addressed like the others, `SupplierLibraries.hg`). Hole patterns,
`cylinderZ` and optional cut labels joined the builder; outlines name only
the edges something refers to. Robot flanges give their hosts hole records;
flanges, pedestals, end-effector plates and pinion mounts record. Motion:
ring parts (bearings, ring encoders, frameless motors), linear bearings,
pillow blocks, profile rails and carriages (nominal and measured HG
sections, whose 3-point arcs become centred outline arcs), the screw family
(lead, ball and both drawing screws turned from their sections, the
cosmetic thread on the race), sealed scales, the eRob actuator sides, the
purchased rotary table, round housings (reducers, gearboxes, shaft
encoders), switches, caster and drive wheels, the ball-screw retainer and
the flange bearing housing record. Hole records put a counterbore at the
exit side: the frame is the face that mates, so a rail's holes are in its
base.

2026-11-13, later: motors and drives (axis, brake and Leadshine servos, the screw linear module, the cable chain,
the DSG nut housing), the power devices on one builder-based `DeviceHousing` (breakers, contactors, chargers,
inverters, batteries, brake resistors, VFDs, drivers, supplies), control devices and cabinets, all pneumatics
(`PneumaticBodies`, `CylinderBores`), the press brake's hydraulics and tooling clamps, and the socket-head cap screw
record. Tapped hole records carry their thread (designation, major diameter, pitch) and the holes feature marks each
tapped bore with it; a bore split by a cavity or cross hole takes the thread on each surviving piece over one interval
from the mouth (the bench mill saddle's rail taps break into a cavity under its top skin). Removing occurrences from a scene is
one operation (`SceneOccurrences.remove`), so part histories and source steps go with them. Freeze baseline 2018 -> 1813.

2026-11-13, evening: hole kinds are typed (F1f finished). `HoleSpec.kind` is a `HoleKind` (tapped with its thread,
the tap length and the engagement its screw needs; clearance with its screw; dowel; bore), and the loose `thread` and
`pitch` fields are gone. The holes feature checks what survives of each tapped bore against the engagement and refuses
the part when the screw would hold on less (`MountingHoles.tappedKind` builds the value from the cap-screw catalogue).
Inputs are declared by the recording (F1h): `PartRecordings.document` declares the recipe inputs before `record`, the
114 `recipeInputs` calls and the parts' own declaration loops are gone, and a part reads an input back with
`b.parameter(name)`. A recipe no longer builds a sample part in its constructor; its inputs and default material are
settled on first use, which removes a recursion through the recorded-part probe. Both landed as one commit, verified
together.

2026-11-13, night: cache by document (F1i). A part's recording is saved before evaluation and hashed; the hash is its
geometry key (with its material), its document id, and what its solid, history and datums are cached under, so whatever a
recording reads is in the key and `recordingContext` is gone. Recording is cheap next to evaluation (0.5 s against 14 s
over the hobber's documents), and a part keeps its key until its machining or material changes, so nested parts are not
re-recorded on every interface lookup. To make the saved text a function of the steps, a document now issues its element,
definition and relationship ids from its own id and a counter instead of at random. That exposed a weak hash in the IFC
exporter: its four floating-point polynomial hashes collided on ids that differ only at the end (about one export in
seven in the BimKit smoke), so IFC GlobalIds are now the first 128 bits of a SHA-256. `HobberXCarriage.xCarriageHalfWidth`
takes the skeleton it is sized for instead of reading the reference one.

Projects found broken while compiling every project the frame move touched
(not caused here): `machinekit/tests/haxeon-focused.json` (missing
`materia.process.feeding.BlowFeedModel`), `machinekit/tests/haxeon.sheet-router-fem.json`
and `machines/flexspline-hobber/haxeon.tooling.json` (`CastingShopExport`
missing or changed), `machines/flexspline-hobber/haxeon.socket-fixture.json`
(assigns a final `PresentationCursor.procedure`),
`supplier-fasteners/haxeon.motor-mounts.json` (a plate designation over 48
characters), `supplier-fasteners/haxeon.configurable-axis.json` (a stored
v26 file).
Also broken on main when this landed: `supplier-fasteners/haxeon.profile-recipes.json` (designation over 48
characters), `tests/tooling/haxeon.hobber-source.json` (a merged plate moved toward the rails is rejected at the rail
blank, not at its anchor heads), `tests/tooling/haxeon.presentation.json` (fixture screw tip gap 0.9 mm),
`tests/tooling/haxeon.section-contours.json`, `app/tests/fixtures/pin-plate`, `app/tests/project-loading` (IR
verification: unknown `ReactiveRuntime.observableWriteStatus` in `Reflect.reflectSetField`), `tests/belt-mesh`
(requirement precision), `machine-tending/haxeon.electric-runtime-checks.json` (array index out of bounds), and the
printing benchmark's real-time gate. `MachineKitNamingAudit` fails when a `--only` selection runs `BomExampleTests`
before it (the picking-station recipes' weak names); the full suite order passes.

### FP9 — Delete the immediate authoring API

Refined 2026-11-13 (see Finishing the plan, F3): delete authoring, keep a documented kernel API for analysis.

When the FP6 list is empty: remove the authoring surface of
`materia.cad.modeling` (`Part` constructors/booleans used for authoring,
`Solids`, `PosedParts.moved` for geometry, `BuildPart`/`BuildSketch` if
unused), keeping `Part` as the evaluated shape type and the kernel helpers
feature evaluators call. Update the CadKit docs and examples.

## Finishing the plan

Agreed 2026-11-13, revised the same day after two design reviews: the end design is smaller than FP1–FP9 first
described, and it delivers the same four goals from the hobber review (intent, own frames, no hidden globals, a feature
tree in the editor).

### End design

- **Made parts** (plates, castings, sheet metal, shafts, brackets, anything we machine or fabricate) record in their own
  frame, with author-named steps and faces, recipe inputs declared by the recording itself, and their solid cached by
  the hash of the encoded document.
- **Bought parts** (catalogue devices, motors, drives, valves, fasteners) record only their envelope, their named mating
  faces and holes, and the maker's pinned asset where one exists. A preview body only needs to be recognisable: flat
  steps are fine, and nothing in it is derived or editable. Bought parts already converted with more detail keep it;
  none gets more.
- **Overrides go through code.** A value is editable if and only if it is a recipe input or a skeleton input; editing
  it re-runs the code, so datums, connectors, bolted faces, mass and BOM never go stale. A recorded dimension is either
  an input or derived (shown with its rule); there is no separate "fixed" role.
- **No solver in the recording path.** `Outline` records a profile whose points code computed, with named edges and
  dimension annotations for display; the constraint solver stays in the sketcher, for one-off parts edited in the
  document. Any corner can be rounded, because code computes the arc.
- **Done means made parts record**, enforced by a check scoped to made-part classes. The kernel API on `Part` stays for
  checks, simulation, manufacturing and tests. Bought-part bodies and tests move to recordings only when touched.
- The immediate-call count stops being the progress measure; the measure is made parts that do not record.

### F1 — Foundations

- **F1a Pinned supplier assets.** Done.
- **F1c Builder vocabulary** (pockets from regions, hole patterns, centred blocks and posts). Done.
- **F1d Every host contract as data.** Done: hosts get hole records or outlines, no immediate solid passes between parts.
- **F1e Fast, safe verification.** Done: `check-affected.sh` per step, the snapshot suite per batch.
- **F1f Tapped holes carry their thread.** Done. A tapped hole record carries one thread value (designation, major diameter,
  pitch, hand, starts); the hole kind is an enum, and a tapped hole without a complete thread is an error. The thread
  goes on whatever survives of the bore; a tap that breaks into a cross bore is fine, and the check fails only when the
  remaining engagement is below what the screw needs. Joint fasteners report the same rule as a finding before any
  geometry is built.
- **F1g Toothed profiles as recorded steps.** Gears, pinions, racks, sprockets, pulleys and belts: one registered step
  each, with its parameters.
- **F1h Inputs declared by the recording.** Done. `PartRecordings.document` declares the recipe inputs before calling
  `record`; parts no longer call `recipeInputs` themselves.
- **F1i Cache by document.** Done. Record every time, hash the encoded document, cache the evaluation under the hash;
  `recordingContext` and the repeated `record` runs go. Measure recording cost first (parts that evaluate a drawing in
  their constructor run the kernel).
- **F1i2 One saved form.** Done. Element, definition and relationship ids are numbered within their document and no
  longer carry the document id (references from another document name the document), so the saved recording differs
  from the hashed one only in the document's own id, which comes from the hash. The key and the datums are worked out
  together and cached per part as one value.
- **F1j Names from author-given step paths.** Face names key on the step's group and label path, unique within the
  document, falling back to the feature counter only for steps nothing refers to; outline dimensions are named by the
  author, and equal values are tied only when the author says so. Every committed document regenerates once.
  Done as: a feature has a saved `name` (document v19), unique within its document; `DocumentBuilder.label` names a step
  the slug of its group path and label (`frame.side-plate`, repeats `_2`, `_3`), and the unnamed, unlabelled steps it is
  made from after it (`<name>.<k>`); faces are tagged with the name, `f<id>` when there is none. A new label keeps the
  name; a step whose faces were already handed out (`sweptFace`) cannot be named after.
- **F1k Outline without the solver.** Outlines record a fixed profile with annotations instead of a constrained
  sketch; this replaces the planned arc and walking-solve port (the old F1b), which is dropped. Done as
  `ProfileFeature` (`DocumentBuilder.profile`, replacing `outlineSketch`): named lines and arcs, faces named as a
  sketch's were, and `<edge>.x`/`.y`/`<round>.radius` shown beside it. Any corner can be rounded. Left: sheet-metal
  bases and cuts still take a constrained sketch (`polygonSketch`, `circlesSketch`, every point pinned); they move to
  profiles with the sheet features.

F1f goes in with motion batch 2; F1h, F1i, F1i2, F1j and F1k come before the next package, F1j and F1k together because both
regenerate every document.

### F2 — Migration (FP8)

Made parts by package, base classes first: transmission, structural, robotics, hobbing, tooling, routing, printing,
and the remaining standard and motion parts; then the machines. Bought parts in those packages get envelope, faces and
asset, nothing more.

Done as: every class that overrides `geometry` without recording states its procurement, and every made one records.
`tools/checks/check-made-parts.py` is the made-part check: a class overriding `geometry` without recording must be bought
(`Buy`/`NotSupplied` in its `ProcurementIntent` or recipe, or an ancestor's); one that can be made (`Make`, even beside a
`Buy`) is listed, against a baseline that may only shrink. Test fixtures (`tests/`, `*Checks.hx`, `*Tests.hx`) are
outside it. On 2026-11-14 it went from 116 listed (60 made, 56 unmarked) to none; 108 classes are bought.

What the port added: profile splines (`ProfileEdge.Spline`) and one-arc circles, `DocumentBuilder.sphere`, recorded
profiles for welded and framed members (`FrameAssembly.recordMember`, `RecordedProfile` on tube, angle, channel, flat bar
and T-slot), `MountingHoles.tappedAt` (tapped holes as typed holes instead of threaded cylinders), recorded envelope,
taper, casting-profile and panel prisms, and source castings recorded as `MineralCasting` records. Spur gears and
custom pulleys record their tooth profiles with named edges.

Left for F3: parts that keep an immediate twin for analysis (`CobotArmLink` collision pieces, `CobotJoint` housing cuts,
`OffsetFingerGeometry` blank and contact) move when that analysis reads the recording; bought parts' bodies stay as they
are until touched.

### F3 — Close-out

FP5's "no hidden globals" gate is reopened: the hobber's `HobberSkeleton.reference()` calls (182 in 51 files on
2026-11-13) go first, starting with `HobberXCarriage.xCarriageHalfWidth`, which mixes the reference skeleton into any
other. Then FP6's native frame (`HobberFrame.partAt`, `sourcePose`, `PART_DATUM_Z`; gated by the equivalence check);
FP7 (inputs editable in the editor as instance overrides in the project file, undo/redo, a failed recompute shows its
error and keeps the last geometry, skeleton inputs the same); FP9 as the made-part check above, the authoring layer in
MachineKit (`Solids`, `PosedParts.moved` for part geometry) removed where made parts used it, and the CadKit docs
updated. Fix or remove the projects listed broken in FP8's log.

Done so far: no hobber part reads `HobberSkeleton.reference()` itself. Each part takes the skeleton it is made for
(its recipe passes the reference machine's; a unit passes its layout), and the shared derivations (`HobberDrives`,
`HobberScales`, spindle relief, foundation sizing, mounting holes, chip covers, cradle, seat, saddle) take it as an
argument, caching per `skeleton.key()`; a drive axis carries the skeleton it was placed in. `reference()` is left in
recipes, `FlexsplineHobber`'s default, and entry points (tests, reports, studies, exports). FP6's native frame is
gone: `HobberFrame` is deleted, and the work frame is a skeleton datum (`workDatumZ`, `workFrame()`, `inMachine(pose)`,
`alignedAt(...)`), numerically identical (equivalence 1188 records). FP9's made-part side holds (the made-part check
reads zero); `Solids` and `PosedParts.moved` stay for bought geometry, tests and collision hulls, counted by the
immediate-geometry check.

FP7 done: the hobber's layout inputs (X carriage thickness, bed and column rail centres, X retract, overtravel) are
ranged inputs of the skeleton (`HobberSkeleton.layoutInputs()`), carried by the X carriage's recipe. The machine
entrypoint takes the recipe document: it defines the carriage on `machine/Xbridge`, merges a saved project's edits,
and builds the machine from `HobberSkeleton.withInputs(...)` (the reference layout keeps the key `reference`, so the
equivalence records do not move). The editor hosts recipes it was not built with: `MachineKitRecipes.decode` lists a
document's recipes (`DocumentCodec.definitionRecipes`) and registers each unknown one as hosted by its project, with
no shape there; the project re-run gives the geometry and refuses an input out of range by name, and the session undoes
the edit. The app test `app/tests/haxeon.hobber-layout.json` edits thickness and a rail centre, undoes, redoes, is
refused at 400 mm, saves and reopens.

The broken projects are fixed or explained. Part numbers composed from long inputs (panel, mold, plate, profile and
detail designations) keep a readable start plus a short digest of the whole (`PartNumbers.bounded`), so they stay
within the 48-character cap. Operator devices (emergency stop, buttons, switches, hand wheels) state their catalogue mass
over their drawn geometry (`MachineComponent.declareMassOverGeometry`), so FEM export gets a centre of mass that matches
the CAD. Tooling panels, insert and socket fixtures and enclosure frames name their members' functional groups, so
their assemblies validate. The bench mill's ball nut bolts to its bracket, which carries it. The belt-mesh,
socket-fixture, foundation-tooling and enclosure checks test what the designs now say. The tending reach layout was
stored again for the changed mill: every pose and path revalidated unchanged. `machinekit/tests/haxeon-focused.json`
was a stale subset manifest and is deleted. `configurable-axis` passes.

Left, each with its cause:
- Gearing, pin-plate, project-variants, project-loading and section-contours hit haxeon's early-prune IR bug. It is
  fixed in haxeon `c6da3300b`; they pass once the haxeon pin moves.
- In the hobber tooling and the tooling presentation and core-cutting tests, standard fixture screw lengths do not fit
  the insertion window. That is a casting-tooling decision (spacers or grip planning), as is hobber-source's merged-plate
  rejection.
- Bench-mill `fem.json` fails because the servo housing's centre of mass is an estimate without inertia (an FEM modelling
  decision).
- The printing benchmark's real-time gate fails on main under load.
- The rest are exporters or tools that need arguments, output paths or prepared reference data.

## Open decisions

- **D1. Overrides.** Settled 2026-11-12, revised 2026-11-13: yes, but only of recipe and skeleton inputs, through a
  code re-run. A sketch dimension worth editing becomes a recipe input the code reads.
- **D2. Where skeleton inputs live:** settled 2026-11-14 by FP7: ranged inputs in Haxe next to their derivation;
  an edited value is an override in the project file.
- **D3. Castings:** settled by FP0: one registered recorded step each.
- **D4. Made and bought parts.** Settled 2026-11-13: two tiers, as in the end design above.

## Status

- 2026-11-11: plan written; reframed the same day to one recording API
  (FP1 gap table, FP2 as the MachineKit standard, FP6 freeze, FP8 library,
  FP9 deletion). Nothing started.
- 2026-11-11: FP1 rewritten as foundations FP1a–FP1g; D3 settled.
- 2026-11-11: FP0 done on branch `feature-parts` (worktree
  /media/joao/DATA1/materia-feature-parts): equivalence test + fixture.
- 2026-11-11: FP1d first half (HoleSpec, holes feature, MachinedCut alias);
  FP1e done (box-between, cylinder-along, cutAll, unionAll); FP1c CadKit half
  (parameter roles). Known on main: MachineAssemblyDescriptionTests fails
  with "Group path must not be empty".
- 2026-11-11: FP1a done (registry, sheet metal on it, document v17); FP1b
  done (`PlaceFeature`, builder datum/place). Pre-existing failures seen on
  main, not caused here: CadKit AssemblyNestingSmoke and
  AssemblyDocumentsSmoke; MachineKitSmoke stops in BomExampleTests on
  HOBBER-X-RIB-LEFTOUTER (HobberCarriageRib has no engineering maturity).
- 2026-11-13: two design reviews; end design reduced (made/bought tiers, overrides only through code, no solver in
  the recording path, FP9 scoped to made parts); F1h–F1k added, the arc port dropped, FP5's hidden-globals gate
  reopened.
- 2026-11-13: F1f, F1h and F1i done; next F1j and F1k together.
- 2026-11-14: F1i2 added (one saved form); F2 inventory taken. Next F1i2, then F1j and F1k together, then F2.
- 2026-11-14: F1i2 done; F1j and F1k written together.
- 2026-11-14: F1j and F1k landed. F2 landed: every made part records and the made-part check reads zero (it reads
  recipe procurement too); spheres are an analytic primitive feature (a revolved arc broke tangent fuses in the cobot
  links); immediate geometry is down to 1311 call sites.
- 2026-11-14: F3 hidden globals and native frame done (above). Next FP7 overrides.
- 2026-11-14: FP7 done (above). Next: fix or remove the broken projects.
- 2026-11-14: broken projects fixed or explained (F3, above). Left: the haxeon pin move and casting tooling's screw
  policy, both outside this plan. `docs/concepts/modelling/writing-a-part.md` now covers skeletons, editor overrides,
  made and bought parts and mass over geometry. The plan is finished.
- 2026-12-23: the freeze check now counts only `manufacturing/machine/` and `machines/`, where components are
  authored. Parts added since it was last run had drifted past the baseline, which was reset to 1598 sites in 305 files
  (44 files raised by 331 sites, none under `machines/`). That accepts the debt; it does not clear it.
  The other raised files are bought geometry, machining programs, studies, scenes, anchor review and
  solver code, profile generators and a test, which may use the immediate API.
- 2026-12-23: the parts added since the plan finished record too, and `tools/checks/check-made-parts.py` reads zero again: the
  bench mill's spindle, indexer, turret, X bracket, Z chair and counterbalance parts, `WireComb`, `StructuralFrame`,
  `ExtrusionAccessory`, the cabinet-assembly parts, `DrillTapToolPart` and `BendingBlank` (its flat pattern). Their solids
  match the immediate ones; the turret carrier, whose immediate geometry threw, now builds. `PressureRegulator`,
  `LaserLineProfiler`, `LaserLineProjector` and `SupplierHardware` state that they are bought.
