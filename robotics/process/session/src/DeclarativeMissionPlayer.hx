package materia.process.session;

import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.model.JointType;
import materia.sim.SimSession;
import materia.sim.runtime.SessionMember;

/** Joint/stage binding for a declarative robotic mission. */
struct DeclarativeMissionJoint {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
  public final kind:String;
}

/** End-effector / tool process profile for a declarative robotic mission. */
struct DeclarativeMissionTool {
  public final label:String;
  public final mode:String;
  public final defaultSpeedMmS:Float;
  public final maxTorqueNm:Null<Float>;
  public final vacuumKpa:Null<Float>;
  public final payloadKg:Null<Float>;
  public final weldCurrentA:Null<Float>;
  public final weldVoltageV:Null<Float>;
  public final wireFeedMMin:Null<Float>;
}

/** Named joint target coordinate (mm for prismatic, deg for revolute) inside a mission step. */
struct DeclarativeMissionJointTarget {
  public final axis:String;
  public final value:Float;
}

/** Single declarative robotic mission step. */
struct DeclarativeMissionStep {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final poseMm:Null<Array<Float>>;
  public final jointTargets:Array<DeclarativeMissionJointTarget>;
  public final speedMmS:Float;
  public final durationS:Null<Float>;
  public final torqueNm:Null<Float>;
  public final toolActive:Bool;
}

/** Pure domain specification for running a declarative `robotMission` `.job.hxon` in Play Mode. */
struct DeclarativeMissionJob {
  public final label:String;
  public final joints:Array<DeclarativeMissionJoint>;
  public final tool:DeclarativeMissionTool;
  public final repeatCount:Int;
  public final approachClearanceMm:Float;
  public final dwellDefaultS:Float;
  public final steps:Array<DeclarativeMissionStep>;
}

private typedef BoundMissionJoint = {
  final name:String;
  final kind:String;
  final index:Int;
  final lower:Float;
  final upper:Float;
  final isRevolute:Bool;
}

/**
 * Live Play Mode & MuJoCo executor for declarative `robotMission` overlays on ADR-006 robotic
 * workcells, gantries, picking stations, mobile AMRs, and machine-tending cells.
 *
 * Advances declared mission steps in sequence across simulation ticks, interpolates pose and joint
 * targets onto bound kinematic joints via `RobotCommand.JointTargets`, tracks active step/process
 * state (`welding`, `fastening`, `gripping`, `navigating`, `tending`), and supports clean reset.
 */
class DeclarativeMissionPlayer implements SessionMember {
  static inline final MM_TO_M = 0.001;
  static inline final DEG_TO_RAD = Math.PI / 180.0;
  static inline final MIN_STEP_DURATION_S = 0.05;
  static inline final DEFAULT_ROT_DEG_S = 180.0;

  public private(set) var completedSteps:Int = 0;
  public var totalSteps:Int {
    get return totalStepCount;
  }
  public var progress:Float {
    get return totalStepCount == 0 ? 1.0 : completedSteps / totalStepCount;
  }
  public private(set) var currentCycle:Int = 1;
  public private(set) var activeStepId:Null<String> = null;
  public private(set) var activeStepKind:Null<String> = null;
  public private(set) var processState:String = "idle";
  public private(set) var toolActive:Bool = false;
  public private(set) var currentPoseMm:Array<Float>;
  public private(set) var elapsedSeconds:Float = 0.0;
  public private(set) var failure:Null<String> = null;
  public private(set) var finished:Bool = false;
  public private(set) var jointCommandsSent:Int = 0;
  public var boundJointCount:Int {
    get return boundJoints.length;
  }
  public final lastJointPositions = Map<String, Float>();

  final boundJoints:Array<BoundMissionJoint>;
  final totalStepCount:Int;
  var stepIndex:Int = 0;
  var stepElapsedS:Float = 0.0;
  var stepDurationS:Float = MIN_STEP_DURATION_S;
  var stepInitialized:Bool = false;
  var startPoseMm:Array<Float>;
  var targetPoseMm:Array<Float>;
  final startJointValues = Map<String, Float>();
  final targetJointValues = Map<String, Float>();
  final currentJointValues = Map<String, Float>();
  var disposed:Bool = false;

