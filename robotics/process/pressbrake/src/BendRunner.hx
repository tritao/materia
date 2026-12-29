package materia.process.pressbrake;

import RobotKitRuntime;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactBendControl;
import materia.cad.sheetmetal.ir.SceneBending;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.process.pressbrake.BendFollow.BendFollowObservation;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotSnapshot;
import materia.robot.manipulation.Manipulator;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Explicit registration bounds and streamed follow settings for `BendRunnerSettings`, in metres and seconds. */
typedef BendRunnerSettingsSpec = {
  registrationAxis:Vec3,
  creepSpeed:Float,
  maximumCreep:Float,
  phaseTimeout:Float,
  period:Float,
  gain:Float,
  maximumLinearSpeed:Float,
  maximumAngularSpeed:Float,
  maximumFollowDeviation:Float,
  registrationDistance:Float,
  registrationAngle:Float
}

/** Explicit registration bounds and streamed follow settings, in metres and seconds. */
class BendRunnerSettings {
  public final registrationAxis:Vec3;
  public final creepSpeed:Float;
  public final maximumCreep:Float;
  public final phaseTimeout:Float;
  public final period:Float;
  public final gain:Float;
  public final maximumLinearSpeed:Float;
  public final maximumAngularSpeed:Float;
  public final maximumFollowDeviation:Float;
  public final registrationDistance:Float;
  public final registrationAngle:Float;

  public function new(spec:BendRunnerSettingsSpec) {
    if (spec == null || spec.registrationAxis == null)
      throw "Bend runner settings require a registration axis and control parameters";
    final control:SceneArtifactBendControl = {
      creepSpeedMetresPerSecond: spec.creepSpeed,
      maximumCreepMetres: spec.maximumCreep,
      phaseTimeoutSeconds: spec.phaseTimeout,
      gain: spec.gain,
      maximumLinearSpeed: spec.maximumLinearSpeed,
      maximumAngularSpeed: spec.maximumAngularSpeed,
      maximumFollowDeviationMetres: spec.maximumFollowDeviation,
      registrationDistanceMetres: spec.registrationDistance,
      registrationAngleRadians: spec.registrationAngle
    };
    SceneBending.validateControl(control, [spec.registrationAxis.x, spec.registrationAxis.y, spec.registrationAxis.z]);
    if (!Math.isFinite(spec.period) || spec.period <= 0) throw "Bend runner period must be finite and positive";
    registrationAxis = spec.registrationAxis;
    creepSpeed = spec.creepSpeed;
    maximumCreep = spec.maximumCreep;
    phaseTimeout = spec.phaseTimeout;
    period = spec.period;
    gain = spec.gain;
    maximumLinearSpeed = spec.maximumLinearSpeed;
    maximumAngularSpeed = spec.maximumAngularSpeed;
    maximumFollowDeviation = spec.maximumFollowDeviation;
    registrationDistance = spec.registrationDistance;
    registrationAngle = spec.registrationAngle;
  }
}

private enum BendRunnerPhase {
  Positioning;
  Lowering;
  Registering;
  RegistrationBraking;
  Closing;
  ClampedBraking;
  Regripping;
  Following;
  Opening;
  Withdrawing;
  Braking;
}

/** Per-bend program, targets, observers and optional clamped handoff for `BendRunner`. */
typedef BendRunnerSpec = {
  programStep:Int,
  target:BendFollowTarget,
  plans:ServoPlanOptions,
  settings:BendRunnerSettings,
  holding:() -> Bool,
  releasedPose:() -> Transform3,
  registrationEntry:Transform3,
  withdrawalTranslation:Vec3,
  ?clampWork:() -> Skill,
  ?clamped:() -> Bool
}

/** Registration and one bend use measured cabinet feedback; no cycle time selects a pose. */
class BendRunner implements Skill {
  public private(set) var maximumDeviationMetres:Float = 0;
  public private(set) var clampRegripCompleted:Bool = false;
  public private(set) var registeredTravelMetres:Float = 0;
  public private(set) var preparationTravelMetres:Float = 0;
  public private(set) var observation:Null<BendFollowObservation> = null;
  public final registrationEntry:Transform3;
  final programStep:Int;
  final plans:ServoPlanOptions;
  final settings:BendRunnerSettings;
  final holding:() -> Bool;
  final releasedPose:() -> Transform3;
  final withdrawalTranslation:Vec3;
  final clampWork:Null<() -> Skill>;
  final clamped:Null<() -> Bool>;
  var handoff:Null<Skill> = null;
  var withdrawalPose:Null<Transform3> = null;
  final target:BendRunnerTarget;
  final lifecycle:SkillLifecycle = SkillLifecycle();
  var follow:Null<BendFollow> = null;
  var phase:BendRunnerPhase = Positioning;
  var elapsed:Float = 0;
  var released:Bool = false;
  var lastHolding:Bool = false;

