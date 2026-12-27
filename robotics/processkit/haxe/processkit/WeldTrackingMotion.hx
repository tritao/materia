package processkit;

import RobotKitRuntime;
import motionkit.kinematics.Twist6;
import motionkit.robot.ServoSession;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;
import processkit.perception.LaserSeamTracker;
import robotkit.core.RobotCommand;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;

struct WeldTrackingReference {
  public final pose:Transform3;
  public final linear:Vec3;
  public final angular:Vec3;
}

class WeldTrackingTick {
  public final capture:LaserProfileCapture;
  public final correction:Vec3;
  public final positionErrorMeters:Float;
  public final orientationErrorRadians:Float;
  public final atTarget:Bool;

  public function new(capture:LaserProfileCapture, correction:Vec3, positionErrorMeters:Float,
      orientationErrorRadians:Float, atTarget:Bool) {
    this.capture = capture;
    this.correction = correction;
    this.positionErrorMeters = positionErrorMeters;
    this.orientationErrorRadians = orientationErrorRadians;
    this.atTarget = atTarget;
  }
}

/** Observed Cartesian motion owner used for alignment and deposition.
 * References and measured capture context are expressed in the arm base frame.
 * The caller owns process phase/progress; this owner never substitutes a nominal
 * correction when observation fails. */
class WeldTrackingMotion {
  public final servo:ServoSession;
  public final tracker:LaserSeamTracker;
  public private(set) var failure:Null<String> = null;
  final capture:() -> Null<LaserProfileCapture>;
  final indices:ReadonlyArray<Int>;
  var sequence:Int = 0;
  var startedAt:Float = -1;
  var observed:Bool = false;
  var active:Bool = false;
  public static inline final POSITION_GAIN:Float = 6.0;
  public static inline final ORIENTATION_GAIN:Float = 4.0;
  public static inline final MAX_FEEDBACK_SPEED:Float = 0.01;
  public static inline final MAX_FEEDBACK_ANGULAR_SPEED:Float = 0.5;
  public static inline final MAX_POSITION_ERROR:Float = 0.01;
  public static inline final POSITION_TOLERANCE:Float = 0.00005;
  public static inline final ORIENTATION_TOLERANCE:Float = 0.002;
  public static inline final COMMAND_LIFETIME:Float = 0.05;

  public function new(servo:ServoSession, tracker:LaserSeamTracker, capture:() -> Null<LaserProfileCapture>) {
    if (servo == null || tracker == null || capture == null)
      throw "Tracking motion needs a servo owner and measured capture source";
    this.servo = servo;
    this.tracker = tracker;
    this.capture = capture;
    indices = servo.manipulator.jointIndices();
  }

  /** Acquire only after the previous queued motion is observed stopped. */
  public function start():Void {
    if (active || !atRest()) throw "Tracking motion requires an observed-rest handoff";
    failure = null;
    observed = false;
    tracker.reset();
    active = true;
    startedAt = Int64.toFloat(servo.nowNs()) * 1e-9;
  }

  public function ownsMotion():Bool return active;

  /** The process can recover only after this logical owner released the arm and it is observed stopped. */
  public function processMotionState():ProcessMotionState
    return new ProcessMotionState(() -> !active && atRest());

  /** Release after process shutdown; the same native owner cuts outputs and brakes. */
  public function stop():Void {
    active = false;
    servo.stop();
    servo.robot.submit(RobotCommand.Abort);
  }

  /** Normal wire-off handoff: finish certified servo braking without issuing a
   * stop command that would cut the arc before the checked burnback motion. */
  public function beginRelease():Void {
    if (!active || failure != null) throw "Only healthy tracking motion can release normally";
    servo.stop();
  }

  public function releaseUpdate():Bool {
    if (!active || failure != null) throw "Tracking release has no healthy motion owner";
    servo.update();
    if (!atRest()) return false;
    active = false;
    return true;
  }

  public function atRest():Bool {
    var snapshot = servo.robot.snapshot();
    if (snapshot.trajectoryActive || snapshot.trajectoryQueueDepth > 0
      || snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_IDLE) {
      return false;
    }
    for (index in indices) {
      if (Math.abs(snapshot.velocities.get(index)) > 1e-4) return false;
    }
    return true;
  }

