package materia.robot.autonomy.mobile;

import materia.kinematics.UnicycleEnvelope;

import materia.robot.core.JointTarget;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.StopMode;
import materia.robot.mobile.Footprint;
import materia.robot.mobile.MotionLimits;
import materia.robot.mobile.Twist2;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeConfiguration;
import materia.robot.runtime.RobotRuntimeDriveConfiguration;
import materia.robot.runtime.RobotRuntimeMobileConfiguration;

/** Configured mobile-drive view over an ordinary Robot instance. */
class MobileBase {
  public final nominalMotionLimits:MotionLimits;
  public final footprint:Null<Footprint>;
  public private(set) var velocityEnvelope:Null<UnicycleEnvelope> = null;
  public private(set) var safetyStopRequired:Bool = false;
  var previousCommand:Twist2 = Twist2();

  /** Builds the mobile view from roles and dimensions authored on a RobotProfile, resolved against a RobotModel. */
  public static function fromRobot(robot:Robot,
      model:RobotModel, profile:materia.robot.profile.RobotProfile):MobileBase return fromBlueprint(robot,
    RobotRuntimeCompiler.compile(model, profile));

  /** Builds the mobile view from a previously compiled robot blueprint. */
  public static function fromBlueprint(robot:Robot, blueprint:RobotRuntimeBlueprint):MobileBase {
    if (robot == null || blueprint == null) throw "Robot blueprint has no mobile-base configuration";
    final configuration:Null<RobotRuntimeConfiguration> = blueprint.configuration;
    if (configuration == null) throw "Robot blueprint has no mobile-base configuration";
    final config:Null<RobotRuntimeMobileConfiguration> = configuration.mobileBase;
    if (config == null) throw "Robot blueprint has no mobile-base configuration";
    final drive:DriveModel = switch config.drive {
      case RobotRuntimeDriveConfiguration.Differential(leftIndex,
        leftName,
        rightIndex,
        rightName,
        wheelRadius,
        trackWidth,
        leftDirection,
        rightDirection):
        requireJoint(robot, leftIndex, leftName);
        requireJoint(robot, rightIndex, rightName);
        DifferentialDrive(leftIndex, rightIndex, wheelRadius, trackWidth, leftDirection, rightDirection);
      case RobotRuntimeDriveConfiguration.Ackermann(steeringIndex,
        steeringName,
        driveIndex,
        driveName,
        wheelBase,
        wheelRadius,
        maxSteeringAngle):
        requireJoint(robot, steeringIndex, steeringName);
        requireJoint(robot, driveIndex, driveName);
        AckermannDrive(steeringIndex, driveIndex, wheelBase, wheelRadius, maxSteeringAngle);
      case RobotRuntimeDriveConfiguration.Holonomic(wheelIndices, wheelNames, wheelRadius, baseRadius):
        for (index in 0...wheelIndices.length) requireJoint(robot, wheelIndices[index], wheelNames[index]);
        HolonomicDrive(wheelIndices, wheelRadius, baseRadius);
    };
    final fpLength = config.footprintLength;
    final fpWidth = config.footprintWidth;
    final footprint = fpLength == null || fpWidth == null ? null : Footprint.rectangle(fpLength, fpWidth);
    final result = MobileBase(robot,
      drive,
      MotionLimits(config.maxLinearSpeed,
      config.maxAngularSpeed,
      config.maxLinearAcceleration,
      config.maxAngularAcceleration),
      footprint);
    final differential = drive as? DifferentialDrive;
    if (differential != null) {
      final left = blueprint.joints[differential.leftWheelJoint].maxRate;
      final right = blueprint.joints[differential.rightWheelJoint].maxRate;
      if (left != null || right != null) {
        result.velocityEnvelope =
          UnicycleEnvelope(Math.min(left ?? Math.POSITIVE_INFINITY,
          right ?? Math.POSITIVE_INFINITY) * differential.wheelRadius,
          differential.trackWidth);
      }
    }
    return result;
  }

  static function requireJoint(robot:Robot, index:Int, expectedName:String):Void {
    final joints = robot.description().joints;
    if (index < 0 || index >= joints.length || joints[index] != expectedName || joints.indexOf(expectedName)
      != index) {
      throw 'Robot description does not match authored joint "$expectedName" at index $index';
    }
  }