  public function new(public final job:DeclarativeMissionJob, final robot:AssemblyRobot, final session:SimSession) {
    final cycles = job.repeatCount > 0 ? job.repeatCount : 1;
    totalStepCount = job.steps.length * cycles;
    boundJoints = resolveBoundJoints(job, robot);
    final initialPose = initialPoseFor(job);
    currentPoseMm = initialPose.copy();
    startPoseMm = initialPose.copy();
    targetPoseMm = initialPose.copy();
    initJointState();
  }

  public function feed():Void {
    if (disposed || failure != null || finished) return;
    if (job.steps.length == 0 || totalStepCount == 0) {
      finished = true;
      processState = "complete";
      toolActive = false;
      return;
    }

    final dt = session.fixedTimestep();
    elapsedSeconds += dt;
    var remaining = dt;

    while (remaining > 1e-9 && !finished) {
      final step = job.steps[stepIndex];
      if (!stepInitialized) {
        beginStep(step);
      }

      activeStepId = step.id;
      activeStepKind = step.kind;
      toolActive = step.toolActive;
      processState = processStateFor(step.kind, job.tool.mode, step.toolActive);

      final timeLeft = Math.max(0.0, stepDurationS - stepElapsedS);
      final advance = Math.min(remaining, timeLeft);
      stepElapsedS += advance;
      remaining -= advance;

      final frac = stepDurationS <= 1e-9 ? 1.0 : Math.min(1.0, stepElapsedS / stepDurationS);
      interpolateState(frac);

      if (stepElapsedS >= stepDurationS - 1e-9) {
        completedSteps++;
        stepInitialized = false;
        stepElapsedS = 0.0;
        stepIndex++;
        if (stepIndex >= job.steps.length) {
          if (completedSteps >= totalStepCount) {
            finished = true;
            processState = "complete";
            toolActive = false;
          } else {
            stepIndex = 0;
            currentCycle++;
          }
        }
      }
    }

    commandRobotJoints();
  }

  public function beforeReset():Void {}

  public function reset():Void {
    if (disposed) return;
    completedSteps = 0;
    currentCycle = 1;
    activeStepId = null;
    activeStepKind = null;
    processState = "idle";
    toolActive = false;
    elapsedSeconds = 0.0;
    failure = null;
    finished = false;
    jointCommandsSent = 0;
    stepIndex = 0;
    stepElapsedS = 0.0;
    stepDurationS = MIN_STEP_DURATION_S;
    stepInitialized = false;
    final initialPose = initialPoseFor(job);
    currentPoseMm = initialPose.copy();
    startPoseMm = initialPose.copy();
    targetPoseMm = initialPose.copy();
    initJointState();
    commandRobotJoints();
  }

  public function present():Void {}

  public function dispose(?releases:Array<() -> Void>):Void {
    disposed = true;
  }

  function initJointState():Void {
    startJointValues.clear();
    targetJointValues.clear();
    currentJointValues.clear();
    lastJointPositions.clear();
    for (bound in boundJoints) {
      final home = 0.0;
      startJointValues.set(bound.name, home);
      targetJointValues.set(bound.name, home);
      currentJointValues.set(bound.name, home);
      lastJointPositions.set(bound.name, home);
    }
  }

