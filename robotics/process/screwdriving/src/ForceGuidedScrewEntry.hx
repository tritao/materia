package materia.process.screwdriving;

import materia.motion.robot.CartesianAdmittance;
import materia.motion.robot.ServoSession;
import materia.process.screwdriving.ScrewEntryController.ScrewEntryLimits;
import materia.process.screwdriving.ScrewEntryController.ScrewEntryPhase;
import materia.robot.core.ForceTorqueMeasurement;
import materia.robot.core.SensorFrame;
import materia.robot.spatial.SpatialOps;
import materia.robot.spatial.Wrench3;
import materia.robot.time.ClockMappings;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Force/torque sensor identity, transform and clock freshness bounds for `ForceGuidedScrewEntry`. */
typedef ForceGuidedScrewEntrySensor = {
  sensorId:String,
  sensorFrame:String,
  tcpFromSensor:Transform3,
  maximumAgeNs:Int64,
  ?mappings:ClockMappings
};

/** Hard safety, travel, runtime and registered search-region bounds for `ForceGuidedScrewEntry`. */
typedef ForceGuidedScrewEntryBounds = {
  depthTolerance:Float,
  maximumForceN:Float,
  maximumTorqueNm:Float,
  maximumTravelMeters:Float,
  maximumTravelRadians:Float,
  maximumRunSeconds:Float,
  regionHalfU:Float,
  regionHalfV:Float
};

/** Compliant feed slide joint and axis at the TCP. */
typedef ForceGuidedScrewEntryFeed = {
  joint:Int,
  axisAtTcp:Vec3
};

/**
 * Runs a `ScrewEntryController` over a `ServoSession` on fresh force/torque samples. This side owns what the
 * controller does not: the robot and sensor clocks, sample freshness and ordering, the sensor-to-TCP transform, the
 * measured travel, force, torque and run-time hard stops, and bringing the arm to rest before reporting. The
 * controller is made at `start`, when the measured approach pose fixes how deep the CAD entry plane lies.
 */
class ForceGuidedScrewEntry implements ScrewEntrySearch {
  /** The CAD entry pose in the robot root: x and y span the hole plane, z advances into the hole. */
  public final entry:Transform3;
  public final depthTolerance:Float;
  public final sensorId:String;
  public final sensorFrame:String;
  public final tcpFromSensor:Transform3;
  public final maximumAgeNs:Int64;
  public final maximumForceN:Float;
  public final maximumTorqueNm:Float;
  public final maximumTravelMeters:Float;
  public final maximumTravelRadians:Float;
  public final maximumRunSeconds:Float;
  public private(set) var controller:Null<ScrewEntryController> = null;
  /** The tool's compliant feed: its robot joint and its axis at the TCP; the measured tip includes its travel. */
  public final feed:Null<ForceGuidedScrewEntryFeed>;
  /** Lateral reach of the registered region around the approach axis. */
  public final regionHalfU:Float;
  public final regionHalfV:Float;
  final mappings:Null<ClockMappings>;
  public private(set) var complete:Bool = false;
  public private(set) var failure:Null<String> = null;
  /** Peak measured force during this search, excluding later fastening loads. */
  public private(set) var peakForceN:Float = 0.0;
  public private(set) var lastMeasurement:Null<ForceTorqueMeasurement> = null;
  /** The measured TCP at rest after a seated entry. */
  public private(set) var measuredEntry:Null<Transform3> = null;
  var contactEntry:Null<Transform3> = null;
  var handoffEntry:Null<Transform3> = null;
  var active = false;
  var stopping = false;
  var sourceClock = "";
  var sensorClock:Null<String> = null;
  var startNs:Int64 = Int64.ofInt(0);
  var previousUpdateNs:Int64 = Int64.ofInt(0);
  var previousSequence:Null<Int64> = null;
  var previousSampleNs:Null<Int64> = null;
  var previousControlNs:Null<Int64> = null;
  var commandSequence = 0;
  /** The measured TCP when the search started: the approach pose. */
  public private(set) var origin:Null<Transform3> = null;

