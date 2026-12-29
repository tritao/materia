package materia.robot.material;

/** Named robot joint and permitted target interval for one fork axis. */
class ForkAxisConfig {

  public function new(public final jointName:String, public final minimum:Float, public final maximum:Float) {
    if (jointName == null || jointName == "" || !Math.isFinite(minimum) || !Math.isFinite(maximum)
      || minimum > maximum) {
      throw "Fork axis requires a joint name and finite ordered limits";
    }
  }

  public function validate(target:Float):Void {
    if (!Math.isFinite(target) || target < minimum
      || target > maximum) {
      throw 'Fork target $target is outside [$minimum, $maximum] for $jointName';
    }
  }
}
