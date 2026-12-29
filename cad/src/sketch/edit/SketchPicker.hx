package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SolvedSketch;

/**
  Finding sketch items under the pointer, in sketch coordinates and in
  pixels: `pixel` is how many sketch units one screen pixel covers, so the tolerance is the same on screen
  at any zoom. Points win over curves; among nearly equal points the one the solver says is still free wins
  (it is the one you can move). The curves are answered by the native geometry of the solved sketch.
 */
class SketchPicker {
  /** How close, in pixels, the pointer must be to pick. */
  public static inline final TOLERANCE_PIXELS:Float = 8.0;

  public function new(private final sketch:ConstrainedSketch, private final solved:SolvedSketch,
      private final geometry:SketchGeometry) {}

  public function pick(x:Float, y:Float, pixel:Float, tolerancePixels:Float = TOLERANCE_PIXELS):Null<SketchPick> {
    final reach = tolerancePixels * pixel;
    var best:Null<SketchPick> = null;
    for (point in sketch.viewPoints()) {
      final at = solved.viewPoint(point.id);
      final distance = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
      if (distance > reach)
        continue;
      // A free point beats a fixed one within a pixel of the same distance.
      final better = best == null || distance < best.distance - pixel
        || (distance < best.distance + pixel && isFree(point.id) && !isFree(best.id));
      if (better)
        best = SketchPick("point", point.id, at[0], at[1], distance);
    }
    if (best != null)
      return best;
    final near = geometry.nearest(x, y, reach);
    return near == null ? null : SketchPick("entity", near.entity, near.x, near.y, near.distance);
  }

  /**
    The points inside the box and the entities it selects: those entirely inside, or with `crossing` those the box
    touches. The box is given by any two opposite corners.
   */
  public function box(x0:Float, y0:Float, x1:Float, y1:Float, crossing:Bool, pixel:Float):SketchPickBox {
    final left = Math.min(x0, x1);
    final right = Math.max(x0, x1);
    final bottom = Math.min(y0, y1);
    final top = Math.max(y0, y1);
    final result = SketchPickBox();
    for (point in sketch.viewPoints()) {
      final at = solved.viewPoint(point.id);
      if (at[0] >= left && at[0] <= right && at[1] >= bottom && at[1] <= top)
        result.points.push(point.id);
    }
    final lines = geometry.polylines(Math.max(pixel * 0.25, 1e-9));
    final bounds:Box2 = {left: left, bottom: bottom, right: right, top: top};
    for (index in 0...geometry.entityIds.length) {
      final line = lines[index];
      var inside = 0;
      final count = (line.length / 2).toInt();
      var touches = false;
      for (k in 0...count) {
        final px = line[2 * k];
        final py = line[2 * k + 1];
        if (px >= left && px <= right && py >= bottom && py <= top)
          inside++;
        if (k > 0 && !touches && segmentMeetsBox({ax: line[2 * k - 2], ay: line[2 * k - 1], bx: px, by: py}, bounds))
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
    final parent = Map<String, String>();
    for (constraint in sketch.constraints()) {
      if (constraint.kind == "coincident" && !constraint.inactive && constraint.second != null)
        parent.set(root(parent, constraint.first), root(parent, constraint.second));
    }
    final ends = Map<String, Array<String>>();
    final endsOf = Map<String, Array<String>>();
    for (entity in sketch.entities()) {
      final points = if (entity.kind == "line") [entity.first,
        entity.second ?? throw "line missing end point"] else if (entity.kind
        == "arc") [
          entity.second ?? throw "arc missing start point",
          entity.third ?? throw "arc missing end point"
        ] else if (entity.kind == "ellipseArc") [
          entity.third ?? throw "ellipse arc missing start point",
          entity.fourth ?? throw "ellipse arc missing end point"
        ] else if (entity.kind == "spline") [
          entity.first,
          entity.second ?? throw "spline missing end point"
        ] else [];
      endsOf.set(entity.id, [for (point in points) root(parent, point)]);
      for (point in points) {
        final key = root(parent, point);
        var list = ends.get(key);
        if (list == null) {
          list = [];
          ends.set(key, list);
        }
        list.push(entity.id);
      }
    }
    final found:Array<String> = [];
    final queue = [entityId];
    while (queue.length > 0) {
      final id = queue.shift();
      if (id == null || found.contains(id))
        continue;
      found.push(id);
      final keys = endsOf.get(id);
      if (keys != null) {
        for (key in keys) {
          final adjacent = ends.get(key);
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
      final up = parent.get(current);
      if (up == null || up == current)
        break;
      current = up;
    }
    return current;
  }

  private function isFree(pointId:String):Bool
    return solved.freePoints.contains(pointId);

  /** Whether the segment `seg` meets `box`: an end inside, or a crossing of one of its sides. */
  private static function segmentMeetsBox(seg:Segment2, box:Box2):Bool {
    if ((seg.ax >= box.left && seg.ax <= box.right && seg.ay >= box.bottom && seg.ay <= box.top)
      || (seg.bx >= box.left && seg.bx <= box.right && seg.by >= box.bottom && seg.by <= box.top)) {
      return true;
    }
    return crosses(seg, {ax: box.left, ay: box.bottom, bx: box.right, by: box.bottom})
      || crosses(seg, {ax: box.right, ay: box.bottom, bx: box.right, by: box.top})
      || crosses(seg, {ax: box.right, ay: box.top, bx: box.left, by: box.top})
      || crosses(seg, {ax: box.left, ay: box.top, bx: box.left, by: box.bottom});
  }

  private static function crosses(first:Segment2, second:Segment2):Bool {
    final denominator = (first.bx - first.ax) * (second.by - second.ay)
      - (first.by - first.ay) * (second.bx - second.ax);
    if (Math.abs(denominator) < 1e-18)
      return false;
    final t = ((second.ax - first.ax) * (second.by - second.ay)
      - (second.ay - first.ay) * (second.bx - second.ax)) / denominator;
    final u = ((second.ax - first.ax) * (first.by - first.ay)
      - (second.ay - first.ay) * (first.bx - first.ax)) / denominator;
    return t >= 0 && t <= 1 && u >= 0 && u <= 1;
  }
}

private typedef Segment2 = {
  ax:Float,
  ay:Float,
  bx:Float,
  by:Float
}

private typedef Box2 = {
  left:Float,
  bottom:Float,
  right:Float,
  top:Float
}
