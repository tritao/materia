package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolvedSketch;
import std.collections.ReadonlyArray;

/** One gesture in sketch coordinates. Solver previews never mutate the feature or document. */
class SketchMove {
  final sketch:ConstrainedSketch;
  final initial:SolvedSketch;
  final x:Float;
  final y:Float;
  final anchors:Array<String> = [];
  final targets:Array<String> = [];
  public var pose(default, null):Null<SolvedSketch>;

  public function new(sketch:ConstrainedSketch, initial:SolvedSketch, ids:ReadonlyArray<String>, x:Float, y:Float,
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
  public function commit(editor:SketchEditor):SketchActionResult {
    final moved = pose;
    if (moved == null || editor.peek() != sketch) return SketchActionResult.failure("No move to apply");
    final result:SolvedSketch = moved;
    return editor.apply("Move sketch geometry", draft -> {
      for (p in sketch.points()) {
        final dx = Math.abs(initial.x(p.id) - result.x(p.id)) > 1e-7;
        final dy = Math.abs(initial.y(p.id) - result.y(p.id)) > 1e-7;
        if (dx || dy) draft.replacePoint(new SketchPoint(p.id, dx ? result.x(p.id) : p.x, dy ? result.y(p.id) : p.y));
      }
    }, true);
  }
}
