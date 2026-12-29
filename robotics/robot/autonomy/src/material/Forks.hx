package materia.robot.material;

import materia.robot.core.JointTarget;
import materia.robot.core.JointTargetMode;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeConfiguration;
import materia.robot.runtime.RobotRuntimeForkAxisConfiguration;
import materia.robot.runtime.RobotRuntimeForkConfiguration;

/** Named fork mechanism view over a normal Robot instance. */
class Forks {
  public private(set) var loadState:LoadState = LoadState.unknown();

  final liftIndex:Int;
  final tiltIndex:Null<Int>;
  final spreadIndex:Null<Int>;

  /** Builds the fork view from roles and limits authored on a RobotProfile, resolved against a RobotModel. */
  public static function fromRobot(robot:Robot,
      model:RobotModel, profile:materia.robot.profile.RobotProfile):Forks return fromBlueprint(robot,
    RobotRuntimeCompiler.compile(model, profile));

  /** Builds the fork view from a previously compiled robot blueprint. */
  public static function fromBlueprint(robot:Robot, blueprint:RobotRuntimeBlueprint):Forks {
    if (robot == null || blueprint == null) throw "Robot blueprint has no fork-mechanism configuration";
    final configuration:Null<RobotRuntimeConfiguration> = blueprint.configuration;
    if (configuration == null) throw "Robot blueprint has no fork-mechanism configuration";
    final config:Null<RobotRuntimeForkConfiguration> = configuration.forks;
    if (config == null) throw "Robot blueprint has no fork-mechanism configuration";
    requireJoint(robot, config.lift);
    final tilt = config.tilt;
    final spread = config.spread;
    if (tilt != null) requireJoint(robot, tilt);
    if (spread != null) requireJoint(robot, spread);
    return Forks(robot,
      ForkConfig(axisConfig(config.lift),
      LoadLimits(config.maxMassKg, config.maxLoadMomentKgMeters, config.maxLiftHeightMeters),
      tilt == null ? null : axisConfig(tilt),
      spread == null ? null : axisConfig(spread)));
  }

  static function axisConfig(value:RobotRuntimeForkAxisConfiguration):ForkAxisConfig return ForkAxisConfig(value.jointName,
    value.minimum,
    value.maximum);

  static function requireJoint(robot:Robot, expected:RobotRuntimeForkAxisConfiguration):Void {
    final joints = robot.description().joints;
    if (expected.jointIndex < 0 || expected.jointIndex >= joints.length
      || joints[expected.jointIndex] != expected.jointName || joints.indexOf(expected.jointName) != expected.jointIndex)
      {
      throw 'Robot description does not match authored joint "${expected.jointName}" at index ${expected.jointIndex}';
    }
  }

  public function new(public final robot:Robot, public final config:ForkConfig) {
    if (robot == null || config == null) throw "Forks requires a robot and fork configuration";
    final joints = robot.description().joints;
    liftIndex = resolve(joints, config.lift);
    tiltIndex = config.tilt == null ? null : resolve(joints, config.tilt);
    spreadIndex = config.spread == null ? null : resolve(joints, config.spread);
  }

  public function state():ForkState {
    final snapshot = robot.snapshot();
    final tiltIdx = tiltIndex;
    final spreadIdx = spreadIndex;
    return ForkState(robot.id(), readAxis(snapshot, config.lift, liftIndex),
      config.tilt == null || tiltIdx == null ? null : readAxis(snapshot, config.tilt, tiltIdx),
      config.spread == null || spreadIdx == null ? null : readAxis(snapshot, config.spread, spreadIdx), {
        sourceTimestampNs: snapshot.sourceTimestampNs,
        receivedTimestampNs: snapshot.receivedTimestampNs,
        sourceClockId: snapshot.sourceClockId,
        receivedClockId: snapshot.receivedClockId
      });
  }

  public function setLoadState(value:LoadState):Void {
    if (value == null) throw "Fork load state cannot be null";
    loadState = value;
  }

  /** Submits all requested axis positions in one heterogeneous-safe joint batch. */
  public function command(?lift:Float, ?tilt:Float, ?spread:Float):Void {
    if (lift == null && tilt == null && spread == null) throw "Fork command requires at least one target";
    final tiltAxis = config.tilt;
    final spreadAxis = config.spread;
    if (tilt != null && tiltAxis == null) throw "Fork tilt axis is not configured";
    if (spread != null && spreadAxis == null) throw "Fork spread axis is not configured";
    if (lift != null) config.lift.validate(lift);
    if (tilt != null && tiltAxis != null) tiltAxis.validate(tilt);
    if (spread != null && spreadAxis != null) spreadAxis.validate(spread);

    final current = state();
    final resultingLift = lift ?? current.lift.position;
    final violation = config.loadLimits.violation(loadState.payload, resultingLift);
    if (violation != null) throw violation;

    final targets:Array<JointTarget> = [];
    final tiltIdx = tiltIndex;
    final spreadIdx = spreadIndex;
    if (lift != null) targets.push(JointTarget.position(liftIndex, lift));
    if (tilt != null && tiltIdx != null) targets.push(JointTarget.position(tiltIdx, tilt));
    if (spread != null && spreadIdx != null) targets.push(JointTarget.position(spreadIdx, spread));
    final capabilities = robot.capabilities();
    if (capabilities.jointCount > 0) {
      if (!capabilities.accepts(materia.robot.core.JointTargetMode.Position))
        throw "Robot does not support fork position targets";
      for (target in targets) {
        if (target.joint >= capabilities.jointCount)
          throw 'Fork target joint ${target.joint} exceeds robot joint count ${capabilities.jointCount}';
      }
    }
    robot.submit(RobotCommand.JointTargets(JointTarget.copyBatch(targets), null));
  }

  public function raise(heightMeters:Float):Void command(heightMeters, null, null);
  public function tiltTo(angleRadians:Float):Void command(null, angleRadians, null);
  public function spreadTo(widthMeters:Float):Void command(null, null, widthMeters);

  static function resolve(joints:Array<String>, axis:ForkAxisConfig):Int {
    final index = joints.indexOf(axis.jointName);
    if (index < 0) throw 'Fork joint "${axis.jointName}" is missing from the robot description';
    return index;
  }

  static function readAxis(snapshot:materia.robot.core.RobotSnapshot, config:ForkAxisConfig, index:Int):ForkAxisState {
    if (snapshot.positions.length <= index || snapshot.velocities.length <= index
      || snapshot.efforts.length <= index) {
      throw 'Robot snapshot does not contain fork joint "${config.jointName}"';
    }
    return ForkAxisState(snapshot.positions.get(index),
      snapshot.velocities.get(index), snapshot.efforts.get(index));
  }
}
