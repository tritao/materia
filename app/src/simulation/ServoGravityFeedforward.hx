package app.simulation;

import processkit.session.SessionMember;
import robotkit.kinematics.GravityTorques;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeIdentity;
import robotkit.simulation.Simulation;

/**
 * Gravity compensation for one simulated robot's servo drives, as a drive's model-based torque feedforward: before each
 * tick, at most every `PERIOD` of simulated time, the holding effort of every servo-driven joint at the measured pose
 * (coupled followers' loads reflected onto their drives) is passed to the simulation. A vertical axis then holds its
 * target instead of sagging by load over servo stiffness. Efforts beyond a drive's rating are clamped to it.
 */
class ServoGravityFeedforward implements SessionMember {
  /** How often the efforts are recomputed (s of simulated time): they change only as the pose does. */
  static inline final PERIOD = 0.002;

  final simulation:Simulation;
  final robotIndex:Int;
  final runtime:RobotRuntime;
  final gravity:GravityTorques;
  final jointCount:Int;
  final driven:Array<Int>;
  final ratings:Array<Float>;
  final qBuffer:Array<Float>;
  final effortBuffer:Array<Float>;
  var sinceUpdate = Math.POSITIVE_INFINITY;
  var lastTime = -1.0;

  /**
   * Null when the robot has no servo-driven joint needing host-side gravity feedforward or moves on a floating base
   * (its gravity frame is not fixed). Joints with native substep `servoGravityCompensation > 0` are excluded so
   * `sim_mujoco` gravity compensation is never doubled.
   */
  public static function of(simulation:Simulation, robotIndex:Int, runtime:RobotRuntime, model:RobotModel,
      blueprint:RobotRuntimeBlueprint):Null<ServoGravityFeedforward> {
    var identity:Null<RobotRuntimeIdentity> = blueprint.identity;
    if (identity == null || model.floatingBase) return null;
    var driven:Array<Int> = [];
    for (actuator in model.actuators) {
      if (actuator.drive != null
        && actuator.drive.servo() != null) {
        if (actuator.transmission is SimpleTransmission(id, _, _)) {
          var index = identity.jointIndex(id);
          if (index >= 0 && blueprint.joints[index].servoStiffness > 0
            && !(blueprint.joints[index].servoGravityCompensation > 0)
            && !driven.contains(index)) {
            driven.push(index);
          }
        }
      }
    }
    return driven.length == 0 ? null : new ServoGravityFeedforward(simulation, robotIndex, runtime, model, blueprint,
      identity, driven);
  }

  function new(simulation:Simulation, robotIndex:Int, runtime:RobotRuntime, model:RobotModel,
      blueprint:RobotRuntimeBlueprint,
      identity:RobotRuntimeIdentity, driven:Array<Int>) {
    this.simulation = simulation;
    this.robotIndex = robotIndex;
    this.runtime = runtime;
    gravity = new GravityTorques(model, identity);
    jointCount = blueprint.joints.length;
    this.driven = driven;
    ratings = [for (index in driven) {
      var rating = blueprint.joints[index].maxEffort;
      rating == null || !(rating > 0) ? Math.POSITIVE_INFINITY : rating;
    }];
    qBuffer = [for (_ in 0...jointCount) 0.0];
    effortBuffer = [for (_ in 0...jointCount) 0.0];
  }

  public function feed():Void {
    var now = simulation.simulationTime();
    sinceUpdate += lastTime < 0 ? PERIOD : now - lastTime;
    lastTime = now;
    if (sinceUpdate < PERIOD) return;
    sinceUpdate = 0;
    runtime.copyJointPositionsInto(qBuffer);
    gravity.actuatedInto(qBuffer, driven, effortBuffer);
    for (k in 0...driven.length) {
      simulation.setServoFeedforward(robotIndex, driven[k],
        Math.max(-ratings[k], Math.min(ratings[k], effortBuffer[driven[k]])));
    }
  }

  public function beforeReset():Void {}

  public function reset():Void {
    sinceUpdate = Math.POSITIVE_INFINITY;
    lastTime = -1;
  }

  public function present():Void {}
  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<() -> Void>):Void {}
}
