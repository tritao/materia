package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.WallOutline;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Explicit Phase-B suction patch and outward gripper envelope, in mm; no inferred holding rating. */
class GripperBox {

  public function new(public final width:Float, public final length:Float, public final height:Float) {
    if (!Math.isFinite(width) || !Math.isFinite(length) || !Math.isFinite(height) || width <= 0 || length <= 0
      || height <= 0) {
      throw SheetDiagnosis("press.gripper-box", "Gripper dimensions must be finite positive mm");
    }
  }

  public function patch(grip:SheetGrip):WallOutline {
    final x = grip.center.x;
    final y = grip.center.y;
    final cosine = Math.cos(grip.rotation);
    final sine = (grip.faceA ? 1 : -1) * Math.sin(grip.rotation);
    return WallOutline.polygon([
      for (point in corners()) Vec2(x + cosine * point.x - sine * point.y, y + sine * point.x + cosine * point.y)
    ]);
  }

  /** The complete patch must be supported; checking its center would miss holes and notches. */
  public function supported(sheet:Sheet, grip:SheetGrip):Bool return OutlineBoolean.regions(patch(grip),
    sheet.wall(grip.wall).outline,
    "grip-patch").length == 0;

  public function at(sheet:Sheet, pose:PressSheetPose, grip:SheetGrip):ConvexPrism {
    final points = [for (point in corners()) Vector(point.x, point.y, 0)];
    return ConvexPrism("gripper", points, Vector(0, 0, height)).placed(grip.frame(sheet, pose));
  }

  function corners():Array<Vec2> return [
    Vec2(-width / 2, -length / 2),
    Vec2(width / 2, -length / 2),
    Vec2(width / 2, length / 2),
    Vec2(-width / 2, length / 2)
  ];
}
