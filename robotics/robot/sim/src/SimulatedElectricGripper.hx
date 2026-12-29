package materia.robot.simulation;

import materia.robot.runtime.RobotContact;
import materia.robot.runtime.RobotContactOtherKind;

/** Stroke endpoints, effort cap, ramp speed, and optional initial position for a simulated electric gripper. */
typedef ElectricGripperSpec = {
  openPosition:Float,
  graspPosition:Float,
  effort:Float,
  ?maxSpeed:Float,
  ?initialPosition:Float
}

/** Position/effort controlled parallel jaws. Grasp feedback requires contact on both jaws;
 * a close command or nominal width alone never confirms possession. No kinematic attachment. */
class SimulatedElectricGripper implements SimulationStepObserver implements std.Disposable {
  final jaws:Array<Int>;
  final openPosition:Float;
  final graspPosition:Float;
  final effort:Float;
  final maxSpeed:Float;
  var commanded:Float;
  var desired:Float;
  var lastTime:Null<Int64> = null;
  final observer:Int;
  public private(set) var closed = false;
  public private(set) var stopped = false;

  public function new(final simulation:Simulation,
      final robot:Int,
      final joint:Int,
      jaws:Array<Int>,
      spec:ElectricGripperSpec) {
    final openPosition = spec.openPosition;
    final graspPosition = spec.graspPosition;
    final effort = spec.effort;
    final maxSpeed = spec.maxSpeed ?? 0.005;
    if (simulation == null || joint < 0
      || jaws.length != 2 || jaws[0] == jaws[1] || !Math.isFinite(openPosition) || !Math.isFinite(graspPosition)
      || openPosition == graspPosition || !Math.isFinite(effort) || effort <= 0 || !Math.isFinite(maxSpeed)
      || maxSpeed <= 0) {
      throw "Electric gripper needs two jaws, measured positions and an effort cap";
    }
    this.openPosition = openPosition;
    this.graspPosition = graspPosition;
    this.effort = effort;
    this.maxSpeed = maxSpeed;
    this.jaws = jaws.copy();
    commanded = spec.initialPosition ?? openPosition;
    desired = commanded;
    observer = simulation.addStepObserver(this);
  }
  public function command(close:Bool):Void {
    if (stopped) throw "Electric gripper is stopped; automatic retry is inhibited";
    closed = close;
    desired = close ? graspPosition : openPosition;
    simulation.driveProcessJoint(robot, joint, commanded, 0, effort);
  }
  /** Position an empty gripper without claiming a grasp. */
  public function position(target:Float):Void {
    if (stopped) throw "Electric gripper is stopped";
    if (!Math.isFinite(target) || target < Math.min(openPosition, graspPosition) || target > Math.max(openPosition,
      graspPosition)) {
      throw "Invalid empty-gripper position";
    }
    closed = false;
    desired = target;
    simulation.driveProcessJoint(robot, joint, commanded, 0, effort);
  }
  /** Leaves the last jaw command energized; a stop must never issue an opening command. */
  public function stopAndHold():Void {
    stopped = true;
    desired = commanded;
  }
  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    final prevTime = lastTime;
    final dt = prevTime == null ? simulation.fixedTimestepSeconds : std.Int64.toFloat(std.Int64.sub(sourceTimestampNs,
      prevTime)) * 1e-9;
    lastTime = sourceTimestampNs;
    if (stopped || !(dt > 0) || desired == commanded) return;
    final delta = desired - commanded;
    final step = Math.min(Math.abs(delta), maxSpeed * dt);
    commanded += delta < 0 ? -step : step;
    simulation.driveProcessJoint(robot,
      joint,
      commanded,
      if (step == Math.abs(delta)) 0 else if (delta < 0) -maxSpeed else maxSpeed,
      effort);
  }
  /** Command-ramp completion is an admission condition, never evidence of possession. */
  public function commandComplete():Bool return commanded == desired;
  public function dispose():Void simulation.removeStepObserver(observer);
  public function grippedObjects(contacts:Array<RobotContact>):Array<Int> {
    if (!closed) return [];
    final left:Array<Int> = [];
    final right:Array<Int> = [];
    for (contact in contacts) {
      if (contact.active && contact.wrenchValid && contact.distance >= -0.0001
        && contact.force.norm() > 0.1 && contact.otherKind == RobotContactOtherKind.Object) {
        final pad:Null<Array<Int>> = if (contact.linkIndex == jaws[0]) left else if (contact.linkIndex == jaws[1]) right
          else null;
        if (pad != null && !pad.contains(contact.otherObject)) pad.push(contact.otherObject);
      }
    }
    return [for (id in left) if (right.contains(id)) id];
  }
  public function jawContact(link:Int):Bool return jaws.contains(link);
  public function opening():Float return simulation.jointSample(robot, joint).get_position();
  public function released(contacts:Array<RobotContact>, object:Int, tolerance:Float = 0.00001):Bool {
    if (closed || Math.abs(opening() - openPosition) > tolerance) return false;
    for (contact in contacts) {
      if (contact.active
        && contact.otherObject == object && jaws.contains(contact.linkIndex)) {
        return false;
      }
    }
    return true;
  }
}
