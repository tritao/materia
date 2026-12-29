package materia.robot.recording;

import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.streams.CameraImage;
import materia.robot.world.RobotWorldEvent;
import materia.robot.world.WorldSnapshot;

import materia.robot.protocol.RecordingCommandMsg;
import materia.robot.protocol.RecordingFaultMsg;
import materia.robot.protocol.RecordingImageMsg;
import materia.robot.protocol.RecordingJointTargetMsg;
import materia.robot.protocol.RecordingPlanMsg;
import materia.robot.protocol.RecordingProcessEventMsg;
import materia.robot.protocol.RecordingProcessValueMsg;
import materia.robot.protocol.RecordingSegmentMsg;
import materia.robot.protocol.RecordingSensorMsg;
import materia.robot.protocol.RecordingSnapshotMsg;
import materia.robot.protocol.RecordingTimedEventMsg;
import materia.robot.protocol.RecordingWorldEventMsg;
import materia.robot.protocol.RecordingWorldMsg;
import std.Int64;

/** Typed conversions between world values and v9 MessagePack payloads. */
class RobotRecordingCodec {
  public static inline final VERSION:Int = 9;

  public static function command(value:RobotCommand, robotId:RobotId):RecordingCommandMsg {
    final result = RecordingCommandMsg {
      robotId,
      targets = [],
      expiryNs = Int64.ofInt(0),
      plan = null,
      feedScale = 1
    };
    switch value {
      case JointTargets(targets, expiryNs):
        result.kind = 1;
        result.targets = [for (target in targets) jointTarget(target)];
        result.expiryNs = expiryNs ?? Int64.ofInt(0);
      case ExecutionPlan(plan):
        result.kind = 3;
        result.plan = planMsg(plan);
      case Hold:
        result.kind = 4;
      case Resume:
        result.kind = 5;
      case Abort:
        result.kind = 6;
      case FeedOverride(scale):
        if (!Math.isFinite(scale) || scale <= 0) throw "Invalid recorded feed override";
        result.kind = 7;
        result.feedScale = scale;
    }
    return result;
  }

  public static function readCommand(msg:RecordingCommandMsg):RobotCommand return switch msg.kind {
    case 1:
      JointTargets([for (target in msg.targets) readJointTarget(target)],
        Int64.compare(msg.expiryNs, Int64.ofInt(0)) == 0 ? null : msg.expiryNs);
    case 3:
      final plan = msg.plan;
      if (plan == null) throw "Recorded execution plan command is missing its plan";
      ExecutionPlan(readPlan(plan));
    case 4:
      Hold;
    case 5:
      Resume;
    case 6:
      Abort;
    case 7:
      if (!Math.isFinite(msg.feedScale) || msg.feedScale <= 0) throw "Invalid recorded feed override";
      FeedOverride(msg.feedScale);
    case _:
      throw "Unsupported recorded command kind";
  };

  static function jointTarget(value:JointTarget):RecordingJointTargetMsg {
    final msg = RecordingJointTargetMsg {joint = value.joint, mode = switch value.mode {
      case Position:
        1;
      case Velocity:
        2;
      case Effort:
        3;
      case Servo:
        4;
    }, target = value.target, velocity = value.servoVelocity, stiffness = value.stiffness, damping = value.damping,
      feedforward = value.feedforward};
    return msg;
  }
  static function readJointTarget(msg:RecordingJointTargetMsg):JointTarget return switch msg.mode {
    case 1:
      JointTarget.position(msg.joint, msg.target);
    case 2:
      JointTarget.velocity(msg.joint, msg.target);
    case 3:
      JointTarget.effort(msg.joint, msg.target);
    case 4:
      JointTarget.servo(msg.joint, msg.target, msg.velocity, msg.stiffness, msg.damping, msg.feedforward);
    case _:
      throw "Unsupported recorded joint target mode";
  };
  static function segmentMsg(value:TrajectorySegment):RecordingSegmentMsg {
    final msg = RecordingSegmentMsg {
      timeFromStartNs = value.timeFromStartNs,
      durationNs = value.durationNs,
      coefficients = [for (row in value.coefficients) row.copy()]
    };
    return msg;
  }
  static function readSegment(msg:RecordingSegmentMsg):TrajectorySegment return TrajectorySegment(msg.timeFromStartNs,
    msg.durationNs,
    msg.coefficients);

