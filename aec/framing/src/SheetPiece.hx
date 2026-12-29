package materia.framing;

struct SectionPoint {
  public final y:Float;
  public final z:Float;
}

/** Sharp-corner design section in the cassette Y/Z plane, relative to the connection datum. */
class SheetPiece {
  public final width:Float;
  public final height:Float;
  public final centerY:Float;
  public final centerZ:Float;
  public final area:Float;
  public final blank:Float;

  public function new(public final points:Array<SectionPoint>, public final bevel:Float, blank:Float,
      public final fold:Float = 0, gauge:Float = 0) {
    var left = points[0].y;
    var right = left;
    var bottom = points[0].z;
    var top = bottom;
    var sum = 0.0;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      left = Math.min(left, a.y);
      right = Math.max(right, a.y);
      bottom = Math.min(bottom, a.z);
      top = Math.max(top, a.z);
      sum += a.y * b.z - a.z * b.y;
    }
    width = right - left;
    height = top - bottom;
    centerY = (left + right) / 2;
    centerZ = (bottom + top) / 2;
    area = Math.abs(sum) / 2;
    // Sharp folds conserve cross-sectional area. Bevelled stock uses its uncut width.
    this.blank = gauge > 0 ? area / gauge : blank;
  }
}
