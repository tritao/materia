package processkit;

import RobotKitRuntime;
import processkit.ContactProbeRunner.ContactProbeRequest;
import processkit.perception.ContactRegistrationSequence;
import spatialkit.Transform3;
import std.Int64;

/** Execute all contact stages through one exclusive probe owner and expose only a fully accepted work frame. */
class ContactRegistrationRunner {
  public final probe:ContactProbeRunner;
  public final sequence:ContactRegistrationSequence;
  public private(set) var workFrame:Null<Transform3> = null;
  public private(set) var failure:Null<String> = null;
  var active = false;
  var started = false;
  var sourceClock:String = "";
  var startJoints:Null<Array<Float>> = null;
  var acceptedFrame:Null<Transform3> = null;
  var returning = false;
  var betweenStages = false;
  var returnTarget:Null<Array<Float>> = null;
  var pendingProbe:Null<ContactProbeRequest> = null;
  var returnCompletedAt:Null<Int64> = null;
  var returnRestDeadline:Null<Int64> = null;
  var returnHasProgram:Bool = true;

  public function new(probe:ContactProbeRunner, sequence:ContactRegistrationSequence) {
    if (probe == null
      || sequence == null) {
      throw "Contact registration runner needs a probe owner and measured sequence";
    }
    this.probe = probe;
    this.sequence = sequence;
  }
  public function running():Bool return active;
  public function completed():Bool return workFrame != null && failure == null;

  public function start():Void {
    if (started || probe.running()) throw "Contact registration runner needs an idle owner and cannot be reused";
    started = true;
    active = true;
    try {
      var snapshot = probe.motion.robot.snapshot();
      sourceClock = snapshot.sourceClockId;
      startJoints = [for (index in probe.motion.jointIndices) snapshot.positions.get(index)];
      beginStage(sequence.start());
    } catch (error:Exception) fail('$error');
    var probeFailure = probe.failure;
    if (probeFailure != null) fail(probeFailure);
  }

