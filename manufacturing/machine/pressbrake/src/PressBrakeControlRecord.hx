package materia.machine.pressbrake;

import materia.machine.pressbrake.planning.PressGeometrySource;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.project.SceneArtifact.SceneArtifactPressBrakeStep;
import materia.project.SceneArtifact.SceneArtifactPressExtraction;

/** Settings of a hosted press program that are not facts of the press itself. */
typedef PressBrakeControlSettings = {
  var positionToleranceMm:Float;
  var requestTimeoutSeconds:Float;
  /** Explicit simulation unloading criterion, not a chamber-pressure measurement. */
  var releaseTravelMm:Float;
  var releaseClosingForceN:Float;
  @:optional var extraction:SceneArtifactPressExtraction;
}

/** A press cabinet's program record; its joint and switch roles are the press's own datums. */
class PressBrakeControlRecord {
  /** `prefix` is the press's occurrence path in the cell, such as "press/". */
  public static function of(source:PressGeometrySource,
      prefix:String,
      controllerId:String,
      steps:Array<SceneArtifactPressBrakeStep>,
      settings:PressBrakeControlSettings):SceneArtifactPressBrake {
    final datums = source.pressGeometryDatums();
    final gaugeR = datums.gaugeRJoint;
    final geometry = materia.machine.pressbrake.planning.PressGeometry.of(source);
    var lowestFinger = Math.POSITIVE_INFINITY;
    var highestDie = Math.NEGATIVE_INFINITY;
    for (finger in geometry.fingerContacts()) lowestFinger = Math.min(lowestFinger, finger.z);
    for (station in geometry.stations()) highestDie = Math.max(highestDie, station.dieTopHeight);
    final clearanceR = Math.max(geometry.backgaugeR.lower, highestDie - lowestFinger);
    if (gaugeR != null && clearanceR > geometry.backgaugeR.upper)
      throw "Backgauge cannot clear the installed die tops";
    if (datums.fingerSwitches.length != 2) throw "A press program needs both finger registration switches";
    return {
      controllerId: controllerId,
      ramJoint: prefix + datums.ramJoint,
      depthAxis: prefix + datums.depthJoint,
      gaugeX: prefix + datums.gaugeXJoint,
      gaugeR: gaugeR == null ? null : prefix + gaugeR,
      topSwitch: prefix + datums.topSwitch,
      fingerSwitches: [for (id in datums.fingerSwitches) prefix + id],
      steps: steps,
      positionToleranceMm: settings.positionToleranceMm,
      requestTimeoutSeconds: settings.requestTimeoutSeconds,
      releaseTravelMm: settings.releaseTravelMm,
      releaseClosingForceN: settings.releaseClosingForceN,
      extraction: settings.extraction,
      gaugeClearanceRmm: gaugeR == null ? null : clearanceR
    };
  }
}
