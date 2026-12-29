package materia.machine.process.pressbrake;

import materia.process.session.AssemblyRobot;
import materia.process.session.SessionMember;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import nativekit.sim.SimSession;

/** Backgauge or ram axis-to-joint/stage binding for a declarative press-brake job. */
struct DeclarativePressBrakeAxis {
  public final name:String;
  public final joint:Null<String>;
  public final stage:Null<String>;
}

/** Sheet-metal blank specification (mm, MPa) for a declarative press-brake job. */
struct DeclarativePressBrakeSheet {
  public final label:String;
  public final material:String;
  public final thicknessMm:Float;
  public final widthMm:Float;
  public final lengthMm:Float;
  public final tensileMpa:Float;
}

/** Single bend station specification (deg, mm, metric tonnes) for a declarative press-brake job. */
struct DeclarativePressBrakeBend {
  public final id:String;
  public final label:String;
  public final angleDeg:Float;
  public final bendLengthMm:Float;
  public final vDieOpeningMm:Float;
  public final punchRadiusMm:Float;
  public final backgaugeXMm:Float;
  public final backgaugeRMm:Float;
  public final ramStrokeMm:Float;
  public final bendSpeedMmS:Float;
  public final dwellS:Float;
  public final requiredTonnageT:Float;
}

/** Pure domain specification for running a declarative `pressBrakeJob` `.job.hxon` in Play Mode. */
struct DeclarativePressBrakeJob {
  public final label:String;
  public final axes:Array<DeclarativePressBrakeAxis>;
  public final sheet:DeclarativePressBrakeSheet;
  public final bends:Array<DeclarativePressBrakeBend>;
}

private typedef BoundPressBrakeJoint = {
  final axis:String;
  final index:Int;
  final lower:Float;
  final upper:Float;
}

/**
 * Live Play Mode & MuJoCo executor for declarative `pressBrakeJob` overlays on ADR-006 press brakes.
 *
 * Sequences backgauge X/R positioning, ram forming stroke, bottom-dead-center dwell, and ram return
 * for every declared bend station, actuating bound press-brake kinematic joints via
 * `RobotCommand.JointTargets` and tracking bend progress, ram position, and forming tonnage.
 */
class DeclarativePressBrakePlayer implements SessionMember {
  static inline final MM_TO_M = 0.001;
  static inline final BACKGAUGE_SPEED_MM_S = 250.0;
  static inline final RETRACT_SPEED_MULT = 4.0;
  static inline final MIN_PHASE_DURATION_S = 0.05;

  public private(set) var completedBends:Int = 0;
  public var totalBends:Int {
    get return job.bends.length;
  }
  public var progress:Float {
    get return job.bends.length == 0 ? 1.0 : completedBends / job.bends.length;
  }
  public private(set) var activeBendId:Null<String> = null;
  public private(set) var phase:String = "idle";
  public private(set) var backgaugeXMm:Float = 0.0;
  public private(set) var backgaugeRMm:Float = 0.0;
  public private(set) var ramPositionMm:Float = 0.0;
  public private(set) var currentTonnageT:Float = 0.0;
  public private(set) var peakTonnageT:Float = 0.0;
  public private(set) var elapsedSeconds:Float = 0.0;
  public private(set) var failure:Null<String> = null;
  public private(set) var finished:Bool = false;
  public private(set) var jointCommandsSent:Int = 0;
  public var boundJointCount:Int {
    get return boundJoints.length;
  }

  final boundJoints:Array<BoundPressBrakeJoint>;
  var bendIndex:Int = 0;
  var phaseIndex:Int = 0; // 0 = positioning, 1 = bending, 2 = dwelling, 3 = retracting
  var phaseElapsedS:Float = 0.0;
  var phaseDurationS:Float = MIN_PHASE_DURATION_S;
  var phaseInitialized:Bool = false;
  var startBgXMm:Float = 0.0;
  var startBgRMm:Float = 0.0;
  var disposed:Bool = false;

  public function new(public final job:DeclarativePressBrakeJob, final robot:AssemblyRobot, final session:SimSession) {
    boundJoints = resolveBoundJoints(job, robot);
  }

  public function feed():Void {
    if (disposed || failure != null || finished) return;
    if (job.bends.length == 0) {
      finished = true;
      phase = "complete";
      currentTonnageT = 0.0;
      return;
    }

    final dt = session.fixedTimestep();
    elapsedSeconds += dt;
    var remaining = dt;

    while (remaining > 1e-9 && !finished) {
      final bend = job.bends[bendIndex];
      activeBendId = bend.id;
      if (!phaseInitialized) beginPhase(bend);

      final timeLeft = Math.max(0.0, phaseDurationS - phaseElapsedS);
      final advance = Math.min(remaining, timeLeft);
      phaseElapsedS += advance;
      remaining -= advance;

      final frac = phaseDurationS <= 1e-9 ? 1.0 : Math.min(1.0, phaseElapsedS / phaseDurationS);
      applyPhase(bend, frac);

      if (phaseElapsedS >= phaseDurationS - 1e-9) {
        phaseInitialized = false;
        phaseElapsedS = 0.0;
        phaseIndex++;
        if (phaseIndex > 3) {
          completedBends++;
          phaseIndex = 0;
          bendIndex++;
          if (bendIndex >= job.bends.length) {
            finished = true;
            phase = "complete";
            ramPositionMm = 0.0;
            currentTonnageT = 0.0;
          }
        }
      }
    }

    commandRobotJoints();
  }

