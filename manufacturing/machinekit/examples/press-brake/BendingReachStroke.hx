import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.SheetGrip;

/** Rebuilt joint samples retain the accepted IK branch; continuous travel still needs certification. */
class BendingReachStroke {
  public final setup:BendSetupResult;
  public final grip:SheetGrip;
  public final gauge:BackgaugeStroke;
  public final jointMargin:Float;
  public final wristSine:Float;
  final joints:Array<Array<Float>>;
  final opening:Null<Array<Float>>;

  public function new(setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke, joints:Array<Array<Float>>,
      jointMargin:Float, wristSine:Float, ?opening:Array<Float>) {
    if (joints.length != setup.stroke().length || joints.length == 0)
      throw "Bending reach samples must cover the complete sampled stroke";
    this.setup = setup;
    this.grip = grip;
    this.gauge = gauge;
    this.jointMargin = jointMargin;
    this.wristSine = wristSine;
    this.joints = [for (q in joints) q.copy()];
    if (opening != null && opening.length != joints[0].length) throw "Opening configuration has the wrong joint count";
    this.opening = opening == null ? null : opening.copy();
  }

  public function samples():Array<Array<Float>> return [for (q in joints) q.copy()];

  /** Equivalent joint turns must also retain the released posture held during ram opening. */
  public function limitSamples():Array<Array<Float>> {
    var result = samples();
    if (opening != null) result.push(opening.copy());
    return result;
  }
}
