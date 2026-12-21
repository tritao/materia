package camkit;

import materia.sheet.SheetCutPlan;
import materia.sheet.SheetPartPlacement;
import spatialkit.LengthUnit;
import spatialkit.Vec3;

/** Rectangular MachineKit sheet blanks as CNC profile inputs. */
class CamSheetProfiles {
  /** SR10 exact part boundaries are mm; CAM placement and cutting coordinates are metres. */
  public static function fromDxf(part:cadkit.drawing.DxfContours.DxfPart,
      surfaceZMetres:Float = 0.0,
      chordToleranceMetres:Float = 0.00005):{
        outer:CamContour,
        holes:Array<CamContour>
      } {
    if (part == null || !Math.isFinite(surfaceZMetres) || !Math.isFinite(chordToleranceMetres)
      || chordToleranceMetres <= 0) throw "DXF CAM needs a part, finite surface and positive chord tolerance";
    function contour(loop:Array<cadkit.sheetmetal.Segment>):CamContour {
      var boundary:Array<cadkit.sheetmetal.Segment> = [], points:Array<Vec3> = [];
      for (s in loop) {
        var count = s.isLine() ? 1 : Std.int(Math.max(1, Math.ceil(Math.abs(s.sweep) / Math.PI)));
        for (i in 0...count) {
          var segment = s.isLine()
            ? cadkit.sheetmetal.Segment.line(new cadkit.sheetmetal.Point2(LengthUnit.mmToMetres(s.start.x),
            LengthUnit.mmToMetres(s.start.y)),
            new cadkit.sheetmetal.Point2(LengthUnit.mmToMetres(s.end.x),
            LengthUnit.mmToMetres(s.end.y))) : cadkit.sheetmetal.Segment
            .arc(new cadkit.sheetmetal.Point2(LengthUnit.mmToMetres(s.arcCenter().x),
            LengthUnit.mmToMetres(s.arcCenter().y)),
            LengthUnit.mmToMetres(s.radius),
            s.startAngle + s.sweep * i / count,
            s.sweep / count);
          boundary.push(segment);
          var steps = 1;
          if (!segment.isLine()) {
            var angle = 2 * Math.acos(Math.max(-1, Math.min(1, 1 - chordToleranceMetres / segment.radius)));
            steps = Std.int(Math.max(2, Math.ceil(Math.abs(segment.sweep) / angle)));
          }
          if (steps > 1000000 || points.length + steps > 1000000) throw "DXF CAM contour exceeds sampling limit";
          for (j in 0...steps) {
            var p = segment.point(j / steps);
            points.push(new Vec3(p.x, p.y, surfaceZMetres));
          }
        }
      }
      var result = new CamContour(points, true);
      result.exactBoundary = boundary;
      result.chordTolerance = chordToleranceMetres;
      return result;
    }
    return {outer: contour(part.outer.segments), holes: [for (hole in part.holes) contour(hole.segments)]};
  }

  /** Free-form layout polygons are already placed in global plan mm; retain holes for inside-first CAM. */
  public static function freePart(plan:SheetCutPlan, placementId:String, surfaceZMetres:Float = 0.0):{
    outer:CamContour,
    holes:Array<CamContour>
  } {
    if (plan == null || plan.schemaVersion != 2
      || plan.freePlacements == null || plan.lengthUnit != "mm") throw "Expected a free-form mm layout";
    for (p in plan.freePlacements) if (p.id == placementId) {
      var contours:Array<CamContour> = [];
      for (loop in p.loops) {
        var points = [for (v in loop) new Vec3(LengthUnit.mmToMetres(v.x),
          LengthUnit.mmToMetres(v.y), surfaceZMetres)],
          contour = new CamContour(points);
        contour.exactBoundary = [for (i in 0...loop.length)
          cadkit.sheetmetal.Segment.line(new cadkit.sheetmetal.Point2(points[i].x, points[i].y),
          new cadkit.sheetmetal.Point2(points[(i + 1) % points.length].x, points[(i + 1) % points.length].y))];
        contours.push(contour);
      }
      return {outer: contours[0], holes: [for (i in 1...contours.length) contours[i]]};
    }
    throw 'Unknown free-form placement "$placementId"';
  }

  public static function fromPlan(plan:SheetCutPlan, placementId:String, ?surfaceZMetres:Float = 0.0):CamContour {
    if (plan == null) throw "CAM needs a sheet cut plan";
    if (plan.schemaVersion == 2) return freePart(plan, placementId, surfaceZMetres).outer;
    for (item in plan.placements) if (item.id == placementId) return placement(item, plan.lengthUnit, surfaceZMetres);
    throw 'Unknown CAM sheet placement "$placementId"';
  }

  public static function placement(value:SheetPartPlacement, unit:String, ?surfaceZMetres:Float = 0.0):CamContour {
    if (value == null || value.width <= 0.0 || value.height <= 0.0
      || !Math.isFinite(surfaceZMetres)) throw "CAM sheet placement needs positive dimensions and a finite surface";
    var factor = LengthUnit.tryMillimetresPerUnit(unit);
    if (factor == null) throw 'Unsupported sheet unit "$unit"';
    var scale = LengthUnit.mmToMetres(factor);
    var x = value.x * scale, y = value.y * scale;
    var width = value.width * scale, height = value.height * scale;
    return new CamContour([
      new Vec3(x, y, surfaceZMetres),
      new Vec3(x + width, y, surfaceZMetres),
      new Vec3(x + width, y + height, surfaceZMetres),
      new Vec3(x, y + height, surfaceZMetres)
    ]);
  }
}
