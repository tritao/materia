package materia.cam;

import materia.sheet.SheetCutPlan;
import materia.sheet.SheetPartPlacement;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;

/** Rectangular MachineKit sheet blanks as CNC profile inputs. */
class CamSheetProfiles {
  /** SR10 exact part boundaries are mm; CAM placement and cutting coordinates are metres. */
  public static function fromDxf(part:materia.cad.sheetmetal.DxfContours.DxfPart,
      surfaceZMetres:Float = 0.0,
      chordToleranceMetres:Float = 0.00005):{
        outer:CamContour,
        holes:Array<CamContour>
      } {
    if (part == null || !Math.isFinite(surfaceZMetres) || !Math.isFinite(chordToleranceMetres)
      || chordToleranceMetres <= 0) {
      throw "DXF CAM needs a part, finite surface and positive chord tolerance";
    }
    function contour(loop:Array<materia.drawing.dxf.Segment>):CamContour {
      final boundary:Array<materia.drawing.dxf.Segment> = [];
      final points:Array<Vec3> = [];
      for (s in loop) {
        final count = s.isLine() ? 1 : Math.max(1, Math.ceil(Math.abs(s.sweep) / Math.PI)).toInt();
        for (i in 0...count) {
          final segment = s.isLine()
            ? materia.drawing.dxf.Segment.line(materia.spatial.Vec2(LengthUnit.mmToMetres(s.start.x),
            LengthUnit.mmToMetres(s.start.y)),
            materia.spatial.Vec2(LengthUnit.mmToMetres(s.end.x),
            LengthUnit.mmToMetres(s.end.y))) : materia.drawing.dxf.Segment
            .arc(materia.spatial.Vec2(LengthUnit.mmToMetres(s.arcCenter().x),
            LengthUnit.mmToMetres(s.arcCenter().y)),
            LengthUnit.mmToMetres(s.radius),
            s.startAngle + s.sweep * i / count,
            s.sweep / count);
          boundary.push(segment);
          var steps = 1;
          if (!segment.isLine()) {
            final angle = 2 * Math.acos(Math.max(-1, Math.min(1, 1 - chordToleranceMetres / segment.radius)));
            steps = Math.max(2, Math.ceil(Math.abs(segment.sweep) / angle)).toInt();
          }
          if (steps > 1000000 || points.length + steps > 1000000) throw "DXF CAM contour exceeds sampling limit";
          for (j in 0...steps) {
            final p = segment.point(j / steps);
            points.push(Vec3(p.x, p.y, surfaceZMetres));
          }
        }
      }
      final result = CamContour(points, true);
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
      || plan.freePlacements == null || plan.lengthUnit != "mm") {
      throw "Expected a free-form mm layout";
    }
    for (p in plan.freePlacements) {
      if (p.id == placementId) {
        final contours:Array<CamContour> = [];
        for (loop in p.loops) {
          final points = [for (v in loop) Vec3(LengthUnit.mmToMetres(v.x),
            LengthUnit.mmToMetres(v.y), surfaceZMetres)],
            contour = CamContour(points);
          contour.exactBoundary = [for (i in 0...loop.length)
            materia.drawing.dxf.Segment.line(materia.spatial.Vec2(points[i].x, points[i].y),
            materia.spatial.Vec2(points[(i + 1) % points.length].x, points[(i + 1) % points.length].y))];
          contours.push(contour);
        }
        return {outer: contours[0], holes: [for (i in 1...contours.length) contours[i]]};
      }
    }
    throw 'Unknown free-form placement "$placementId"';
  }

  public static function fromPlan(plan:SheetCutPlan, placementId:String, surfaceZMetres:Float = 0.0):CamContour {
    if (plan == null) throw "CAM needs a sheet cut plan";
    if (plan.schemaVersion == 2) return freePart(plan, placementId, surfaceZMetres).outer;
    for (item in plan.placements) {
      if (item.id == placementId) return placement(item, plan.lengthUnit, surfaceZMetres);
    }
    throw 'Unknown CAM sheet placement "$placementId"';
  }

  public static function placement(value:SheetPartPlacement, unit:String, surfaceZMetres:Float = 0.0):CamContour {
    if (value == null || value.width <= 0.0 || value.height <= 0.0
      || !Math.isFinite(surfaceZMetres)) {
      throw "CAM sheet placement needs positive dimensions and a finite surface";
    }
    final factor = LengthUnit.tryMillimetresPerUnit(unit);
    if (factor == null) throw 'Unsupported sheet unit "$unit"';
    final scale = LengthUnit.mmToMetres(factor);
    final x = value.x * scale;
    final y = value.y * scale;
    final width = value.width * scale;
    final height = value.height * scale;
    return CamContour([
      Vec3(x, y, surfaceZMetres),
      Vec3(x + width, y, surfaceZMetres),
      Vec3(x + width, y + height, surfaceZMetres),
      Vec3(x, y + height, surfaceZMetres)
    ]);
  }
}
