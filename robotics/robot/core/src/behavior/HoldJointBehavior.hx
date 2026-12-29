package materia.robot.behavior;

/** Minimal reusable joint behavior used by simulation and replay tests. */
class HoldJointBehavior implements WorldBehavior {

  public function new(final joint:Int, final target:Float) {}

  public function update(context:WorldBehaviorContext):Void context.jointPosition(joint, target);
}
