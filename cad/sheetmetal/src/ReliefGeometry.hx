package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;
import materia.spatial.Vec2;

/** Relief slot geometry and end gaps for `ReliefGeometry.cut`. */
typedef ReliefCutSpec = {
  type:ReliefType,
  width:Float,
  depth:Float,
  ?gap1:Float,
  ?gap2:Float
}

/** Exact slots into the parent material at either end of a flange attachment. */
class ReliefGeometry {
  public static function cut(outline:WallOutline,
      boundary:Segment,
      relief:ReliefCutSpec,
      owner:String):WallOutline {
    final type = relief.type;
    final width = relief.width;
    final depth = relief.depth;
    final gap1 = relief.gap1 ?? 0.0;
    final gap2 = relief.gap2 ?? 0.0;
    if (type == None) return outline;
    validate(boundary, gap1, gap2, type, width, depth);
    var result = outline;
    for (end in 0...2) {
      final distance = end == 0 ? gap1 : boundary.length() - gap2 - width;
      final origin = boundary.point(distance / boundary.length());
      final dx = (boundary.end.x - boundary.start.x) / boundary.length();
      final dy = (boundary.end.y - boundary.start.y) / boundary.length();
      final tool = slot(type, width, depth, origin, dx, dy);
      result = OutlineBoolean.subtract(result,
        tool,
        owner + ":relief:" + end,
        BoundaryOrigin.Relief(owner + ":relief:" + end));
    }
    return result;
  }
  public static function validate(boundary:Segment,
      gap1:Float, gap2:Float, type:ReliefType, width:Float, depth:Float):Void {
    if (type == None) return;
    if (!Math.isFinite(width) || !Math.isFinite(depth) || width <= 0
      || depth <= 0) {
      throw SheetDiagnosis("sheet.invalid-relief",
        "Relief width and depth must be finite and positive");
    }
    if (type == Obround && depth < width / 2) {
      throw SheetDiagnosis("sheet.invalid-relief",
        "An obround relief must contain its semicircular cap");
    }
    if (!boundary.isLine() || !Math.isFinite(gap1) || !Math.isFinite(gap2)
      || gap1 < 0 || gap2 < 0
      || gap1 + gap2 + 2 * width >= boundary.length() - 1e-9) {
      throw SheetDiagnosis("sheet.invalid-relief",
        "Reliefs and end gaps must leave a straight bend attachment");
    }
  }
  static function slot(type:ReliefType, width:Float, depth:Float, origin:Vec2, dx:Float, dy:Float):WallOutline {
    final reach = Math.max(width, depth) + 1;
    var local:Array<Segment>;
    if (type == Rectangular) {
      local = WallOutline.polygon([
        Vec2(0, -reach),
        Vec2(width, -reach),
        Vec2(width, depth),
        Vec2(0, depth)
      ]).loops()[0];
    }
    else {
      final radius = width / 2;
      local = [
        Segment.line(Vec2(0, -reach), Vec2(width, -reach)),
        Segment.line(Vec2(width, -reach), Vec2(width, depth - radius)),
        Segment.arc(Vec2(radius, depth - radius), radius, 0, Math.PI),
        Segment.line(Vec2(0, depth - radius), Vec2(0, -reach))
      ];
    }
    final transformed:Array<Segment> = [];
    for (segment in local) {
      if (segment.isLine()) {
        transformed.push(Segment.line(point(segment.start, origin, dx, dy),
          point(segment.end, origin, dx, dy)));
      }
      else {
        transformed.push(Segment.arc(point(segment.arcCenter(), origin, dx, dy),
          segment.radius,
          segment.startAngle + Math.atan2(dy, dx),
          segment.sweep));
      }
    }
    return WallOutline(transformed);
  }
  static function point(local:Vec2, origin:Vec2, dx:Float, dy:Float):Vec2 {
    return Vec2(origin.x + dx * local.x - dy * local.y, origin.y + dy * local.x + dx * local.y);
  }
}
