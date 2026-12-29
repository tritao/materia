package materia.process;

import RobotKitRuntime;
import materia.motion.kinematics.Twist6;
import materia.motion.robot.ServoSession;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.process.perception.LaserSeamTracker;
import materia.robot.core.RobotCommand;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;

/** Optional joint-root reference, lookahead trajectory, and process-event callbacks for `WeldTrackingMotion.update`. */
typedef WeldTrackingUpdateOptions = {
  ?jointReference:Vec3,
  ?plannedReference:(Float) -> WeldTrackingReference,
  ?queuedEvents:(Float, Float) -> Array<materia.robot.execution.ProcessTimedEvent>
}

struct WeldTrackingReference {
  public final pose:Transform3;
  public final linear:Vec3;
  public final angular:Vec3;
}

class WeldTrackingTick {

  public function new(public final capture:LaserProfileCapture, public final correction:Vec3,
      public final positionErrorMeters:Float,
      public final orientationErrorRadians:Float, public final atTarget:Bool) {}
}

/** Observed Cartesian motion owner used for alignment and deposition.
 * References and measured capture context are expressed in the arm base frame.
 * The caller owns process phase/progress; this owner never substitutes a nominal
 * correction when observation fails. */
class WeldTrackingMotion {
  public private(set) var failure:Null<String> = null;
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

  public function new(public final servo:ServoSession, public final tracker:LaserSeamTracker,
      final capture:() -> Null<LaserProfileCapture>) {
    if (servo == null || tracker == null || capture == null)
      throw "Tracking motion needs a servo owner and measured capture source";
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
    return ProcessMotionState(() -> !active && atRest());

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
    final snapshot = servo.robot.snapshot();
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
      angularFeed:Vec3, ?options:WeldTrackingUpdateOptions):Null<WeldTrackingTick> {
    final jointReference = options?.jointReference;
    final plannedReference = options?.plannedReference;
    final queuedEvents = options?.queuedEvents;
    if (failure != null) return null;
    if (!active) throw "Tracking motion has not acquired the arm";
    try {
      final nowNs = servo.nowNs();
      final now = Int64.toFloat(nowNs) * 1e-9;
      final packet = capture();
      if (packet == null || packet.profile.captureTime + 1e-9 < startedAt) {
        if (observed || now - startedAt > 2 * tracker.maxAgeSeconds)
          throw "Missing fresh laser observation for tracking motion";
        // Wait at rest for the first capture made after acquisition, with arc off.
        return null;
      }
      tracker.receive(packet, now);
      final measured = tracker.measure(now, jointReference ?? reference.translation(), tangent,
        faceA, faceB);
      observed = true;
      final snapshot = servo.robot.snapshot();
      final q = [for (index in indices) snapshot.positions.get(index)];
      final actual = servo.manipulator.tcpPose(q);
      final target = reference.translation().add(measured.correction);
      final error = target.sub(actual.translation());
      if (error.norm() > MAX_POSITION_ERROR) throw "Tracking motion exceeds its position error bound";
      final rotation = rotationError(reference.rotation(), actual.rotation());
      final linear = linearFeed.add(bounded(error.scale(POSITION_GAIN), MAX_FEEDBACK_SPEED));
      final angular = angularFeed.add(bounded(rotation.scale(ORIENTATION_GAIN), MAX_FEEDBACK_ANGULAR_SPEED));
      final deadline = nowNs + Int64.fromFloat(COMMAND_LIFETIME * 1e9);
      final future = plannedReference;
      final events = queuedEvents;
      final correction = measured.correction;
      final followingError = [for (i in 0...indices.length) q[i] - snapshot.setpointPositions.get(indices[i])];
      final rejected = if (future == null) {
        servo.command(Twist6(linear.x, linear.y, linear.z, angular.x, angular.y, angular.z), ++sequence, deadline);
      } else {
        final futureRef = future;
        final eventsFn = events;
        servo.follow((planned, advance, period) -> {
          final currentEvents = eventsFn;
          if (currentEvents != null) servo.queueEvents(currentEvents(advance, period));
          final desired = futureRef(advance);
          // ServoPlan ramps from the queued velocity to the requested velocity
          // over this period. Its target feed belongs to the interval's end.
          final endFeed = futureRef(advance + period);
          final predicted = servo.manipulator.tcpPose([for (i in 0...planned.length) planned[i] + followingError[i]]);
          final feedback = bounded(desired.pose.translation()
            .add(correction)
            .sub(predicted.translation())
            .scale(POSITION_GAIN), MAX_FEEDBACK_SPEED);
          final spin = bounded(rotationError(desired.pose.rotation(), predicted.rotation()).scale(ORIENTATION_GAIN),
            MAX_FEEDBACK_ANGULAR_SPEED);
          final move = endFeed.linear.add(feedback), turn = endFeed.angular.add(spin);
          return Twist6(move.x, move.y, move.z, turn.x, turn.y, turn.z);
        }, ++sequence, deadline);
      };
      if (rejected != null) throw 'Tracking servo command rejected: $rejected';
      servo.update();
      return WeldTrackingTick(packet, measured.correction, error.norm(), rotation.norm(),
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
    final length = value.norm();
    return length > maximum ? value.scale(maximum / length) : value;
  }

  static function rotationError(target:Quat, actual:Quat):Vec3 {
    final delta = target.multiply(actual.conjugate());
    final sign = delta.w < 0 ? -1.0 : 1.0;
    final vector = Vec3(delta.x * sign, delta.y * sign, delta.z * sign);
    final length = vector.norm();
    return length < 1e-12 ? Vec3.zero() : vector.scale(2 * Math.atan2(length, delta.w * sign) / length);
  }
}
