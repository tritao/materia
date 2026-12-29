package materia.machine.pressbrake.planning;

import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.material.sheetmetal.SheetDiagnosis;

/** Explicit nominal handling times, speeds and dwell assumptions for bend cycle estimation. */
typedef BendHandlingTiming = {
  handlingSec:Float,
  flipSec:Float,
  turnSec:Float,
  regripSec:Float,
  stationSec:Float,
  transferSpeed:Float,
  gaugeSpeed:Float,
  dwellSec:Float
}

/** Explicit nominal handling assumptions plus the authored hydraulic phase speeds. */
class BendTimeModel {
  final handlingSec:Float;
  final flipSec:Float;
  final turnSec:Float;
  final regripSec:Float;
  final stationSec:Float;
  final transferSpeed:Float;
  final gaugeSpeed:Float;
  public final dwellSec:Float;

  public function new(final phases:CylinderPhaseSpeeds, timing:BendHandlingTiming) {
    if (phases == null) {
      throw SheetDiagnosis("press.time-model",
        "Bend timing needs authored hydraulic phase speeds");
    }
    handlingSec = timing.handlingSec;
    flipSec = timing.flipSec;
    turnSec = timing.turnSec;
    regripSec = timing.regripSec;
    stationSec = timing.stationSec;
    transferSpeed = timing.transferSpeed;
    gaugeSpeed = timing.gaugeSpeed;
    dwellSec = timing.dwellSec;
    for (value in [handlingSec, flipSec,
      turnSec, regripSec, stationSec, dwellSec]) {
      if (!Math.isFinite(value)
        || value < 0) {
        throw SheetDiagnosis("press.time-model",
          "Handling and dwell times must be finite nonnegative seconds");
      }
    }
    if (!Math.isFinite(transferSpeed)
      || !Math.isFinite(gaugeSpeed) || transferSpeed <= 0
      || gaugeSpeed <= 0) {
      throw SheetDiagnosis("press.time-model",
        "Handling and backgauge speeds must be finite positive mm/s");
    }
  }
  public function cycleTime(travel:Float):Float {
    if (!Math.isFinite(travel) || travel < 0
      || travel > phases.stroke) {
      throw SheetDiagnosis("press.time-model-travel",
        "Bend travel exceeds the hydraulic timing profile");
    }
    return phases.extensionTime(0, travel) + phases.returnTime(travel, 0) + dwellSec;
  }
  /** Omit optional handling, station and registration moves to obtain an admissible action bound. */
  public function minimumActionTime(travel:Float,
      retract:Float):Float return cycleTime(travel) + handlingSec + retract / gaugeSpeed;
  /** Visiting both stock faces requires a flip, regardless of the chosen remaining order. */
  public function minimumFlipTime(faceAUp:Bool,
      needsA:Bool,
      needsB:Bool):Float return if ((needsA && needsB) || (if (faceAUp) needsB else needsA)) flipSec else 0;
  public function measure(previous:Null<BendProgramStep>,
      setup:BendSetupResult,
      gauge:BackgaugeStroke,
      flip:Bool,
      regrip:Bool):BendTimeBreakdown {
    final turn = previous != null && previous.setup.orientation.reverse != setup.orientation.reverse;
    final previousCenter = previous?.setup?.orientation?.bedCenter ?? 0.0;
    var station = Math.abs(setup.orientation.bedCenter - previousCenter) / transferSpeed;
    if (previous != null && previous.setup.station != setup.station) station += stationSec;
    final x = previous?.gauge?.strokeX ?? 0.0;
    final r = previous?.gauge?.r ?? 0.0;
    final backgauge = (Math.abs(gauge.registeredX
      - x) + Math.abs(gauge.r - r) + gauge.strokeX - gauge.registeredX) / gaugeSpeed;
    final bend = cycleTime(setup.ramTravel);
    return BendTimeBreakdown(handlingSec + (turn ? turnSec : 0),
      flip ? flipSec : 0,
      regrip ? regripSec : 0,
      station,
      backgauge,
      bend);
  }
  public static function sameGrip(a:SheetGrip, b:SheetGrip):Bool return a.wall == b.wall
    && a.center.x == b.center.x && a.center.y == b.center.y && a.faceA == b.faceA && a.rotation == b.rotation;
}
