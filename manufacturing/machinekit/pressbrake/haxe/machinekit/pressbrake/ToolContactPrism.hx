package machinekit.pressbrake;

import cadkit.sheetmetal.Segment;
import cadkit.sheetmetal.WallOutline;
import spatialkit.Vec2;

/** Exact line/arc section extruded along a finite bed interval, for contact refinement. */
class ToolContactPrism {
  public final section:WallOutline;
  public final start:Float;
  public final end:Float;
  public function new(section:WallOutline, start:Float, end:Float) {
    if (section == null || !Math.isFinite(start)
      || !Math.isFinite(end) || end <= start) {
      throw "Contact prism needs a section and a finite positive bed interval";
    }
    this.section = section;
    this.start = start;
    this.end = end;
  }

  /** Press-frame bounds [lowX, lowY, lowZ, highX, highY, highZ]: the bed interval, and the section's Y/Z extent. */
  public function bounds():Array<Float> {
    var cached = extent;
    if (cached != null) return cached;
    var b = [
      start,
      Math.POSITIVE_INFINITY,
      Math.POSITIVE_INFINITY,
      end,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    for (loop in section.loops()) {
      for (edge in loop) {
        for (point in edge.extrema()) {
          b[1] = Math.min(b[1], point.x);
          b[2] = Math.min(b[2], point.y);
          b[4] = Math.max(b[4], point.x);
          b[5] = Math.max(b[5], point.y);
        }
      }
    }
    extent = b;
    return b;
  }

  var extent:Null<Array<Float>> = null;
  public function placed(x:Float, y:Float, z:Float):ToolContactPrism {
    var loops:Array<Array<Segment>> = [];
    for (loop in section.loops()) {
      var edges:Array<Segment> = [];
      for (edge in loop) {
        edges.push(edge.isLine() ? Segment.line(new Vec2(edge.start.x + y, edge.start.y + z),
          new Vec2(edge.end.x + y, edge.end.y + z))
          : Segment.arc(new Vec2(edge.arcCenter().x + y, edge.arcCenter().y + z),
          edge.radius,
          edge.startAngle,
          edge.sweep));
      }
      loops.push(edges);
    }
    return new ToolContactPrism(new WallOutline(loops[0], loops.slice(1)), start + x, end + x);
  }
}
