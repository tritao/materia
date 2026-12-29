---
title: Writing a part
description: How a machine part records its geometry as a CadKit document, so it has a history, named dimensions and stable face names.
status: draft
---

# Writing a part

A part a machine designs itself (a plate, a bracket, a casting, a sheet-metal
cover) is written as a **recording**: code that builds a CadKit document step
by step. The document is the part's geometry. It has a feature history the
editor shows, named dimensions, datums other parts mate to, and face names
that survive edits. Code stays the source; the document is what it produces.

## The shape of a recorded part

A `MachineComponent` records by overriding one method:

```haxe
override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
  var thickness = b.length("thickness", values().number("thickness"));
  var plate = b.label(b.block(160, 90, thickness), "Stock · Plate");
  b.datum("seat", new Plane(new Vector(0, 0, thickness.value), Vector.X(), Vector.Z()));
  var window = b.boxBetween(-40, 40, -20, 20, -1, thickness.value + 1);
  return b.label(b.cutAll(plate, [window], ["window"]), "Window");
}
```

- **Its own frame.** Record the part where it is natural to draw it (a plate
  on z = 0, centred), not where it sits in the machine; the assembly places
  it.
- **Named dimensions.** Every numeric recipe input is an editable named
  parameter of the document: the recording declares them before `record`
  runs, and `PartRecordings` checks that no other parameter is editable.
  Values the part derives from other things are recorded as derived
  (`derivedBy("…why")`) or fixed (`fixedBy("ground flat stock")`).
- **Datums.** `b.datum(name, plane)` records the frames other parts attach
  to; `recordedDatum(name)` reads them back, and `BoltedFace.at(datum)` /
  `PinnedFace.at(datum)` put fastening faces on them.
- **Labels.** Label the steps people will look for ("Stock · Ground bar",
  "Front window"); the history shows them.
- **Holes come from the joints.** Do not cut fastener holes yourself. The
  joints that fasten the part derive its holes (`HoleSpec`), and recording
  adds them as one last "Fasteners · Derived holes" step, in the blank for
  sheet metal.

## Feature vocabulary

`DocumentBuilder` records CadKit's feature types; each is one class and one
registered codec, so the document saves and reloads them all the same way.

| Need | Record |
|---|---|
| A box by size, aligned to the frame | `block(x, y, z, align)`, or `box(x, y, z)` from the origin |
| A box between two corners | `boxBetween(x0, x1, y0, y1, z0, z1)` |
| A cylinder on any axis | `cylinderAlong(origin, axis, r, from, to)`, or `cylinder(r, h)` up +Z |
| A profile | `Outline` (named edges, dimensioned; `turned` or `extruded`), `polygon(points, plane)`, constrained sketches |
| Moving a solid | `place(...)` / `placeIn(frame)`; `translate`; `rotate` by an editable angle |
| Several cuts or unions in one step | `cutAll(target, tools, labels)`, `unionAll(parts)` |
| Holes | `holes(body, specs)`; `sheetHoles` for sheet metal |
| Sheet metal | `sheetBase`, `sheetFlange` (edges by name), `sheetCut`, `sheetHem`, ... |
| Lettering (terminal numbers, legends) | `strokeText(text, height, stroke, z0, z1, mirror, x, y, rotation)` |
| Cosmetic details on a face | `thread(source, "cyl.side", spec, start)`; `surfaceDetail(source, face, Knurl / Graduation / Display)` |

Packages add their own types through `FeatureTypeRegistry` (MachineKit's
castings record one step per casting feature this way).

## What to name

Name what something else refers to, and label what a person looks for; leave the rest to the automatic names.

- **Faces others refer to** (a mating face, a datum, a threaded face, a hole a joint or drawing points at) get stable names:
  hole records carry theirs (`bolt1`, `pilot`), and an `Outline` names the edges whose faces or dimensions are used (`to`).
  Edges nothing refers to are drawn with `line` and named after their points.
- **Step labels** (`b.label`) title rows in the editor's history: label the few steps a person would look for (the body, a
  seat, the keyways), not every box and cylinder. `cutAll` labels are optional for the same reason.
- Faces are uniquely named either way (the naming audit checks it); a name you choose only makes one stable and readable.

