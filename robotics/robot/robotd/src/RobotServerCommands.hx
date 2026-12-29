package robotd;

import RobotKitRuntime;
import materia.robot.protocol.ControlHeartbeat;
import materia.robot.protocol.Fault;
import materia.robot.protocol.JointTargets;
import materia.robot.protocol.PathControl;
import materia.robot.protocol.PlanSubmission;
import materia.robot.protocol.RobotFrame;
import materia.robot.protocol.RobotMessageType;
import materia.robot.protocol.RobotProtocol;
import materia.robot.protocol.SafetyReset;
import materia.robot.protocol.Stop;
import materia.robot.runtime.RobotRuntimeError;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes;
import std.Int64;
import std.wire.MessagePack;

/** Command frame dispatch, lease checks, and safety transitions for `RobotServer`. */
class RobotServerCommands {
  internal static function handleFrame(s:RobotServer, frame:RobotFrame):Void {
    switch frame.messageType {
      case RobotMessageType.DeploymentChange:
        if (s.client != null) s.handleDeploymentChange(s.client, s.sessionId, frame);
      case RobotMessageType.Hello:
        try s.handleHello(RobotProtocol.decodeHello(frame)) catch (error:Exception) s.sendFault(400,
          'invalid Hello payload: $error',
          false);
      case RobotMessageType.JointTargets:
        handleJointTargets(s, frame, RobotProtocol.decodeJointTargets(frame));
      case RobotMessageType.PlanSubmission:
        try handlePlanSubmission(s, frame,
          RobotProtocol.decodePlanSubmission(frame)) catch (error:Exception) s.sendFault(422,
          'invalid plan payload: $error',
          false);
      case RobotMessageType.PathControl:
        try handlePathControl(s, frame, RobotProtocol.decodePathControl(frame)) catch (error:Exception) s.sendFault(422,
          'invalid path control payload: $error',
          false);
      case RobotMessageType.Stop:
        if (s.client != null) handleStop(s, s.client, s.sessionId, frame);
      case RobotMessageType.SafetyReset:
        final value:SafetyReset = RobotProtocol.decodeSafetyReset(frame);
        if (!remoteOwnsControl(s)
          || !sameRobot(s, value.robotId) || !validSession(s, frame) || !validCommandSequence(s, frame.sequence)) {
          s.sendFault(400, "invalid safety reset session", false);
        } else {
          try {
            s.runtime.resetSafety64(nextRuntimeSequence(s));
            s.lastRequestSequence = frame.sequence;
            s.servedState = true;
          } catch (error:Exception) {
            s.sendFault(422, 'safety reset rejected: $error', false);
          }
        }
      case RobotMessageType.ControlHeartbeat:
        handleControlHeartbeat(s, frame, RobotProtocol.decodeControlHeartbeat(frame));
      case _:
        s.sendFault(404, "unsupported RobotKit message", false);
    }
  }