  public function new(public final robot:Robot, public final driveModel:DriveModel,
      public private(set) var motionLimits:MotionLimits, ?footprint:Footprint) {
    if (robot == null || driveModel == null
      || motionLimits == null) {
      throw "MobileBase requires a robot, drive model, and motion limits";
    }
    this.nominalMotionLimits = motionLimits;
    this.footprint = footprint;
  }

  /** Applies user-level safety setpoints that can only lower authored limits. */
  public function applySafetyLimits(limits:MotionLimits):Void {
    if (limits == null) throw "Safety motion limits cannot be null";
    if (limits.maxLinearSpeed > nominalMotionLimits.maxLinearSpeed || limits.maxAngularSpeed
      > nominalMotionLimits.maxAngularSpeed || limits.maxLinearAcceleration > nominalMotionLimits.maxLinearAcceleration
      || limits.maxAngularAcceleration > nominalMotionLimits.maxAngularAcceleration || limits.maxLateralSpeed
      > nominalMotionLimits.maxLateralSpeed
      || limits.maxLateralAcceleration > nominalMotionLimits.maxLateralAcceleration) {
      throw "Safety motion limits cannot exceed the authored mobile-base limits";
    }
    motionLimits = limits;
  }

  public function clearSafetyLimits():Void motionLimits = nominalMotionLimits;

  /** Blocks MobileBase commands while a user-level policy requires a stop. */
  public function applySafetyStop(required:Bool):Void safetyStopRequired = required;

  /** Maximum translation speed for a path curvature, including simultaneous wheel motion. */
  public function pathSpeed(curvature:Float):Float return velocityEnvelope
    == null ? motionLimits.maxLinearSpeed : Math.min(motionLimits.maxLinearSpeed,
    velocityEnvelope.pathSpeed(curvature));

  public function currentCommand():Twist2 return Twist2(previousCommand.linear,
    previousCommand.angular,
    previousCommand.lateral);

  /** Limits a body command and submits all drive joints as one RobotCommand. */
  public function command(twist:Twist2, ?durationSeconds:Float):Twist2 {
    if (safetyStopRequired) throw "MobileBase command rejected by an active safety stop";
    var bounded = motionLimits.constrain(twist, previousCommand, velocityEnvelope == null ? durationSeconds : null);
    bounded = driveModel.constrain(bounded);
    final envelope = velocityEnvelope;
    if (envelope != null) {
      final allowed = envelope.constrain(bounded.linear, bounded.angular);
      bounded = Twist2(allowed.linear, allowed.angular, bounded.lateral);
      if (durationSeconds != null) {
        bounded = motionLimits.constrain(bounded, previousCommand, durationSeconds);
        if (Math.abs(bounded.linear) + Math.abs(bounded.angular) * envelope.trackWidth / 2
          > envelope.groundSpeed + 1e-12) {
          // Independent acceleration clamps can leave the wheel envelope.
          // The segment from the previous feasible command stays inside both
          // acceleration bounds; stop it at the envelope boundary.
          var low = 0.0;
          var high = 1.0;
          for (_ in 0...30) {
            final middle = (low + high) / 2;
            final linear = previousCommand.linear + middle * (bounded.linear - previousCommand.linear);
            final angular = previousCommand.angular + middle * (bounded.angular - previousCommand.angular);
            if (Math.abs(linear) + Math.abs(angular) * envelope.trackWidth / 2 <= envelope.groundSpeed) low = middle;
            else high = middle;
          }
          bounded = Twist2(previousCommand.linear + low * (bounded.linear - previousCommand.linear),
            previousCommand.angular + low * (bounded.angular - previousCommand.angular),
            previousCommand.lateral + low * (bounded.lateral - previousCommand.lateral));
        }
      }
    }
    final targets = driveModel.targets(bounded);
    if (targets == null || targets.length == 0) throw "Drive model produced no joint targets";
    final capabilities = robot.capabilities();
    if (capabilities.jointCount > 0) {
      for (target in targets) {
        if (target.joint >= capabilities.jointCount)
          throw 'Drive model targets joint ${target.joint}, but robot has ${capabilities.jointCount} joints';
        final supported = capabilities.accepts(target.mode);
        if (!supported) throw 'Robot does not support ${target.mode} joint targets';
      }
    }
    // copyBatch validates indices, values, and duplicate joint targets before submission.
    robot.submit(RobotCommand.JointTargets(JointTarget.copyBatch(targets), null));
    previousCommand = bounded;
    return bounded;
  }

  public function stop(mode:StopMode = StopMode.Normal):Void {
    robot.stop(mode);
    previousCommand = Twist2();
  }
}
