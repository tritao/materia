package robotd;

import materia.robot.protocol.Fault;
import materia.robot.protocol.Hello;
import materia.robot.protocol.RobotDescription;
import materia.robot.protocol.RobotFrame;
import materia.robot.protocol.RobotMessageType;
import materia.robot.protocol.RobotProtocol;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes;
import robotd.OutboundScheduler.OutboundPolicy;
import std.Int64;
import std.wire.MessagePack;
import std.wire.WireFailure;

/** Hello handshake, authentication, observer promotion, and deployment switching for `RobotServer`. */
class RobotServerAuth {
  internal static function handleObserverFrame(s:RobotServer, transport:TransportHandle, frame:RobotFrame):Void {
    final observerSession = s.observerSessions.get(transport.rawValue);
    if (observerSession == null) return;
    if (frame.messageType == RobotMessageType.DeploymentChange) {
      s.handleDeploymentChange(transport, observerSession, frame);
      return;
    }
    if (frame.messageType == RobotMessageType.Stop) {
      s.handleStop(transport, observerSession, frame);
      return;
    }
    if (frame.messageType != RobotMessageType.Hello) {
      s.sendTo(transport,
        observerSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 403, "observer is read-only", false)),
        0,
        null,
        observerSession));
      return;
    }
    var value:Hello;
    try value = RobotProtocol.decodeHello(frame) catch (error:Exception) {
      s.sendTo(transport,
        observerSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 400, 'invalid Hello payload: $error', false)),
        0,
        null,
        observerSession));
      return;
    }
    if (value.protocolVersion != RobotFrame.VERSION) return;
    if (s.observerHello.get(transport.rawValue) == true) {
      s.sendTo(transport,
        observerSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 409, "session already established", false)),
        0,
        null,
        observerSession));
      return;
    }
    try authenticateHello(s, transport, value) catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: observer authentication failed: ${error.message}\n');
      s.sendTo(transport,
        observerSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 401, "authentication or authorization denied", true)),
        0,
        null,
        observerSession));
      return;
    }
    try {
      final scheduler = s.outbound.get(transport.rawValue);
      if (scheduler == null) throw "missing outbound scheduler";
      scheduler.configure(value.subscriptions);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: observer subscription config failed: ${error.message}\n');
      s.sendTo(transport,
        observerSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 422, "invalid stream subscriptions", false)),
        0,
        null,
        observerSession));
      return;
    }
    final principal = principalFor(s, transport);
    s.sendTo(transport,
      observerSession,
      RobotProtocol.welcome(materia.robot.protocol.Welcome({
        protocolVersion: RobotFrame.VERSION,
        serverName: "robotd",
        sessionId: observerSession,
        robotId: Int64.ofInt(s.robotId),
        controlGranted: false,
        leaseId: Int64.ofInt(0),
        leaseTimeoutMs: 0,
        capabilities: OutboundPolicy.capabilities(),
        identity: principal.identity,
        permissions: grants(principal)
      }),
      observerSession));
    s.sendTo(transport,
      observerSession,
      RobotProtocol.description(RobotDescription(Int64.ofInt(s.robotId),
      s.robot.name,
      [for (link in s.robot.links) link.name],
      [for (joint in s.robot.joints) joint.name]),
      observerSession));
    s.sendTo(transport,
      observerSession,
      RobotProtocol.capabilities(materia.robot.protocol.CapabilityCodec.encode(s.runtime.capabilities("robotd"),
      Int64.ofInt(s.robotId)),
      observerSession));
    s.observerHello.set(transport.rawValue, true);
    final latest = s.runtime.snapshot().withRobotId(Int64.ofInt(s.robotId));
    s.sendStateTo(transport, observerSession, latest);
  }

  internal static function principalFor(s:RobotServer,
      transport:Null<TransportHandle>):materia.robot.auth.AuthPrincipal {
    if (transport == null) throw "No session transport";
    final value = s.principals.get(transport.rawValue);
    if (value == null) throw "Session is not authenticated";
    return value;
  }

  static function authenticateHello(s:RobotServer, transport:Null<TransportHandle>, value:Hello):Void {
    if (transport == null) throw "No client";
    final principal = s.authorization.authenticate(value.identity, value.token);
    if (!principal.mayObserve) throw "Observation permission denied";
    if (value.requestedRole != "controller" && value.requestedRole != "observer"
      && value.requestedRole != "stream" && value.requestedRole != "deployment") {
      throw "Unknown role";
    }
    if (value.requestedRole == "controller" && !principal.mayCommand) throw "Command permission denied";
    if (value.requestedRole == "deployment" && !principal.mayDeploy) throw "Deployment permission denied";
    for (subscription in value.subscriptions) {
      if (value.requestedRole == "controller" && (subscription.family
        == "camera" || subscription.family == "observation")) {
        throw "Bulk streams require a separate stream connection";
      }
    }
    s.principals.set(transport.rawValue, principal);
  }
  internal static function handleDeploymentChange(s:RobotServer, transport:TransportHandle, targetSession:Int64,
      frame:RobotFrame):Void {
    final principal = s.principals.get(transport.rawValue);
    try {
      if (principal == null || !principal.mayDeploy || Int64.compare(frame.sessionId,
        targetSession) != 0) {
        throw "Deployment permission denied";
      }
      switch s.controlOwner {
        case None:
        case _:
          throw "Deployment change requires an idle controller";
      }
      final previous = s.deploymentSequences.get(transport.rawValue);
      if (Int64.compare(frame.sequence, Int64.ofInt(0)) <= 0 || (previous != null && Int64.compare(frame.sequence,
        previous) <= 0)) {
        throw "Stale deployment request";
      }
      s.deploymentSequences.set(transport.rawValue, frame.sequence);
      final request:materia.robot.protocol.DeploymentChange =
        switch MessagePack.decode<materia.robot.protocol.DeploymentChange>(frame.payload) {
          case Ok(value): value;
          case Err(error): throw WireFailure(error);
        };
      final path = s.authorization.deploymentPath(principal, request.name);
      // Validate the complete configured deployment before relinquishing the current host.
      RobotDeployment(path);
      s.setNextDeployment(path);
    } catch (_:Exception) {
      s.sendTo(transport,
        targetSession,
        RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(Fault(Int64.ofInt(s.robotId), 403, "deployment change denied", false)),
        0,
        null,
        targetSession));
    }
  }

  internal static function handleHello(s:RobotServer, value:Hello):Void {
    if (s.helloComplete) {
      s.sendFault(409, "session already established", false);
      return;
    }
    if (value.protocolVersion != RobotFrame.VERSION) {
      s.sendFault(426, "unsupported RobotKit protocol version", true);
      return;
    }
    try {
      authenticateHello(s, s.client, value);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: client authentication failed: ${error.message}\n');
      s.sendFault(401, "authentication or authorization denied", true);
      return;
    }
    final scheduler = s.client == null ? null : s.outbound.get(s.client.rawValue);
    try {
      scheduler?.configure(value.subscriptions);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: client subscription config failed: ${error.message}\n');
      s.sendFault(422, "invalid stream subscriptions", false);
      return;
    }
    s.controllerGranted = value.requestedRole == "controller" && principalFor(s, s.client).mayCommand
      && switch s.controlOwner {
        case None:
          true;
        case _:
          false;
      };
    if (s.controllerGranted) {
      s.controlOwner = RemoteController(s.sessionId);
      s.lastLeaseRenewalNs = NativeKit.nk_time_now_ns();
    }
    s.send(RobotProtocol.welcome(materia.robot.protocol.Welcome({
      protocolVersion: RobotFrame.VERSION,
      serverName: "robotd",
      sessionId: s.sessionId,
      robotId: Int64.ofInt(s.robotId),
      controlGranted: s.controllerGranted,
      leaseId: s.controllerGranted ? s.sessionId : Int64.ofInt(0),
      leaseTimeoutMs: s.controllerGranted ? RobotServer.CONTROL_LEASE_TIMEOUT_MS : 0,
      capabilities: OutboundPolicy.capabilities(),
      identity: principalFor(s, s.client).identity,
      permissions: grants(principalFor(s, s.client))
    }),
      s.sessionId));
    s.send(RobotProtocol.description(RobotDescription(Int64.ofInt(s.robotId),
      s.robot.name,
      [for (link in s.robot.links) link.name],
      [for (joint in s.robot.joints) joint.name]),
      s.sessionId));
    s.send(RobotProtocol.capabilities(materia.robot.protocol.CapabilityCodec.encode(s.runtime.capabilities("robotd"),
      Int64.ofInt(s.robotId)),
      s.sessionId));
    s.helloComplete = true;
    s.publishSnapshot(true);
    if (!s.controllerGranted) moveCurrentClientToObserver(s);
  }

  static function moveCurrentClientToObserver(s:RobotServer):Void {
    final current = s.client;
    if (current == null) return;
    s.observers.push(current);
    s.observerStreams.set(current.rawValue, s.stream);
    s.observerSessions.set(current.rawValue, s.sessionId);
    s.observerHello.set(current.rawValue, true);
    s.client = null;
    s.helloComplete = false;
    s.controllerGranted = false;
    s.sessionId = Int64.ofInt(0);
    s.lastRequestSequence = Int64.ofInt(0);
    s.lastSentSnapshotSequence = Int64.ofInt(-1);
  }

  static function grants(principal:materia.robot.auth.AuthPrincipal):Array<String> {
    final result:Array<String> = [];
    if (principal.mayObserve) result.push("observe");
    if (principal.mayCommand) result.push("command");
    if (principal.mayDeploy) result.push("deployment");
    return result;
  }
}
