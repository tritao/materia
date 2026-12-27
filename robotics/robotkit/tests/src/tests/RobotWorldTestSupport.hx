package tests;

import robotkit.core.Robot;
import robotkit.core.RobotCapabilities;
import robotkit.core.RobotCommand;
import robotkit.core.RobotDescription;
import robotkit.core.RobotFault;
import robotkit.core.RobotId;
import robotkit.core.RobotSnapshot;
import robotkit.core.RobotStatus;
import robotkit.core.SensorFrame;
import robotkit.core.StopMode;
import robotkit.localization.Localization;
import robotkit.localization.LocalizationQuality;
import robotkit.localization.LocalizationState;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.perception.FiducialDetector;
import robotkit.perception.FiducialMarkerObservation;
import robotkit.power.BatteryState;
import robotkit.power.Power;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotForkConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.recording.RecordingChannels;
import robotkit.recording.ReplayRobot;
import robotkit.recording.RobotRecordingEntry;
import spatialkit.Pose2;
import std.Int64;

class RobotWorldTestSupport {
  static var assertions = 0;

  public static function runSuite(body:() -> Void):Int {
    final before = assertions;
    body();
    return assertions - before;
  }

  public static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }

  public static function equal<T>(actual:Null<T>, expected:Null<T>, message:String):Void check(actual == expected,
    '$message (expected ${expected}, got ${actual})');

  public static function throws(action:() -> Void, message:String):Void {
    var didThrow = false;
    try action() catch (_:Exception) didThrow = true;
    check(didThrow, message);
  }

  public static function jsonObject(text:String):std.json.JsonObject {
    final parsed = std.json.Json.parse(text).unwrap().asObject();
    if (parsed == null) throw "expected JSON object";
    return parsed;
  }

  public static function jsonAsObject(value:std.json.JsonValue):std.json.JsonObject {
    final obj = value.asObject();
    if (obj == null) throw "expected JSON object";
    return obj;
  }

  public static function jsonArray(object:std.json.JsonObject, name:String):Array<std.json.JsonValue> {
    final list = object.array(name);
    if (list == null) throw 'expected JSON array $name';
    return list;
  }

  public static function jsonSet(object:std.json.JsonObject, name:String, value:std.json.JsonValue):std.json.JsonValue {
    final fields:Array<std.json.JsonField> = [];
    var replaced = false;
    for (entry in object) {
      if (entry.name == name) {
        fields.push(std.json.JsonField(name, value));
        replaced = true;
      } else {
        fields.push(entry);
      }
    }
    if (!replaced) fields.push(std.json.JsonField(name, value));
    return std.json.JsonValue.Object(std.json.JsonObject.of(fields));
  }

  public static function jsonRemove(object:std.json.JsonObject, name:String):std.json.JsonValue {
    final fields:Array<std.json.JsonField> = [];
    for (entry in object) {
      if (entry.name != name) fields.push(entry);
    }
    return std.json.JsonValue.Object(std.json.JsonObject.of(fields));
  }

  public static function roundTripRecording(entry:RobotRecordingEntry):RobotRecordingEntry {
    final channels = RecordingChannels();
    final name = RecordingChannels.nameOf(entry.event);
    final channel = channels.get(name);
    if (channel == null) throw 'Missing recording channel $name';
    final decoded = channel.decode(channel.encode(entry));
    return RobotRecordingEntry(entry.ordinal,
      decoded.robotId,
      decoded.event,
      {
        sourceSequence: entry.sourceSequence,
        sourceTimestampNs: entry.sourceTimestampNs,
        sourceClockId: entry.sourceClockId,
        recordingTimestampNs: entry.recordingTimestampNs
      });
  }

  public static function requireLocalizationState(localization:Localization):LocalizationState {
    final estimate = localization.state();
    if (estimate == null) throw "Simulation scenario has no localization state";
    return estimate;
  }

  public static function configuredForkliftModel():robotkit.model.RobotDefinition {
    final profile = robotkit.profile.RobotProfile();
    final model = RobotModel("authored-forklift");
    final base = model.addLink(Link("base", "link/base"));
    final leftWheel = model.addLink(Link("left wheel", "link/left-wheel"));
    final rightWheel = model.addLink(Link("right wheel", "link/right-wheel"));
    final mast = model.addLink(Link("mast", "link/mast"));
    final carriage = model.addLink(Link("fork carriage", "link/carriage"));
    final forks = model.addLink(Link("forks", "link/forks"));
    function addJoint(id:String,
        name:String,
        type:JointType,
        child:Link,
        lower:Float,
        upper:Float,
        velocity:Float):Void {
      final joint = Joint(name, type, base, child, id);
      // Wheels turn about the base's lateral axis.
      if (type == JointType.Continuous) joint.axis = [0.0, 1.0, 0.0];
      joint.limits = JointLimits(lower, upper, velocity, 1000.0);
      model.addJoint(joint);
    }
    addJoint("joint/left-wheel", "left-wheel", JointType.Continuous, leftWheel, -1000.0, 1000.0, 20.0);
    addJoint("joint/right-wheel", "right-wheel", JointType.Continuous, rightWheel, -1000.0, 1000.0, 20.0);
    addJoint("joint/lift", "lift", JointType.Prismatic, mast, 0.0, 1.5, 1000.0);
    addJoint("joint/tilt", "tilt", JointType.Revolute, carriage, -0.5, 0.5, 1000.0);
    addJoint("joint/spread", "spread", JointType.Prismatic, forks, 0.0, 0.8, 1000.0);
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      0.5,
      1.0,
      2.0,
      10.0,
      2.0,
      1.0);
    profile.forkMechanism = RobotForkConfiguration("joint/lift", 1000.0, 700.0, 1.5, "joint/tilt", "joint/spread");
    final lidarFrame = model.addFrame(Frame("front lidar mount", base, "frame/front-lidar"));
    lidarFrame.position = [0.35, 0.0, 0.3];
    final lidar = model.addSensor(Sensor("front lidar", "lidar", 10.0, "sensor/front-lidar"));
    lidar.frame = lidarFrame;
    lidar.rayCount = 32;
    lidar.maxRange = 8.0;
    return robotkit.model.RobotDefinition(model, profile);
  }

  /**
   * A full 360-ray scan reaches Haxe intact beside an IMU's values, each at its own place in the state's
   * value pool, and a snapshot is no larger than it was when sensors could report 64 values each.
   */
  public static function streamFrame(frames:Array<SensorFrame>, id:String):SensorFrame {
    for (frame in frames) {
      if (frame.sensorId == id) return frame;
    }
    throw 'Missing sensor stream $id';
  }

  public static function streamKind(frames:Array<SensorFrame>, kind:String):SensorFrame {
    for (frame in frames) {
      if (frame.kind == kind) return frame;
    }
    throw 'Missing sensor stream kind $kind';
  }

  public static function hasDiagnostic(diagnostics:Array<robotkit.runtime.RobotCompileDiagnostic>, code:String):Bool {
    for (diagnostic in diagnostics) {
      if (diagnostic.code == code) return true;
    }
    return false;
  }

  public static function commandSummary(command:RobotCommand):String return switch command {
    case JointTargets(targets, _):
      [for (target in targets) '${target.joint}:${target.mode}:${target.target}'].join(",");
    case ExecutionPlan(plan):
      'plan:${Int64.toStr(plan.planId)}';
    case Hold:
      'hold';
    case Resume:
      'resume';
    case Abort:
      'abort';
    case FeedOverride(scale):
      'feed:$scale';
  };

  public static function advanceReplaySample(replay:ReplayRobot):Bool {
    final current = replay.snapshot();
    while (replay.advance()) {
      final next = replay.snapshot();
      if (Int64.compare(next.sourceSequence, current.sourceSequence) != 0 || Int64.compare(next.sourceTimestampNs,
        current.sourceTimestampNs) != 0 || next.sourceClockId != current.sourceClockId) {
        return true;
      }
    }
    return false;
  }
}