  internal static function handleStop(s:RobotServer, transport:TransportHandle, targetSession:Int64,
      frame:RobotFrame):Void {
    if (!s.principals.exists(transport.rawValue)) {
      s.sendTo(transport,
        targetSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 401, "authentication required", false)),
        0,
        null,
        targetSession));
      return;
    }
    var value:Stop;
    try value = RobotProtocol.decodeStop(frame) catch (error:Exception) {
      s.sendTo(transport,
        targetSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 400, 'invalid stop payload: $error', false)),
        0,
        null,
        targetSession));
      return;
    }
    if (!sameRobot(s, value.robotId)) {
      s.sendTo(transport,
        targetSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 400, "invalid stop robot", false)),
        0,
        null,
        targetSession));
      return;
    }
    try {
      // Any authenticated stop is accepted idempotently regardless of lease ownership or sequence.
      // A normal stop never downgrades an already latched emergency stop or fault.
      var alreadyStopped = false;
      if (!value.emergency) {
        final safety = s.runtime.snapshot().safety;
        alreadyStopped = safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
          || safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT;
      }
      if (!alreadyStopped) {
        s.runtime.submitStop64(nextRuntimeSequence(s), value.emergency);
      }
      final activeClient = s.client;
      if (activeClient != null && transport.rawValue == activeClient.rawValue
        && Int64.compare(frame.sequence, s.lastRequestSequence) > 0) {
        s.lastRequestSequence = frame.sequence;
      }
      s.servedState = true;
    } catch (error:Exception) {
      s.sendTo(transport,
        targetSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 422, 'stop rejected: $error', false)),
        0,
        null,
        targetSession));
    }
  }

  static function handleJointTargets(s:RobotServer, frame:RobotFrame, value:JointTargets):Void {
    if (!s.controllerGranted || !remoteOwnsControl(s)) {
      s.sendFault(403, "control lease not granted", false);
      return;
    }
    if (!validSession(s, frame) || !sameRobot(s, value.robotId) || Int64.compare(frame.sequence, value.sequence) != 0) {
      s.sendFault(400, "invalid RobotKit session or robot", false);
      return;
    }
    if (!validCommandSequence(s, value.sequence)) {
      s.sendFault(409, "stale RobotKit command sequence", false);
      return;
    }
    if (Int64.compare(value.expiryNs, Int64.ofInt(0)) != 0) {
      s.sendFault(422, "absolute deadlines require clock synchronization", false);
      return;
    }
    if (value.targets == null || value.targets.length == 0 || value.targets.length > s.blueprint.jointCount) {
      s.sendFault(422, "joint target batch has an invalid size", false);
      return;
    }
    try {
      final targets:Array<materia.robot.core.JointTarget> = [];
      final seen = Map<Int, Bool>();
      var hasVelocity = false;
      for (target in value.targets) {
        if (target == null || target.joint < 0
          || target.joint >= s.blueprint.jointCount || seen.exists(target.joint) || !Math.isFinite(target.target)) {
          s.sendFault(422, "joint target batch contains an invalid target", false);
          return;
        }
        seen.set(target.joint, true);
        final mode = switch target.mode {
          case 1:
            materia.robot.core.JointTargetMode.Position;
          case 2:
            materia.robot.core.JointTargetMode.Velocity;
          case 3:
            materia.robot.core.JointTargetMode.Effort;
          case _:
            null;
        };
        if (mode == null) {
          s.sendFault(422, "joint target batch contains an unsupported mode", false);
          return;
        }
        if (mode == materia.robot.core.JointTargetMode.Velocity) hasVelocity = true;
        targets.push(materia.robot.core.JointTarget(target.joint, mode, target.target));
      }
      final expiresAtNs:Null<Int64> = hasVelocity
        ? Int64.add(s.runtime.snapshot().sourceTimestampNs, s.velocityTargetExpiryNs)
        : null;
      s.runtime.submitTargets64(targets, nextRuntimeSequence(s), null, expiresAtNs);
      s.lastRequestSequence = value.sequence;
      s.servedState = true;
    } catch (error:Exception) {
      s.sendFault(422, 'command batch rejected: $error', false);
    }
  }

  static function handleControlHeartbeat(s:RobotServer, frame:RobotFrame, value:ControlHeartbeat):Void {
    if (!s.controllerGranted
      || !remoteOwnsControl(s) || !validSession(s, frame) || !sameRobot(s, value.robotId)
      || Int64.compare(value.leaseId,
      s.sessionId) != 0) {
      s.sendFault(400, "invalid control lease heartbeat", false);
      return;
    }
    s.lastLeaseRenewalNs = NativeKit.nk_time_now_ns();
  }

  static function handlePlanSubmission(s:RobotServer, frame:RobotFrame, value:PlanSubmission):Void {
    if (!s.controllerGranted || !remoteOwnsControl(s)) {
      s.sendFault(403, "control lease not granted", false);
      return;
    }
    if (!validSession(s, frame) || !sameRobot(s, value.robotId) || !validCommandSequence(s, frame.sequence)) {
      s.sendFault(400, "invalid plan session, robot, or sequence", false);
      return;
    }
    if (!s.runtime.capabilities("robotd").execution.plans) {
      s.sendFault(422, "runtime does not support execution plans", false);
      return;
    }
    try {
      final plan = value.toWorld();
      if (plan.startPosition.length != s.blueprint.jointCount) throw "plan joint count does not match robot";
      s.runtime.submitPlan(plan, nextRuntimeSequenceInt(s));
      s.lastRequestSequence = frame.sequence;
      s.servedState = true;
    } catch (error:RobotRuntimeError) {
      s.sendFault(error.status, error.toString(), false);
    } catch (error:Exception) {
      s.sendFault(422, 'plan rejected: $error', false);
    }
  }

  static function handlePathControl(s:RobotServer, frame:RobotFrame, value:PathControl):Void {
    if (!s.controllerGranted || !remoteOwnsControl(s)) {
      s.sendFault(403, "control lease not granted", false);
      return;
    }
    if (!validSession(s, frame) || !sameRobot(s, value.robotId) || !validCommandSequence(s, frame.sequence)) {
      s.sendFault(400, "invalid path control session, robot, or sequence", false);
      return;
    }
    try {
      final sequence = nextRuntimeSequenceInt(s);
      switch value.action {
        case 1:
          s.runtime.submitHold(sequence);
        case 2:
          s.runtime.submitResume(sequence);
        case 3:
          s.runtime.submitAbort(sequence);
        case 4:
          s.runtime.submitFeedOverride(sequence, value.feedScale);
        case _:
          throw "invalid path control action";
      }
      s.lastRequestSequence = frame.sequence;
      s.servedState = true;
    } catch (error:RobotRuntimeError) {
      s.sendFault(error.status, error.toString(), false);
    } catch (error:Exception) {
      s.sendFault(422, 'path control rejected: $error', false);
    }
  }

  static function nextRuntimeSequenceInt(s:RobotServer):Int {
    final sequence = nextRuntimeSequence(s);
    if (Int64.compare(sequence, Int64.ofInt(0x7fffffff)) > 0) throw "runtime command sequence exhausted";
    return Int64.toInt(sequence);
  }

  internal static function checkControlLeaseTimeout(s:RobotServer):Void {
    if (!s.controllerGranted || !remoteOwnsControl(s)
      || Int64.compare(s.lastLeaseRenewalNs, Int64.ofInt(0)) <= 0) {
      return;
    }
    final elapsedNs = Int64.sub(NativeKit.nk_time_now_ns(), s.lastLeaseRenewalNs);
    final timeoutNs = Int64.fromFloat(RobotServer.CONTROL_LEASE_TIMEOUT_MS * 1000000.0);
    if (Int64.compare(elapsedNs, timeoutNs) < 0) return;
    println('robotd: control lease expired for session ${s.sessionId}');
    final current = s.client;
    if (current != null) s.closeClient(current);
    else releaseRemoteOwner(s);
  }

  static function validSession(s:RobotServer, frame:RobotFrame):Bool return Int64.compare(frame.sessionId, s.sessionId)
    == 0;

  static function validCommandSequence(s:RobotServer, sequence:Int64):Bool return Int64.compare(sequence,
    Int64.ofInt(0)) > 0 && Int64.compare(sequence,
    s.lastRequestSequence) > 0;

  internal static function nextRuntimeSequence(s:RobotServer):Int64 {
    s.runtimeSequence = Int64.add(s.runtimeSequence, Int64.ofInt(1));
    return s.runtimeSequence;
  }

  static function remoteOwnsControl(s:RobotServer):Bool return switch s.controlOwner {
    case RemoteController(ownerSession):
      s.client != null && s.principals.exists(s.client.rawValue) && RobotServerAuth.principalFor(s, s.client).mayCommand
        && Int64.compare(ownerSession,
        s.sessionId) == 0;
    case _:
      false;
  }

  internal static function releaseRemoteOwner(s:RobotServer):Void {
    if (!remoteOwnsControl(s)) return;
    s.controlOwner = None;
    s.behaviorPositions = null;
    s.behaviorRunner?.reset();
    s.runtime.submitStop64(nextRuntimeSequence(s), true);
  }

  static function sameRobot(s:RobotServer, value:Int64):Bool return Int64.compare(value, Int64.ofInt(s.robotId)) == 0;
}
