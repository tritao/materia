package materia.process;

import materia.motion.event.EventValue;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ServoSession;
import materia.process.WelderProcessDevice.WelderChannels;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.core.StopMode;
import materia.robot.manipulation.ClearanceChange;
import materia.robot.manipulation.ClearanceScene;
import materia.robot.manipulation.ClearanceViolation;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

private enum ProbePhase {
  Idle;
  Approaching;
  HandoffCoarse;
  Coarse;
  Backoff;
  HandoffFine;
  Fine;
  HandoffBackoff;
  HandoffRetreat;
  Retreat;
  Done;
  Failed;
}

/** Optional sensing speed, backoff, and CAD contact-window settings for `ContactProbeRequest`. */
typedef ContactProbeRequestOptions = {
  ?coarseSpeed:Float,
  ?fineSpeed:Float,
  ?backoff:Float,
  ?contactOffset:Float,
  ?approachJoints:Array<Float>,
  ?contactToolPrefix:String,
  ?contactTarget:String
}

/** Optional clock, sensor, frame, and safe-output settings for `ContactProbeRunner`. */
typedef ContactProbeRunnerOptions = {
  ?mappings:materia.robot.time.ClockMappings,
  ?sensorKind:String,
  ?coordinateFrame:String,
  ?safeOutputs:Array<MotionOp>
}

/** A prepared nominal search pose and bounded arc-off sensing parameters, in metres and seconds. */
class ContactProbeRequest {
  public final direction:Vec3;
  public final coarseSpeed:Float;
  public final fineSpeed:Float;
  public final backoff:Float;
  public final contactOffset:Float;
  /** Calibrated sensor-threshold error bound in metres. */
  public private(set) var calibratedError:Float = 0.0;
  public final approachJoints:Null<Array<Float>>;
  /** Exact tool collision-body prefix and CAD member allowed to touch during sensing. */
  public final contactToolPrefix:Null<String>;
  public final contactTarget:Null<String>;

  public function new(public final approach:Transform3,
      direction:Vec3,
      public final distance:Float,
      ?options:ContactProbeRequestOptions) {
    final coarseSpeed = options?.coarseSpeed ?? 0.01;
    final fineSpeed = options?.fineSpeed ?? 0.0005;
    final backoff = options?.backoff ?? 0.002;
    final contactOffset = options?.contactOffset ?? 0.0;
    final approachJoints = options?.approachJoints;
    final contactToolPrefix = options?.contactToolPrefix;
    final contactTarget = options?.contactTarget;
    if (approach == null || direction == null || !Math.isFinite(direction.norm()) || direction.norm() < 1e-12
      || !Math.isFinite(distance) || !(distance > 0) || !Math.isFinite(coarseSpeed) || !(coarseSpeed > 0)
      || !Math.isFinite(fineSpeed) || !(fineSpeed > 0) || fineSpeed > coarseSpeed || !Math.isFinite(backoff)
      || !(backoff > contactOffset) || !Math.isFinite(contactOffset) || contactOffset < 0 || contactOffset
      > 0.002) {
      throw "Contact probe needs a prepared pose, finite bounded search and calibrated refinement";
    }
    if ((contactToolPrefix == null) != (contactTarget == null)
      || (contactToolPrefix != null && contactTarget != null && (contactToolPrefix == "" || contactTarget
      == ""))) {
      throw "Contact probe contact window needs both an exact tool prefix and CAD member";
    }
    this.direction = direction.normalized();
    this.coarseSpeed = coarseSpeed;
    this.fineSpeed = fineSpeed;
    this.backoff = backoff;
    this.contactOffset = contactOffset;
    calibratedError = 0.0;
    this.approachJoints = approachJoints?.copy();
    this.contactToolPrefix = contactToolPrefix;
    this.contactTarget = contactTarget;
  }