  public function beforeReset():Void {}

  public function reset():Void {
    if (disposed) return;
    completedBends = 0;
    activeBendId = null;
    phase = "idle";
    backgaugeXMm = 0.0;
    backgaugeRMm = 0.0;
    ramPositionMm = 0.0;
    currentTonnageT = 0.0;
    peakTonnageT = 0.0;
    elapsedSeconds = 0.0;
    failure = null;
    finished = false;
    jointCommandsSent = 0;
    bendIndex = 0;
    phaseIndex = 0;
    phaseElapsedS = 0.0;
    phaseDurationS = MIN_PHASE_DURATION_S;
    phaseInitialized = false;
    startBgXMm = 0.0;
    startBgRMm = 0.0;
    commandRobotJoints();
  }

  public function present():Void {}

  public function dispose(?releases:Array<() -> Void>):Void {
    disposed = true;
  }

  function beginPhase(bend:DeclarativePressBrakeBend):Void {
    phaseInitialized = true;
    phaseElapsedS = 0.0;
    switch phaseIndex {
      case 0:
        phase = "positioning";
        startBgXMm = backgaugeXMm;
        startBgRMm = backgaugeRMm;
        final dx = Math.abs(bend.backgaugeXMm - startBgXMm);
        final dr = Math.abs(bend.backgaugeRMm - startBgRMm);
        phaseDurationS = Math.max(MIN_PHASE_DURATION_S, Math.max(dx, dr) / BACKGAUGE_SPEED_MM_S);
      case 1:
        phase = "bending";
        phaseDurationS = Math.max(MIN_PHASE_DURATION_S, bend.ramStrokeMm / Math.max(1.0, bend.bendSpeedMmS));
      case 2:
        phase = "dwelling";
        phaseDurationS = Math.max(MIN_PHASE_DURATION_S, bend.dwellS);
      default:
        phase = "retracting";
        phaseDurationS = Math.max(MIN_PHASE_DURATION_S,
          bend.ramStrokeMm / Math.max(1.0, bend.bendSpeedMmS * RETRACT_SPEED_MULT));
    }
  }

  function applyPhase(bend:DeclarativePressBrakeBend, t:Float):Void {
    final u = Math.max(0.0, Math.min(1.0, t));
    switch phaseIndex {
      case 0:
        backgaugeXMm = startBgXMm + (bend.backgaugeXMm - startBgXMm) * u;
        backgaugeRMm = startBgRMm + (bend.backgaugeRMm - startBgRMm) * u;
        ramPositionMm = 0.0;
        currentTonnageT = 0.0;
      case 1:
        backgaugeXMm = bend.backgaugeXMm;
        backgaugeRMm = bend.backgaugeRMm;
        ramPositionMm = bend.ramStrokeMm * u;
        currentTonnageT = bend.requiredTonnageT * u;
        if (currentTonnageT > peakTonnageT) peakTonnageT = currentTonnageT;
      case 2:
        backgaugeXMm = bend.backgaugeXMm;
        backgaugeRMm = bend.backgaugeRMm;
        ramPositionMm = bend.ramStrokeMm;
        currentTonnageT = bend.requiredTonnageT;
        if (currentTonnageT > peakTonnageT) peakTonnageT = currentTonnageT;
      default:
        backgaugeXMm = bend.backgaugeXMm;
        backgaugeRMm = bend.backgaugeRMm;
        ramPositionMm = bend.ramStrokeMm * (1.0 - u);
        currentTonnageT = bend.requiredTonnageT * (1.0 - u);
    }
  }

  function commandRobotJoints():Void {
    if (boundJoints.length == 0) return;
    final targets:Array<JointTarget> = [];
    for (bound in boundJoints) {
      final rawM = switch bound.axis {
        case "x": backgaugeXMm * MM_TO_M;
        case "r": backgaugeRMm * MM_TO_M;
        case "ram": ramPositionMm * MM_TO_M;
        default: 0.0;
      };
      final clamped = Math.max(bound.lower, Math.min(bound.upper, rawM));
      targets.push(JointTarget.position(bound.index, clamped));
    }
    if (targets.length > 0) {
      robot.robot.submit(RobotCommand.JointTargets(targets, null));
      jointCommandsSent++;
    }
  }

  static function resolveBoundJoints(job:DeclarativePressBrakeJob,
      robot:AssemblyRobot):Array<BoundPressBrakeJoint> {
    final result:Array<BoundPressBrakeJoint> = [];
    final joints = robot.model.joints;
    for (axis in job.axes) {
      final jointId = axis.joint;
      if (jointId == null) continue;
      for (idx in 0...joints.length) {
        final j = joints[idx];
        if (j.id == jointId) {
          result.push({axis: axis.name, index: idx, lower: j.limits.lower, upper: j.limits.upper});
          break;
        }
      }
    }
    return result;
  }
}
