package machinekit.pressbrake.planning;

import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.SheetState;
import cadkit.sheetmetal.process.ProcessTooling;

/**
 * Physical contact motion of a fixed blank from measured initial angles, shared by the simulated stock and
 * the robot follow target. A process's calibrated depth correction belongs to the commanded depth, not here.
 */
class ManufacturedSheetMotion {
  public final bend:Int;
  public final contactDepth:Float;
  public final limitDepth:Float;
  /** Signed geometric limit imposed by the installed punch and die. */
  public final limitAngle:Float;
  final sheet:Sheet;
  final initial:SheetState;
  final tooling:ProcessTooling;
  final station:PressStationGeometry;
  final orientation:BendOrientation;
  final inverse:PressDepthInversion;

  public function new(sheet:Sheet,
      initial:SheetState,
      bend:Int,
      tooling:ProcessTooling,
      station:PressStationGeometry,
      orientation:BendOrientation) {
    this.sheet = sheet.copy();
    this.initial = initial.copy();
    this.bend = bend;
    this.tooling = tooling;
    this.station = station;
    this.orientation = orientation;
    if (sheet.isRipped(bend)) throw new SheetDiagnosis("sheet.ripped-stroke",
      "A ripped bend cannot carry a manufacturing stroke",
      ["bend:" + bend]);
    var angle = Math.PI - Math.max(tooling.punchAngle, tooling.dieAngle) - 1e-8;
    if (sheet.bend(bend).angle < 0) angle = -angle;
    limitAngle = angle;
    inverse = new PressDepthInversion(bend, angle, atAngle);
    contactDepth = inverse.contactDepth;
    limitDepth = inverse.limitDepth;
  }

  public function atDepth(depth:Float):PressSheetPose return inverse.atDepth(depth);

  function atAngle(angle:Float):PressSheetPose {
    var actual = initial.copy().set(bend, angle);
    return PressSheetPose.manufactured(sheet, actual, bend, tooling, station, orientation);
  }
}