  /** Static clearance ends before the earliest possible calibrated touch; sensing owns the uncertain interval. */
  public function precontactDistance(nominalTravel:Float, normalTravel:Float):Float {
    if (!Math.isFinite(nominalTravel)
      || nominalTravel <= 0 || nominalTravel > distance + 1e-8 || !Math.isFinite(normalTravel) || normalTravel
      < 0) {
      throw "Probe pre-contact clearance needs a nominal plane inside its search and finite uncertainty";
    }
    final travel = nominalTravel - normalTravel - contactOffset;
    if (!(travel > 0)) throw "Probe approach has no guaranteed pre-contact clearance interval";
    return travel;
  }

  /** Keep calibrated sensor and acquisition-age uncertainty within the total observation budget. */
  public function withPrecision(error:Float, calibratedError:Float, maxAgeSeconds:Float):ContactProbeRequest {
    if (!Math.isFinite(error) || !(error > 0) || !Math.isFinite(calibratedError)
      || calibratedError < 0 || calibratedError >= error || !Math.isFinite(maxAgeSeconds) || !(maxAgeSeconds
      > 0)) {
      throw "Contact probe precision needs a total error above its calibrated sensor bound and a positive age bound";
    }
    final speed = Math.min(fineSpeed, (error - calibratedError) / maxAgeSeconds);
    final retreat = Math.min(backoff, contactOffset + 2 * coarseSpeed * maxAgeSeconds + 2 * error);
    final result = ContactProbeRequest(approach, direction, distance, {
      coarseSpeed: coarseSpeed,
      fineSpeed: speed,
      backoff: retreat,
      contactOffset: contactOffset,
      approachJoints: approachJoints,
      contactToolPrefix: contactToolPrefix,
      contactTarget: contactTarget
    });
    result.calibratedError = calibratedError;
    return result;
  }

  /** Attach the exact CAD surface selected from the registered contact geometry. */
  public function withContactWindow(toolPrefix:String, target:String):ContactProbeRequest {
    final result = ContactProbeRequest(approach, direction, distance, {
      coarseSpeed: coarseSpeed,
      fineSpeed: fineSpeed,
      backoff: backoff,
      contactOffset: contactOffset,
      approachJoints: approachJoints,
      contactToolPrefix: toolPrefix,
      contactTarget: target
    });
    result.calibratedError = calibratedError;
    return result;
  }
}

/** One exclusive owner alternates checked motion programs with contact servo searches. */
class ContactProbeRunner {
  public static inline final SEARCH_AGE_SECONDS:Float = 0.02;
  public private(set) var contact:Null<Vec3> = null;
  public private(set) var contactMeasurement:Null<materia.process.perception.ContactMeasurement> = null;
  public private(set) var failure:Null<String> = null;
  var phase:ProbePhase = Idle;
  var request:Null<ContactProbeRequest> = null;
  var search:Null<ContactSearchRunner> = null;
  var pendingContact:Null<Vec3> = null;
  var handoffAt:Int64 = Int64.ofInt(0);
  final mappings:Null<materia.robot.time.ClockMappings>;
  final clearanceScene:Null<ClearanceScene>;
  final safeOutputs:Array<MotionOp>;
  var sourceClock:String = "";
  var approachGoal:Null<Array<Float>> = null;
  var contactWindow:Null<{a:String, b:String}> = null;

  public final sensorKind:String;
  public final coordinateFrame:String;

