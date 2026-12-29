package materia.human.action;

import materia.human.HumanBody;
import materia.human.HumanLimb;

/** Ramps one limb's IK toward a world point. */
class Reach extends HumanActionBase {
  public final target:Array<Float>;
  final pole:Null<Array<Float>>;
  var elapsed:Float = 0.0;
  /** How long the reach takes to blend in: at least `ramp`, longer when the hand has far to go. */
  var seconds:Float = 0.0;

  public function new(public final limb:HumanLimb,
      target:Array<Float>,
      public final ramp:Float = 0.4,
      final modelSpace:Bool = false,
      ?pole:Array<Float>) {
    super();
    this.target = target.copy();
    this.pole = pole?.copy();
  }

  /** Keeps HumanReachTask's historical model-space target semantics. */
  public static function inModelSpace(limb:HumanLimb,
      target:Array<Float>, ramp:Float, ?pole:Array<Float>):Reach return Reach(limb,
    target,
    ramp,
    true,
    pole);

  override public function start(worker:HumanBody):Void {
    super.start(worker);
    if (target.length < 3 || ramp < 0.0) {
      fail("Reach needs a point and non-negative ramp");
      return;
    }
    setWeight(0.0);
    final wrist = worker.wristWorld(limb);
    final goal = modelSpace ? worker.toWorld(target) : target;
    seconds = worker.blendSeconds(Math.sqrt(Math.pow(wrist[0] - goal[0], 2) + Math.pow(wrist[1] - goal[1],
      2) + Math.pow(wrist[2] - goal[2], 2)),
      ramp);
  }

  override public function advance(seconds:Float):Void {
    elapsed += seconds;
    final progress = ramp == 0.0 ? 1.0 : Math.min(1.0, elapsed / seconds);
    setWeight(HumanActionBase.smooth(progress));
    if (progress >= 1.0) done = true;
  }

  function setWeight(weight:Float):Void {
    final worker = requireWorker();
    if (modelSpace) worker.setReachModel(limb, target, weight, pole);
    else worker.setReachWorld(limb, target, weight, pole);
  }
}