class FakeRobot implements Robot {
  final logicalId:RobotId;
  public var positions:Array<Float> = [0.0];
  public var velocities:Array<Float> = [0.0];
  public var efforts:Array<Float> = [0.0];
  public var jointNames:Array<String> = [];
  public var listener:Null<(RobotId) -> Void> = null;
  public var lastCommand:Null<RobotCommand> = null;
  public var lastStop:Null<StopMode> = null;
  public var resetCount = 0;
  public var closed = false;
  public var closeCount = 0;

  public function new(id:RobotId) logicalId = id;
  public function id():RobotId return logicalId;
  public function status():RobotStatus return Ready;
  public function description():RobotDescription return RobotDescription(logicalId, logicalId, [], jointNames);
  public function capabilities():RobotCapabilities return RobotCapabilities(logicalId,
    positions.length,
    [
      robotkit.core.JointTargetMode.Position,
      robotkit.core.JointTargetMode.Velocity,
      robotkit.core.JointTargetMode.Effort
    ],
    robotkit.core.ExecutionCapabilities.unavailable(),
    robotkit.core.TimingCapabilities(false, false, trajectorykit.validation.ValidationGuarantee.Unchecked));
  public function snapshot():RobotSnapshot return RobotSnapshot(logicalId, Int64.ofInt(1), Int64.ofInt(10), {
    positions: positions,
    velocities: velocities,
    efforts: efforts
  }, 1, 0);
  public function streams():robotkit.streams.SensorStreams return robotkit.streams.SensorStreams();
  public function events(afterOrdinal:Int64, max:Int):Array<robotkit.core.RobotEvent> return [];
  public function fault():Null<RobotFault> return null;
  public function submit(command:RobotCommand):Void lastCommand = command;
  public function stop(mode:StopMode):Void lastStop = mode;
  public function resetSafety():Void resetCount++;
  public function setChangeListener(value:Null<(RobotId) -> Void>):Void listener = value;
  public function emitChange():Void if (listener != null) listener(logicalId);
  public function close():Void {
    closed = true;
    closeCount++;
  }
}