  /** `tcp_T_sensor` from the two frames' poses in their shared link. */
  public static function sensorTransformAtTcp(linkFromSensor:Transform3, linkFromTcp:Transform3):Transform3 {
    if (linkFromSensor == null
      || linkFromTcp == null) {
      throw "Force/torque conversion needs the mounted sensor and screwdriver TCP frames";
    }
    return linkFromTcp.inverse().compose(linkFromSensor);
  }

  public function new(public final servo:ServoSession,
      public final limits:ScrewEntryLimits,
      final admittance:CartesianAdmittance,
      entry:Transform3,
      sensor:ForceGuidedScrewEntrySensor,
      bounds:ForceGuidedScrewEntryBounds,
      ?feed:ForceGuidedScrewEntryFeed) {
    function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
    if (servo == null || limits == null || admittance == null || entry == null || sensor == null || bounds == null
      || sensor.sensorId == null || sensor.sensorId == "" || sensor.sensorFrame == null || sensor.sensorFrame == ""
      || sensor.tcpFromSensor == null || Int64.compare(sensor.maximumAgeNs, Int64.ofInt(0)) <= 0
      || !positive(bounds.maximumForceN) || bounds.maximumForceN <= limits.contactForceN
      || !positive(bounds.maximumTorqueNm)
      || !positive(bounds.maximumTravelMeters) || !positive(bounds.maximumTravelRadians)
      || !positive(bounds.maximumRunSeconds)
      || !positive(bounds.regionHalfU) || !positive(bounds.regionHalfV)
      || limits.spiralRadius + limits.trackingTolerance > Math.min(bounds.regionHalfU,
      bounds.regionHalfV)) {
      throw "Force-guided screw entry needs explicit sensor, freshness, force, travel, time and region bounds";
    }
    if (servo.robot.snapshot().trajectoryActive)
      throw "Force-guided screw entry cannot take over an active motion program";
    this.entry = entry;
    this.depthTolerance = bounds.depthTolerance;
    this.sensorId = sensor.sensorId;
    this.sensorFrame = sensor.sensorFrame;
    this.tcpFromSensor = sensor.tcpFromSensor;
    this.maximumAgeNs = sensor.maximumAgeNs;
    this.maximumForceN = bounds.maximumForceN;
    this.maximumTorqueNm = bounds.maximumTorqueNm;
    this.maximumTravelMeters = bounds.maximumTravelMeters;
    this.maximumTravelRadians = bounds.maximumTravelRadians;
    this.maximumRunSeconds = bounds.maximumRunSeconds;
    this.regionHalfU = bounds.regionHalfU;
    this.regionHalfV = bounds.regionHalfV;
    this.mappings = sensor.mappings;
    this.feed = feed;
  }

  public function start():Void {
    if (active || complete || failure != null) throw "Force-guided screw entry cannot be reused";
    final snapshot = servo.robot.snapshot();
    if (snapshot.sourceClockId == null || snapshot.sourceClockId == "" || snapshot.sourceClockId
      == "unspecified") {
      throw "Force-guided screw entry needs the robot's identified monotonic source clock";
    }
    sourceClock = snapshot.sourceClockId;
    startNs = snapshot.sourceTimestampNs;
    previousUpdateNs = startNs;
    final start = tip(snapshot);
    final axisU = entry.transformVectorVec(Vec3(1, 0, 0)).normalized();
    final axisV = entry.transformVectorVec(Vec3(0, 1, 0)).normalized();
    final depth = entry.translation().sub(start.translation()).dot(axisU.cross(axisV));
    controller = ScrewEntryController(limits, axisU, axisV, depth, depthTolerance, admittance);
    origin = start;
    active = true;
  }

  public function running():Bool return active;
  public function isComplete():Bool return complete;
  public function failureReason():Null<String> return failure;
  /** Located insertion datum for the checked engage move, available only after the arm stops. */
  public function entryPose():Null<Transform3> return complete ? handoffEntry : null;

  /**
   * Braking a queued servo stream can carry the bit sideways after insertion. That coast is not a new hole
   * measurement. Retain the observed insertion location in the registered hole plane; use the stopped axial
   * position so the following compression move does not double-count travel already made while stopping.
   * The actual stopped pose remains `measuredEntry`; this result is a target, not an observation.
   */
  public static function handoffTarget(contact:Transform3, stopped:Transform3, registered:Transform3):Transform3 {
    if (contact == null || stopped == null
      || registered == null) {
      throw "Screw handoff needs insertion, stopped and registered poses";
    }
    final normal = registered.transformVectorVec(Vec3(0, 0, 1)).normalized();
    final axial = stopped.translation().sub(contact.translation()).dot(normal);
    return Transform3.from(contact.translation().add(normal.scale(axial)), stopped.rotation());
  }