  static function planMsg(value:ExecutionPlanSubmission):RecordingPlanMsg {
    final msg = RecordingPlanMsg {
      planId = value.planId,
      modelRevision = value.modelRevision,
      calibrationRevision = value.calibrationRevision,
      requiredCapabilities = value.requiredCapabilities,
      startPosition = value.startPosition.toArray(),
      startVelocity = value.startVelocity.toArray(),
      startAcceleration = value.startAcceleration.toArray(),
      positionTolerances = value.positionTolerances.toArray(),
      velocityTolerances = value.velocityTolerances.toArray(),
      accelerationTolerances = value.accelerationTolerances.toArray(),
      endsAtRest = value.endsAtRest,
      jerkUnchecked = value.jerkUnchecked,
      controlAcceleration = value.statedControlAcceleration(),
      pathClock = value.pathClock == null ? null : materia.robot.protocol.PathClockPolicyMsg.fromWorld(value.pathClock),
      segments = [for (segment in value.segments) segmentMsg(segment)],
      events = [for (event in value.events) timedEvent(event)],
      replaceAfterPlanId = value.replaceAfterPlanId,
      replaceAfterTimeNs = value.replaceAfterTimeNs
    };
    return msg;
  }
  static function readPlan(msg:RecordingPlanMsg):ExecutionPlanSubmission {
    finiteArray(msg.startPosition, "plan start position");
    finiteArray(msg.startVelocity, "plan start velocity");
    finiteArray(msg.startAcceleration, "plan start acceleration");
    finiteArray(msg.positionTolerances, "plan position tolerances");
    finiteArray(msg.velocityTolerances, "plan velocity tolerances");
    finiteArray(msg.accelerationTolerances, "plan acceleration tolerances");
    return ExecutionPlanSubmission(msg.planId, msg.modelRevision, msg.calibrationRevision, msg.requiredCapabilities, {
      position: msg.startPosition,
      velocity: msg.startVelocity,
      acceleration: msg.startAcceleration
    }, [for (segment in msg.segments) readSegment(segment)], {
      replaceAfterPlanId: msg.replaceAfterPlanId,
      replaceAfterTimeNs: msg.replaceAfterTimeNs,
      positionTolerances: msg.positionTolerances,
      velocityTolerances: msg.velocityTolerances,
      accelerationTolerances: msg.accelerationTolerances,
      endsAtRest: msg.endsAtRest,
      events: [for (event in msg.events) readTimedEvent(event)],
      jerkUnchecked: msg.jerkUnchecked,
      controlAcceleration: msg.controlAcceleration,
      purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
      pathClock: msg.pathClock?.toWorld()
    });
  }
  static function timedEvent(value:ProcessTimedEvent):RecordingTimedEventMsg {
    final msg = RecordingTimedEventMsg {timeNs = value.timeNs, channel = value.channel,
      value = processValue(value.value), holdPolicy = switch value.holdPolicy {
        case Keep:
          1;
        case SafeWhileHeld:
          2;
        case RestoreOnResume:
          3;
      }
    };
    return msg;
  }
  static function readTimedEvent(msg:RecordingTimedEventMsg):ProcessTimedEvent return ProcessTimedEvent(msg.timeNs,
    msg.channel, readProcessValue(msg.value), switch msg.holdPolicy {
      case 1:
        Keep;
      case 2:
        SafeWhileHeld;
      case 3:
        RestoreOnResume;
      case _:
        throw "Unsupported recorded process hold policy";
    });
  static function processValue(value:ProcessEventValue):RecordingProcessValueMsg {
    final msg = RecordingProcessValueMsg {digital = false, analog = 0.0, command = "", argument = 0.0};
    switch value {
      case Digital(enabled):
        msg.kind = 1;
        msg.digital = enabled;
      case Analog(number):
        msg.kind = 2;
        msg.analog = number;
      case Process(command, argument):
        msg.kind = 3;
        msg.command = command;
        msg.argument = argument;
    }
    return msg;
  }
  static function readProcessValue(msg:RecordingProcessValueMsg):ProcessEventValue return switch msg.kind {
    case 1:
      Digital(msg.digital);
    case 2:
      Analog(msg.analog);
    case 3:
      Process(msg.command, msg.argument);
    case _:
      throw "Unsupported recorded process value";
  };

