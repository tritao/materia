package materia.machine.process.pressbrake;

import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetState;
import materia.machine.pressbrake.planning.BendSetupResult;
import materia.machine.pressbrake.planning.ManufacturedSheetMotion;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.process.pressbrake.BendFollowTarget;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** The checked grip follows the physical sheet at the measured ram position, independent of cycle timing. */
class PressBendFollowTarget implements BendFollowTarget {
  final sheet:Sheet;
  final motion:ManufacturedSheetMotion;
  final openGapMm:Float;

  /** `initial` holds the measured angles before this stroke. Placements use metres; the press and its ram input use millimetres. */
  public function new(sheet:Sheet,
      initial:SheetState,
      setup:BendSetupResult,
      final grip:SheetGrip,
      press:PressGeometry,
      final baseFromPress:Transform3,
      final gripFromTcp:Transform3) {
    if (sheet == null || initial == null || setup == null || grip == null || press == null) {
      throw SheetDiagnosis("press.follow-target",
        "Bend following needs stock, setup, grip and explicit reference frames");
    }
    this.sheet = sheet.copy();
    this.sheet.wall(grip.wall);
    final station = press.station(setup.station);
    openGapMm = station.openTipHeight - station.dieTopHeight;
    motion = ManufacturedSheetMotion(this.sheet,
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
    final plane = grip.frame(sheet, pose).plane;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    final p = plane.origin;
    final pressFromGrip = Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
    return baseFromPress.compose(pressFromGrip).compose(gripFromTcp);
  }
}