  function beginStep(step:DeclarativeMissionStep):Void {
    stepInitialized = true;
    stepElapsedS = 0.0;
    startPoseMm = currentPoseMm.copy();
    targetPoseMm = step.poseMm != null ? step.poseMm.copy() : currentPoseMm.copy();

    final explicitByAxis = Map<String, Float>();
    for (t in step.jointTargets) explicitByAxis.set(t.axis, t.value);

    var maxJointDuration = 0.0;
    for (bound in boundJoints) {
      final startVal = currentJointValues.get(bound.name) ?? 0.0;
      var targetVal = startVal;
      final explicit = explicitByAxis.get(bound.name);
      if (explicit != null) {
        targetVal = bound.isRevolute ? explicit * DEG_TO_RAD : explicit * MM_TO_M;
      } else if (!bound.isRevolute && step.poseMm != null) {
        switch bound.name {
          case "x": targetVal = step.poseMm[0] * MM_TO_M;
          case "y": targetVal = step.poseMm[1] * MM_TO_M;
          case "z": targetVal = step.poseMm[2] * MM_TO_M;
          default:
        }
      }
      final clamped = Math.max(bound.lower, Math.min(bound.upper, targetVal));
      startJointValues.set(bound.name, startVal);
      targetJointValues.set(bound.name, clamped);

      final delta = Math.abs(clamped - startVal);
      final jointDur = bound.isRevolute
        ? delta / (DEFAULT_ROT_DEG_S * DEG_TO_RAD)
        : delta / Math.max(0.005, step.speedMmS * MM_TO_M);
      if (jointDur > maxJointDuration) maxJointDuration = jointDur;
    }

    if (step.durationS != null) {
      stepDurationS = Math.max(MIN_STEP_DURATION_S, step.durationS);
    } else if (step.kind == "dwell") {
      stepDurationS = Math.max(MIN_STEP_DURATION_S, job.dwellDefaultS);
    } else {
      final dx = targetPoseMm[0] - startPoseMm[0];
      final dy = targetPoseMm[1] - startPoseMm[1];
      final dz = targetPoseMm[2] - startPoseMm[2];
      final distMm = Math.sqrt(dx * dx + dy * dy + dz * dz);
      final poseDur = distMm / Math.max(1.0, step.speedMmS);
      stepDurationS = Math.max(MIN_STEP_DURATION_S, Math.max(poseDur, maxJointDuration));
    }
  }

  function interpolateState(t:Float):Void {
    final u = Math.max(0.0, Math.min(1.0, t));
    currentPoseMm = [
      startPoseMm[0] + (targetPoseMm[0] - startPoseMm[0]) * u,
      startPoseMm[1] + (targetPoseMm[1] - startPoseMm[1]) * u,
      startPoseMm[2] + (targetPoseMm[2] - startPoseMm[2]) * u
    ];
    for (bound in boundJoints) {
      final a = startJointValues.get(bound.name) ?? 0.0;
      final b = targetJointValues.get(bound.name) ?? a;
      final cur = a + (b - a) * u;
      currentJointValues.set(bound.name, cur);
      lastJointPositions.set(bound.name, cur);
    }
  }

  function commandRobotJoints():Void {
    if (boundJoints.length == 0) return;
    final targets:Array<JointTarget> = [];
    for (bound in boundJoints) {
      final raw = currentJointValues.get(bound.name) ?? 0.0;
      final clamped = Math.max(bound.lower, Math.min(bound.upper, raw));
      targets.push(JointTarget.position(bound.index, clamped));
    }
    if (targets.length > 0) {
      robot.robot.submit(RobotCommand.JointTargets(targets, null));
      jointCommandsSent++;
    }
  }

  static function initialPoseFor(job:DeclarativeMissionJob):Array<Float> {
    for (step in job.steps) {
      if (step.poseMm != null) return step.poseMm.copy();
    }
    return [0.0, 0.0, 0.0];
  }

  static function processStateFor(stepKind:String, toolMode:String, active:Bool):String {
    return switch stepKind {
      case "weld": "welding";
      case "fasten": "fastening";
      case "pick", "place": "gripping";
      case "navigate": "navigating";
      case "tend": "tending";
      case "dwell": "dwelling";
      case "home": "homing";
      default:
        if (!active) {
          "moving";
        } else {
          switch toolMode {
            case "welder": "welding";
            case "nutrunner": "fastening";
            case "gripper": "gripping";
            case "mobile": "navigating";
            case "tending": "tending";
            default: "moving";
          }
        }
    };
  }

  static function resolveBoundJoints(job:DeclarativeMissionJob, robot:AssemblyRobot):Array<BoundMissionJoint> {
    final result:Array<BoundMissionJoint> = [];
    final joints = robot.model.joints;
    for (binding in job.joints) {
      final jointId = binding.joint;
      if (jointId == null) continue;
      for (idx in 0...joints.length) {
        final j = joints[idx];
        if (j.id == jointId) {
          final isRev = j.type == JointType.Revolute || j.type == JointType.Continuous || binding.kind == "revolute";
          result.push({
            name: binding.name,
            kind: binding.kind,
            index: idx,
            lower: j.limits.lower,
            upper: j.limits.upper,
            isRevolute: isRev
          });
          break;
        }
      }
    }
    return result;
  }
}
