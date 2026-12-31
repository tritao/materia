package materia.facility;

import materia.spatial.Pose2;

/** Immutable counter-clockwise polygon on the floor, as positions in its owner's frame. */
class FloorPolygon {
  final points:Array<Pose2>;

  public function new(points:Array<Pose2>) {
    if (points == null || points.length < 3) throw "A floor polygon requires at least three points";
    this.points = [];
    var twiceArea = 0.0;
    for (index in 0...points.length) {
      final point = points[index];
      final next = points[(index + 1) % points.length];
      if (point == null || next == null) throw "Floor polygon points cannot be null";
      this.points.push(Pose2(point.x, point.y));
      twiceArea += point.x * next.y - next.x * point.y;
    }
    if (!Math.isFinite(twiceArea)
      || twiceArea <= 1e-9) {
      throw "Floor polygon must have positive counter-clockwise area";
    }
  }

  public function vertices():Array<Pose2> return [for (point in points) Pose2(point.x, point.y)];

  public static function rectangle(length:Float, width:Float):FloorPolygon {
    if (!Math.isFinite(length) || !Math.isFinite(width)
      || length <= 0.0 || width <= 0.0) {
      throw "Floor rectangle dimensions must be finite and positive";
    }
    final halfLength = length * 0.5;
    final halfWidth = width * 0.5;
    return FloorPolygon([
      Pose2(-halfLength, -halfWidth),
      Pose2(halfLength, -halfWidth),
      Pose2(halfLength, halfWidth),
      Pose2(-halfLength, halfWidth)
    ]);
  }
}