  /** Read one robot snapshot and, on a fresh force/torque sample, run one control step. */
  public function update(screwHeld:Bool):Void {
    if (!active) return;
    final snapshot = servo.robot.snapshot();
    final now = snapshot.sourceTimestampNs;
    if (snapshot.sourceClockId != sourceClock) {
      // The joint observations no longer share the search's clock; stop with what the robot reports.
      requestStop("robot clock changed epoch during the screw entry");
      try servo.robot.stop(materia.robot.core.StopMode.Normal) catch (_:Exception) {}
      if (atRest(snapshot)) active = false;
      return;
    }
    if (now < previousUpdateNs) {
      requestStop("robot clock moved backwards during the screw entry");
      brake(snapshot);
      return;
    }
    if (now == previousUpdateNs) return;
    final dt = Int64.toFloat(Int64.sub(now, previousUpdateNs)) * 1e-9;
    previousUpdateNs = now;
    if (Int64.toFloat(Int64.sub(now, startNs)) * 1e-9 > maximumRunSeconds) {
      requestStop('screw entry exceeded its ${maximumRunSeconds} s run bound in ${controller?.phase}');
      brake(snapshot);
      return;
    }
    if (stopping) {
      brake(snapshot);
      return;
    }
    if (!screwHeld) {
      requestStop("screwdriver lost the held screw during the entry search");
      brake(snapshot);
      return;
    }
    try {
      final measurement = freshSample(snapshot, now);
      if (measurement == null) {
        servo.update();
        return;
      }
      final tcp = tip(snapshot);
      final start = origin;
      final control = controller;
      if (start == null || control == null) throw "screw entry lost its approach origin";
      final displacement = tcp.translation().sub(start.translation());
      final travel = displacement.norm();
      if (travel
        > maximumTravelMeters) {
        throw 'screw entry exhausted its measured TCP travel: ${travel} m > ${maximumTravelMeters} m';
      }
      final angle = tcp.rotation().angularDistance(start.rotation());
      if (angle
        > maximumTravelRadians) {
        throw 'screw entry exhausted its measured TCP rotation: ${angle} rad > ${maximumTravelRadians} rad';
      }
      final u = displacement.dot(control.axisU);
      final v = displacement.dot(control.axisV);
      if (Math.abs(u) > regionHalfU
        || Math.abs(v) > regionHalfV) {
        throw 'screw TCP left the registered search region at ${u} m, ${v} m';
      }
      final wrench = SpatialOps.transformWrench(Transform3.from(Vec3.zero(),
        tcp.rotation()), SpatialOps.transformWrench(tcpFromSensor, measurement.wrench));
      final force = wrench.force.norm();
      final torque = wrench.torque.norm();
      if (force > peakForceN) peakForceN = force;
      if (force > maximumForceN) {
        final f = wrench.force;
        final slide = feed;
        throw 'screw entry measured ${force} N, above its ${maximumForceN} N bound: '
          + 'u ${f.dot(control.axisU)} N, v ${f.dot(control.axisV)} N, n ${f.dot(control.axisN)} N at depth '
          + '${displacement.dot(control.axisN)} m, feed ${slide == null ? 0.0 : snapshot.positions.get(slide.joint)} m';
      }
      if (torque > maximumTorqueNm) throw 'screw entry measured ${torque} N m, above its ${maximumTorqueNm} N m bound';
      // Integrate over the sensor's acquisition period, the time the measured wrench actually covers.
      final controlNs = measurement.robotTimestampNs;
      final previous = previousControlNs;
      final period = previous == null ? dt : Int64.toFloat(Int64.sub(controlNs, previous)) * 1e-9;
      previousControlNs = controlNs;
      final twist = control.step(displacement, wrench, period > 0 ? period : dt);
      switch (control.phase) {
        case Seated:
          contactEntry = tcp;
          requestStop(null);
          brake(snapshot);
          return;
        case Failed:
          requestStop(control.failure);
          brake(snapshot);
          return;
        case Approach, Search, Descend:
      }
      commandSequence++;
      final rejected = servo.command(twist, commandSequence, now + maximumAgeNs);
      if (rejected != null) throw 'screw entry servo command rejected: $rejected';
      servo.update();
    } catch (error:Exception) {
      requestStop('$error');
      brake(snapshot);
    }
  }