  public static function sensor(value:SensorFrame, robotId:RobotId):RecordingSensorMsg {
    final msg = RecordingSensorMsg {
      robotId,
      sensorId = value.sensorId,
      kind = value.kind,
      frameId = value.frameId,
      sequence = value.sequence,
      sourceTimestampNs = value.sourceTimestampNs,
      receivedTimestampNs = value.receivedTimestampNs,
      sourceClockId = value.sourceClockId,
      receivedClockId = value.receivedClockId,
      values = value.values.toArray(),
      linkId = value.linkId,
      mountPosition = value.mountPosition.toArray(),
      mountRotation = value.mountRotation.toArray(),
      image = null
    };
    if (value.image != null) {
      final image = RecordingImageMsg {
        width = value.image.width,
        height = value.image.height,
        encoding = value.image.encoding,
        pixels = value.image.bytes()
      };
      msg.image = image;
    }
    return msg;
  }
  public static function readSensor(msg:RecordingSensorMsg):SensorFrame {
    finiteArray(msg.values, "sensor values");
    if (msg.mountPosition == null || msg.mountPosition.length != 3 || msg.mountRotation == null
      || msg.mountRotation.length != 4) {
      throw "Recorded sensor mount dimensions are invalid";
    }
    finiteArray(msg.mountPosition, "sensor mount position");
    finiteArray(msg.mountRotation, "sensor mount rotation");
    var norm = 0.0;
    for (value in msg.mountRotation) norm += value * value;
    if (Math.abs(norm - 1.0) > 0.000001) throw "Recorded sensor mount rotation is not a unit quaternion";
    return SensorFrame(msg.sensorId, msg.kind, msg.frameId, msg.sequence, msg.sourceTimestampNs, msg.values, {
      receivedTimestampNs: msg.receivedTimestampNs,
      linkId: msg.linkId,
      mountPosition: msg.mountPosition,
      mountRotation: msg.mountRotation,
      sourceClockId: msg.sourceClockId,
      receivedClockId: msg.receivedClockId,
      image: msg.image == null ? null : CameraImage(msg.image.width,
        msg.image.height,
        msg.image.encoding,
        msg.image.pixels)
    });
  }

  public static function snapshot(value:RobotSnapshot):RecordingSnapshotMsg {
    final msg = RecordingSnapshotMsg {
      id = value.id,
      sourceSequence = value.sourceSequence,
      sourceTimestampNs = value.sourceTimestampNs,
      receivedTimestampNs = value.receivedTimestampNs,
      sourceClockId = value.sourceClockId,
      receivedClockId = value.receivedClockId,
      positions = value.positions.toArray(),
      velocities = value.velocities.toArray(),
      efforts = value.efforts.toArray(),
      streamSequences = [for (stream in value.streamSequences) materia.robot.protocol.StreamSequenceMsg(stream.streamId,
        stream.kind,
        stream.sequence,
        stream.sourceClockId)],
      sensors = [for (sensor in value.sensors.toArray()) RobotRecordingCodec.sensor(sensor, value.id)],
      mode = value.mode,
      faultCode = value.faultCode,
      safety = value.safety,
      trajectoryQueueDepth = value.trajectoryQueueDepth,
      trajectoryActive = value.trajectoryActive,
      trajectoryTimeNs = value.trajectoryTimeNs,
      trajectoryDurationNs = value.trajectoryDurationNs,
      trajectoryTag = value.trajectoryTag,
      trajectoryTagTimeNs = value.trajectoryTagTimeNs,
      sessionState = value.sessionState,
      activePlanId = value.activePlanId,
      committedUntilNs = value.committedUntilNs,
      queueEndTimeNs = value.queueEndTimeNs
    };
    return msg;
  }
  public static function readSnapshot(msg:RecordingSnapshotMsg):RobotSnapshot {
    finiteArray(msg.positions, "snapshot positions");
    finiteArray(msg.velocities, "snapshot velocities");
    finiteArray(msg.efforts, "snapshot efforts");
    return RobotSnapshot(msg.id, msg.sourceSequence, msg.sourceTimestampNs, {
      positions: msg.positions,
      velocities: msg.velocities,
      efforts: msg.efforts
    }, msg.mode, msg.faultCode, {
      receivedTimestampNs: msg.receivedTimestampNs,
      sensors: [for (sensor in msg.sensors) readSensor(sensor)],
      sourceClockId: msg.sourceClockId,
      receivedClockId: msg.receivedClockId,
      safety: msg.safety,
      trajectoryQueueDepth: msg.trajectoryQueueDepth,
      trajectoryActive: msg.trajectoryActive,
      trajectoryTimeNs: msg.trajectoryTimeNs,
      trajectoryDurationNs: msg.trajectoryDurationNs,
      trajectoryTag: msg.trajectoryTag,
      trajectoryTagTimeNs: msg.trajectoryTagTimeNs,
      sessionState: msg.sessionState,
      activePlanId: msg.activePlanId,
      committedUntilNs: msg.committedUntilNs,
      queueEndTimeNs: msg.queueEndTimeNs,
      streamSequences: materia.robot.protocol.StreamSequenceMsg.values(msg.streamSequences)
    });
  }