  /** The caller supplies actual tool holding feedback and the unloaded stock's grip pose. */
  public function new(final robot:Robot,
      final arm:Manipulator,
      final press:PressBrakeDevice,
      spec:BendRunnerSpec) {
    if (robot == null || arm == null || press == null || spec == null || spec.target == null || spec.plans == null
      || spec.settings == null || spec.holding == null || spec.releasedPose == null || spec.programStep < 0) {
      throw "Bend runner requires a robot, wired press, checked targets and explicit control settings";
    }
    if ((spec.clampWork == null) != (spec.clamped == null))
      throw "A clamped handoff needs both its skill and physical ownership observer";
    programStep = spec.programStep;
    plans = spec.plans;
    settings = spec.settings;
    holding = spec.holding;
    releasedPose = spec.releasedPose;
    registrationEntry = spec.registrationEntry;
    withdrawalTranslation = spec.withdrawalTranslation;
    clampWork = spec.clampWork;
    clamped = spec.clamped;
    target = BendRunnerTarget(spec.target);
    for (value in [registrationEntry.x, registrationEntry.y, registrationEntry.z]) {
      if (!Math.isFinite(value)) throw "Bend registration entry is not finite";
    }
    for (value in [withdrawalTranslation.x, withdrawalTranslation.y, withdrawalTranslation.z]) {
      if (!Math.isFinite(value)) throw "Bend withdrawal translation is not finite";
    }
  }

