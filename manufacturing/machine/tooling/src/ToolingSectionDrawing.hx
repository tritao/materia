package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.casting.CastingProfileGeometry;
import materia.casting.CastingProfiles;
import materia.casting.CastingSection;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.spatial.Vec2;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;

typedef ToolingSectionSheet = {
  var drawing:Drawing2D;
  /** Unshifted finished contours in each declared plane, also usable by CAM. */
  var sections:Array<CastingSection>;
}

/** Nominal section sheets from actual finished tooling, without stock-bound
 * silhouettes or cutter compensation. Existing CadKit exporters own text output.
 */
class ToolingSectionDrawing {
  public static function sheet(volume:MoldVolume, frame:AssemblyFrame, levels:Array<Float>):ToolingSectionSheet {
    if (levels == null
      || levels.length == 0 || levels.length > 64) {
      throw "Invalid tooling drawing section count: " + volume.id;
    }
    frame = materia.casting.CastingRecordCodec.frame(frame);
    final scope = Scope();
    defer scope.close();
    final part = scope.own(ToolingVolume.geometryOf(volume));
    final result = draw(part, volume.id, frame, levels);
    return result;
  }

  /** Reference sections along a declared removal direction. Actual extrema,
   * not bounding-box faces, determine the end sections.
   */
  public static function byDirection(volume:MoldVolume, direction:{x:Float, y:Float, z:Float}):ToolingSectionSheet {
    final frame = CastingSectionContours.normalFrame(direction, volume.id);
    final scope = Scope();
    defer scope.close();
    final part = scope.own(ToolingVolume.geometryOf(volume));
    final local = scope.own(materia.machine.assembly.PosedParts.moved(part, F.inverse(frame)));
    var geometry = CastingFillGeometry(volume.id, local), levels:Array<Float>;
    {
      defer geometry.close();
      levels = geometry.heightInterval();
    }
    if (levels.length < 2) throw "Tooling drawing has no positive depth: " + volume.id;
    final low = levels[0], high = levels[levels.length - 1];
    final result = draw(part, volume.id, frame, [low, (low + high) / 2, high]);
    return result;
  }

  public static function draw(part:Part, id:String, frame:AssemblyFrame, levels:Array<Float>):ToolingSectionSheet {
    final sections:Array<CastingSection> = [];
    final entities:Array<DrawingEntity> = [];
    var offset = 0.0;
    for (level in levels) {
      if (!Math.isFinite(level)) throw "Invalid tooling drawing level: " + id;
      final plane = F.compose(frame, F.translation(0, 0, level));
      final contours = CastingSectionContours.section(part, plane, id);
      sections.push({plane: plane, contours: contours});
      var minX = 0.0;
      var minY = 0.0;
      var maxX = 0.0;
      var maxY = 0.0;
      var first = true;
      for (contour in contours) {
        final bounds = CastingProfileGeometry.bounds(contour.contour);
        if (first) {
          minX = bounds.x;
          minY = bounds.y;
          maxX = bounds.x + bounds.width;
          maxY = bounds.y + bounds.height;
          first = false;
        }
        minX = Math.min(minX, bounds.x);
        minY = Math.min(minY, bounds.y);
        maxX = Math.max(maxX, bounds.x + bounds.width);
        maxY = Math.max(maxY, bounds.y + bounds.height);
      }
      for (contour in contours) {
        final layer = DrawingLayer.Process(contour.depth % 2 == 0 ? "OUTSIDE_PROFILE" : "INSIDE_PROFILE");
        for (segment in CastingProfiles.placed(contour.contour, 0, offset - minX, -minY)) {
          entities.push(Curve(layer,
            PanelCad.segment(segment)));
        }
      }
      // Round annotation text only; stored planes and exact contours stay unchanged.
      final scaled = level * 1e6;
      final display = Math.isFinite(scaled) ? Math.fround(scaled) / 1e6 : level;
      entities.push(Label(Text,
        Vec2(offset, maxY - minY + 8),
        2.5,
        id + " / section " + (display == 0 ? 0.0 : display) + " mm"));
      if (contours.length == 0) entities.push(Label(Text, Vec2(offset, 0), 2.5, "No material section"));
      offset += Math.max(40, maxX - minX) + 25;
    }
    entities.push(Label(Text, Vec2(0, -10), 2.5, "Finished sections / mm / no cutter compensation"));
    return {drawing: Drawing2D(entities), sections: sections};
  }
}