  static function finiteArray(values:Array<Float>, label:String):Void {
    if (values == null) throw 'Recorded $label is missing';
    for (value in values) {
      if (!Math.isFinite(value)) throw 'Recorded $label is not finite';
    }
  }

  public static function fault(value:RobotFault):RecordingFaultMsg {
    final msg = RecordingFaultMsg {id = value.id, code = value.code, message = value.message, fatal = value.fatal};
    return msg;
  }
  public static function readFault(msg:RecordingFaultMsg):RobotFault return RobotFault(msg.id,
    msg.code,
    msg.message,
    msg.fatal);

  public static function world(value:WorldSnapshot):RecordingWorldMsg {
    final msg = RecordingWorldMsg {
      sequence = value.sequence,
      topologyRevision = value.topologyRevision,
      sourceTimestampNs = value.sourceTimestampNs,
      receivedTimestampNs = value.receivedTimestampNs,
      robots = [for (robot in value.robots()) snapshot(robot)]
    };
    return msg;
  }
  public static function readWorld(msg:RecordingWorldMsg):WorldSnapshot {
    final robots = Map<RobotId, RobotSnapshot>();
    for (snapshot in msg.robots) {
      final value = readSnapshot(snapshot);
      robots.set(value.id, value);
    }
    return WorldSnapshot(msg.sequence,
      msg.topologyRevision, msg.sourceTimestampNs, robots, msg.receivedTimestampNs);
  }
  public static function worldEvent(value:RobotWorldEvent):RecordingWorldEventMsg {
    final msg = RecordingWorldEventMsg();
    switch value {
      case RobotAttached(id):
        msg.kind = 1;
        msg.robotId = id;
      case RobotDetached(id):
        msg.kind = 2;
        msg.robotId = id;
      case RobotChanged(id):
        msg.kind = 3;
        msg.robotId = id;
    }
    return msg;
  }
  public static function readWorldEvent(msg:RecordingWorldEventMsg):RobotWorldEvent return switch msg.kind {
    case 1:
      RobotAttached(msg.robotId);
    case 2:
      RobotDetached(msg.robotId);
    case 3:
      RobotChanged(msg.robotId);
    case _:
      throw "Unsupported recorded world event";
  };
  public static function processEvent(value:FiredProcessEvent, robotId:RobotId):RecordingProcessEventMsg {
    final msg = RecordingProcessEventMsg {
      robotId,
      planId = value.planId,
      channel = value.channel,
      value = processValue(value.value),
      scheduledTimeNs = value.scheduledTimeNs,
      appliedOwnerTimeNs = value.appliedOwnerTimeNs,
      cause = value.cause
    };
    return msg;
  }
  public static function readProcessEvent(msg:RecordingProcessEventMsg):FiredProcessEvent return FiredProcessEvent(msg.planId,
    msg.channel,
    readProcessValue(msg.value),
    msg.scheduledTimeNs,
    msg.appliedOwnerTimeNs,
    msg.cause);
}
