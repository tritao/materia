package app;

import app.editor.SketchDraft;
import cadkit.sketch.ConstrainedSketch;
import std.document.Field;
import std.expression.Value;

/** Source binding for the shared sketch editor while only dimension edits are representable. */
class HxdDimensionDraft {
  public final draft:SketchDraft;
  final original:ConstrainedSketch;
  final base:String;
  final revision:Int;
  final view:PartSketch;

  public function new(part:HxdPartProject, view:PartSketch, original:ConstrainedSketch) {
    this.view = view;
    this.original = original;
    base = part.current.source;
    revision = part.revision;
    draft = new SketchDraft(original);
  }

  public function source(part:HxdPartProject):Result<String, String> {
    final doc = part.current.partDocument;
    if (doc == null || part.activeSketch != view || part.revision != revision || part.current.source != base)
      return Err("The part changed while editing");
    if (draft.editor.editingDimension != null) return Err("Press Enter or Escape to finish typing");
    if (!draft.active || !draft.sketch.isSolved) return Err("Resolve the sketch before applying");
    final candidate = draft.sketch.snapshot();
    // Copies of the authored model share immutable items. Refuse any changes this writer cannot preserve.
    final points = original.points(), edges = original.entities(), constraints = original.constraints();
    final nextPoints = candidate.points(), nextEdges = candidate.entities(), next = candidate.constraints();
    if (points.length != nextPoints.length || edges.length != nextEdges.length || constraints.length != next.length)
      return Err("Only dimension edits can be applied here");
    for (i in 0...points.length) if (points[i] != nextPoints[i]) return Err("Point changed during dimension edit");
    for (i in 0...edges.length) if (edges[i] != nextEdges[i]) return Err("Entity changed during dimension edit");
    final edits:Array<{field:Field, value:Value}> = [];
    for (i in 0...constraints.length) {
      final old = constraints[i], c = next[i];
      if (old == c) continue;
      if ((c.kind != "distance" && c.kind != "radius") || old.id != c.id || old.kind != c.kind
          || old.first != c.first || old.second != c.second || old.third != c.third
          || old.reference != c.reference || old.inactive != c.inactive)
        return Err("Constraint changed during dimension edit");
      if (old.value == c.value) continue;
      if (!Math.isFinite(c.value) || c.value <= 0) return Err("A driving length must be positive");
      final field = doc.blockById(c.id)?.field("length");
      if (field == null || part.current.inspectorRow(c.id, "length")?.isEditableLiteral != true)
        return Err("Edit the driving expression instead");
      edits.push({field:field, value:std.expression.Units.lengthMm(c.value * view.space.millimetresPerUnit)});
    }
    if (edits.length == 0) return Ok(base);
    final after = try doc.hxd.edit(edits);
    return Ok(after.source);
  }
}
