import motionkit.path.ArcSegment;
import motionkit.path.CornerBlender.BlendedGeometry;
import motionkit.path.CornerBlender;
import motionkit.path.GeometricPath;
import motionkit.path.LineSegment;
import motionkit.path.PathPoint;
import motionkit.path.PathPrimitive;
import motionkit.path.PoseGeometry;
import motionkit.path.PosePath;

/** Canonical excitation geometry shared by offline FE export and runner tests.
 * Translation changes the fixture origin only; authored dimensions, feeds and
 * production corner blending remain identical.
 */
class RouterContourFixture {
  public static inline final TOLERANCE:Float = 1e-5;

  public static function panel(xOffset:Float = 0,
      yOffset:Float = 0,
      xSign:Float = 1,
      ySign:Float = 1,
      zOffset:Float = 0):GeometricPath {
    if (!Math.isFinite(xOffset) || !Math.isFinite(yOffset) || !Math.isFinite(zOffset)
      || (xSign != 1 && xSign != -1) || (ySign != 1 && ySign != -1)) throw "Invalid router panel placement";
    function point(x:Float, y:Float):PathPoint return new PathPoint(xSign * x + xOffset, ySign * y + yOffset, zOffset);
    function arc(x:Float, y:Float, angle:Float):ArcSegment return new ArcSegment(point(x, y),
      0.01,
      Math.atan2(ySign * Math.sin(angle), xSign * Math.cos(angle)),
      xSign * ySign * Math.PI / 2);
    return new GeometricPath([
      new LineSegment(point(0.01, 0), point(0.29, 0)),
      arc(0.29, 0.01, -Math.PI / 2),
      new LineSegment(point(0.3, 0.01), point(0.3, 0.17)),
      arc(0.29, 0.17, 0),
      new LineSegment(point(0.29, 0.18), point(0.19, 0.18)),
      arc(0.19, 0.17, Math.PI / 2),
      new LineSegment(point(0.18, 0.17), point(0.18, 0.10)),
      new LineSegment(point(0.18, 0.10), point(0, 0.10)),
      new LineSegment(point(0, 0.10), point(0, 0.01)),
      arc(0.01, 0.01, Math.PI)
    ]);
  }

  public static function build(entry:String,
      xOffset:Float = 0,
      yOffset:Float = 0,
      xSign:Float = 1,
      ySign:Float = 1,
      zOffset:Float = 0):{
        authored:GeometricPath,
        motion:GeometricPath,
        blended:BlendedGeometry,
        path:PosePath,
        arcs:Int,
        blends:Int
      } {
    if ((entry != "none" && entry != "rapid-x")
      || !Math.isFinite(xOffset) || !Math.isFinite(yOffset) || !Math.isFinite(zOffset) || (xSign != 1
      && xSign != -1) || (ySign != 1 && ySign != -1)) throw "Invalid router contour fixture entry or translation";
    var authored = panel(xOffset, yOffset, xSign, ySign, zOffset), pieces:Array<PathPrimitive> = [];
    if (entry == "rapid-x") pieces.push(new LineSegment(new PathPoint(-0.29 * xSign + xOffset, yOffset, zOffset),
      new PathPoint(0.01 * xSign + xOffset, yOffset, zOffset)));
    for (piece in authored.primitives) pieces.push(piece);
    var motion = new GeometricPath(pieces);
    var blended = CornerBlender.blend(motion, TOLERANCE * CornerBlender.GEOMETRY_SHARE, Math.PI * 0.99);
    var arcs = 0, blends = 0;
    for (piece in blended.path.primitives) switch piece.kind() {
      case Arc:
        arcs++;
      case Blend:
        blends++;
      default:
    }
    if (arcs == 0 || blends == 0) throw "Curved fixture must retain arcs and accepted J2 blends";
    var path = new PosePath("work",
      [for (i in 0...blended.path.primitives.length) new PoseGeometry(blended.path.primitives[i],
      entry == "rapid-x" && blended.sourcePrimitiveIndices[i] == 0 ? 40 / 60 : 20 / 60,
      1e-6,
      1e-6)]).withAuthoredGeometry(motion,
      TOLERANCE,
      TOLERANCE * CornerBlender.GEOMETRY_SHARE);
    path.withRestBoundaries([for (i in 1...blended.path.primitives.length)
      if (!GeometricPath.joinsC2(blended.path.primitives[i - 1],
      blended.path.primitives[i])) i]);
    return {authored: authored, motion: motion, blended: blended, path: path, arcs: arcs, blends: blends};
  }

  /** Authored XY geometry for the existing modal-history CSV consumer. */
  public static function describe(path:GeometricPath):Array<Dynamic> {
    return [for (piece in path.primitives) switch piece.kind() {
      case Line:
        var a = piece.pointAt(0), b = piece.pointAt(piece.length());
        {
          kind: "line", start: [a.x, a.y], end: [b.x, b.y]
        };
      case Arc:
        var arc:ArcSegment = cast piece;
        {
          kind: "arc",
          center: [arc.center.x, arc.center.y], radius: arc.radius, startAngle: arc.startAngle,
          sweepAngle: arc.sweepAngle
        };
      default:
        throw "Router authored export requires lines and XY arcs";
    }];
  }
}
