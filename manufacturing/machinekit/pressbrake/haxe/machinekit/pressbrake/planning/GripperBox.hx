package machinekit.pressbrake.planning;

import cadkit.modeling.Vector;
import cadkit.sheetmetal.OutlineBoolean;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.WallOutline;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

/** Explicit Phase-B suction patch and outward gripper envelope, in mm; no inferred holding rating. */
class GripperBox {
  public final width:Float;
  public final length:Float;
  public final height:Float;

  public function new(width:Float, length:Float, height:Float) {
    if (!Math.isFinite(width) || !Math.isFinite(length) || !Math.isFinite(height) || width <= 0 || length <= 0
      || height <= 0) {
      throw new SheetDiagnosis("press.gripper-box", "Gripper dimensions must be finite positive mm");
    }
    this.width = width;
    this.length = length;
    this.height = height;
  }

  public function patch(grip:SheetGrip):WallOutline {
    var x = grip.center.x, y = grip.center.y;
    var cosine = Math.cos(grip.rotation), sine = (grip.faceA ? 1 : -1) * Math.sin(grip.rotation);
    return WallOutline.polygon([
      for (point in corners()) new Vec2(x + cosine * point.x - sine * point.y, y + sine * point.x + cosine * point.y)
    ]);
  }

  /** The complete patch must be supported; checking its center would miss holes and notches. */
  public function supported(sheet:Sheet, grip:SheetGrip):Bool return OutlineBoolean.regions(patch(grip),
    sheet.wall(grip.wall).outline,
    "grip-patch").length == 0;

  public function at(sheet:Sheet, pose:PressSheetPose, grip:SheetGrip):ConvexPrism {
    var points = [for (point in corners()) new Vector(point.x, point.y, 0)];
    return new ConvexPrism("gripper", points, new Vector(0, 0, height)).placed(grip.frame(sheet, pose));
  }

  function corners():Array<Vec2> return [
    new Vec2(-width / 2, -length / 2),
    new Vec2(width / 2, -length / 2),
    new Vec2(width / 2, length / 2),
    new Vec2(-width / 2, length / 2)
  ];
}
