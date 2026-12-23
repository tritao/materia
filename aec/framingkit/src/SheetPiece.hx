package framingkit;

struct SectionPoint {
  public final y:Float;
  public final z:Float;
}

/** Sharp-corner design section in the cassette Y/Z plane, relative to the connection datum. */
class SheetPiece {
  public final points:Array<SectionPoint>;
  public final width:Float;
  public final height:Float;
  public final centerY:Float;
  public final centerZ:Float;
  public final area:Float;
  public final bevel:Float;
  public final blank:Float;
  public final fold:Float;

  public function new(points:Array<SectionPoint>, bevel:Float, blank:Float, fold:Float = 0, gauge:Float = 0) {
    this.points = points;
    this.bevel = bevel;
    this.fold = fold;
    var left = points[0].y, right = left, bottom = points[0].z, top = bottom, sum = 0.0;
    for (i in 0...points.length) {
      final a = points[i], b = points[(i + 1) % points.length];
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
