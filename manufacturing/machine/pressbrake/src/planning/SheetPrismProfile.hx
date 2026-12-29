package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** Wall material decomposed into convex extrusions. Holes remain empty; arcs have an explicit chord error. */
class SheetPrismProfile {
  final solids:Array<ConvexPrism>;
  function new(public final id:String, public final area:Float, public final curveError:Float,
      solids:Array<ConvexPrism>) {
    this.solids = solids.copy();
  }
  public function pieces():ReadonlyArray<ConvexPrism> return solids;

  /** Vertical material slabs preserve all loops without bridging a hole or taking a filled hull. */
  public static function of(id:String,
      outline:WallOutline, thickness:Float, maximumCurveError:Float = 0.01):SheetPrismProfile {
    if (id == null || id == "" || !Math.isFinite(thickness)
      || thickness <= 0 || !Math.isFinite(maximumCurveError)
      || maximumCurveError <= 0) {
      throw SheetDiagnosis("press.profile-input",
        "Wall prisms need an identity, positive thickness and curve error");
    }
    final edges:Array<Segment> = [];
    final events:Array<Float> = [];
    var error = 0.0;
    for (loop in outline.loops()) {
      for (curve in loop) {
        if (curve.isLine()) {
          edges.push(curve);
        }
        else {
          final ratio = Math.min(1, maximumCurveError / curve.radius);
          final maximumAngle = 4 * Math.asin(Math.sqrt(ratio / 2));
          final estimate = Math.abs(curve.sweep) / maximumAngle;
          if (!Math.isFinite(estimate) || estimate > 1000000) {
            throw SheetDiagnosis("press.profile-resolution",
              "Requested arc error exceeds the one-million-chord profile budget",
              [id]);
          }
          var count = Math.ceil(estimate);
          if (count < 4 && Math.abs(curve.sweep) > Math.PI) count = 4;
          if (count < 1) count = 1;
          final halfSagittaAngle = Math.abs(curve.sweep) / (4 * count);
          error = Math.max(error, 2 * curve.radius * Math.sin(halfSagittaAngle) * Math.sin(halfSagittaAngle));
          for (i in 0...count) edges.push(Segment.line(curve.point(i / count), curve.point((i + 1) / count)));
        }
      }
    }
    for (edge in edges) {
      events.push(edge.start.x);
      events.push(edge.end.x);
    }
    events.sort(compare);
    final unique:Array<Float> = [];
    for (x in events) {
      if (unique.length == 0 || x - unique[unique.length - 1] > 1e-10) unique.push(x);
    }
    final pieces:Array<ConvexPrism> = [];
    var area = 0.0;
    for (i in 0...(unique.length - 1)) {
      final left = unique[i];
      final right = unique[i + 1];
      final middle = (left + right) / 2;
      final active:Array<Segment> = [];
      for (edge in edges) {
        if (middle > Math.min(edge.start.x,
          edge.end.x) && middle < Math.max(edge.start.x, edge.end.x)) {
          active.push(edge);
        }
      }
      active.sort(function(a:Segment, b:Segment):Int {
        return compare(yAt(a, middle), yAt(b, middle));
      });
      if (active.length % 2 != 0) {
        throw SheetDiagnosis("press.profile-decomposition",
          "Wall boundary has an odd number of slab crossings",
          [id]);
      }
      var cursor = 0;
      while (cursor < active.length) {
        final lower = active[cursor++];
        final upper = active[cursor++];
        final polygon = clean([
          Vec2(left, yAt(lower, left)),
          Vec2(right, yAt(lower, right)),
          Vec2(right, yAt(upper, right)),
          Vec2(left, yAt(upper, left))
        ]);
        if (polygon.length < 3) {
          throw SheetDiagnosis("press.profile-decomposition",
            "Material slab collapsed below the geometric resolution",
            [id]);
        }
        var twiceArea = 0.0;
        for (j in 0...polygon.length) {
          final next = polygon[(j + 1) % polygon.length];
          twiceArea += polygon[j].x * next.y - next.x * polygon[j].y;
        }
        area += Math.abs(twiceArea) / 2;
        pieces.push(ConvexPrism(id + ":piece:" + pieces.length,
          [for (point in polygon) Vector(point.x, point.y, 0)],
          Vector(0, 0, -thickness)));
      }
    }
    if (pieces.length == 0) {
      throw SheetDiagnosis("press.profile-decomposition",
        "Wall has no decomposable material",
        [id]);
    }
    return SheetPrismProfile(id, area, error, pieces);
  }
  static function compare(a:Float, b:Float):Int return if (a < b) -1 else if (a > b) 1 else 0;
  static function yAt(edge:Segment,
      x:Float):Float return edge.start.y + (x - edge.start.x) * (edge.end.y - edge.start.y)
    / (edge.end.x - edge.start.x);
  static function clean(points:Array<Vec2>):Array<Vec2> {
    final result:Array<Vec2> = [];
    for (point in points) {
      if (result.length == 0
        || result[result.length - 1].distanceTo(point) > 1e-10) {
        result.push(point);
      }
    }
    if (result.length > 1 && result[0].distanceTo(result[result.length - 1]) <= 1e-10) {
      result.pop();
    }
    return result;
  }
}