  public function new(public final motion:ManipulatorMotion,
      public final planner:ProbeMotionPlanner,
      public final channels:Null<WelderChannels>,
      public final sensor:String,
      final makeServo:() -> ServoSession,
      ?options:ContactProbeRunnerOptions) {
    final mappings = options?.mappings;
    final sensorKind = options?.sensorKind ?? materia.process.tool.WeldSensor.KIND;
    final coordinateFrame = options?.coordinateFrame ?? "root";
    final safeOutputs = options?.safeOutputs;
    if (motion == null
      || planner == null || motion.compiler != planner.compiler || sensor == null || sensor == "" || makeServo
      == null) {
      throw "Contact probe needs one motion owner, its checked planner, an identified sensor and a fresh servo factory";
    }
    if (sensorKind != materia.process.tool.WeldSensor.KIND
      && sensorKind != "tool_contact") {
      throw "Contact probe needs welding feedback or a digital tool-contact sensor";
    }
    if (coordinateFrame == null || coordinateFrame == "") throw "Contact probe needs a measured coordinate frame";
    this.sensorKind = sensorKind;
    this.coordinateFrame = coordinateFrame;
    var selectedSafe = safeOutputs?.copy() ?? [];
    if (channels != null) {
      for (name in [channels.arc, channels.wireSpeed, channels.voltage]) {
        if (name == null
          || name.trim() == "") {
          throw "Contact probe needs three valid torch channels";
        }
      }
      if (channels.arc == channels.wireSpeed || channels.arc == channels.voltage
        || channels.wireSpeed == channels.voltage) {
        throw "Contact probe torch channels must be distinct";
      }
      if (selectedSafe.length == 0) {
        selectedSafe = [
          MotionOp.SetOutput(channels.wireSpeed, EventValue.Analog(0.0)),
          MotionOp.SetOutput(channels.arc, EventValue.Digital(false))
        ];
      }
    }
    if (selectedSafe.length == 0) throw "Contact probe needs explicit safe process outputs";
    final clearance = planner.clearance;
    clearanceScene = clearance as? ClearanceScene;
    this.mappings = mappings;
    this.safeOutputs = selectedSafe;
  }

  public function running():Bool return phase != Idle && phase != Done && phase != Failed;
  public function completed():Bool return phase == Done;

  function positions():Array<Float> {
    final snapshot = motion.robot.snapshot();
    return [for (index in motion.jointIndices) snapshot.positions.get(index)];
  }

  public function start(request:ContactProbeRequest):Void {
    if (request == null
      || running() || motion.running) {
      throw "Contact probe cannot start without an idle exclusive motion owner";
    }
    this.request = request;
    contact = null;
    contactMeasurement = null;
    failure = null;
    try {
      sourceClock = motion.robot.snapshot().sourceClockId;
      motion.reset();
      final goal = request.approachJoints;
      final move = goal == null ? planner.approach(request.approach, positions()) : planner.approachJoints(goal,
        positions());
      final at = planner.arm.tcpPose(move.endJoints);
      if (at.translation().sub(request.approach.translation()).norm() > planner.compiler.ikTolerance.position
        || at.rotation().angularDistance(request.approach.rotation())
        > planner.compiler.ikTolerance.orientation) {
        throw "Prepared probe joint goal does not match its TCP approach";
      }
      if (!planner.corridorReachable(move.endJoints,
        request.direction, request.distance)) {
        throw "Probe sensing corridor leaves the executed IK branch";
      }
      approachGoal = move.endJoints.copy();
      // These records precede every movement; stop policy also keeps them safe through servo ownership.
      motion.run(MotionProgram(safeOutputs.concat(move.program.ops)));
      phase = Approaching;
    } catch (error:Exception) fail('$error');
  }

  function beginSearch(speed:Float, distance:Float):Void {
    final requested = request;
    if (requested == null) throw "Contact probe has no active request";
    final checkedSpeed = planner.sensingSpeed(positions(),
      requested.direction,
      distance,
      speed,
      requested.contactOffset,
      2 * SEARCH_AGE_SECONDS);
    final servo = makeServo();
    if (servo == null || servo.robot != motion.robot || servo.manipulator != planner.arm) {
      servo?.dispose();
      throw "Contact probe servo factory returned a different robot or arm";
    }
    try {
      search = ContactSearchRunner(servo, sensor, requested.direction, distance, checkedSpeed, {
        maxAgeSeconds: SEARCH_AGE_SECONDS,
        lateralTolerance: 0.002,
        contactOffset: requested.contactOffset,
        mappings: mappings,
        sensorKind: sensorKind,
        coordinateFrame: coordinateFrame,
        calibratedError: requested.calibratedError,
        maximumOvershoot: checkedSpeed * SEARCH_AGE_SECONDS
      });
    } catch (error:Exception) {
      servo.dispose();
      throw error;
    }
  }

