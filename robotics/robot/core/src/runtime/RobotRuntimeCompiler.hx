package materia.robot.runtime;

import RobotKitRuntime;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.CollisionApproximation;
import materia.robot.model.JointType;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeContactPair;
import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;

/** Compiles the editable semantic robot model into an execution blueprint. */
class RobotRuntimeCompiler {
  /**
   * Validates a model and produces its immutable native execution blueprint.
   *
   * This is the domain-typing boundary: it checks topology and backend
   * support before assigning deterministic runtime indices.
   */
  public static function compile(robot:RobotModel,
      profile:RobotProfile,
      revision:Int = 1,
      calibrationRevision:Int = 0):RobotRuntimeBlueprint {
    final diagnostics = validate(robot, profile, revision, calibrationRevision);
    if (diagnostics.length > 0) throw RobotCompileException(robot?.name ?? "<null>", diagnostics);
    // A robot whose authored sensors are all external still gets the native
    // runtime's default sensor slots, ahead of its authored ones.
    var authoredNativeSensors = false;
    for (sensor in robot.sensors) {
      if (!RobotRuntimeSensorBlueprint.isExternalKind(sensor.kind)) {
        authoredNativeSensors =
          true;
      }
    }
    var sensorIdentityIds = [for (sensor in robot.sensors) sensor.id];
    if (!authoredNativeSensors) sensorIdentityIds = ["joint_encoders", "imu", "lidar"].concat(sensorIdentityIds);
    final result = RobotRuntimeBlueprint(revision,
      robot.joints.length,
      robot.links.length,
      robot.frames.length,
      RobotRuntimeIdentity([for (link in robot.links) link.id],
      [for (joint in robot.joints) joint.id],
      sensorIdentityIds,
      {
        frames: [for (frame in robot.frames) frame.id],
        frameLinks: [for (frame in robot.frames) frame.link.id],
        visuals: [for (link in robot.links) link.visualGeometry],
        collisions: [for (link in robot.links) link.collisionGeometry],
        collisionApproximation: robot.collisionApproximation
      }),
      RobotRuntimeProfileCompiler.compileConfiguration(robot, profile),
      calibrationRevision);
    for (actuator in robot.actuators) {
      final drive = actuator.drive;
      final cylinder = drive?.cylinder();
      if (cylinder != null) {
        // Pneumatic outputs survive an ordinary stop; hydraulic valves close centre.
        // Emergency stops and faults de-energize every coil.
        ensureDigitalChannel(result, cylinder.channelA, cylinder.hydraulic() == null);
        if (cylinder.channelB != null) ensureDigitalChannel(result, cylinder.channelB, cylinder.hydraulic() == null);
      }
      final processVelocity = actuator.processVelocity;
      if (processVelocity != null) {
        ensureAnalogChannel(result, processVelocity.speedChannel);
        ensureAnalogChannel(result, processVelocity.directionChannel);
      }
    }

    for (contact in robot.switches) {
      result.switches.push(materia.robot.model.JointSwitch(contact.id,
        contact.joint,
        contact.frameId,
        contact.role,
        {
          side: contact.side,
          trip: contact.trip,
          hysteresis: contact.hysteresis,
          repeatability: contact.repeatability
        },
        {
          seed: contact.seed,
          driveJoint: contact.driveJoint,
          homeAfter: contact.homeAfter,
          limitOnceReferenced: contact.limitOnceReferenced
        }));
    }
    result.floatingBase = robot.floatingBase;
    result.collisionApproximation = switch (robot.collisionApproximation) {
      case CollisionApproximation.None:
        RobotKitRuntimeConstants.RK_COLLISION_APPROXIMATION_NONE;
      case CollisionApproximation.BoundsBox:
        RobotKitRuntimeConstants.RK_COLLISION_APPROXIMATION_BOUNDS_BOX;
      default:
        throw 'Unknown collision approximation ${robot.collisionApproximation}';
    };
    for (index in 0...robot.links.length) {
      final link = robot.links[index];
      result.links[index] = RobotRuntimeLinkBlueprint(link.mass, link.centerOfMass, link.inertiaTensor);
      for (shape in link.collisionShapes) result.linkCollisionShapes.push(RobotRuntimeLinkShape(index, shape));
    }
    for (index in 0...robot.joints.length) {
      final joint:materia.robot.model.Joint = robot.joints[index];
      final parent = robot.links.indexOf(joint.parent);
      final child = robot.links.indexOf(joint.child);
      if (parent < 0 || child < 0) throw 'Joint ${joint.name} references a link outside robot ${robot.name}';
      final nativeType = switch (joint.type) {
        case JointType.Fixed:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_FIXED;
        case JointType.Revolute, JointType.Continuous:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE;
        case JointType.Prismatic:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_PRISMATIC;
        case JointType.Floating:
          throw 'Joint ${joint.name} has unsupported floating type; set RobotModel.floatingBase';
        default:
          throw 'Joint ${joint.name} has unknown type ${joint.type}';
      };
      final compiled = RobotRuntimeJointBlueprint(index,
        nativeType,
        parent,
        child,
        {
          lower: joint.limits.lower,
          upper: joint.limits.upper,
          maxEffort: joint.limits.effort,
          maxRate: joint.limits.velocity,
          maxAcceleration: joint.limits.maxAcceleration,
          maxJerk: joint.limits.maxJerk
        },
        {
          parentPosition: joint.parentFramePosition,
          parentRotation: joint.parentFrameRotation,
          childPosition: joint.childFramePosition,
          childRotation: joint.childFrameRotation,
          axis: joint.axis
        }) {
          overtravel = joint.limits.overtravel,
          passive = joint.passive
        };
      for (actuator in robot.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(jointId, ratio, _) if (jointId == joint.id):
            final drive = actuator.drive;
            final cylinder = drive?.cylinder();
            if (cylinder != null) {
              result.cylinderDrives.push(RobotRuntimeCylinderDriveBlueprint(index, cylinder));
            }
            if (actuator.processVelocity != null) {
              final process = actuator.processVelocity;
              result.velocityDrives.push(RobotRuntimeVelocityDriveBlueprint(index,
                process.speedChannel,
                process.directionChannel,
                process.radiansPerSpeedUnit,
                requiredProcessLimit(actuator.maxEffort, actuator.id, "effort") * Math.abs(ratio) * actuator.efficiency,
                requiredProcessLimit(actuator.maxRate, actuator.id, "rate") / Math.abs(ratio)));
            }
          case _:
        }
      }
      // Every modelled motor holds its shaft (`MotorHold`). An open-loop stepper reports its commanded rotor steps;
      // physical lag and sag remain in the links and switches, not in the controller's motor counters (RF13b).
      for (actuator in robot.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(jointId, ratio, offset) if (jointId == joint.id):
            if (actuator.fullStepsPerRevolution > 0.0 && actuator.processVelocity == null
              && actuator.encoder == "") {
              final microsteps = actuator.microsteps;
              if (microsteps == null || microsteps <= 0) throw 'Stepper "${actuator.id}" needs its driver microsteps';
              final scale = actuator.fullStepsPerRevolution * microsteps / (2.0 * Math.PI);
              if (compiled.stepperStepsPerUnit != 0.0
                && (compiled.stepperStepsPerUnit != ratio * scale || compiled.stepperOffset != offset * scale)) {
                throw 'Independent stepper counters need separate shaft joints: "${joint.id}"';
              }
              compiled.stepperStepsPerUnit = ratio * scale;
              compiled.stepperOffset = offset * scale;
            }
            final hold = materia.robot.model.MotorHold.of(robot, actuator);
            if (hold != null) {
              final previousStiffness = compiled.servoStiffness;
              compiled.servoStiffness += hold.stiffness;
              compiled.servoGravityCompensation = (previousStiffness * compiled.servoGravityCompensation
                + hold.stiffness * hold.gravityCompensation) / compiled.servoStiffness;
              compiled.servoDamping += hold.damping;
              compiled.positionLoopRate = Math.max(compiled.positionLoopRate, actuator.positionLoopRate);
              compiled.compliantLoad = compiled.compliantLoad || hold.compliantLoad;
              compiled.reflectedInertia += hold.inertia;
            }
          case _:
        }
      }
      compiled.armature = joint.armature;
      compiled.damping = joint.damping;
      compiled.frictionLoss = joint.frictionLoss;
      compiled.biasForce = joint.biasForce;
      compiled.limitTimeConstant = joint.limitTimeConstant;
      compiled.limitDampingRatio = joint.limitDampingRatio;
      compiled.limitImpedance = joint.limitImpedance.copy();
      result.addJoint(compiled);
    }
    // Contact pairs refer to shapes by their place in linkCollisionShapes.
    final firstShape = Map<String, Int>();
    var shapeCount = 0;
    for (link in robot.links) {
      firstShape.set(link.id, shapeCount);
      shapeCount += link.collisionShapes.length;
    }
    for (pair in robot.contactPairs) {
      // Validation guarantees both links exist.
      final firstAValue = firstShape.get(pair.linkA);
      final firstBValue = firstShape.get(pair.linkB);
      if (firstAValue == null
        || firstBValue == null) {
        throw 'Contact pair "${pair.linkA}/${pair.linkB}" references an unknown link';
      }
      final firstA = firstAValue;
      final firstB = firstBValue;
      result.contactPairs.push(RobotRuntimeContactPair(firstA + pair.shapeA, firstB + pair.shapeB, pair.surface));
    }
    for (coupling in robot.couplings) {
      var leader = -1;
      var follower = -1;
      for (index in 0...robot.joints.length) {
        if (robot.joints[index].id == coupling.leader) leader = index;
        if (robot.joints[index].id == coupling.follower) follower = index;
      }
      final compiledCoupling = RobotRuntimeJointCouplingBlueprint(leader, follower, coupling.ratio, coupling.offset) {
        stiffness = coupling.stiffness / (coupling.ratio * coupling.ratio),
        dampingRatio = coupling.dampingRatio
      };
      if (coupling.stiffnessLaw
        != null) {
        compiledCoupling.stiffnessLaw =
          [for (spring in coupling.stiffnessLaw.springs)
          {compliance: spring.compliance * coupling.ratio * coupling.ratio,
          coordinates: [for (coordinate in spring.coordinates) {
            var joint = -1;
            for (index in 0...robot.joints.length) {
              if (robot.joints[index].id == coordinate.joint) joint = index;
            }
            if (joint < 0) throw 'Unknown stiffness joint "${coordinate.joint}"';
            {
              joint: joint, coefficient: coordinate.coefficient * coupling.ratio * coupling.ratio
            };
          }]}];
      }
      result.couplings.push(compiledCoupling);
    }
    final children = [for (joint in robot.joints) joint.child];
    var root = robot.links[0];
    for (link in robot.links) {
      if (!children.contains(link)) {
        root = link;
        break;
      }
    }
    if (!authoredNativeSensors) {
      for (sensor in RobotRuntimeSensorBlueprint.defaults(robot.links.indexOf(root),
        root.id)) {
        result.sensors.push(sensor);
      }
    }
    for (sensor in robot.sensors) {
      final frame = sensor.frame;
      final link = frame?.link ?? root;
      var sensorJoint = -1;
      if (sensor.joint != null) {
        for (jointIndex in 0...robot.joints.length) {
          if (robot.joints[jointIndex].id
            == sensor.joint) {
            sensorJoint = jointIndex;
          }
        }
      }
      result.sensors.push(RobotRuntimeSensorBlueprint(sensor.id,
        sensor.kind,
        {
          frameId: frame?.id ?? link.id,
          linkId: link.id,
          link: robot.links.indexOf(link),
          position: frame?.position ?? [0.0, 0.0, 0.0],
          rotation: frame?.rotation ?? [0.0, 0.0, 0.0, 1.0]
        },
        {
          updateRate: sensor.updateRate,
          rayCount: sensor.rayCount,
          maxRange: sensor.maxRange,
          noiseStddev: sensor.noiseStddev,
          noiseSeed: sensor.noiseSeed,
          startAngleRadians: sensor.startAngleRadians,
          fieldOfViewRadians: sensor.fieldOfViewRadians,
          joint: sensorJoint,
          windowLower: sensor.windowLower,
          windowUpper: sensor.windowUpper,
          hysteresis: sensor.hysteresis,
          zoneBoxes: sensor.zoneBoxes,
          supply: sensor.supply,
          camera: sensor.camera
        }));
    }
    for (brake in robot.brakes) {
      var jointIndex = -1;
      for (i in 0...robot.joints.length) {
        if (robot.joints[i].id == brake.joint) jointIndex = i;
      }
      ensureDigitalChannel(result, brake.releaseChannel, true);
      result.brakes.push(RobotRuntimeBrakeBlueprint(jointIndex,
        brake.releaseChannel,
        brake.releasedSensor,
        std.Int64.ofInt(brake.releaseTimeoutMs) * std.Int64.ofInt(1000000),
        std.Int64.ofInt(brake.feedbackMaxAgeMs) * std.Int64.ofInt(1000000)));
      result.brakePhysics.push(RobotRuntimeBrakePhysicsBlueprint(jointIndex,
        brake.holdingEffort,
        brake.releaseDelay,
        brake.applicationDelay));
    }
    return result;
  }

  static function requiredProcessLimit(value:Null<Float>, actuatorId:String, label:String):Float {
    if (value == null || !(value > 0.0)
      || !Math.isFinite(value)) {
      throw 'Process actuator "$actuatorId" needs a positive finite $label limit';
    }
    return value;
  }

  static function ensureDigitalChannel(blueprint:RobotRuntimeBlueprint, id:String, keepOnStop:Bool):Void {
    for (channel in blueprint.channels) {
      if (channel.id == id) {
        if (!(switch (channel.safeValue) {
          case materia.robot.execution.ProcessEventValue.Digital(false): true;
          default: false;
        })) {
          throw 'Cylinder valve channel "$id" must be digital and safe when de-energized';
        }
        if (channel.keepOnStop != keepOnStop) throw 'Cylinder valve channel "$id" has the wrong normal-stop policy';
        return;
      }
    }
    blueprint.channels.push(ProcessChannelDeclaration(id,
      materia.robot.execution.ProcessEventValue.Digital(false),
      keepOnStop));
  }

  static function ensureAnalogChannel(blueprint:RobotRuntimeBlueprint, id:String):Void {
    for (channel in blueprint.channels) {
      if (channel.id == id) {
        if (!(switch (channel.safeValue) {
          case ProcessEventValue.Analog(0.0): true;
          default: false;
        })) {
          throw 'Process velocity channel "$id" must be analog and safe at zero';
        }
        return;
      }
    }
    blueprint.channels.push(ProcessChannelDeclaration(id, ProcessEventValue.Analog(0.0), false));
  }

  /** Returns all semantic diagnostics without attempting native lowering. */
  public static function validate(robot:RobotModel,
      profile:RobotProfile,
      revision:Int = 1,
      calibrationRevision:Int = 0):Array<RobotCompileDiagnostic> {
    return RobotRuntimeValidator.validate(robot, profile, revision, calibrationRevision);
  }

  /**
   * Which way positive motion of wheel joint `index` drives the base, with every
   * joint above it at zero: +1 when the wheel spins about the root link's +Y, so
   * it rolls along +X, -1 about -Y, and 0 when its axis is not lateral.
   */
  public static function wheelDirection(robot:RobotModel, index:Int):Int {
    return RobotRuntimeProfileCompiler.wheelDirection(robot, index);
  }
}
