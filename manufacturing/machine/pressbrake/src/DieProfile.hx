package materia.machine.pressbrake;

import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Single-V die section with exact circular shoulders, top at z=0 and mounting face at -height. */
class DieProfile {

  public function new(public final id:String, public final groove:DieGroove, public final width:Float,
      public final height:Float) {
    if (id == null || id == "" || groove == null) throw "Die profile needs an identity and a groove";
    if (!Math.isFinite(width)
      || !(width > groove.vWidth)) {
      throw 'Die profile "$id" needs material outside its shoulders';
    }
    if (!Math.isFinite(height)
      || !(height > groove.depth())) {
      throw 'Die profile "$id" groove reaches its mounting face';
    }
  }

  /** Conservative contact cover with exact straight flanks and an explicit radial error bound. */
  public function collisionSection(maximumError:Float):ToolProfilePolygon {
    if (!Math.isFinite(maximumError)
      || !(maximumError > 0)) {
      throw 'Die profile "$id" needs a positive collision section error';
    }
    final points = sectionPoints();
    final result:Array<ToolProfilePoint> = [];
    for (i in 0...points.length) {
      result.push(points[i]);
      if (groove.shoulderRadius > 0 && (i == 3 || i == 6)) {
        final arc = contactArc(i);
        for (point in arc.tangentVertices(maximumError)) result.push(point);
      }
    }
    return ToolProfilePolygon(result);
  }
  /** Exact straight flanks and circular shoulders, using the same authored section datums. */
  public function contactSection():WallOutline {
    final points = sectionPoints();
    final edges:Array<Segment> = [];
    for (i in 0...points.length) {
      final next = points[(i + 1) % points.length];
      edges.push((groove.shoulderRadius > 0
        && (i == 3 || i == 6)) ? contactArc(i).segment() : Segment.line(Vec2(points[i].y, points[i].z),
        Vec2(next.y, next.z)));
    }
    return WallOutline(edges);
  }
  function contactArc(index:Int):ToolProfileArc return index == 3
    ? ToolProfileArc(ToolProfilePoint(groove.vWidth / 2, -groove.shoulderRadius),
    groove.shoulderRadius,
    Math.PI / 2,
    (Math.PI - groove.includedAngle) / 2)
    : ToolProfileArc(ToolProfilePoint(-groove.vWidth / 2, -groove.shoulderRadius),
    groove.shoulderRadius,
    groove.includedAngle / 2,
    (Math.PI - groove.includedAngle) / 2);

  function sectionPoints():Array<ToolProfilePoint> {
    final result = [
      ToolProfilePoint(-width / 2, -height),
      ToolProfilePoint(width / 2, -height),
      ToolProfilePoint(width / 2, 0),
      ToolProfilePoint(groove.vWidth / 2, 0)
    ];
    if (groove.shoulderRadius > 0) result.push(ToolProfilePoint(groove.tangentY(), groove.tangentZ()));
    result.push(ToolProfilePoint(0, -groove.depth()));
    if (groove.shoulderRadius > 0) result.push(ToolProfilePoint(-groove.tangentY(), groove.tangentZ()));
    result.push(ToolProfilePoint(-groove.vWidth / 2, 0));
    result.push(ToolProfilePoint(-width / 2, 0));
    return result;
  }
}