class FakePower implements Power {
  public var battery:Null<BatteryState> = null;

  public function new() {}

  public function batteryState():Null<BatteryState> return battery;
}

class FixedLocalization implements Localization {
  var current:Null<LocalizationState>;
  public var updateCount:Int = 0;

  public function new(state:LocalizationState) current = state;

  public function update(snapshot:RobotSnapshot):LocalizationState {
    final fixed = current ?? throw Exception("Fixed test localization has no state");
    updateCount++;
    return fixed;
  }

  public function state():Null<LocalizationState> return current;

  public function reset(?pose:Pose2):Void current = null;
}

/** Test adapter for simulating temporary loss and recovery of localization quality. */
class QualityOverrideLocalization implements Localization {
  var hasQualityOverride = false;
  var qualityOverride:LocalizationQuality = Good;

  public function new(public final source:Localization) {
    if (source == null) throw "Quality override requires a localization source";
  }

  public function setQualityOverride(value:LocalizationQuality):Void {
    hasQualityOverride = true;
    qualityOverride = value;
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    return applyOverride(source.update(snapshot));
  }

  public function state():Null<LocalizationState> {
    final estimate:Null<LocalizationState> = source.state();
    if (estimate == null) return null;
    return applyOverride(estimate);
  }

  function applyOverride(value:LocalizationState):LocalizationState {
    final quality = hasQualityOverride ? qualityOverride : value.quality;
    return LocalizationState(value.sequence, value.pose, value.referenceFrame, value.bodyFrame, value.covariance,
      quality, {
        sourceTimestampNs: value.sourceTimestampNs,
        receivedTimestampNs: value.receivedTimestampNs,
        sourceClockId: value.sourceClockId,
        receivedClockId: value.receivedClockId
      });
  }

  public function reset(?pose:Pose2):Void {
    hasQualityOverride = false;
    source.reset(pose);
  }
}

class PortFiducialDetector implements FiducialDetector {

  public function new(final observations:Array<FiducialMarkerObservation>) {}

  public function detect(frame:SensorFrame):Array<FiducialMarkerObservation> return observations.copy();
}
