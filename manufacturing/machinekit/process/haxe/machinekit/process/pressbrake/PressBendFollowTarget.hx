package machinekit.process.pressbrake;

import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetState;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.ManufacturedSheetMotion;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressSheetPose;
import machinekit.pressbrake.planning.SheetGrip;
import materialkit.sheetmetal.SheetDiagnosis;
import processkit.pressbrake.BendFollowTarget;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** The checked grip follows the physical sheet at the measured ram position, independent of cycle timing. */
class PressBendFollowTarget implements BendFollowTarget {
  final sheet:Sheet;
  final grip:SheetGrip;
  final motion:ManufacturedSheetMotion;
  final openGapMm:Float;
  final baseFromPress:Transform3;
  final gripFromTcp:Transform3;

  /** `initial` holds the measured angles before this stroke. Placements use metres; the press and its ram input use millimetres. */
  public function new(sheet:Sheet,
      initial:SheetState,
      setup:BendSetupResult,
      grip:SheetGrip,
      press:PressGeometry,
      baseFromPress:Transform3,
      gripFromTcp:Transform3) {
    if (sheet == null || initial == null || setup == null || grip == null || press == null) {
      throw new SheetDiagnosis("press.follow-target",
        "Bend following needs stock, setup, grip and explicit reference frames");
    }
    this.sheet = sheet.copy();
    this.sheet.wall(grip.wall);
    this.grip = grip;
    this.baseFromPress = baseFromPress;
    this.gripFromTcp = gripFromTcp;
    var station = press.station(setup.station);
    openGapMm = station.openTipHeight - station.dieTopHeight;
    motion = new ManufacturedSheetMotion(this.sheet,
      initial,
      setup.bend,
      press.installedStation(setup.station).processTooling(),
      station,
      setup.orientation);
  }

  public function atRamPosition(ramPositionMm:Float):Transform3 {
    var depth = ramPositionMm - openGapMm;
    // Subtracting the open gap can lose a few ulps at either exact contact endpoint.
    if (Math.abs(depth - motion.contactDepth) <= 1e-9) depth = motion.contactDepth;
    if (Math.abs(depth - motion.limitDepth) <= 1e-9) depth = motion.limitDepth;
    return atPose(sheet, motion.atDepth(depth), grip, baseFromPress, gripFromTcp);
  }

  /** Canonical sampled and live targets share the same grip frame and unit conversion. */
  public static function atPose(sheet:Sheet,
      pose:PressSheetPose,
      grip:SheetGrip,
      baseFromPress:Transform3,
      gripFromTcp:Transform3):Transform3 {
    var plane = grip.frame(sheet, pose).plane;
    var x = plane.xDirection, y = plane.yDirection, z = plane.normal, p = plane.origin;
    var pressFromGrip = Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
    return baseFromPress.compose(pressFromGrip).compose(gripFromTcp);
  }
}
