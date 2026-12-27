package app.recipe;

import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import app.project.ProjectDocumentSession;
import cadkit.parametric.PlacementFrames;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import materia.assembly.AssemblyFrames;

/** Viewport outlines of where an unapplied pattern would put its copies: the seed's bounding box in each slot. */
class PatternGhosts {
  /** World millimetre corners of the copy in every active slot, bit 0 choosing x, bit 1 y and bit 2 z. */
  public static function corners(draft:PatternDraft):Array<Array<Array<Float>>> {
    final pattern = switch draft.preview {
      case Ok(value): value;
      case Err(_): return [];
    };
    final seed = PlacementFrames.toAssemblyFrame(draft.project.current.placementPose(pattern.seed));
    final inverse = AssemblyFrames.inverse(seed);
    final bounds = draft.project.current.occurrenceInstance(draft.spec.seed).shape().bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    return [for (slot in pattern.slots) {
      final step = AssemblyFrames.compose(pattern.pose(slot, seed), inverse);
      [for (corner in 0...8) {
        final p = AssemblyFrames.transformPoint(step, (corner & 1) == 0 ? low.get_x() : high.get_x(),
          (corner & 2) == 0 ? low.get_y() : high.get_y(), (corner & 4) == 0 ? low.get_z() : high.get_z());
        [p.x, p.y, p.z];
      }];
    }];
  }

  public static function paint(canvas:Canvas, session:ProjectDocumentSession, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final draft = session.patternDraft;
    if (draft == null || !draft.live(session)) return;
    paintBoxes(canvas, camera, width, height, corners(draft));
  }

  public static function paintBoxes(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float,
      boxes:Array<Array<Array<Float>>>):Void {
    final matrix = camera.viewProjection(width / Math.max(1, height));
    function point(mm:Array<Float>):Null<PerspectiveScreenPoint>
      return camera.projectWithMatrix(matrix, mm[0] / 1000, mm[1] / 1000, mm[2] / 1000, width, height);
    final color = Color.rgba(0.93, 0.52, 0.05, 1);
    for (box in boxes) {
      final path = PathBuilder();
      var empty = true;
      for (from in 0...8) {
        for (bit in [1, 2, 4]) {
          if ((from & bit) == 0) {
            final a = point(box[from]);
            final b = point(box[from | bit]);
            if (a == null || b == null) continue;
            path.moveTo(a.x, a.y);
            path.lineTo(b.x, b.y);
            empty = false;
          }
        }
      }
      if (!empty) canvas.strokeTransient(path.build(), color, 2);
    }
  }
}
