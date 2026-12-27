package app.editor.sketch;

import app.ui.PerspectiveCamera.PerspectiveScreenPoint;
import cadkit.modeling.Vector;
import cadkit.sketch.edit.SketchActionResult;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchPointerEvent;
import cadkit.sketch.edit.SketchPreview;
import cadkit.sketch.edit.SketchTool;

/** Pick on the solid in screen space, before projecting onto the sketch plane. */
class ProjectGeometryTool implements SketchTool {
  public private(set) var edges:Array<Array<Vector>>;
  final faces:Null<ProjectionFaces>;
  public private(set) var hovered:Int = -1;
  public private(set) var message:String;
  final accept:(Int) -> SketchActionResult;
  final hint:String;

  public function new(label:String, edges:Array<Array<Vector>>, accept:(Int) -> SketchActionResult,
      ?faces:ProjectionFaces) {
    this.faces = faces;
    this.edges = edges;
    this.accept = accept;
    hint = faces == null ? 'Pick an edge of $label' : 'Pick a face of $label';
    message = hint;
  }

  public function pick(x:Float, y:Float, project:(Vector) -> Null<PerspectiveScreenPoint>):Bool {
    if (faces != null) {
      final hit = faces.pick(x, y, project);
      if (hovered == hit) return false;
      edges = hit < 0 ? [] : faces.outline(hit);
      hovered = hit;
      return true;
    }
    var best = 8.0 * 8.0;
    var hit = -1;
    var depth = Math.POSITIVE_INFINITY;
    for (i in 0...edges.length) {
      var last:Null<PerspectiveScreenPoint> = null;
      for (point in edges[i]) {
        final next = project(point);
        if (last != null && next != null) {
          final dx = next.x - last.x, dy = next.y - last.y;
          final length2 = dx * dx + dy * dy;
          if (length2 > 1e-10) {
            final t = Math.max(0, Math.min(1, ((x - last.x) * dx + (y - last.y) * dy) / length2));
            final u = x - last.x - t * dx, v = y - last.y - t * dy;
            final distance = u * u + v * v;
            final z = last.depth + (next.depth - last.depth) * t;
            if (distance < best - 1e-8 || (Math.abs(distance - best) <= 1e-8 && z < depth)) {
              depth = z;
              best = distance;
              hit = i;
            }
          }
        }
        last = next;
      }
    }
    if (hovered == hit) return false;
    hovered = hit;
    return true;
  }

  public function highlighted(i:Int):Bool return faces != null || i == hovered;
  public function name():String return faces == null ? "project-edge" : "project-face";
  public function pointerDown(editor:SketchEditor, event:SketchPointerEvent):Void {
    if (hovered < 0) {
      message = hint;
      return;
    }
    final result = accept(hovered);
    message = result.message;
    if (result.ok) editor.setTool(new cadkit.sketch.edit.SelectTool());
  }
  public function pointerMove(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function pointerUp(editor:SketchEditor, event:SketchPointerEvent):Void {}
  public function cancel(editor:SketchEditor):Bool return false;
  public function key(editor:SketchEditor, key:String):Bool return false;
  public function preview():SketchPreview {
    final result = new SketchPreview();
    result.hint = message;
    return result;
  }
}
