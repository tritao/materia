package materia.machine.process.pressbrake;

import materia.project.SceneArtifact.SceneArtifactPressBrakeStep;

/** Lift before crossing a die; lower only at the checked withdrawn X, then approach the registered edge. */
class PressGaugeRoute {
  public static function registration(x:Float,
      r:Float,
      step:SceneArtifactPressBrakeStep,
      clearanceR:Float):Array<{
        x:Float,
        r:Float
      }> {
    final result:Array<{x:Float, r:Float}> = [];
    var currentX = x, currentR = r;
    function point(nextX:Float, nextR:Float):Void {
      if (Math.abs(nextX - currentX) + Math.abs(nextR - currentR) > 1e-8) result.push({x: nextX, r: nextR});
      currentX = nextX;
      currentR = nextR;
    }
    if (r < clearanceR || step.gaugeRmm < clearanceR) {
      final raised = Math.max(clearanceR, Math.max(r, step.gaugeRmm));
      point(x, raised);
      if (step.gaugeRmm < clearanceR) {
        final withdrawn = Math.max(x, step.gaugeXmm + step.withdrawalMm);
        point(withdrawn, raised);
        point(withdrawn, step.gaugeRmm);
      }
    }
    point(step.gaugeXmm, step.gaugeRmm);
    if (result.length == 0) result.push({x: step.gaugeXmm, r: step.gaugeRmm});
    return result;
  }
}