## Face names

Drawings, CAM setups and mates refer to faces by name, so a recorded part
names every face strongly and once. MachineKit's naming audit checks every
recipe's default part. Faces are named from the features that
made them (`f3:box.+z`, `J1.h1.tap`); tools named by what they are
(`Solids.named`, a prism's id) keep their faces apart. The hobber's
equivalence gate fails on any weak or repeated name of a recorded part.

Draw a profiled part (a shaft, a nut, a plate with a shaped outline) as an
`Outline`: each edge and rounded corner gets a name, and the face it sweeps is
named after it, `DocumentBuilder.sweptFace(sweep, "journal")`, whatever other
edges the outline has. The outline records a fully dimensioned sketch (each
x and y from the first point, `journal.x`, `shoulder.y`, rounds by
`<round>.radius`), so the part can be changed by editing one dimension. A
turned part is the outline of its half-section in (radius, z):

```haxe
var shaft = new Outline(0, 0).to("input-end", 4, 0).to("journal", 4, 10).round("root", 0.5)
  .to("shoulder", 6, 10).to("body", 6, 30).to("output-end", 0, 30).close("axis").turned(b);
```

A face detail names its face as the feature that made it names it: a
cylinder's side is `cyl.side`, a box's top `box.+z`, and an outline edge's
face `sweptFace(sweep, edge)`. Draw any profile that carries a detail as an
`Outline`: a `polygon` profile's faces are only numbered (`seg.k`). Details follow the face through later steps, so record
them on the feature that made the face, before it is cut or fused; details
can be chained.

Avoid geometry that splits a face into disconnected pieces (a bore tangent to
the sides of a pocket, a hole stopping just past a bore wall): each piece then
shares one name. Draw what the part is instead (a set-screw hole breaks into
the bore; a moulded comb is one section, not boxes side by side).

## Machine layout: the skeleton

Dimensions shared by several parts (rail centres, carriage thickness, travel)
belong to the machine, not to one part. A machine keeps them in a **skeleton**:
one object that holds the layout inputs and derives everything else from them
(datums, frames, part sizes). Each part takes the skeleton it is made for as an
argument and never reads a global reference layout. The machine's recipes pass
the reference skeleton, and a unit or study passes its own. Derivations shared
by several parts take the skeleton too and cache per `skeleton.key()`.

Layout inputs are ranged `ComponentParameter`s written next to the derivation
that reads them (the hobber's `HobberSkeleton.layoutInputs()`), and
`withInputs(values)` builds a skeleton from edited values. The reference values
keep the key `reference`, so equivalence records do not move.

## Editing inputs in the editor

A recipe's inputs, a skeleton's included, are edited in the editor as
**overrides** in the project file. The code stays the source: an edit re-runs
the project with the overridden values. A value outside its range, or a re-run
that fails, is refused with its error, the edit is undone, and the last geometry
stays. A sketch dimension worth editing becomes a recipe input the code reads.
A machine opts in through its entrypoint (`"documentInput": true`). The editor
hosts recipes a project defines but the editor was not built with: the project's
re-run gives their geometry.

## Made and bought parts

Every part a machine makes records its geometry. A part that is not recorded
says it is bought (`Buy(...)` or `NotSupplied` in its procurement, or its
recipe's `.procured(...)`). `tools/checks/check-made-parts.py` lists any class that
draws geometry without recording or stating that it is bought. The list must
stay empty.

## Bought devices

A bought device of several bodies (`HmiPart.bodies`) records each body with a
`DeviceBodySpec`; the device's own geometry records them fused, and each
expanded body records its own. Displays, knurling and threads are recorded
face details. A device whose catalogue gives only a mass states it with
`declareMassOverGeometry(kg)`: the mass is the catalogue's, and the centre of
mass and inertia come from the drawn shape scaled to it.

## The immediate API is frozen

`Part.box`, `Solids.*` and `PosedParts.moved` build solids directly, with no
history and no stable names. CadKit's evaluators, bought geometry, tests and
collision hulls use them; made parts do not.
`tools/checks/check-immediate-geometry.py` counts the remaining call sites per file
in `manufacturing/machine/` and `machines/` against a checked-in baseline: a
file may lose them, never gain them.