  /** Zero feed aligns the measured start; deposition supplies the intended
   * feed and full orientation. MotionKit enforces joint velocity/acceleration. */
  public function update(reference:Transform3, tangent:Vec3, faceA:Vec3, faceB:Vec3, linearFeed:Vec3,
      angularFeed:Vec3, ?jointReference:Vec3, ?plannedReference:(Float) -> WeldTrackingReference,
      ?queuedEvents:(Float, Float) -> Array<robotkit.execution.ProcessTimedEvent>):Null<WeldTrackingTick> {
    if (failure != null) return null;
    if (!active) throw "Tracking motion has not acquired the arm";
    try {
      var nowNs = servo.nowNs(), now = Int64.toFloat(nowNs) * 1e-9;
      var packet = capture();
      if (packet == null || packet.profile.captureTime + 1e-9 < startedAt) {
        if (observed || now - startedAt > 2 * tracker.maxAgeSeconds)
          throw "Missing fresh laser observation for tracking motion";
        // Wait at rest for the first capture made after acquisition, with arc off.
        return null;
      }
      tracker.receive(packet, now);
      var measured = tracker.measure(now, jointReference ?? reference.translation(), tangent,
        faceA, faceB);
      observed = true;
      var snapshot = servo.robot.snapshot();
      var q = [for (index in indices) snapshot.positions.get(index)];
      var actual = servo.manipulator.tcpPose(q);
      var target = reference.translation().add(measured.correction);
      var error = target.sub(actual.translation());
      if (error.norm() > MAX_POSITION_ERROR) throw "Tracking motion exceeds its position error bound";
      var rotation = rotationError(reference.rotation(), actual.rotation());
      var linear = linearFeed.add(bounded(error.scale(POSITION_GAIN), MAX_FEEDBACK_SPEED));
      var angular = angularFeed.add(bounded(rotation.scale(ORIENTATION_GAIN), MAX_FEEDBACK_ANGULAR_SPEED));
      var deadline = nowNs + Int64.fromFloat(COMMAND_LIFETIME * 1e9);
      var future = plannedReference;
      var events = queuedEvents;
      var correction = measured.correction;
      var followingError = [for (i in 0...indices.length) q[i] - snapshot.setpointPositions.get(indices[i])];
      var rejected = if (future == null) {
        servo.command(new Twist6(linear.x, linear.y, linear.z, angular.x, angular.y, angular.z), ++sequence, deadline);
      } else {
        final futureRef = future;
        final eventsFn = events;
        servo.follow((planned, advance, period) -> {
          var currentEvents = eventsFn;
          if (currentEvents != null) servo.queueEvents(currentEvents(advance, period));
          var desired = futureRef(advance);
          // ServoPlan ramps from the queued velocity to the requested velocity
          // over this period. Its target feed belongs to the interval's end.
          var endFeed = futureRef(advance + period);
          var predicted = servo.manipulator.tcpPose([for (i in 0...planned.length) planned[i] + followingError[i]]);
          var feedback = bounded(desired.pose.translation()
            .add(correction)
            .sub(predicted.translation())
            .scale(POSITION_GAIN), MAX_FEEDBACK_SPEED);
          var spin = bounded(rotationError(desired.pose.rotation(), predicted.rotation()).scale(ORIENTATION_GAIN),
            MAX_FEEDBACK_ANGULAR_SPEED);
          var move = endFeed.linear.add(feedback), turn = endFeed.angular.add(spin);
          return new Twist6(move.x, move.y, move.z, turn.x, turn.y, turn.z);
        }, ++sequence, deadline);
      };
      if (rejected != null) throw 'Tracking servo command rejected: $rejected';
      servo.update();
      return new WeldTrackingTick(packet, measured.correction, error.norm(), rotation.norm(),
        error.norm() <= POSITION_TOLERANCE && rotation.norm() <= ORIENTATION_TOLERANCE);
    } catch (error:Exception) {
      abort('$error');
      return null;
    }
  }

  /** Abort requests tool cutoff on the next native control cycle and leaves braking to that
   * same owner. Do not append servo chunks while its abort brake runs. */
  public function abort(message:String):Void {
    failure = message;
    stop();
  }

  static function bounded(value:Vec3, maximum:Float):Vec3 {
    var length = value.norm();
    return length > maximum ? value.scale(maximum / length) : value;
  }

  static function rotationError(target:Quat, actual:Quat):Vec3 {
    var delta = target.multiply(actual.conjugate());
    var sign = delta.w < 0 ? -1.0 : 1.0;
    var vector = new Vec3(delta.x * sign, delta.y * sign, delta.z * sign), length = vector.norm();
    return length < 1e-12 ? Vec3.zero() : vector.scale(2 * Math.atan2(length, delta.w * sign) / length);
  }
}
