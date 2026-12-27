package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SolvedSketch;

/**
  Finding sketch items under the pointer, in sketch coordinates and in
  pixels: `pixel` is how many sketch units one screen pixel covers, so the tolerance is the same on screen
  at any zoom. Points win over curves; among nearly equal points the one the solver says is still free wins
  (it is the one you can move). The curves are answered by the native geometry of the solved sketch.
 */
class SketchPicker {
  /** How close, in pixels, the pointer must be to pick. */
  public static inline final TOLERANCE_PIXELS:Float = 8.0;

  private final sketch:ConstrainedSketch;
  private final solved:SolvedSketch;
  private final geometry:SketchGeometry;

  public function new(sketch:ConstrainedSketch, solved:SolvedSketch, geometry:SketchGeometry) {
    this.sketch = sketch;
    this.solved = solved;
    this.geometry = geometry;
  }

  public function pick(x:Float, y:Float, pixel:Float, tolerancePixels:Float = TOLERANCE_PIXELS):Null<SketchPick> {
    var reach = tolerancePixels * pixel;
    var best:Null<SketchPick> = null;
    for (point in sketch.viewPoints()) {
      var at = solved.viewPoint(point.id);
      var distance = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
      if (distance > reach)
        continue;
      // A free point beats a fixed one within a pixel of the same distance.
      var better = best == null || distance < best.distance - pixel
        || (distance < best.distance + pixel && isFree(point.id) && !isFree(best.id));
      if (better)
        best = new SketchPick("point", point.id, at[0], at[1], distance);
    }
    if (best != null)
      return best;
    var near = geometry.nearest(x, y, reach);
    return near == null ? null : new SketchPick("entity", near.entity, near.x, near.y, near.distance);
  }

  /**
    The points inside the box and the entities it selects: those entirely inside, or with `crossing` those the box
    touches. The box is given by any two opposite corners.
   */
  public function box(x0:Float, y0:Float, x1:Float, y1:Float, crossing:Bool, pixel:Float):SketchPickBox {
    var left = Math.min(x0, x1), right = Math.max(x0, x1), bottom = Math.min(y0, y1), top = Math.max(y0, y1);
    var result = new SketchPickBox();
    for (point in sketch.viewPoints()) {
      var at = solved.viewPoint(point.id);
      if (at[0] >= left && at[0] <= right && at[1] >= bottom && at[1] <= top)
        result.points.push(point.id);
    }
    var lines = geometry.polylines(Math.max(pixel * 0.25, 1e-9));
    for (index in 0...geometry.entityIds.length) {
      var line = lines[index];
      var inside = 0, count = (line.length / 2).toInt(), touches = false;
      for (k in 0...count) {
        var px = line[2 * k], py = line[2 * k + 1];
        if (px >= left && px <= right && py >= bottom && py <= top)
          inside++;
        if (k > 0 && !touches && segmentMeetsBox(line[2 * k - 2], line[2 * k - 1], px, py, left, bottom, right, top))
          touches = true;
      }
      if (crossing ? (touches || inside > 0) : inside == count)
        result.entities.push(geometry.entityIds[index]);
    }
    return result;
  }

  /**
    Entities joined end to end with `entityId`, itself included: the chain a double click selects. Ends join when they
    are the same point or are made one by a coincident constraint; a circle joins nothing.
   */
  public function chain(entityId:String):Array<String> {
    var parent = new Map<String, String>();
    for (constraint in sketch.constraints()) {
      if (constraint.kind == "coincident" && !constraint.inactive && constraint.second != null)
        parent.set(root(parent, constraint.first), root(parent, constraint.second));
    }
    var ends = new Map<String, Array<String>>();
    var endsOf = new Map<String, Array<String>>();
    for (entity in sketch.entities()) {
      var points = entity.kind == "line" ? [entity.first, entity.second ?? throw "line missing end point"] : entity.kind
        == "arc" ? [
          entity.second ?? throw "arc missing start point",
          entity.third ?? throw "arc missing end point"
        ] : entity.kind == "ellipseArc" ? [
          entity.third ?? throw "ellipse arc missing start point",
          entity.fourth ?? throw "ellipse arc missing end point"
        ] : entity.kind == "spline" ? [
          entity.first,
          entity.second ?? throw "spline missing end point"
        ] : [];
      endsOf.set(entity.id, [for (point in points) root(parent, point)]);
      for (point in points) {
        var key = root(parent, point);
        var list = ends.get(key);
        if (list == null) {
          list = [];
          ends.set(key, list);
        }
        list.push(entity.id);
      }
    }
    var found:Array<String> = [];
    var queue = [entityId];
    while (queue.length > 0) {
      var id = queue.shift();
      if (id == null || found.contains(id))
        continue;
      found.push(id);
      var keys = endsOf.get(id);
      if (keys != null) {
        for (key in keys) {
          var adjacent = ends.get(key);
          if (adjacent != null) {
            for (other in adjacent) {
              if (!found.contains(other))
                queue.push(other);
            }
          }
        }
      }
    }
    return found;
  }

  private static function root(parent:Map<String, String>, id:String):String {
    var current = id;
    while (true) {
      var up = parent.get(current);
      if (up == null || up == current)
        break;
      current = up;
    }
    return current;
  }

  private function isFree(pointId:String):Bool
    return solved.freePoints.contains(pointId);

  /** Whether the segment (ax, ay)-(bx, by) meets the box: an end inside, or a crossing of one of its sides. */
  private static function segmentMeetsBox(ax:Float, ay:Float, bx:Float, by:Float, left:Float, bottom:Float, right:Float,
      top:Float):Bool {
    if ((ax >= left && ax <= right && ay >= bottom && ay <= top)
      || (bx >= left && bx <= right && by >= bottom && by <= top)) {
      return true;
    }
    return crosses(ax, ay, bx, by, left, bottom, right, bottom) || crosses(ax, ay, bx, by, right, bottom, right, top)
      || crosses(ax, ay, bx, by, right, top, left, top) || crosses(ax, ay, bx, by, left, top, left, bottom);
  }

  private static function crosses(ax:Float, ay:Float, bx:Float, by:Float, cx:Float, cy:Float, dx:Float, dy:Float):Bool {
    var denominator = (bx - ax) * (dy - cy) - (by - ay) * (dx - cx);
    if (Math.abs(denominator) < 1e-18)
      return false;
    var t = ((cx - ax) * (dy - cy) - (cy - ay) * (dx - cx)) / denominator;
    var u = ((cx - ax) * (by - ay) - (cy - ay) * (bx - ax)) / denominator;
    return t >= 0 && t <= 1 && u >= 0 && u <= 1;
  }
}
