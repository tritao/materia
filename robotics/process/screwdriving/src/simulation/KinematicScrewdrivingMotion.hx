package materia.process.screwdriving.simulation;

import materia.process.screwdriving.ScrewdrivingMotion;
import materia.spatial.Transform3;

/**
 * Solver-free constant-attitude motion for planning. The optional planner
 * qualifies each requested move before playback; the pose owner commits samples.
 * Reach/collision properties depend on that planner. This adapter supplies no
 * measured hardware rest or actuator feedback.
 */
class KinematicScrewdrivingMotion implements ScrewdrivingMotion {
  final qualify:Null<(Transform3) -> Void>;
  var target:Null<Transform3>;
  var speed = 0.0;
  var fault:Null<String>;

  public function new(final read:() -> Transform3,
      final write:(Transform3, Float) -> Void,
      final travelSpeed:Float,
      final contactSpeed:Float,
      ?qualify:(Transform3) -> Void,
      final attitudeToleranceRad:Float = 1e-6) {
    if (read == null || write == null || !Math.isFinite(travelSpeed) || travelSpeed <= 0
      || !Math.isFinite(contactSpeed) || contactSpeed <= 0) {
      throw "Planning screw motion needs a pose owner and positive finite speeds";
    }
    if (!Math.isFinite(attitudeToleranceRad) || attitudeToleranceRad <= 0)
      throw "Planning motion needs a finite positive attitude tolerance";
    this.qualify = qualify;
  }

  public function move(request:Transform3, contact:Bool):Void {
    final existingFault = fault;
    if (existingFault != null) throw existingFault;
    if (read().rotation().angularDistance(request.rotation()) > attitudeToleranceRad)
      throw "Planning screw translation requires a constant socket attitude";
    final qualifier = qualify;
    if (qualifier != null) qualifier(request);
    target = request;
    speed = contact ? contactSpeed : travelSpeed;
  }

  public function update(dt:Float):Void {
    if (!Math.isFinite(dt) || dt <= 0) throw "Planning motion needs positive finite elapsed time";
    final goal = target;
    if (goal == null || fault != null) return;
    try {
      final current = read();
      final delta = goal.translation().sub(current.translation());
      final distance = delta.norm();
      final fraction = distance == 0 ? 1.0 : Math.min(1.0, speed * dt / distance);
      write(Transform3.from(current.translation().add(delta.scale(fraction)), goal.rotation()), dt);
      if (fraction == 1) target = null;
    } catch (error:Exception) {
      fault = '$error';
      target = null;
    }
  }

  public function completed():Bool return target == null && fault == null;

  public function failure():Null<String> return fault;

  public function synchronize():Void {
    final existingFault = fault;
    if (existingFault != null) throw existingFault;
    target = null;
  }

  public function stop():Void target = null;

  public function stopped():Bool return completed();

  public function resetAfterSafety():Void {
    target = null;
    fault = null;
  }

  public function abort():Void {
    target = null;
    if (fault == null) fault = "Planning motion aborted";
  }
}