  function releaseSearch():Void {
    final active = search;
    active?.servo?.dispose();
    search = null;
  }

  /** Hold the measured pose and wait for a fresh source sample before transferring motion ownership. */
  function holdAndHandoff(next:ProbePhase):Void {
    final snapshot = motion.robot.snapshot();
    motion.robot.submit(RobotCommand.JointTargets([for (index in motion.jointIndices) JointTarget.position(index,
      snapshot.positions.get(index))],
      null));
    handoffAt = snapshot.sourceTimestampNs;
    phase = next;
  }

  public function update(dt:Float):Void {
    if (!running()) return;
    if (!Math.isFinite(dt) || !(dt > 0)) throw "Contact probe update needs a positive finite duration";
    try {
      if (motion.robot.snapshot().sourceClockId != sourceClock) throw "Contact probe joint clock changed epoch";
      final requested = request;
      if (requested == null) throw "Contact probe has no active request";
      switch phase {
        case Approaching | Backoff | Retreat:
          motion.update(dt);
          if (motion.failure != null) throw motion.failure;
          if (motion.completed) {
            switch phase {
              case Approaching:
                holdAndHandoff(HandoffCoarse);
              case Backoff:
                holdAndHandoff(HandoffFine);
              case Retreat:
                closeContactWindow(positions());
                phase = Done;
              case _:
            }
          }
        case HandoffCoarse | HandoffFine:
          final snapshot = motion.robot.snapshot();
          if (snapshot.sourceTimestampNs <= handoffAt) return;
          if (snapshot.sourceTimestampNs - handoffAt > Int64.fromFloat(2e9))
            throw 'Contact probe position hold did not settle before ${phase == HandoffCoarse ? "coarse" : "fine"} sensing';
          final indices = motion.jointIndices;
          final joints = [for (index in indices) snapshot.positions.get(index)];
          final velocity = [for (index in indices) snapshot.velocities.get(index)];
          for (speed in velocity) {
            if (Math.abs(speed) > 1e-5) return;
          }
          if (planner.stoppingViolation(joints, velocity, SEARCH_AGE_SECONDS) != null) return;
          if (phase == HandoffFine) closeContactWindow(joints);
          motion.reset();
          if (phase == HandoffCoarse) {
            beginSearch(requested.coarseSpeed, requested.distance);
            phase = Coarse;
          } else {
            beginSearch(requested.fineSpeed, requested.backoff);
            phase = Fine;
          }
        case Coarse | Fine:
          final active = search;
          if (active == null) throw "Contact probe lost its active search";
          final snapshot = motion.robot.snapshot();
          final indices = motion.jointIndices;
          final joints = [for (index in indices) snapshot.positions.get(index)];
          final velocity = [for (index in indices) snapshot.velocities.get(index)];
          var hit = planner.stoppingViolation(joints, velocity, 0.02);
          if (hit != null && contactWindow == null
            && openContactWindow(hit, joints)) {
            hit = planner.stoppingViolation(joints,
              velocity,
              0.02);
          }
          if (hit
            != null) {
            throw 'Contact probe predicted braking motion is obstructed: ${hit.a} against ${hit.b}, clearance ${hit.distance} m (required ${hit.required} m); '
              + 'contact target=${requested.contactTarget}, tool prefix=${requested.contactToolPrefix}, '
              + 'open window=${contactWindow == null ? "none" : contactWindow.a + "/" + contactWindow.b}; '
              + 'joints=${joints.join(",")}; velocity=${velocity.join(",")}';
          }
          active.update();
          if (active.stopped) {
            if (!active.completed()) {
              final reason = active.search.failure;
              throw reason ?? "Contact search failed";
            }
            final measured = active.search.contact;
            if (measured == null) throw "Contact probe completed without a contact point";
            contactMeasurement = active.search.measurement;
            if (contactMeasurement == null) throw "Contact probe completed without its typed measurement record";
            releaseSearch();
            pendingContact = measured;
            // A stopped velocity target still owns the native joint. Change to a position hold and await its owner tick.
            holdAndHandoff(phase == Coarse ? HandoffBackoff : HandoffRetreat);
          }
        case HandoffBackoff | HandoffRetreat:
          final snapshot = motion.robot.snapshot();
          if (snapshot.sourceTimestampNs <= handoffAt) return;
          if (snapshot.sourceTimestampNs - handoffAt
            > Int64.fromFloat(2e9)) {
            throw "Contact probe position hold did not settle";
          }
          for (index in motion.jointIndices) {
            if (Math.abs(snapshot.velocities.get(index)) > 1e-5) return;
          }
          motion.reset();
          final q = positions();
          final current = planner.arm.tcpPose(q);
          final measured = pendingContact;
          if (measured == null) throw "Contact probe lost its pending contact point";
          if (phase == HandoffBackoff) {
            final withdrawn = Transform3.from(measured.sub(requested.direction.scale(requested.backoff)),
              current.rotation());
            final move = planner.line(withdrawn, q, requested.coarseSpeed, true);
            motion.run(move.program);
            phase = Backoff;
          } else {
            contact = measured;
            final goal = approachGoal;
            if (goal == null) throw "Contact probe lost its approach goal";
            final move = planner.retreat(requested.approach, q, requested.coarseSpeed, goal);
            motion.run(move.program);
            phase = Retreat;
          }
        case Idle | Done | Failed:
      }
    } catch (error:Exception) fail('$error');
  }

