package processkit;

import motionkit.kinematics.Twist6;
import motionkit.robot.ServoSession;
import processkit.perception.ContactSearch;
import robotkit.core.SensorFrame;
import spatialkit.Vec3;
import std.Int64;

/** Executes one prepared arc-off probe through the arm's exclusive servo owner. */
class ContactSearchRunner {
  public final servo:ServoSession;
  public final search:ContactSearch;
  public final sensor:String;
  public private(set) var stopped:Bool = false;
  var sequence = 0;
  var previous:Null<Int64> = null;
  var stopDeadline:Null<Int64> = null;
  final mappings:Null<robotkit.time.ClockMappings>;
  final sourceClock:String;

  /** A fresh servo session takes over after the caller approaches the CAD region with arc and wire off. */
  public function new(servo:ServoSession,
      sensor:String,
      direction:Vec3,
      distance:Float,
      speed:Float,
      maxAgeSeconds:Float = 0.02,
      lateralTolerance:Float = 0.002,
      contactOffset:Float = 0.0,
      ?mappings:robotkit.time.ClockMappings,
      sensorKind:String = processkit.tool.WeldSensor.KIND,
      coordinateFrame:String = "root",
      calibratedError:Float = 0.0,
      maximumOvershoot:Float = 0.0) {
    if (servo == null
      || sensor == null || sensor == "") {
      throw "Contact search runner needs a servo owner and the torch sensor";
    }
    if (servo.robot.snapshot().trajectoryActive) throw "Contact search cannot take over an active motion program";
    this.servo = servo;
    this.sensor = sensor;
    this.mappings = mappings;
    var snapshot = servo.robot.snapshot();
    sourceClock = snapshot.sourceClockId;
    var joints = [for (index in servo.manipulator.jointIndices()) snapshot.positions.get(index)];
    search = new ContactSearch(servo.manipulator.tcpPose(joints).translation(),
      direction,
      distance,
      speed,
      maxAgeSeconds,
      lateralTolerance,
      contactOffset,
      sensorKind,
      coordinateFrame,
      calibratedError,
      maximumOvershoot);
  }

  /** Contact is captured before braking from measured FK, rather than the stopping setpoint. */
  public function update():Void {
    if (stopped) return;
    var snapshot = servo.robot.snapshot();
    var now = snapshot.sourceTimestampNs;
    if (snapshot.sourceClockId == sourceClock && previous != null && now == previous) return;
    previous = now;
    try {
      if (snapshot.sourceClockId != sourceClock) throw "Contact search joint clock changed epoch";
      var joints = [for (index in servo.manipulator.jointIndices()) snapshot.positions.get(index)];
      var point = servo.manipulator.tcpPose(joints).translation();
      var frame:Null<SensorFrame> = null;
      for (index in 0...snapshot.sensors.length) {
        var candidate = snapshot.sensors.get(index);
        if (candidate.sensorId == sensor) frame = candidate;
      }
      search.observe(now, snapshot.sourceClockId, point, frame, mappings);
      if (search.running()) {
        var velocity = search.velocity();
        sequence++;
        var rejected = servo.command(new Twist6(velocity.x, velocity.y, velocity.z, 0, 0, 0),
          sequence,
          now + search.maxAgeNs);
        if (rejected != null) throw 'Contact search servo command rejected: $rejected';
      } else {
        servo.stop();
      }
      if (!search.running() && stopDeadline == null) {
        var brakeSeconds = 0.0;
        var indices = servo.manipulator.jointIndices();
        for (joint in 0...indices.length) {
          var acceleration = servo.manipulator.group.limitsOf(joint).maxAcceleration;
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
      var tick = servo.update();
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
