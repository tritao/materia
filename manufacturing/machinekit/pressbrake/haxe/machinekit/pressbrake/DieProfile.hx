package machinekit.pressbrake;

import cadkit.sheetmetal.Segment;
import cadkit.sheetmetal.WallOutline;
import spatialkit.Vec2;

/** Single-V die section with exact circular shoulders, top at z=0 and mounting face at -height. */
class DieProfile {
  public final id:String;
  public final groove:DieGroove;
  public final width:Float;
  public final height:Float;

  public function new(id:String, groove:DieGroove, width:Float, height:Float) {
    if (id == null || id == "" || groove == null) throw "Die profile needs an identity and a groove";
    if (!Math.isFinite(width)
      || !(width > groove.vWidth)) {
      throw 'Die profile "$id" needs material outside its shoulders';
    }
    if (!Math.isFinite(height)
      || !(height > groove.depth())) {
      throw 'Die profile "$id" groove reaches its mounting face';
    }
    this.id = id;
    this.groove = groove;
    this.width = width;
    this.height = height;
  }

  /** Conservative contact cover with exact straight flanks and an explicit radial error bound. */
  public function collisionSection(maximumError:Float):ToolProfilePolygon {
    if (!Math.isFinite(maximumError)
      || !(maximumError > 0)) {
      throw 'Die profile "$id" needs a positive collision section error';
    }
    var points = sectionPoints();
    var result:Array<ToolProfilePoint> = [];
    for (i in 0...points.length) {
      result.push(points[i]);
      if (groove.shoulderRadius > 0 && (i == 3 || i == 6)) {
        var arc = contactArc(i);
        for (point in arc.tangentVertices(maximumError)) result.push(point);
      }
    }
    return new ToolProfilePolygon(result);
  }
  /** Exact straight flanks and circular shoulders, using the same authored section datums. */
  public function contactSection():WallOutline {
    var points = sectionPoints(), edges:Array<Segment> = [];
    for (i in 0...points.length) {
      var next = points[(i + 1) % points.length];
      edges.push((groove.shoulderRadius > 0
        && (i == 3 || i == 6)) ? contactArc(i).segment() : Segment.line(new Vec2(points[i].y, points[i].z),
        new Vec2(next.y, next.z)));
    }
    return new WallOutline(edges);
  }
  function contactArc(index:Int):ToolProfileArc return index == 3
    ? new ToolProfileArc(new ToolProfilePoint(groove.vWidth / 2, -groove.shoulderRadius),
    groove.shoulderRadius,
    Math.PI / 2,
    (Math.PI - groove.includedAngle) / 2)
    : new ToolProfileArc(new ToolProfilePoint(-groove.vWidth / 2, -groove.shoulderRadius),
    groove.shoulderRadius,
    groove.includedAngle / 2,
    (Math.PI - groove.includedAngle) / 2);

  function sectionPoints():Array<ToolProfilePoint> {
    var result = [
      new ToolProfilePoint(-width / 2, -height),
      new ToolProfilePoint(width / 2, -height),
      new ToolProfilePoint(width / 2, 0),
      new ToolProfilePoint(groove.vWidth / 2, 0)
    ];
    if (groove.shoulderRadius > 0) result.push(new ToolProfilePoint(groove.tangentY(), groove.tangentZ()));
    result.push(new ToolProfilePoint(0, -groove.depth()));
    if (groove.shoulderRadius > 0) result.push(new ToolProfilePoint(-groove.tangentY(), groove.tangentZ()));
    result.push(new ToolProfilePoint(-groove.vWidth / 2, 0));
    result.push(new ToolProfilePoint(-width / 2, 0));
    return result;
  }
}