  public function update(dt:Float):Void {
    if (!active) return;
    try {
      if (probe.motion.robot.snapshot().sourceClockId
        != sourceClock) {
        throw "Contact registration joint clock changed epoch";
      }
      if (returning) {
        if (returnHasProgram) {
          probe.motion.update(dt);
          if (probe.motion.failure != null) throw 'Contact registration return failed: ${probe.motion.failure}';
          if (!probe.motion.completed) return;
        }
        var target = returnTarget;
        if (target == null || target.length
          != probe.motion.jointIndices.length) {
          throw "Contact registration return has no valid checked target";
        }
        var snapshot = probe.motion.robot.snapshot();
        var restDeadline = returnRestDeadline;
        var completedAt = returnCompletedAt;
        if (restDeadline == null || completedAt == null) {
          var brakingSeconds = 0.0;
          for (joint in 0...probe.motion.jointIndices.length) {
            brakingSeconds = Math.max(brakingSeconds,
              Math.abs(snapshot.velocities.get(probe.motion.jointIndices[joint]))
              / probe.motion.compiler.maxAcceleration[joint]);
          }
          completedAt = snapshot.sourceTimestampNs;
          restDeadline = snapshot.sourceTimestampNs + Int64.fromFloat((brakingSeconds + 2.0) * 1e9);
          returnCompletedAt = completedAt;
          returnRestDeadline = restDeadline;
        }
        if (snapshot.sourceTimestampNs > restDeadline)
          throw "Contact registration return did not reach observed rest";
        if (snapshot.sourceTimestampNs <= completedAt) return;
        if (snapshot.trajectoryActive || snapshot.trajectoryQueueDepth > 0
          || snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_IDLE) {
          return;
        }
        // The native program's end is a setpoint event. Publish its work frame
        // only after a fresh encoder sample confirms the contact owner's rest.
        for (index in probe.motion.jointIndices) {
          if (Math.abs(snapshot.velocities.get(index)) > 1e-5) return;
        }
        for (joint in 0...target.length) {
          if (Math.abs(snapshot.positions.get(probe.motion.jointIndices[joint])
            - target[joint])
            > 0.005) {
            throw 'Contact registration return missed joint ${probe.motion.jointIndices[joint]}';
          }
        }
        if (betweenStages) {
          betweenStages = false;
          returning = false;
          returnTarget = null;
          var request = pendingProbe;
          if (request == null) throw "Contact registration entry lost its prepared probe";
          pendingProbe = null;
          probe.start(request);
          if (probe.failure != null) throw probe.failure;
          return;
        }
        workFrame = acceptedFrame;
        acceptedFrame = null;
        returning = false;
        returnTarget = null;
        active = false;
        return;
      }
      probe.update(dt);
      if (probe.failure != null) throw probe.failure;
      if (!probe.completed()) return;
      var measurement = probe.contactMeasurement;
      if (measurement == null || measurement.sensorId != probe.sensor
        || measurement.sensorKind != probe.sensorKind || measurement.coordinateFrame != probe.coordinateFrame) {
        throw "Contact registration lost the identified, framed measurement from its selected probe sensor";
      }
      var next = sequence.observeMeasurement(measurement);
      if (next != null) {
        probe.start(next);
        if (probe.failure != null) throw probe.failure;
      } else if (sequence.stageTransitionPending) {
        beginStage(sequence.selectNextStage());
      } else {
        var registrationResult = sequence.result;
        if (registrationResult == null) throw "Contact registration finished without a result";
        acceptedFrame = registrationResult.require();
        var current = [for (index in probe.motion.jointIndices) probe.motion.robot.snapshot().positions.get(index)];
        var target = startJoints;
        if (target == null) throw "Contact registration lost its saved starting posture";
        var moved = false;
        for (joint in 0...target.length) {
          if (Math.abs(current[joint] - target[joint]) > 1e-12) moved = true;
        }
        if (!moved) {
          // Even an unchanged posture needs a fresh observed-rest handoff.
          returnTarget = target.copy();
          returning = true;
          returnHasProgram = false;
          returnCompletedAt = null;
          returnRestDeadline = null;
        } else {
          // A contact sequence is a measurement operation. Restore its measured
          // start through the same collision-aware planner before publishing the
          // frame, so later authored welding motions begin at their planned pose.
          var restore = probe.planner.approachJoints(target, current);
          probe.motion.reset();
          probe.motion.run(restore.program);
          returnTarget = target.copy();
          returnHasProgram = true;
          returnCompletedAt = null;
          returnRestDeadline = null;
          returning = true;
        }
      }
    } catch (error:Exception) fail('$error');
  }
  function beginStage(request:ContactProbeRequest):Void {
    var stage = sequence.activeStage();
    final start = startJoints;
    if (stage == null || start == null) throw "Contact registration stage has no checked entry";
    var entry = stage.entryJoints;
    var target:Array<Float> = entry ?? start.copy();
    var snapshot = probe.motion.robot.snapshot();
    var current = [for (index in probe.motion.jointIndices) snapshot.positions.get(index)];
    if (target.length != current.length) throw "Contact registration entry has the wrong joint count";
    var moved = false;
    for (joint in 0...target.length) {
      if (Math.abs(current[joint] - target[joint]) > 1e-12) moved = true;
    }
    if (!moved) {
      probe.start(request);
      if (probe.failure != null) throw probe.failure;
      return;
    }
    var approach = probe.planner.approachJoints(target, current);
    probe.motion.reset();
    probe.motion.run(approach.program);
    pendingProbe = request;
    returnTarget = target.copy();
    returnHasProgram = true;
    returnCompletedAt = null;
    returnRestDeadline = null;
    returning = true;
    betweenStages = true;
  }
  public function cancel():Void if (active) fail("contact registration cancelled");
  function fail(reason:String):Void {
    probe.cancel();
    workFrame = null;
    failure = reason;
    active = false;
    if (returning) {
      try probe.motion.robot.stop(robotkit.core.StopMode.Normal) catch (_:Exception) {}
      try probe.motion.abort() catch (_:Exception) {}
    }
    acceptedFrame = null;
    returning = false;
    betweenStages = false;
    returnTarget = null;
    pendingProbe = null;
  }
}