  public function start():Void {
    if (follow != null) throw "A bend runner cannot start a second execution stream";
    lifecycle.begin();
    phase = Positioning;
    elapsed = 0;
    released = false;
    withdrawalPose = null;
    clampRegripCompleted = false;
    maximumDeviationMetres = 0;
    registeredTravelMetres = 0;
    preparationTravelMetres = 0;
    observation = null;
    try {
      lastHolding = holding();
      if (!lastHolding) throw "Bend registration requires a measured tool hold";
      final snapshot = robot.snapshot();
      target.pose = arm.tcpPose([for (index in arm.jointIndices()) snapshot.positions.get(index)]);
      follow = BendFollow(robot, arm, target, plans, {
        period: settings.period,
        gain: settings.gain,
        maximumLinearSpeed: settings.maximumLinearSpeed,
        maximumAngularSpeed: settings.maximumAngularSpeed
      });
      request(false, false, true);
    } catch (failure:Exception) fail('$failure');
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      if (!Math.isFinite(durationSeconds) || durationSeconds <= 0)
        throw "Bend runner requires finite positive control time";
      if (snapshot.faultCode != 0
        || (snapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_READY
        && !(phase == RegistrationBraking && snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_STOPPING))) {
        throw 'Bend robot runtime fault ${snapshot.faultCode}, safety ${snapshot.safety}';
      }
      var stream = follow;
      if (stream == null && phase != Regripping) throw "Bend runner lost its execution stream";
      final feedback = press.feedback();
      if (feedback.alarm) throw 'Bend press alarm ${feedback.alarmCode}';
      lastHolding = holding();
      if (!lastHolding && phase != Regripping) throw "Bend runner lost its measured tool hold";
      if (phase == Regripping || phase == ClampedBraking) {
        if (!feedback.clamping || clamped == null || !clamped())
          throw "Bend handoff lost confirmed press ownership";
        request(false, false, true);
      }
      elapsed += durationSeconds;
      if (elapsed >= settings.phaseTimeout) throw 'Bend phase $phase exceeded its observation deadline';
      switch phase {
        case Positioning:
          if (feedback.configuredStep == programStep && feedback.ready && feedback.backgaugeInPosition && feedback.atTop
            && feedback.decompressed) {
            target.pose = Transform3.from(target.pose.translation(), registrationEntry.rotation());
            enter(Lowering);
          }
        case Lowering:
          if (!feedback.ready || !feedback.backgaugeInPosition) throw "Bend lowering lost press readiness";
          final remaining = registrationEntry.translation().sub(target.pose.translation());
          final distance = remaining.norm();
          final increment = settings.creepSpeed * durationSeconds;
          if (distance > 0) {
            final advance = Math.min(distance, increment);
            if (registeredTravelMetres + advance > settings.maximumCreep)
              throw "Bend lowering exhausted its registration travel bound";
            registeredTravelMetres += advance;
            final next = advance == distance ? registrationEntry.translation() : target.pose.translation()
              .add(remaining.scale(advance / distance));
            target.pose = Transform3.from(next, target.pose.rotation());
          } else {
            final actual = arm.tcpPose([for (index in arm.jointIndices()) snapshot.positions.get(index)]);
            if (actual.translation().sub(registrationEntry.translation()).norm() <= settings.registrationDistance
              && actual.rotation().angularDistance(registrationEntry.rotation()) <= settings.registrationAngle) {
              enter(Registering);
            }
          }
        case Registering:
          if (!feedback.ready || !feedback.backgaugeInPosition) throw "Bend registration lost press readiness";
          if (feedback.fingerLeft && feedback.fingerRight) {
            if (stream == null) throw "Bend runner lost its execution stream";
            stream.halt();
            enter(RegistrationBraking);
          } else {
            final advance = settings.creepSpeed * durationSeconds;
            if (registeredTravelMetres + advance > settings.maximumCreep)
              throw 'Bend registration exhausted its creep bound: left=${feedback.fingerLeft}, right=${feedback.fingerRight}';
            registeredTravelMetres += advance;
            target.pose = Transform3.from(target.pose.translation().add(settings.registrationAxis.scale(advance)),
              target.pose.rotation());
          }
        case RegistrationBraking:
          if (!feedback.ready || !feedback.backgaugeInPosition || !feedback.fingerLeft || !feedback.fingerRight)
            throw "Bend registration was lost while stopping creep";
          if (stream == null) throw "Bend runner lost its execution stream";
          if (stream.halted()) {
            stream.dispose();
            target.pose = arm.tcpPose([for (index in arm.jointIndices()) snapshot.positions.get(index)]);
            follow = BendFollow(robot, arm, target, plans, {
              period: settings.period,
              gain: settings.gain,
              maximumLinearSpeed: settings.maximumLinearSpeed,
              maximumAngularSpeed: settings.maximumAngularSpeed
            });
            request(clampWork == null, false, true, clampWork != null);
            enter(Closing);
          }
        case Closing:
          if (feedback.clamping) {
            if (clampWork == null) {
              target.following = true;
              request(false, false, true);
              enter(Following);
            } else if (clamped != null && clamped()) {
              request(false, false, true);
              if (stream == null) throw "Bend runner lost its execution stream";
              stream.stop();
              enter(ClampedBraking);
            }
          }
        case ClampedBraking:
          if (stream == null) throw "Bend runner lost its execution stream";
          if (stream.brake()) {
            stream.dispose();
            follow = null;
            final make = clampWork;
            if (make == null) throw "Clamped handoff has no operation";
            final child = make();
            handoff = child;
            child.start();
            enter(Regripping);
          }
        case Regripping:
          final child = handoff;
          if (child == null) throw "Bend runner lost its clamped handoff";
          switch child.update(snapshot, durationSeconds) {
            case Succeeded:
              if (!holding()) throw "Clamped handoff did not confirm a new tool hold";
              handoff = null;
              lastHolding = true;
              clampRegripCompleted = true;
              target.pose = arm.tcpPose([for (index in arm.jointIndices()) snapshot.positions.get(index)]);
              target.following = true;
              follow = BendFollow(robot, arm, target, plans, {
                period: settings.period,
                gain: settings.gain,
                maximumLinearSpeed: settings.maximumLinearSpeed,
                maximumAngularSpeed: settings.maximumAngularSpeed
              });
              request(true, false, true);
              enter(Following);
            case Failed(reason):
              throw "clamped regrip: " + reason;
            case Cancelled:
              throw "clamped regrip cancelled";
            case _:
          }
        case Following:
          if (feedback.atBottom) {
            target.pose = target.atRamPosition(feedback.ramPositionMm);
            target.following = false;
            request(false, true, true);
            enter(Opening);
          }
        case Opening:
          if (feedback.decompressed && !released) {
            target.pose = releasedPose();
            target.following = false;
            released = true;
          }
          if (released && feedback.atTop) {
            request(false, false, true);
            withdrawalPose = Transform3.from(target.pose.translation().add(withdrawalTranslation),
              target.pose.rotation());
            enter(Withdrawing);
          }
        case Withdrawing:
          if (!feedback.atTop || !feedback.decompressed) throw "Bend withdrawal lost the open press";
          final finish = withdrawalPose;
          if (finish == null) throw "Bend withdrawal lost its tooling-clear target";
          final remaining = finish.translation().sub(target.pose.translation());
          final distance = remaining.norm();
          if (distance > 0) {
            final advance = Math.min(distance, settings.maximumLinearSpeed * durationSeconds);
            target.pose = Transform3.from(advance == distance ? finish.translation() : target.pose.translation()
              .add(remaining.scale(advance / distance)),
              finish.rotation());
          } else {
            final actual = arm.tcpPose([for (index in arm.jointIndices()) snapshot.positions.get(index)]);
            if (actual.translation().sub(finish.translation()).norm() <= settings.registrationDistance
              && actual.rotation().angularDistance(finish.rotation()) <= settings.registrationAngle) {
              if (stream == null) throw "Bend runner lost its execution stream";
              stream.stop();
              enter(Braking);
            }
          }
        case Braking:
          if (stream == null) throw "Bend runner lost its execution stream";
          if (stream.brake()) {
            stream.dispose();
            follow = null;
            lifecycle.succeed("bend released, press at top and stock withdrawn from tooling");
          }
      }
      if (phase != Braking && phase != RegistrationBraking && phase != ClampedBraking && phase != Regripping
        && lifecycle.isRunning()) {
        stream = follow;
        if (stream == null) throw "Bend runner lost its active execution stream";
        stream.update(feedback.ramPositionMm);
        observation = stream.observation;
        if (target.following) {
          maximumDeviationMetres = Math.max(maximumDeviationMetres, stream.deviationMetres);
          if (stream.deviationMetres > settings.maximumFollowDeviation)
            throw 'Bend follow deviation ${stream.deviationMetres} m exceeds ${settings.maximumFollowDeviation} m';
        }
      }
    } catch (failure:Exception) fail('$failure');
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    stop();
    lifecycle.cancel();
  }

  /** A deliberate controller stop is owned only while draining registration creep. */
  public function registrationStopping():Bool return lifecycle.isRunning() && phase == RegistrationBraking;

  public function status():SkillStatus return lifecycle.status();

  public function result():Null<SkillResult> return lifecycle.result();

  public function commandedPose():Transform3 return target.pose;

  /** The physical adapter may load only while this skill owns a requested closing stroke. */
  public function loading():Bool return lifecycle.isRunning() && (phase == Closing || phase == ClampedBraking
    || phase == Regripping || phase == Following);

  /** Only a confirmed press-owned handoff permits deliberate vacuum release. */
  public function regripping():Bool return lifecycle.isRunning() && phase == Regripping;

  function enter(next:BendRunnerPhase):Void {
    if (next == Registering) preparationTravelMetres = registeredTravelMetres;
    phase = next;
    elapsed = 0;
  }

  function request(stroke:Bool, open:Bool, safe:Bool, clampOnly:Bool = false):Void
    press.request(PressBrakeRobotRequest({
      requestStroke: stroke,
      requestClampOnly: clampOnly,
      requestOpen: open,
      programStep: programStep,
      clear: false,
      holding: lastHolding,
      faultReset: false,
      safetyReady: safe
    }));

  function stop():Void {
    // Safety loss asks the press's own interface to hold; the robot never commands a ram actuator.
    try request(false, false, false) catch (_:Exception) {
      // Best-effort hold request during stop/fault teardown; do not mask the active error.
    }
    final child = handoff;
    handoff = null;
    child?.cancel();
    final stream = follow;
    if (stream != null) {
      stream.stop();
      try robot.submit(RobotCommand.Abort) catch (_:Exception) {
        // Best-effort abort while disposing the follow stream; stream teardown continues below.
      }
      stream.dispose();
      follow = null;
    }
  }

  function fail(message:String):Void {
    stop();
    lifecycle.fail(message);
  }
}

/** Registration holds an explicit TCP target; the stroke uses the process's measured-ram target. */
private class BendRunnerTarget implements BendFollowTarget {
  public var pose:Transform3 = Transform3.identity();
  public var following:Bool = false;
  final stroke:BendFollowTarget;

  public function new(stroke:BendFollowTarget) this.stroke = stroke;

  public function atRamPosition(ramPositionMm:Float):Transform3 return following
    ? stroke.atRamPosition(ramPositionMm) : pose;
}