  public function cancel():Void if (active) {
    requestStop("screw entry cancelled");
    try servo.robot.stop(materia.robot.core.StopMode.Normal) catch (_:Exception) {}
  }

  /** The newest sample if it is a new acquisition, null when the sensor has not sampled again since the last step. */
  function freshSample(snapshot:materia.robot.core.RobotSnapshot, now:Int64):Null<ForceTorqueMeasurement> {
    var frame:Null<SensorFrame> = null;
    for (index in 0...snapshot.sensors.length) {
      final candidate = snapshot.sensors.get(index);
      if (candidate.sensorId == sensorId) frame = candidate;
    }
    if (frame == null) throw 'force/torque sensor "$sensorId" has no sample frame';
    final measurement = ForceTorqueMeasurement.fromFrame(frame,
      sensorId,
      sensorFrame,
      now,
      sourceClock,
      maximumAgeNs,
      mappings);
    if (sensorClock != null && measurement.sourceClockId
      != sensorClock) {
      throw 'force/torque sensor "$sensorId" changed source clock during the screw entry';
    }
    sensorClock = measurement.sourceClockId;
    final sequence = previousSequence;
    final prevNs = previousSampleNs;
    if (sequence != null) {
      if (measurement.sequence < sequence
        || (measurement.sequence > sequence && prevNs != null && measurement.sourceTimestampNs <= prevNs)) {
        throw 'force/torque sensor "$sensorId" sequence or source time moved backwards';
      }
      if (measurement.sequence == sequence) {
        final last = lastMeasurement;
        if (last == null || measurement.sourceTimestampNs != last.sourceTimestampNs || !sameWrench(measurement.wrench,
          last.wrench)) {
          throw 'force/torque sensor "$sensorId" repeated a sequence with different data';
        }
        return null;
      }
    }
    previousSequence = measurement.sequence;
    previousSampleNs = measurement.sourceTimestampNs;
    lastMeasurement = measurement;
    return measurement;
  }

  function requestStop(reason:Null<String>):Void {
    if (reason != null && failure == null) failure = reason;
    stopping = true;
    servo.stop();
  }

  function atRest(snapshot:materia.robot.core.RobotSnapshot):Bool {
    for (index in servo.manipulator.jointIndices()) {
      if (Math.abs(snapshot.velocities.get(index)) > 1e-5) return false;
    }
    return true;
  }

  function brake(snapshot:materia.robot.core.RobotSnapshot):Void {
    final tick = servo.update();
    if (!tick.atRest || snapshot.trajectoryActive || !atRest(snapshot)) return;
    active = false;
    final stopped = tip(snapshot);
    measuredEntry = stopped;
    final control = controller;
    final contact = contactEntry;
    if (failure == null && control != null && control.phase == Seated && contact != null) {
      handoffEntry = handoffTarget(contact, stopped, entry);
      complete = true;
    } else if (failure == null) failure = "screw entry stopped before seating";
  }

  /** The measured bit tip: the arm's TCP, plus the feed's measured travel when the tool has one. */
  function tip(snapshot:materia.robot.core.RobotSnapshot):Transform3 {
    final tcp =
      servo.manipulator.tcpPose([for (index in servo.manipulator.jointIndices()) snapshot.positions.get(index)]);
    final slide = feed;
    if (slide == null) return tcp;
    final travel = snapshot.positions.get(slide.joint);
    return Transform3.from(tcp.translation().add(tcp.rotation().rotate(slide.axisAtTcp.scale(travel))), tcp.rotation());
  }

  static function sameWrench(left:Wrench3, right:Wrench3):Bool return left.force.x == right.force.x
    && left.force.y == right.force.y && left.force.z == right.force.z
    && left.torque.x == right.torque.x && left.torque.y == right.torque.y && left.torque.z == right.torque.z;
}
