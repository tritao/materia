package materia.process.pressbrake;

import RobotKitRuntime;
import materia.motion.kinematics.Twist6;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.motion.robot.ServoSession;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotSnapshot;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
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

/** Closed-loop Cartesian tracking settings for `BendFollow`, in seconds, m/s and rad/s. */
typedef BendFollowControl = {
  period:Float,
  gain:Float,
  maximumLinearSpeed:Float,
  maximumAngularSpeed:Float
}

/** A measured-ram tool follow, streamed as execution plans with bounded Cartesian feedback. */
class BendFollow implements std.Disposable {
  public final session:ServoSession;
  final period:Float;
  final gain:Float;
  final maximumLinearSpeed:Float;
  final maximumAngularSpeed:Float;
  var qpFailures:Int = 0;
  var maximumQpIterations:Int = 0;
  public private(set) var deviationMetres:Float = 0;
  public private(set) var angularDeviationRadians:Float = 0;
  public private(set) var observation:Null<BendFollowObservation> = null;
  var previous:Null<Transform3> = null;
  var previousTime:Null<Int64> = null;
  var sequence:Int = 0;

  /** Targets and measured TCP poses share the manipulator base frame; speeds are m/s and rad/s. */
  public function new(robot:Robot,
      arm:Manipulator,
      final target:BendFollowTarget,
      plans:ServoPlanOptions,
      control:BendFollowControl) {
    if (target == null || plans == null || control == null)
      throw "Bend follow requires a target and execution-plan streaming options";
    for (value in [control.period, control.gain, control.maximumLinearSpeed, control.maximumAngularSpeed]) {
      if (!Math.isFinite(value) || value <= 0) throw "Bend follow control settings must be finite and positive";
    }
    period = control.period;
    gain = control.gain;
    maximumLinearSpeed = control.maximumLinearSpeed;
    maximumAngularSpeed = control.maximumAngularSpeed;
    // Normalize linear and angular tracking by their declared speed caps.
    // Equal fractional errors then have equal cost instead of mixing metres and radians.
    session = ServoSession(robot, arm, period, 1e-3, 1e-4, plans, maximumLinearSpeed / maximumAngularSpeed);
  }

  /** The robot clock only differentiates measured targets; elapsed time never selects a bend pose. */
  public function update(ramPositionMm:Float):Void {
    final snapshot = session.robot.snapshot();
    final now = snapshot.sourceTimestampNs;
    if (previousTime != null && now <= previousTime) return;
    final desired = target.atRamPosition(ramPositionMm);
    final q = [for (index in session.manipulator.jointIndices()) snapshot.positions.get(index)];
    final measured = session.manipulator.tcpPose(q);
    final error = desired.translation().sub(measured.translation());
    final rotationError = angularDifference(desired, measured);
    deviationMetres = error.norm();
    angularDeviationRadians = rotationError.norm();
    final sampled:BendFollowObservation = {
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
    var targetLinear = Vec3.zero();
    var targetAngular = Vec3.zero();
    final last = previous;
    final lastTime = previousTime;
    if (last != null && lastTime != null) {
      final dt = Int64.toFloat(now - lastTime) * 1e-9;
      targetLinear = desired.translation().sub(last.translation()).scale(1 / dt);
      targetAngular = angularDifference(desired, last).scale(1 / dt);
    }
    // Follow measured target velocity and correct the measured TCP error.
    var linear = targetLinear.add(desired.translation().sub(measured.translation()).scale(gain));
    var angular = targetAngular.add(angularDifference(desired, measured).scale(gain));
    linear = bounded(linear, maximumLinearSpeed);
    angular = bounded(angular, maximumAngularSpeed);
    final rejected = session.command(Twist6(linear.x, linear.y, linear.z, angular.x, angular.y, angular.z),
      ++sequence,
      now + Int64.fromFloat(2 * period * 1e9));
    if (rejected != null) throw 'Bend follow command rejected: $rejected';
    previous = desired;
    previousTime = now;
    final tick = session.update();
    final step = tick.step;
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
      limited: step?.limited?.copy() ?? [],
      fallback: step?.fallback ?? false,
      qpStatus: step?.qpStatus,
      qpIterations: step?.iterations,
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
    final tick = session.update();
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
    final snapshot = session.robot.snapshot();
    return snapshot.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE && !snapshot.trajectoryActive
      && session.isMeasuredAtRest();
  }

  /** Release the servo solver after braking has completed. */
  public function dispose():Void session.dispose();

  static function bounded(value:Vec3, maximum:Float):Vec3 {
    final length = value.norm();
    return length > maximum ? value.scale(maximum / length) : value;
  }

  /** Shortest rotation vector in the shared base frame, including the 180 degree limit. */
  static function angularDifference(target:Transform3, source:Transform3):Vec3 {
    final delta = target.rotation().multiply(source.rotation().conjugate());
    final sign = delta.w < 0 ? -1.0 : 1.0;
    final vector = Vec3(sign * delta.x, sign * delta.y, sign * delta.z);
    final sine = vector.norm();
    return sine <= 1e-12 ? vector.scale(2) : vector.scale(2 * Math.atan2(sine, sign * delta.w) / sine);
  }
}
