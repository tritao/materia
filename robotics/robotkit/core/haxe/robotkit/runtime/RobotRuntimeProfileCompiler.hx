package robotkit.runtime;

import robotkit.model.Joint;
import robotkit.model.RobotModel;
import robotkit.profile.RobotProfile;
import spatialkit.Quat;
import spatialkit.Vec3;

/**
 * Compiles mobile-base and fork-mechanism profile roles for `RobotRuntimeCompiler`.
 */
@:allow(robotkit.runtime.RobotRuntimeCompiler)
@:allow(robotkit.runtime.RobotRuntimeValidator)
class RobotRuntimeProfileCompiler {
  static function compileConfiguration(robot:RobotModel, profile:RobotProfile):RobotRuntimeConfiguration {
    function jointIndex(id:String):Int {
      for (index in 0...robot.joints.length) {
        if (robot.joints[index].id == id) return index;
      }
      throw 'Validated robot configuration references missing joint "$id"';
    }
    var mobileConfig:Null<RobotRuntimeMobileConfiguration> = null;
    var mobile = profile.mobileBase;
    if (mobile != null) {
      var drive:RobotRuntimeDriveConfiguration = switch mobile.drive {
        case Differential(leftId, rightId, radius, trackWidth):
          var leftIndex = jointIndex(leftId), rightIndex = jointIndex(rightId);
          RobotRuntimeDriveConfiguration.Differential(leftIndex,
            robot.joints[leftIndex].name,
            rightIndex,
            robot.joints[rightIndex].name,
            radius,
            trackWidth,
            wheelDirection(robot, leftIndex),
            wheelDirection(robot, rightIndex));
        case Ackermann(steeringId, driveId, wheelBase, radius, maxAngle):
          var steeringIndex = jointIndex(steeringId), driveIndex = jointIndex(driveId);
          RobotRuntimeDriveConfiguration.Ackermann(steeringIndex,
            robot.joints[steeringIndex].name,
            driveIndex,
            robot.joints[driveIndex].name,
            wheelBase,
            radius,
            maxAngle);
        case Holonomic(wheelIds, radius, baseRadius):
          var indices = [for (id in wheelIds) jointIndex(id)];
          var names = [for (index in indices) robot.joints[index].name];
          RobotRuntimeDriveConfiguration.Holonomic(indices, names, radius, baseRadius);
        case null:
          throw "Validated robot configuration has no drive";
      };
      mobileConfig = new RobotRuntimeMobileConfiguration(drive,
        mobile.maxLinearSpeed,
        mobile.maxAngularSpeed,
        mobile.maxLinearAcceleration,
        mobile.maxAngularAcceleration,
        mobile.footprintLength,
        mobile.footprintWidth);
    }
    var forkConfig:Null<RobotRuntimeForkConfiguration> = null;
    var forks = profile.forkMechanism;
    if (forks != null) {
      function axis(id:String):RobotRuntimeForkAxisConfiguration {
        var index = jointIndex(id), joint = robot.joints[index];
        return new RobotRuntimeForkAxisConfiguration(index, joint.name, joint.limits.lower, joint.limits.upper);
      }
      forkConfig = new RobotRuntimeForkConfiguration(axis(forks.liftJointId),
        forks.tiltJointId == null ? null : axis(forks.tiltJointId),
        forks.spreadJointId == null ? null : axis(forks.spreadJointId),
        forks.maxMassKg,
        forks.maxLoadMomentKgMeters,
        forks.maxLiftHeightMeters);
    }
    return new RobotRuntimeConfiguration(mobileConfig, forkConfig);
  }

  /**
   * Which way positive motion of wheel joint `index` drives the base, with every
   * joint above it at zero: +1 when the wheel spins about the root link's +Y, so
   * it rolls along +X, -1 about -Y, and 0 when its axis is not lateral.
   */
  static function wheelDirection(robot:RobotModel, index:Int):Int {
    var joint = robot.joints[index];
    if (joint == null || joint.axis == null || joint.axis.length != 3) return 0;
    // Rotation from the joint frame to the root: child = parent · parentFrame · motion · childFrame⁻¹.
    var rotation = Quat.fromArray(joint.parentFrameRotation);
    var link = joint.parent;
    for (_ in 0...robot.joints.length) {
      var above:Null<Joint> = null;
      for (candidate in robot.joints) {
        if (candidate != null && candidate.child == link) above = candidate;
      }
      if (above == null) break;
      rotation = Quat.fromArray(above.parentFrameRotation)
        .multiply(Quat.fromArray(above.childFrameRotation).conjugate()).multiply(rotation);
      link = above.parent;
    }
    var axis = rotation.rotate(new Vec3(joint.axis[0], joint.axis[1], joint.axis[2]));
    var length = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (!(length > 0)) return 0;
    var lateral = axis.y / length;
    return lateral > 0.999 ? 1 : lateral < -0.999 ? -1 : 0;
  }
}
