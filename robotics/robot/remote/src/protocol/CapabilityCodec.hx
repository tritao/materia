package materia.robot.protocol;
import materia.trajectory.validation.ValidationGuarantee;
import std.Int64;
/** One conversion for local and remote capability records; unknown modes are rejected. */
class CapabilityCodec {
  public static function encode(value:materia.robot.core.RobotCapabilities, robotId:Int64):RobotCapabilities {
    final result = RobotCapabilities {robotId, jointCount = value.jointCount,
      controlModes = [for (mode in value.controlModes) switch mode {
        case Position:
          "position";
        case Velocity:
          "velocity";
        case Effort:
          "effort";
        case Servo:
          "servo";
      }], streams = value.streams.copy()};
    final source = value.execution;
    final execution = ExecutionCapabilitiesMsg {
      plans = source.plans,
      maximumPolynomialDegree = source.maximumPolynomialDegree,
      maximumJoints = source.maximumJoints,
      maximumSegments = source.maximumSegments,
      timedEvents = source.timedEvents,
      replacementBoundaries = source.replacementBoundaries,
      holdResume = source.holdResume,
      polynomialLimits = label(source.polynomialLimits),
      samplingResolutionNs = resolution(source.polynomialLimits)
    };
    result.execution = execution;
    final timing = TimingCapabilitiesMsg {
      deadlines = value.timing.deadlines,
      clockMapping = value.timing.clockMapping,
      prediction = label(value.timing.prediction),
      samplingResolutionNs = resolution(value.timing.prediction)
    };
    result.timing = timing;
    return result;
  }
  public static function decode(value:RobotCapabilities,
      id:materia.robot.core.RobotId):materia.robot.core.RobotCapabilities {
    if (value == null || value.controlModes == null
      || value.execution == null || value.timing == null || value.streams == null) {
      throw "Invalid robot capabilities";
    }
    final modes:Array<materia.robot.core.JointTargetMode> = [for (mode in value.controlModes) switch mode {
      case "position":
        Position;
      case "velocity":
        Velocity;
      case "effort":
        Effort;
      case "servo":
        Servo;
      case _:
        throw "Invalid robot capabilities";
    }];
    final e = value.execution;
    final t = value.timing;
    return materia.robot.core.RobotCapabilities(id,
      value.jointCount,
      modes,
      materia.robot.core.ExecutionCapabilities(e.plans,
      {
        maximumPolynomialDegree: e.maximumPolynomialDegree,
        maximumJoints: e.maximumJoints,
        maximumSegments: e.maximumSegments
      },
      {
        timedEvents: e.timedEvents,
        replacementBoundaries: e.replacementBoundaries,
        holdResume: e.holdResume
      },
      guarantee(e.polynomialLimits, e.samplingResolutionNs)),
      materia.robot.core.TimingCapabilities(t.deadlines,
      t.clockMapping, guarantee(t.prediction, t.samplingResolutionNs)),
      value.streams);
  }
  static function label(value:ValidationGuarantee):String return switch value {
    case Proven:
      "Proven";
    case Sampled(_):
      "Sampled";
    case Unchecked:
      "Unchecked";
    case Failed:
      "Failed";
  };
  static function resolution(value:ValidationGuarantee):Int64 return switch value {
    case Sampled(ns):
      ns;
    case _:
      Int64.ofInt(0);
  };
  static function guarantee(label:String, ns:Int64):ValidationGuarantee return switch label {
    case "Proven":
      Proven;
    case "Sampled":
      if (Int64.compare(ns, Int64.ofInt(0)) <= 0) throw "Invalid robot capabilities";
      Sampled(ns);
    case "Unchecked":
      Unchecked;
    case "Failed":
      Failed;
    case _:
      throw "Invalid robot capabilities";
  };
}
