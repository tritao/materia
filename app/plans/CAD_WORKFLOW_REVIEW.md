# CAD workflow review

## Reducer

Open the [transition](../../cadkit/examples/transition.part.hxon) and edit step 4.
The three numbered rows describe inlet, shoulder and outlet in traversal order.
Removing the shoulder should leave a full-length taper. Removing the outlet
instead should shorten the part to the shoulder. This distinction was easy to
miss when only the last section could be removed. Picking an occupied section
swaps the two positions, so no temporary duplicate is needed.

For a numerical check, use ruled spans. Increasing the outlet height from
50 to 60 mm adds 10 mm of taper between radii 21 and 12 mm. The volume
increase should be 279π × 10 mm³. Save and reopen to check the persisted
feature graph. Use the same undo and preview path as other solids.

## Tube elbow

Open the [elbow](../../cadkit/examples/tube-elbow.part.hxon). A revolved
rectangle supplies a quarter-circle edge. Two sweeps follow it and a cut
removes the bore. The radius parameter positions the sketches and the edge.
Changing the radius from 30 to 40 mm and wall from 1 to 2 mm should leave
the outer radius at 6 mm and reduce the bore radius from 5 to 4 mm.
The expected volume is the annular area times the centreline arc length.

The desktop editor now names the supporting feature when editing a picked
path. This identifies the guide but does not show which of its arcs was
picked. A future selection overlay should highlight the actual curve and
the section's starting position. The elbow remains a useful named-edge repair case.

## Bent tube

For a new tube, use the [open guide](../../cadkit/examples/bent-tube.part.hxon).
The section has outer and inner radii of 6 and 4 mm. The centreline
has straight runs of 40 and 50 mm and a quarter-circle bend of radius
30 mm. The two construction radii stay perpendicular to their respective
straight runs. Changing the bend radius should preserve tangency and both
straight lengths. The volume equals 20π times the centreline length
in millimetres. This example needs three timeline steps and no helper solid.

## Failure recovery comes first

Both sweeps depend on the same edge. In the regression test, invalidating
both names prevents evaluation. Replacing just one still fails. CadKit can
evaluate the supporting solid independently, repair each reference in a
temporary HXON source and reproduce the original document exactly.

The desktop editor now opens the broken elbow on its guide. Both sweep
steps carry error markers. Each replacement uses a pick on its own input
mesh and updates a trial copy. The first replacement can preview one
sweep. Only the complete hollow elbow can be applied. Undo returns to
the saved recovery state, and redo rebuilds both sweeps. The same flow
handles a failed edit in an open part while retaining the last good model.
Picks that depend on a broken producer are checked after it rebuilds.

## Code ownership

- CadKit indexes root and body bindings through the same typed helper.
  Source order still defines the timeline. The HXON schema remains the
  contract for each feature.
- Materia owns the ordered section editor. Its transient selection state
  produces a field edit only when the sequence changes. The existing
  feature session handles validation, preview and publication.
- Keep the remaining solid tools on that session. Extract their input
  handling as specific workflows need it. A second feature registry would
  duplicate the schema and the native operation codecs.

Regression coverage lives in
[HxonDocumentSessionTests](../tests/src/app/HxonDocumentSessionTests.hx)
under `openGuide`, `profileOperations`, `tubeElbow`, `recoverElbow`, `edgeSets` and `referenceRepairs`.