  public function cancel():Void if (running()) fail("contact probe cancelled");

  function openContactWindow(hit:ClearanceViolation, joints:Array<Float>):Bool {
    final requested = request;
    if (requested == null) throw "Contact probe has no active request";
    final prefix = requested.contactToolPrefix;
    final target = requested.contactTarget;
    if (prefix == null || target == null) return false;
    function isTool(name:String):Bool return name == prefix || name.startsWith(prefix + "/");
    function isTarget(name:String):Bool return name == target || name.startsWith(target + "/")
      || name.startsWith(target + "#");
    final tool = if (isTool(hit.a)) hit.a else if (isTool(hit.b)) hit.b else null;
    final work = if (isTarget(hit.a)) hit.a else if (isTarget(hit.b)) hit.b else null;
    if (tool == null || work == null) return false;
    if (clearanceScene
      == null) {
      throw "Contact probe has a named CAD target but no mutable collision scene for its contact window";
    }
    clearanceScene.apply(ClearanceChange.OpenWindow(tool, work, null), joints);
    contactWindow = {a: tool, b: work};
    return true;
  }

  function closeContactWindow(joints:Array<Float>):Void {
    final active = contactWindow;
    if (active == null) return;
    if (clearanceScene == null) throw "Contact probe lost the collision scene for its open contact window";
    clearanceScene.apply(ClearanceChange.CloseWindow(active.a, active.b), joints);
    contactWindow = null;
  }

  function fail(reason:String):Void {
    final active = search;
    active?.cancel();
    try motion.robot.stop(StopMode.Normal) catch (_:Exception) {}
    try motion.abort() catch (_:Exception) {}
    var cleanup = "";
    try closeContactWindow(positions()) catch (error:Exception) cleanup =
      '; contact-window cleanup failed: ${error}';
    releaseSearch();
    contact = null;
    failure = '$phase: $reason$cleanup';
    phase = Failed;
  }
}
