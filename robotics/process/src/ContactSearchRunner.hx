package materia.process;

import materia.motion.kinematics.Twist6;
import materia.motion.robot.ServoSession;
import materia.process.perception.ContactSearch;
import materia.robot.core.SensorFrame;
import materia.spatial.Vec3;
import std.Int64;

/** Optional freshness, corridor, clock, and calibration settings for `ContactSearchRunner`. */
typedef ContactSearchRunnerOptions = {
  ?maxAgeSeconds:Float,
  ?lateralTolerance:Float,
  ?contactOffset:Float,
  ?mappings:materia.robot.time.ClockMappings,
  ?sensorKind:String,
  ?coordinateFrame:String,
  ?calibratedError:Float,
  ?maximumOvershoot:Float
}

/** Executes one prepared arc-off probe through the arm's exclusive servo owner. */
class ContactSearchRunner {
  public final search:ContactSearch;
  public private(set) var stopped:Bool = false;
  var sequence = 0;
  var previous:Null<Int64> = null;
  var stopDeadline:Null<Int64> = null;
  final mappings:Null<materia.robot.time.ClockMappings>;
  final sourceClock:String;

  /** A fresh servo session takes over after the caller approaches the CAD region with arc and wire off. */
  public function new(public final servo:ServoSession,
      public final sensor:String,
      direction:Vec3,
      distance:Float,
      speed:Float,
      ?options:ContactSearchRunnerOptions) {
    if (servo == null
      || sensor == null || sensor == "") {
      throw "Contact search runner needs a servo owner and the torch sensor";
    }
    if (servo.robot.snapshot().trajectoryActive) throw "Contact search cannot take over an active motion program";
    this.mappings = options?.mappings;
    final snapshot = servo.robot.snapshot();
    sourceClock = snapshot.sourceClockId;
    final joints = [for (index in servo.manipulator.jointIndices()) snapshot.positions.get(index)];
    search = ContactSearch(servo.manipulator.tcpPose(joints).translation(),
      direction,
      distance,
      speed,
      options == null ? null : {
        maxAgeSeconds: options.maxAgeSeconds,
        lateralTolerance: options.lateralTolerance,
        contactOffset: options.contactOffset,
        sensorKind: options.sensorKind,
        coordinateFrame: options.coordinateFrame,
        calibratedError: options.calibratedError,
        maximumOvershoot: options.maximumOvershoot
      });
  }

  /** Contact is captured before braking from measured FK, rather than the stopping setpoint. */
  public function update():Void {
    if (stopped) return;
    final snapshot = servo.robot.snapshot();
    final now = snapshot.sourceTimestampNs;
    if (snapshot.sourceClockId == sourceClock && previous != null && now == previous) return;
    previous = now;
    try {
      if (snapshot.sourceClockId != sourceClock) throw "Contact search joint clock changed epoch";
      final joints = [for (index in servo.manipulator.jointIndices()) snapshot.positions.get(index)];
      final point = servo.manipulator.tcpPose(joints).translation();
      var frame:Null<SensorFrame> = null;
      for (index in 0...snapshot.sensors.length) {
        final candidate = snapshot.sensors.get(index);
        if (candidate.sensorId == sensor) frame = candidate;
      }
      search.observe(now, snapshot.sourceClockId, point, frame, mappings);
      if (search.running()) {
        final velocity = search.velocity();
        sequence++;
        final rejected = servo.command(Twist6(velocity.x, velocity.y, velocity.z, 0, 0, 0),
          sequence,
          now + search.maxAgeNs);
        if (rejected != null) throw 'Contact search servo command rejected: $rejected';
      } else {
        servo.stop();
      }
      if (!search.running() && stopDeadline == null) {
        var brakeSeconds = 0.0;
        final indices = servo.manipulator.jointIndices();
        for (joint in 0...indices.length) {
          final acceleration = servo.manipulator.group.limitsOf(joint).maxAcceleration;
          if (acceleration != null && Math.isFinite(acceleration)
            && acceleration > 0) {
            brakeSeconds = Math.max(brakeSeconds,
              Math.abs(snapshot.velocities.get(indices[joint])) / acceleration);
          }
        }
        stopDeadline = now + Int64.fromFloat((brakeSeconds + 2.0) * 1e9);
      }
      if (stopDeadline != null
        && now > stopDeadline) {
        throw "Contact search did not reach observed rest within its braking bound";
      }
      final tick = servo.update();
      var observedRest = !snapshot.trajectoryActive;
      for (index in servo.manipulator.jointIndices()) {
        if (Math.abs(snapshot.velocities.get(index))
          > 1e-5) {
          observedRest = false;
        }
      }
      // Submitted zeros take effect on the next owner tick. A program may take over only after rest is observed.
      if (!search.running() && tick.atRest && observedRest) stopped = true;
    } catch (error:Exception) {
      search.cancel();
      servo.stop();
      throw error;
    }
  }

  public function cancel():Void {
    search.cancel();
    servo.stop();
  }
  public function completed():Bool return stopped && search.contact != null && search.failure == null;
}
