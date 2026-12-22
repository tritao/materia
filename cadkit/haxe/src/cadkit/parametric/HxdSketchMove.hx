package cadkit.parametric;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolvedSketch;
import std.document.Field;
import std.expression.Value;

/** One gesture in sketch coordinates. Solver previews never mutate the feature or document. */
class HxdSketchMove {
  final sketch:ConstrainedSketch;
  final initial:SolvedSketch;
  final x:Float;
  final y:Float;
  final anchors:Array<String> = [];
  final targets:Array<String> = [];
  public var pose(default, null):Null<SolvedSketch>;

  public function new(sketch:ConstrainedSketch, initial:SolvedSketch, ids:Array<String>, x:Float, y:Float,
      relocate:Bool) {
    this.sketch = sketch;
    this.initial = initial;
    this.x = x;
    this.y = y;
    final fixed = [for (c in sketch.constraints()) if (c.kind == "fixed") c.first];
    for (id in ids) {
      if (!fixed.contains(id)) targets.push(id);
      else if (relocate) anchors.push(id);
    }
    if (targets.length == 0 && anchors.length == 0) throw new Exception("Shift-drag to move a fixed anchor");
  }

  public function update(u:Float, v:Float):Void {
    pose = null;
    final dx = u - x, dy = v - y;
    if (!Math.isFinite(dx) || !Math.isFinite(dy)) throw new Exception("Invalid sketch position");
    if (dx == 0 && dy == 0) return;
    final draft = sketch.copy();
    for (id in anchors)
      draft.replacePoint(new SketchPoint(id, initial.x(id) + dx, initial.y(id) + dy));
    final pull = new Map<String, Array<Float>>();
    for (id in targets) pull.set(id, [initial.x(id) + dx, initial.y(id) + dy]);
    final result = targets.length == 0 ? draft.solve(initial, null, false) : draft.drag(pull, initial);
    for (id in anchors.concat(targets)) {
      if (Math.abs(result.x(id) - initial.x(id)) > 1e-7 || Math.abs(result.y(id) - initial.y(id)) > 1e-7) {
        pose = result;
        return;
      }
    }
    throw new Exception("Point held by sketch constraints");
  }

  /** Preserve authored seeds on unchanged axes, even when a seed differs from its solution. */
  public function source(part:DocumentHxd):Result<String, String> {
    final moved = pose;
    if (moved == null) return Err("No move to apply");
    final changes:Array<{field:Field, value:Value}> = [];
    final mm = spatialkit.LengthUnit.millimetresPerUnit(part.part.length_unit);
    for (p in sketch.points()) {
      final before = initial.viewPoint(p.id), after = moved.viewPoint(p.id);
      for (i in 0...2) {
        if (Math.abs(before[i] - after[i]) <= 1e-7) continue;
        final name = i == 0 ? "x" : "y";
        final field = part.blockById(p.id)?.field(name);
        if (field == null) return Err('Missing $name on #${p.id}');
        switch field.expression {
          case Decimal(_, _), Negative(Decimal(_, _)):
            changes.push({field:field, value:std.expression.Units.lengthMm(after[i] * mm)});
          default: return Err('Edit the expression for #${p.id}.$name');
        }
      }
    }
    final next = try part.hxd.edit(changes);
    return Ok(next.source);
  }

  /** A fresh solve from persisted seeds must reproduce the preview before the scene is replaced. */
  public function matches(actual:SolvedSketch):Bool {
    final expected = pose;
    if (expected == null) return false;
    for (p in sketch.points())
      if (Math.abs(actual.x(p.id) - expected.x(p.id)) > 1e-5 || Math.abs(actual.y(p.id) - expected.y(p.id)) > 1e-5)
        return false;
    for (e in sketch.entities())
      if (e.kind == "circle" && Math.abs(actual.radius(e.id) - expected.radius(e.id)) > 1e-5) return false;
    return true;
  }
}
