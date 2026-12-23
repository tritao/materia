# CAD workflow review

## Reducer

Open the [transition](../../cadkit/examples/transition.part.hxd) and edit step 4.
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

Open the [elbow](../../cadkit/examples/tube-elbow.part.hxd). A revolved
rectangle supplies a quarter-circle edge. Two sweeps follow it and a cut
removes the bore. The radius parameter positions the sketches and the edge.
Changing the radius from 30 to 40 mm and wall from 1 to 2 mm should leave
the outer radius at 6 mm and reduce the bore radius from 5 to 4 mm.
The expected volume is the annular area times the centreline arc length.

The desktop editor now names the supporting feature when editing a picked
path. This identifies the guide but does not show which of its arcs was
picked. A future selection overlay should highlight the actual curve and
the section's starting position. A revolved solid is an awkward way to
construct a path. Use the shared sketch geometry for open chains when
implementing that capability.

## Failure recovery comes first

Both sweeps depend on the same edge. In the regression test, invalidating
both names prevents evaluation. Replacing just one still fails. CadKit can
evaluate the supporting solid independently, repair each reference in a
temporary HXD source and reproduce the original document exactly.

The desktop editor requires a successful full rebuild after one replacement.
It also needs a valid document to open. Prioritize a repair session that
keeps the original source and last valid display, accumulates replacements
on a trial source, and commits one undo step after a successful rebuild.
Keep the picked indices local to each support mesh. Let users confirm each
replacement because two operations can intentionally diverge.

## Code ownership

- CadKit indexes root and body bindings through the same typed helper.
  Source order still defines the timeline. The HXD schema remains the
  contract for each feature.
- Materia owns the ordered section editor. Its transient selection state
  produces a field edit only when the sequence changes. The existing
  feature session handles validation, preview and publication.
- Keep the remaining solid tools on that session. Extract their input
  handling as specific workflows need it. A second feature registry would
  duplicate the schema and the native operation codecs.

Regression coverage lives in
[HxdDocumentSessionTests](../tests/src/app/HxdDocumentSessionTests.hx)
under `profileOperations`, `tubeElbow` and `referenceRepairs`.
