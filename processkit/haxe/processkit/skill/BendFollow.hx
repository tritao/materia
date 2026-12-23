package processkit.skill;

import RobotKitRuntime;
import motionkit.kinematics.Twist6;
import motionkit.robot.ServoPlan.ServoPlanOptions;
import motionkit.robot.ServoSession;
import processkit.tool.BendFollowTarget;
import robotkit.core.Robot;
import robotkit.core.RobotCommand;
import robotkit.core.RobotSnapshot;
import robotkit.manipulation.Manipulator;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** The measured runtime and Cartesian comparison from one follow update, before any stop. */
typedef BendFollowObservation = {
  var snapshot:RobotSnapshot;
  var target:Transform3;
  var measured:Transform3;
  var deviationMetres:Float;
  var angularDeviationRadians:Float;
  var commandedVelocity:Array<Float>;
  var limited:Array<Int>;
  var fallback:Bool;
  var qpStatus:Null<Int>;
  var qpIterations:Null<Int>;
  var qpFailures:Int;
  var maximumQpIterations:Int;
}

/** A measured-ram tool follow, streamed as execution plans with bounded Cartesian feedback. */
class BendFollow implements std.Disposable {
  public final session:ServoSession;
  var qpFailures:Int = 0;
  var maximumQpIterations:Int = 0;
  public var deviationMetres(default, null):Float = 0;
  public var angularDeviationRadians(default, null):Float = 0;
  public var observation(default, null):Null<BendFollowObservation> = null;
  final target:BendFollowTarget;
  final period:Float;
  final gain:Float;
  final maximumLinearSpeed:Float;
  final maximumAngularSpeed:Float;
  var previous:Null<Transform3> = null;
  var previousTime:Null<Int64> = null;
  var sequence:Int = 0;

  /** Targets and measured TCP poses share the manipulator base frame; speeds are m/s and rad/s. */
  public function new(robot:Robot,
      arm:Manipulator,
      target:BendFollowTarget,
      plans:ServoPlanOptions,
      period:Float,
      gain:Float,
      maximumLinearSpeed:Float,
      maximumAngularSpeed:Float) {
    if (target == null || plans == null) throw "Bend follow requires a target and execution-plan streaming options";
    for (value in [period, gain, maximumLinearSpeed, maximumAngularSpeed])
      if (!Math.isFinite(value) || value <= 0) throw "Bend follow control settings must be finite and positive";
    this.target = target;
    this.period = period;
    this.gain = gain;
    this.maximumLinearSpeed = maximumLinearSpeed;
    this.maximumAngularSpeed = maximumAngularSpeed;
    // Normalize linear and angular tracking by their declared speed caps.
    // Equal fractional errors then have equal cost instead of mixing metres and radians.
    session = new ServoSession(robot, arm, period, 1e-3, 1e-4, plans, maximumLinearSpeed / maximumAngularSpeed);
  }

  /** The robot clock only differentiates measured targets; elapsed time never selects a bend pose. */
  public function update(ramPositionMm:Float):Void {
    var snapshot = session.robot.snapshot(), now = snapshot.sourceTimestampNs;
    if (previousTime != null && now <= previousTime) return;
    var desired = target.atRamPosition(ramPositionMm);
    var q = [for (index in session.manipulator.jointIndices()) snapshot.positions.get(index)];
    var measured = session.manipulator.tcpPose(q);
    var error = desired.translation().sub(measured.translation());
    var rotationError = angularDifference(desired, measured);
    deviationMetres = error.norm();
    angularDeviationRadians = rotationError.norm();
    var sampled:BendFollowObservation = {
      snapshot: snapshot,
      target: desired,
      measured: measured,
      deviationMetres: deviationMetres,
      angularDeviationRadians: angularDeviationRadians,
      commandedVelocity: [],
      limited: [],
      fallback: false,
      qpStatus: null,
      qpIterations: null,
      qpFailures: qpFailures,
      maximumQpIterations: maximumQpIterations
    };
    observation = sampled;
    var targetLinear = Vec3.zero(), targetAngular = Vec3.zero();
    var last = previous, lastTime = previousTime;
    if (last != null && lastTime != null) {
      var dt = Int64.toFloat(now - lastTime) * 1e-9;
      targetLinear = desired.translation().sub(last.translation()).scale(1 / dt);
      targetAngular = angularDifference(desired, last).scale(1 / dt);
    }
    // Follow measured target velocity and correct the measured TCP error.
    var linear = targetLinear.add(desired.translation().sub(measured.translation()).scale(gain));
    var angular = targetAngular.add(angularDifference(desired, measured).scale(gain));
    linear = bounded(linear, maximumLinearSpeed);
    angular = bounded(angular, maximumAngularSpeed);
    var rejected = session.command(new Twist6(linear.x, linear.y, linear.z, angular.x, angular.y, angular.z),
      ++sequence,
      now + Int64.fromFloat(2 * period * 1e9));
    if (rejected != null) throw 'Bend follow command rejected: $rejected';
    previous = desired;
    previousTime = now;
    var tick = session.update();
    var step = tick.step;
    if (step != null) {
      if (step.fallback) qpFailures++;
      if (step.iterations > maximumQpIterations) maximumQpIterations = step.iterations;
    }
    observation = {
      snapshot: sampled.snapshot,
      target: sampled.target,
      measured: sampled.measured,
      deviationMetres: sampled.deviationMetres,
      angularDeviationRadians: sampled.angularDeviationRadians,
      commandedVelocity: tick.velocity.copy(),
      limited: step == null ? [] : step.limited.copy(),
      fallback: step == null ? false : step.fallback,
      qpStatus: step == null ? null : step.qpStatus,
      qpIterations: step == null ? null : step.iterations,
      qpFailures: qpFailures,
      maximumQpIterations: maximumQpIterations
    };
  }

  /** Keep ticking the stopped session until its execution stream has braked to rest. */
  public function stop():Void {
    session.stop();
    previous = null;
    previousTime = null;
  }

  public function brake():Bool {
    var tick = session.update();
    return tick.atRest;
  }

  /**
   * Discard queued registration creep through the robot's controlled abort, retaining
   * process outputs whose declared stop policy keeps the gripper or vacuum engaged.
   */
  public function halt():Void {
    stop();
    session.robot.submit(RobotCommand.Abort);
  }

  /** The controller must acknowledge the abort and the actual joints must settle. */
  public function halted():Bool {
    var snapshot = session.robot.snapshot();
    return snapshot.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE && !snapshot.trajectoryActive
      && session.isMeasuredAtRest();
  }

  /** Release the servo solver after braking has completed. */
  public function dispose():Void session.dispose();

  static function bounded(value:Vec3, maximum:Float):Vec3 {
    var length = value.norm();
    return length > maximum ? value.scale(maximum / length) : value;
  }

  /** Shortest rotation vector in the shared base frame, including the 180 degree limit. */
  static function angularDifference(target:Transform3, source:Transform3):Vec3 {
    var delta = target.rotation().multiply(source.rotation().conjugate());
    var sign = delta.w < 0 ? -1.0 : 1.0;
    var vector = new Vec3(sign * delta.x, sign * delta.y, sign * delta.z), sine = vector.norm();
    return sine <= 1e-12 ? vector.scale(2) : vector.scale(2 * Math.atan2(sine, sign * delta.w) / sine);
  }
}
