package robotd;
import RobotKitRuntime;
import nativekit.ffi.NativeKitTypes;
import std.wire.WireFailure;

import nativekit.ffi.NativeKit;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.app.Runtime;
import std.Int64;
import std.bytes.Bytes;
import std.wire.MessagePack;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotSnapshot;
import robotkit.runtime.RobotSnapshotMailbox;
import robotkit.runtime.RobotRuntime;
import robotkit.simulation.SimulationHarness;
import robotkit.behavior.RobotBehavior;
import robotkit.behavior.RobotBehaviorRunner;
import robotkit.protocol.ControlHeartbeat;
import robotkit.protocol.Fault;
import robotkit.protocol.CameraFrame;
import robotkit.protocol.Hello;
import robotkit.protocol.JointTargets;
import robotkit.protocol.RobotDescription;
import robotkit.protocol.RobotFrame;
import robotkit.protocol.RobotFrame.RobotFrameStream;
import robotkit.protocol.RobotMessageType;
import robotkit.protocol.RobotProtocol;
import robotkit.protocol.PixelFormat;
import robotkit.protocol.RobotStateMsg;
import robotkit.protocol.SafetyReset;
import robotkit.protocol.Stop;
import robotkit.protocol.PlanSubmission;
import robotkit.protocol.PathControl;
import robotkit.runtime.RobotRuntimeError;
import robotkit.protocol.SensorFrameMsg;
import haxeon.platform.interop.TransportInterop;
import robotkit.core.RobotSensorFrames;
import robotkit.runtime.RuntimeRobotAdapter;
import robotkit.core.RobotEvent;
import robotkit.core.RobotEventRing;
import robotkit.perception.PerceptionHost;
import robotkit.perception.PerceptionPipelineRegistry;
import robotkit.deployment.PerceptionPipelineConfig;
import robotkit.protocol.ImageDetectionObservationMsg;
import robotd.OutboundScheduler.OutboundPolicy;

private enum ControlOwner {
  None;
  LocalBehavior;
  RemoteController(session:Int64);
}

/** Authoritative robot process boundary. RobotRuntime ownership stays off the network path. */
class RobotServer implements std.Disposable {
  public static inline final CONTROL_LEASE_TIMEOUT_MS:Int = 3000;
  public static inline final VELOCITY_TARGET_EXPIRY_MS:Int = 100;

  final robot:RobotModel;
  final blueprint:RobotRuntimeBlueprint;
  final runtime:RobotRuntime;
  final simulation:Null<SimulationHarness>;
  final nativeRuntime:Runtime;
  final listener:OwnedListenerHandle;
  final port:Int;
  final velocityTargetExpiryNs:Int64;
  final authorization:robotkit.auth.RobotAuthorization;
  final principals:Map<Int, robotkit.auth.AuthPrincipal> = [];
  final deploymentSequences:Map<Int, Int64> = [];
  public var nextDeployment(default, null):Null<String> = null;
  final listenAddress:String;
  final robotId:Int;
  var subscription:Null<EventSubscription> = null;
  final behaviorRunner:Null<RobotBehaviorRunner>;
  var client:Null<TransportHandle>;
  final observers:Array<TransportHandle> = [];
  final observerStreams:Map<Int, RobotFrameStream> = new Map<Int, RobotFrameStream>();
  final observerSessions:Map<Int, Int64> = new Map<Int, Int64>();
  final observerHello:Map<Int, Bool> = new Map<Int, Bool>();
  final outbound:Map<Int, OutboundScheduler> = new Map<Int, OutboundScheduler>();
  final bulkBudgetBytes:Int;
  final fixtureTick:Null<Void->Void>;
  final perception:Null<PerceptionHost>;
  final perceptionConsumers:Map<String, Array<String>> = new Map<String, Array<String>>();
  final perceptionSequences:Map<String, Int64> = new Map<String, Int64>();
  final inferenceSequences:Map<String, robotkit.protocol.StreamSequenceMsg> = [];
  final producedEvents = new RobotEventRing();
  final hostedRobot:RuntimeRobotAdapter;
  var stream:RobotFrameStream = new RobotFrameStream();
  final snapshots = new RobotSnapshotMailbox();
  var sessionId:Int64 = std.Int64.ofInt(0);
  var nextSessionId:Int64 = std.Int64.ofInt(1);
  var controllerGranted:Bool = false;
  var lastRequestSequence:Int64 = std.Int64.ofInt(0);
  var lastSentSnapshotSequence:Int64 = std.Int64.ofInt(-1);
  var lastPublishedSnapshotSequence:Int64 = std.Int64.ofInt(-1);
  var helloComplete:Bool = false;
  var servedState:Bool = false;
  var onceMode:Bool = false;
  var behaviorPositions:Null<Array<Float>> = null;
  var controlOwner:ControlOwner = None;
  var runtimeSequence:Int64 = Int64.ofInt(0);
  var lastLeaseRenewalNs:Int64 = Int64.ofInt(0);
  var behaviorStopped:Bool = false;
  var disposed:Bool = false;

  public function new(robot:RobotModel,
      blueprint:RobotRuntimeBlueprint,
      runtime:RobotRuntime,
      simulation:Null<SimulationHarness>,
      port:Int,
      robotId:Int,
      authorization:robotkit.auth.RobotAuthorization,
      ?behavior:RobotBehavior,
      ?listenAddress:String = "127.0.0.1",
      ?bulkBudgetBytes:Int = 0,
      ?fixtureTick:Void->Void,
      ?perceptionConfigs:Array<PerceptionPipelineConfig>,
      ?velocityTargetExpiryMs:Int = VELOCITY_TARGET_EXPIRY_MS) {
    if (authorization == null) throw "RobotServer requires authorization configuration";
    if (velocityTargetExpiryMs <= 0 || velocityTargetExpiryMs > CONTROL_LEASE_TIMEOUT_MS) {
      throw "RobotServer velocity target expiry must be positive and within the control lease timeout";
    }
    this.velocityTargetExpiryNs = Int64.fromFloat(velocityTargetExpiryMs * 1000000.0);
    this.authorization = authorization;
    this.robot = robot;
    this.blueprint = blueprint;
    this.runtime = runtime;
    hostedRobot = new RuntimeRobotAdapter("robotd",
      runtime,
      robot.name,
      [for (link in robot.links) link.name],
      [for (joint in robot.joints) joint.name]);
    this.simulation = simulation;
    this.port = port;
    this.listenAddress = listenAddress;
    this.robotId = robotId;
    this.bulkBudgetBytes = bulkBudgetBytes;
    this.fixtureTick = fixtureTick;
    robotkit.inference.ObjectDetectorPipeline.install();
    var pipelines:Array<robotkit.perception.PerceptionPipeline> = [];
    if (perceptionConfigs != null) for (config in perceptionConfigs) if (config.host == "robotd") {
      pipelines.push(PerceptionPipelineRegistry.create(config, "robotd/" + config.id));
      perceptionConsumers.set(config.id, config.consumers.copy());
    }
    perception = pipelines.length == 0 ? null : new PerceptionHost(pipelines);
    behaviorRunner = behavior == null ? null : new RobotBehaviorRunner(behavior);
    if (behaviorRunner != null) controlOwner = LocalBehavior;
    nativeRuntime = Runtime.start();
    listener = try {
      if (simulation != null) simulation.start();
      else runtime.start();
      TransportInterop.listen(port, listenAddress);
    } catch (error:Exception) {
      var stopError:Null<Dynamic> = null;
      try {
        if (simulation != null) simulation.stop();
        else runtime.stop();
      } catch (cleanupError:Exception) {
        stopError = cleanupError;
        _ = std.io.Stdio.stderr().writeText('robotd: failed to stop runtime during startup cleanup: $cleanupError\n');
      }
      nativeRuntime.dispose();
      if (stopError != null) throw '${error} (cleanup stop failed: ${stopError})';
      throw error;
    };
    try {
      subscription = nativeRuntime.events.listen(onEvent);
    } catch (error:Exception) {
      listener.close();
      var stopError:Null<Dynamic> = null;
      try {
        if (simulation != null) simulation.stop();
        else runtime.stop();
      } catch (cleanupError:Exception) {
        stopError = cleanupError;
        _ = std.io.Stdio.stderr().writeText('robotd: failed to stop runtime during startup cleanup: $cleanupError\n');
      }
      nativeRuntime.dispose();
      if (stopError != null) throw '${error} (cleanup stop failed: ${stopError})';
      throw error;
    }
  }

  public function run(?once:Bool = false):Void {
    onceMode = once;
    println('robotd: listening on $listenAddress:$port');
    try {
      var stopped = false;
      while (!stopped) {
        if (fixtureTick != null) fixtureTick();
        publishSnapshot(false);
        pollPerception();
        var hadEvent = false;
        while (nativeRuntime.events.poll()) hadEvent = true;
        checkControlLeaseTimeout();
        flushBulk();
        if (!hadEvent) {
          nativeRuntime.events.wait(0.01);
          checkControlLeaseTimeout();
        }
        if (nextDeployment != null) stopped = true;
        if (onceMode && servedState && client == null && observers.length == 0) stopped = true;
      }
    } catch (error:Exception) {
      dispose();
      throw error;
    }
    dispose();
  }

  /** Runs one event-pump iteration; useful to tests and embedded hosts. */
  public function poll():Bool {
    if (fixtureTick != null) fixtureTick();
    publishSnapshot(false);
    pollPerception();
    var hadEvent = false;
    while (nativeRuntime.events.poll()) hadEvent = true;
    checkControlLeaseTimeout();
    flushBulk();
    return hadEvent;
  }

  /** Current-session drop count for test and host diagnostics. */
  public function outboundDropCount(connectionId:Int, family:OutboundFamily):Int {
    var scheduler = outbound.get(connectionId);
    return scheduler == null ? 0 : scheduler.dropCount(family);
  }

  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return hostedRobot.events(afterOrdinal, max);

  function pollPerception():Void {
    if (perception == null) return;
    for (observation in perception.poll()) {
      var streamId = "inference/" + observation.pipelineId;
      inferenceSequences.set(streamId,
        new robotkit.protocol.StreamSequenceMsg(streamId, "inference", observation.sequence,
        observation.sourceClockId));
      var consumers = perceptionConsumers.get(observation.pipelineId);
      if (consumers == null) continue;
      var event = producedEvents.publish(observation);
      if (consumers.indexOf("local") >= 0) {
        var local = hostedRobot.publishObservation(observation);
        if (behaviorRunner != null) behaviorRunner.offerEvent(local);
      }
      if (consumers.indexOf("worldd") < 0) continue;
      var ordinal = RobotEventRing.ordinalOf(event);
      var message = ImageDetectionObservationMsg.fromObservation(Int64.ofInt(robotId), ordinal, observation);
      if (client != null && helloComplete) offerObservation(client, message);
      for (observer in observers.copy()) if (observerHello.get(observer.rawValue) == true) offerObservation(observer,
        message);
    }
  }

  function offerObservation(target:TransportHandle, value:ImageDetectionObservationMsg):Void {
    var scheduler = outbound.get(target.rawValue);
    if (scheduler == null || !scheduler.shouldOffer(OutboundFamily.Observation,
      value.producerId,
      value.ordinal,
      NativeKit.nk_time_now_ns())) return;
    var targetSession = target == client ? sessionId : observerSessions.get(target.rawValue);
    if (targetSession == null) return;
    scheduler.offer(OutboundFamily.Observation,
      value.producerId,
      value.ordinal,
      RobotProtocol.imageDetectionObservation(value, targetSession));
  }

  public function dispose():Void {
    if (disposed) return;
    hostedRobot.close();
    disposed = true;
    var activeSubscription = subscription;
    if (activeSubscription != null) {
      activeSubscription.dispose();
      subscription = null;
    }
    var currentClient = client;
    releaseRemoteOwner();
    client = null;
    helloComplete = false;
    if (currentClient != null) {
      try {
        TransportInterop.close(currentClient);
      } catch (error:Exception) {
        _ = std.io.Stdio.stderr().writeText('robotd: failed to close client transport: ${error.message}\n');
      }
    }
    for (observer in observers) {
      try {
        TransportInterop.close(observer);
      } catch (error:Exception) {
        _ = std.io.Stdio.stderr().writeText('robotd: failed to close observer transport: ${error.message}\n');
      }
    }
    observers.truncate(0);
    observerStreams.clear();
    observerSessions.clear();
    observerHello.clear();
    principals.clear();
    deploymentSequences.clear();
    outbound.clear();
    if (perception != null) perception.dispose();
    listener.close();
    if (simulation != null) simulation.stop();
    else runtime.stop();
    nativeRuntime.dispose();
  }

  function onEvent(value:PlatformEvent):Void switch value {
    case Raw(kind, source, _, _, _, _, data):
      var currentClient = client;
      if (kind == EventKind.TransportAccepted && source.rawValue == listener.borrow().rawValue) {
        accept(data);
      } else if (kind == EventKind.TransportData
        && currentClient != null && source.rawValue == currentClient.rawValue) {
        receive(currentClient);
      } else if (kind == EventKind.TransportData) {
        var observer = findObserver(cast source);
        if (observer != null) receiveObserver(observer);
      } else if ((kind == EventKind.TransportClosed || kind == EventKind.TransportFailed)
        && currentClient != null && source.rawValue == currentClient.rawValue) {
        closeClient(currentClient);
      } else if (kind == EventKind.TransportClosed || kind == EventKind.TransportFailed) {
        var observer = findObserver(cast source);
        if (observer != null) closeObserver(observer);
      }
    case _:
  }

  function accept(data:Bytes):Void {
    if (data.length < 32) throw "Transport event payload is truncated";
    var accepted = new TransportHandle(data.getInt32(4));
    if (!accepted.isValid()) return;
    var scheduler:OutboundScheduler;
    try scheduler = new OutboundScheduler(accepted, bulkBudgetBytes) catch (error:Exception) {
      println('robotd: rejecting connection: $error');
      TransportInterop.close(accepted);
      return;
    }
    if (client == null) {
      client = accepted;
      outbound.set(accepted.rawValue, scheduler);
      stream = new RobotFrameStream();
      servedState = false;
      helloComplete = false;
      controllerGranted = false;
      sessionId = nextSessionId;
      nextSessionId = std.Int64.add(nextSessionId, std.Int64.ofInt(1));
      lastRequestSequence = std.Int64.ofInt(0);
      lastSentSnapshotSequence = std.Int64.ofInt(-1);
    } else {
      observers.push(accepted);
      outbound.set(accepted.rawValue, scheduler);
      observerStreams.set(accepted.rawValue, new RobotFrameStream());
      observerSessions.set(accepted.rawValue, nextSessionId);
      observerHello.set(accepted.rawValue, false);
      nextSessionId = std.Int64.add(nextSessionId, std.Int64.ofInt(1));
    }
  }

  function receive(transport:TransportHandle):Void {
    while (true) {
      var bytes:std.bytes.Bytes;
      try {
        bytes = TransportInterop.receive(transport);
      } catch (error:Exception) {
        _ = std.io.Stdio.stderr().writeText('robotd: client receive failed: ${error.message}\n');
        closeClient(transport);
        return;
      }
      if (bytes.length == 0) return;
      for (frame in stream.push(bytes)) handleFrame(frame);
    }
  }

  function receiveObserver(transport:TransportHandle):Void {
    var observerStream = observerStreams.get(transport.rawValue);
    if (observerStream == null) return;
    while (true) {
      var bytes:std.bytes.Bytes;
      try {
        bytes = TransportInterop.receive(transport);
      } catch (error:Exception) {
        _ = std.io.Stdio.stderr().writeText('robotd: observer receive failed: ${error.message}\n');
        closeObserver(transport);
        return;
      }
      if (bytes.length == 0) return;
      var frames = observerStream.push(bytes);
      for (frame in frames) handleObserverFrame(transport, frame);
    }
  }

  function handleFrame(frame:RobotFrame):Void {
    switch frame.messageType {
      case RobotMessageType.DeploymentChange:
        if (client != null) handleDeploymentChange(client, sessionId, frame);
      case RobotMessageType.Hello:
        try handleHello(RobotProtocol.decodeHello(frame)) catch (error:Exception) sendFault(400,
          'invalid Hello payload: $error',
          false);
      case RobotMessageType.JointTargets:
        handleJointTargets(frame, RobotProtocol.decodeJointTargets(frame));
      case RobotMessageType.PlanSubmission:
        try handlePlanSubmission(frame,
          RobotProtocol.decodePlanSubmission(frame)) catch (error:Exception) sendFault(422,
          'invalid plan payload: $error',
          false);
      case RobotMessageType.PathControl:
        try handlePathControl(frame, RobotProtocol.decodePathControl(frame)) catch (error:Exception) sendFault(422,
          'invalid path control payload: $error',
          false);
      case RobotMessageType.Stop:
        if (client != null) handleStop(client, sessionId, frame);
      case RobotMessageType.SafetyReset:
        var value:SafetyReset = RobotProtocol.decodeSafetyReset(frame);
        if (!remoteOwnsControl()
          || !sameRobot(value.robotId) || !validSession(frame) || !validCommandSequence(frame.sequence)) {
          sendFault(400, "invalid safety reset session", false);
        } else {
          try {
            runtime.resetSafety64(nextRuntimeSequence());
            lastRequestSequence = frame.sequence;
            servedState = true;
          } catch (error:Exception) {
            sendFault(422, 'safety reset rejected: $error', false);
          }
        }
      case RobotMessageType.ControlHeartbeat:
        handleControlHeartbeat(frame, RobotProtocol.decodeControlHeartbeat(frame));
      case _:
        sendFault(404, "unsupported RobotKit message", false);
    }
  }

  function handleObserverFrame(transport:TransportHandle, frame:RobotFrame):Void {
    var observerSession = observerSessions.get(transport.rawValue);
    if (observerSession == null) return;
    if (frame.messageType == RobotMessageType.DeploymentChange) {
      handleDeploymentChange(transport, observerSession, frame);
      return;
    }
    if (frame.messageType == RobotMessageType.Stop) {
      handleStop(transport, observerSession, frame);
      return;
    }
    if (frame.messageType != RobotMessageType.Hello) {
      sendTo(transport,
        observerSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 403, "observer is read-only", false)),
        0,
        null,
        observerSession));
      return;
    }
    var value:Hello;
    try value = RobotProtocol.decodeHello(frame) catch (error:Exception) {
      sendTo(transport,
        observerSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 400, 'invalid Hello payload: $error', false)),
        0,
        null,
        observerSession));
      return;
    }
    if (value.protocolVersion != RobotFrame.VERSION) return;
    if (observerHello.get(transport.rawValue) == true) {
      sendTo(transport,
        observerSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 409, "session already established", false)),
        0,
        null,
        observerSession));
      return;
    }
    try authenticateHello(transport, value) catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: observer authentication failed: ${error.message}\n');
      sendTo(transport,
        observerSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 401, "authentication or authorization denied", true)),
        0,
        null,
        observerSession));
      return;
    }
    try {
      var scheduler = outbound.get(transport.rawValue);
      if (scheduler == null) throw "missing outbound scheduler";
      scheduler.configure(value.subscriptions);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: observer subscription config failed: ${error.message}\n');
      sendTo(transport,
        observerSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 422, "invalid stream subscriptions", false)),
        0,
        null,
        observerSession));
      return;
    }
    var principal = principalFor(transport);
    sendTo(transport,
      observerSession,
      RobotProtocol.welcome(new robotkit.protocol.Welcome(RobotFrame.VERSION,
      "robotd",
      observerSession,
      Int64.ofInt(robotId),
      false,
      Int64.ofInt(0),
      0,
      OutboundPolicy.capabilities(),
      principal.identity,
      grants(principal)),
      observerSession));
    sendTo(transport,
      observerSession,
      RobotProtocol.description(new RobotDescription(Int64.ofInt(robotId),
      robot.name,
      [for (link in robot.links) link.name],
      [for (joint in robot.joints) joint.name]),
      observerSession));
    sendTo(transport,
      observerSession,
      RobotProtocol.capabilities(robotkit.protocol.CapabilityCodec.encode(runtime.capabilities("robotd"),
      Int64.ofInt(robotId)),
      observerSession));
    observerHello.set(transport.rawValue, true);
    var latest = runtime.snapshot().withRobotId(Int64.ofInt(robotId));
    sendStateTo(transport, observerSession, latest);
  }

  function principalFor(transport:Null<TransportHandle>):robotkit.auth.AuthPrincipal {
    if (transport == null) throw "No session transport";
    var handle:TransportHandle = cast transport;
    var value = principals.get(handle.rawValue);
    if (value == null) throw "Session is not authenticated";
    return value;
  }

  static function grants(principal:robotkit.auth.AuthPrincipal):Array<String> {
    var result:Array<String> = [];
    if (principal.mayObserve) result.push("observe");
    if (principal.mayCommand) result.push("command");
    if (principal.mayDeploy) result.push("deployment");
    return result;
  }
  function authenticateHello(transport:Null<TransportHandle>, value:Hello):Void {
    if (transport == null) throw "No client";
    var authenticatedTransport:TransportHandle = cast transport;
    var principal = authorization.authenticate(value.identity, value.token);
    if (!principal.mayObserve) throw "Observation permission denied";
    if (value.requestedRole != "controller" && value.requestedRole != "observer"
      && value.requestedRole != "stream" && value.requestedRole != "deployment") throw "Unknown role";
    if (value.requestedRole == "controller" && !principal.mayCommand) throw "Command permission denied";
    if (value.requestedRole == "deployment" && !principal.mayDeploy) throw "Deployment permission denied";
    for (subscription in value.subscriptions) if (value.requestedRole == "controller" && (subscription.family
      == "camera" || subscription.family == "observation")) throw "Bulk streams require a separate stream connection";
    principals.set(authenticatedTransport.rawValue, principal);
  }
  function handleDeploymentChange(transport:TransportHandle, targetSession:Int64, frame:RobotFrame):Void {
    var principal = principals.get(transport.rawValue);
    try {
      if (principal == null || !principal.mayDeploy || Int64.compare(frame.sessionId,
        targetSession) != 0) throw "Deployment permission denied";
      switch controlOwner {
        case None:
        case _:
          throw "Deployment change requires an idle controller";
      }
      var previous = deploymentSequences.get(transport.rawValue);
      if (Int64.compare(frame.sequence, Int64.ofInt(0)) <= 0 || (previous != null && Int64.compare(frame.sequence,
        previous) <= 0)) throw "Stale deployment request";
      deploymentSequences.set(transport.rawValue, frame.sequence);
      var request:robotkit.protocol.DeploymentChange =
        switch MessagePack.decode<robotkit.protocol.DeploymentChange>(frame.payload) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        };
      var path = authorization.deploymentPath(principal, request.name);
      // Validate the complete configured deployment before relinquishing the current host.
      new RobotDeployment(path);
      nextDeployment = path;
    } catch (error:Exception) {
      sendTo(transport,
        targetSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 403, "deployment change denied", false)),
        0,
        null,
        targetSession));
    }
  }

  function handleHello(value:Hello):Void {
    if (helloComplete) {
      sendFault(409, "session already established", false);
      return;
    }
    if (value.protocolVersion != RobotFrame.VERSION) {
      sendFault(426, "unsupported RobotKit protocol version", true);
      return;
    }
    try {
      authenticateHello(client, value);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: client authentication failed: ${error.message}\n');
      sendFault(401, "authentication or authorization denied", true);
      return;
    }
    var scheduler = client == null ? null : outbound.get(client.rawValue);
    try {
      if (scheduler != null) scheduler.configure(value.subscriptions);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: client subscription config failed: ${error.message}\n');
      sendFault(422, "invalid stream subscriptions", false);
      return;
    }
    controllerGranted = value.requestedRole == "controller" && principalFor(client).mayCommand && switch controlOwner {
      case None:
        true;
      case _:
        false;
    };
    if (controllerGranted) {
      controlOwner = RemoteController(sessionId);
      lastLeaseRenewalNs = NativeKit.nk_time_now_ns();
    }
    send(RobotProtocol.welcome(new robotkit.protocol.Welcome(RobotFrame.VERSION,
      "robotd",
      sessionId,
      Int64.ofInt(robotId),
      controllerGranted,
      controllerGranted ? sessionId : Int64.ofInt(0),
      controllerGranted ? CONTROL_LEASE_TIMEOUT_MS : 0,
      OutboundPolicy.capabilities(),
      principalFor(client).identity,
      grants(principalFor(client))),
      sessionId));
    send(RobotProtocol.description(new RobotDescription(Int64.ofInt(robotId),
      robot.name,
      [for (link in robot.links) link.name],
      [for (joint in robot.joints) joint.name]),
      sessionId));
    send(RobotProtocol.capabilities(robotkit.protocol.CapabilityCodec.encode(runtime.capabilities("robotd"),
      Int64.ofInt(robotId)),
      sessionId));
    helloComplete = true;
    publishSnapshot(true);
    if (!controllerGranted) moveCurrentClientToObserver();
  }

  /**
   * The first accepted socket is provisionally the controller slot so the
   * server can read its Hello. If it asks for observation, move that same
   * session into the observer set and leave the controller slot available for
   * the next connection.
   */
  function moveCurrentClientToObserver():Void {
    var current = client;
    if (current == null) return;
    observers.push(current);
    observerStreams.set(current.rawValue, stream);
    observerSessions.set(current.rawValue, sessionId);
    observerHello.set(current.rawValue, true);
    client = null;
    helloComplete = false;
    controllerGranted = false;
    sessionId = Int64.ofInt(0);
    lastRequestSequence = Int64.ofInt(0);
    lastSentSnapshotSequence = Int64.ofInt(-1);
  }

  function handleStop(transport:TransportHandle, targetSession:Int64, frame:RobotFrame):Void {
    if (!principals.exists(transport.rawValue)) {
      sendTo(transport,
        targetSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 401, "authentication required", false)),
        0,
        null,
        targetSession));
      return;
    }
    var value:Stop;
    try value = RobotProtocol.decodeStop(frame) catch (error:Exception) {
      sendTo(transport,
        targetSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 400, 'invalid stop payload: $error', false)),
        0,
        null,
        targetSession));
      return;
    }
    if (!sameRobot(value.robotId)) {
      sendTo(transport,
        targetSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 400, "invalid stop robot", false)),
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
        var safety = runtime.snapshot().safety;
        alreadyStopped = safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
          || safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT;
      }
      if (!alreadyStopped) {
        runtime.submitStop64(nextRuntimeSequence(), value.emergency);
      }
      var activeClient = client;
      if (activeClient != null && transport.rawValue == activeClient.rawValue
        && Int64.compare(frame.sequence, lastRequestSequence) > 0) {
        lastRequestSequence = frame.sequence;
      }
      servedState = true;
    } catch (error:Exception) {
      sendTo(transport,
        targetSession,
        new RobotFrame(RobotMessageType.Fault,
        MessagePack.encode(new Fault(Int64.ofInt(robotId), 422, 'stop rejected: $error', false)),
        0,
        null,
        targetSession));
    }
  }

  function handleJointTargets(frame:RobotFrame, value:JointTargets):Void {
    if (!controllerGranted || !remoteOwnsControl()) {
      sendFault(403, "control lease not granted", false);
      return;
    }
    if (!validSession(frame) || !sameRobot(value.robotId) || Int64.compare(frame.sequence, value.sequence) != 0) {
      sendFault(400, "invalid RobotKit session or robot", false);
      return;
    }
    if (!validCommandSequence(value.sequence)) {
      sendFault(409, "stale RobotKit command sequence", false);
      return;
    }
    if (Int64.compare(value.expiryNs, Int64.ofInt(0)) != 0) {
      sendFault(422, "absolute deadlines require clock synchronization", false);
      return;
    }
    if (value.targets == null || value.targets.length == 0 || value.targets.length > blueprint.jointCount) {
      sendFault(422, "joint target batch has an invalid size", false);
      return;
    }
    try {
      var targets:Array<robotkit.core.JointTarget> = [];
      var seen = new Map<Int, Bool>();
      var hasVelocity = false;
      for (target in value.targets) {
        if (target == null || target.joint < 0
          || target.joint >= blueprint.jointCount || seen.exists(target.joint) || !Math.isFinite(target.target)) {
          sendFault(422, "joint target batch contains an invalid target", false);
          return;
        }
        seen.set(target.joint, true);
        var mode = switch target.mode {
          case 1:
            robotkit.core.JointTargetMode.Position;
          case 2:
            robotkit.core.JointTargetMode.Velocity;
          case 3:
            robotkit.core.JointTargetMode.Effort;
          case _:
            null;
        };
        if (mode == null) {
          sendFault(422, "joint target batch contains an unsupported mode", false);
          return;
        }
        if (mode == robotkit.core.JointTargetMode.Velocity) hasVelocity = true;
        targets.push(new robotkit.core.JointTarget(target.joint, mode, target.target));
      }
      var expiresAtNs:Null<Int64> = hasVelocity
        ? Int64.add(runtime.snapshot().sourceTimestampNs, velocityTargetExpiryNs)
        : null;
      runtime.submitTargets64(targets, nextRuntimeSequence(), null, expiresAtNs);
      lastRequestSequence = value.sequence;
      servedState = true;
    } catch (error:Exception) {
      sendFault(422, 'command batch rejected: $error', false);
    }
  }

  function handleControlHeartbeat(frame:RobotFrame, value:ControlHeartbeat):Void {
    if (!controllerGranted
      || !remoteOwnsControl() || !validSession(frame) || !sameRobot(value.robotId) || Int64.compare(value.leaseId,
      sessionId) != 0) {
      sendFault(400, "invalid control lease heartbeat", false);
      return;
    }
    lastLeaseRenewalNs = NativeKit.nk_time_now_ns();
  }

  function handlePlanSubmission(frame:RobotFrame, value:PlanSubmission):Void {
    if (!controllerGranted || !remoteOwnsControl()) {
      sendFault(403, "control lease not granted", false);
      return;
    }
    if (!validSession(frame) || !sameRobot(value.robotId) || !validCommandSequence(frame.sequence)) {
      sendFault(400, "invalid plan session, robot, or sequence", false);
      return;
    }
    if (!runtime.capabilities("robotd").execution.plans) {
      sendFault(422, "runtime does not support execution plans", false);
      return;
    }
    try {
      var plan = value.toWorld();
      if (plan.startPosition.length != blueprint.jointCount) throw "plan joint count does not match robot";
      runtime.submitPlan(plan, nextRuntimeSequenceInt());
      lastRequestSequence = frame.sequence;
      servedState = true;
    } catch (error:RobotRuntimeError) {
      sendFault(error.status, error.toString(), false);
    } catch (error:Exception) {
      sendFault(422, 'plan rejected: $error', false);
    }
  }

  function handlePathControl(frame:RobotFrame, value:PathControl):Void {
    if (!controllerGranted || !remoteOwnsControl()) {
      sendFault(403, "control lease not granted", false);
      return;
    }
    if (!validSession(frame) || !sameRobot(value.robotId) || !validCommandSequence(frame.sequence)) {
      sendFault(400, "invalid path control session, robot, or sequence", false);
      return;
    }
    try {
      var sequence = nextRuntimeSequenceInt();
      switch value.action {
        case 1:
          runtime.submitHold(sequence);
        case 2:
          runtime.submitResume(sequence);
        case 3:
          runtime.submitAbort(sequence);
        case 4:
          runtime.submitFeedOverride(sequence, value.feedScale);
        case _:
          throw "invalid path control action";
      }
      lastRequestSequence = frame.sequence;
      servedState = true;
    } catch (error:RobotRuntimeError) {
      sendFault(error.status, error.toString(), false);
    } catch (error:Exception) {
      sendFault(422, 'path control rejected: $error', false);
    }
  }

  function nextRuntimeSequenceInt():Int {
    var sequence = nextRuntimeSequence();
    if (Int64.compare(sequence, Int64.ofInt(0x7fffffff)) > 0) throw "runtime command sequence exhausted";
    return Int64.toInt(sequence);
  }

  function checkControlLeaseTimeout():Void {
    if (!controllerGranted || !remoteOwnsControl() || Int64.compare(lastLeaseRenewalNs, Int64.ofInt(0)) <= 0) return;
    var elapsedNs = Int64.sub(NativeKit.nk_time_now_ns(), lastLeaseRenewalNs);
    var timeoutNs = Int64.fromFloat(CONTROL_LEASE_TIMEOUT_MS * 1000000.0);
    if (Int64.compare(elapsedNs, timeoutNs) < 0) return;
    println('robotd: control lease expired for session ${sessionId}');
    var current = client;
    if (current != null) closeClient(current);
    else releaseRemoteOwner();
  }

  function validSession(frame:RobotFrame):Bool return Int64.compare(frame.sessionId, sessionId) == 0;

  function validCommandSequence(sequence:Int64):Bool return Int64.compare(sequence,
    Int64.ofInt(0)) > 0 && Int64.compare(sequence,
    lastRequestSequence) > 0;

  function nextRuntimeSequence():Int64 {
    runtimeSequence = Int64.add(runtimeSequence, Int64.ofInt(1));
    return runtimeSequence;
  }

  function remoteOwnsControl():Bool return switch controlOwner {
    case RemoteController(ownerSession):
      client != null && principals.exists(client.rawValue) && principalFor(client).mayCommand
        && Int64.compare(ownerSession,
        sessionId) == 0;
    case _:
      false;
  }

  function releaseRemoteOwner():Void {
    if (!remoteOwnsControl()) return;
    controlOwner = None;
    behaviorPositions = null;
    if (behaviorRunner != null) behaviorRunner.reset();
    runtime.submitStop64(nextRuntimeSequence(), true);
  }

  function sameRobot(value:Int64):Bool return Int64.compare(value, Int64.ofInt(robotId)) == 0;

  function publishSnapshot(forceSend:Bool):Void {
    var snapshot = runtime.snapshot().withRobotId(Int64.ofInt(robotId));
    snapshots.publish(snapshot);
    var latest = snapshots.latest();
    if (latest == null) return;
    if (perception != null) for (sensor in RobotSensorFrames.fromRuntimeSnapshot(latest)) {
      if (sensor.image == null) continue;
      var last = perceptionSequences.get(sensor.sensorId);
      if (last != null && Int64.compare(sensor.sequence, last) == 0) continue;
      perceptionSequences.set(sensor.sensorId, sensor.sequence);
      perception.submit(sensor);
    }
    applyBehavior(latest);
    if (!forceSend && Int64.compare(latest.sequence, lastPublishedSnapshotSequence) <= 0) return;
    lastPublishedSnapshotSequence = latest.sequence;
    if (helloComplete && client != null && (forceSend || Int64.compare(latest.sequence,
      lastSentSnapshotSequence) > 0)) {
      lastSentSnapshotSequence = latest.sequence;
      sendState(latest);
    }
    for (observer in observers.copy()) {
      var key = observer.rawValue;
      var observerSession = observerSessions.get(key);
      if (observerHello.get(key) == true && observerSession != null) sendStateTo(observer, observerSession, latest);
    }
  }

  function applyBehavior(snapshot:RobotSnapshot):Void {
    var runner = behaviorRunner;
    if (runner == null || switch controlOwner {
      case LocalBehavior:
        false;
      case _:
        true;
    }) return;
    var intent = runner.update(snapshot, NativeKit.nk_time_now_ns());
    if (intent == null) {
      stopBehavior();
      return;
    }
    if (intent.joint < 0 || intent.joint >= blueprint.jointCount || intent.mode != 1) {
      stopBehavior();
      return;
    }
    var positions:Array<Float>;
    if (behaviorPositions == null) {
      positions = snapshot.q.toArray();
      behaviorPositions = positions;
    } else {
      positions = behaviorPositions;
    }
    for (index in 0...positions.length) {
      if (index != intent.joint && index < snapshot.q.length) positions[index] = snapshot.q.get(index);
    }
    positions[intent.joint] = intent.target;
    runtime.submitPositions64(positions, nextRuntimeSequence(), snapshot.sourceTimestampNs);
    behaviorStopped = false;
  }

  function stopBehavior():Void {
    if (behaviorStopped) return;
    runtime.submitStop64(nextRuntimeSequence(), false);
    behaviorStopped = true;
  }

  function sendState(snapshot:RobotSnapshot):Void {
    sendStateTo(client, sessionId, snapshot);
  }

  function sendStateTo(target:Null<TransportHandle>, targetSession:Int64, snapshot:RobotSnapshot):Void {
    if (target == null) return;
    var message = new RobotStateMsg(snapshot.robotId,
      snapshot.sequence,
      snapshot.sourceTimestampNs,
      snapshot.q.toArray(),
      snapshot.dq.toArray(),
      snapshot.effort.toArray(),
      snapshot.mode,
      snapshot.faultCode,
      snapshot.receivedTimestampNs,
      snapshot.safety,
      snapshot.trajectoryQueueDepth,
      snapshot.trajectoryActive,
      snapshot.trajectoryTimeNs,
      snapshot.trajectoryDurationNs,
      snapshot.trajectoryTag,
      snapshot.trajectoryTagTimeNs,
      snapshot.sessionState,
      snapshot.activePlanId,
      snapshot.committedUntilNs,
      snapshot.queueEndTimeNs,
      [for (sensor in snapshot.sensors.toArray()) new robotkit.protocol.StreamSequenceMsg(sensor.sensorId,
      sensor.kind,
      sensor.sequence,
      sensor.sourceClockId)]);
    for (sequence in inferenceSequences) message.streamSequences.push(sequence);
    sendTo(target,
      targetSession,
      RobotProtocol.state(message, targetSession, snapshot.sequence, snapshot.sourceTimestampNs));
    var scheduler = outbound.get(target.rawValue);
    if (scheduler == null) return;
    for (sensor in RobotSensorFrames.fromRuntimeSnapshot(snapshot)) {
      if (target == client && !robotkit.streams.SensorStreamSample.smallControlFrame(sensor)) continue;
      var family = sensor.image == null ? OutboundFamily.Sensor : OutboundFamily.Camera;
      if (!scheduler.shouldOffer(family, sensor.sensorId, sensor.sequence, NativeKit.nk_time_now_ns())) continue;
      if (sensor.image != null) {
        var image = sensor.image;
        var format = switch image.encoding {
          case "rgb8":
            PixelFormat.RGB8;
          case "depth32f":
            PixelFormat.Depth32F;
          case "jpeg":
            PixelFormat.JPEG;
          case _:
            throw 'Unsupported camera image encoding "${image.encoding}"';
        };
        var camera = new CameraFrame(snapshot.robotId,
          sensor.sensorId,
          sensor.kind,
          sensor.frameId,
          sensor.sequence,
          sensor.sourceTimestampNs,
          sensor.receivedTimestampNs,
          image.width,
          image.height,
          format,
          null,
          sensor.linkId,
          sensor.mountPosition.toArray(),
          sensor.mountRotation.toArray(),
          sensor.sourceClockId,
          sensor.receivedClockId);
        scheduler.offer(OutboundFamily.Camera,
          sensor.sensorId,
          sensor.sequence,
          RobotProtocol.cameraFrame(camera, image.bytes(), targetSession, sensor.sequence, sensor.sourceTimestampNs));
      } else {
        scheduler.offer(OutboundFamily.Sensor,
          sensor.sensorId,
          sensor.sequence,
          RobotProtocol.sensorFrame(new SensorFrameMsg(snapshot.robotId,
          sensor.sensorId,
          sensor.kind,
          sensor.frameId,
          sensor.sequence,
          sensor.sourceTimestampNs,
          sensor.receivedTimestampNs,
          sensor.values.toArray(),
          sensor.linkId,
          sensor.mountPosition.toArray(),
          sensor.mountRotation.toArray()),
          targetSession,
          sensor.sequence,
          sensor.sourceTimestampNs));
      }
    }
  }

  function sendFault(code:Int, message:String, fatal:Bool):Void {
    var fault = new Fault(Int64.ofInt(robotId), code, message, fatal);
    send(new RobotFrame(RobotMessageType.Fault, MessagePack.encode(fault), 0, null, sessionId));
  }

  function send(frame:RobotFrame):Void {
    var currentClient = client;
    if (currentClient == null) return;
    sendTo(currentClient, sessionId, frame);
  }

  function sendTo(target:Null<TransportHandle>, targetSession:Int64, frame:RobotFrame):Void {
    if (target == null) return;
    if (OutboundPolicy.family(frame.messageType)
      != OutboundFamily.Essential) throw "bulk RKF1 frames must use the outbound scheduler";
    try {
      TransportInterop.send(target, frame.encode());
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: send failed: ${error.message}\n');
      if (client != null && client.rawValue == target.rawValue) closeClient(target);
      else closeObserver(target);
    }
  }

  function flushBulk():Void {
    var currentClient = client;
    if (currentClient != null && helloComplete) flushTo(currentClient, sessionId);
    for (observer in observers.copy()) {
      var key = observer.rawValue;
      var observerSession = observerSessions.get(key);
      if (observerHello.get(key) == true && observerSession != null) flushTo(observer, observerSession);
    }
  }

  function flushTo(target:TransportHandle, targetSession:Int64):Void {
    var scheduler = outbound.get(target.rawValue);
    if (scheduler == null) return;
    try {
      if (!scheduler.flush()) {
        if (client != null && client.rawValue == target.rawValue) closeClient(target);
        else closeObserver(target);
        return;
      }
      scheduler.logDrops(NativeKit.nk_time_now_ns(), targetSession);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: scheduled send failed: ${error.message}\n');
      if (client != null && client.rawValue == target.rawValue) closeClient(target);
      else closeObserver(target);
    }
  }

  function closeClient(currentClient:TransportHandle):Void {
    if (client != null && client.rawValue == currentClient.rawValue) {
      releaseRemoteOwner();
      client = null;
      helloComplete = false;
      controllerGranted = false;
      lastLeaseRenewalNs = Int64.ofInt(0);
    }
    principals.remove(currentClient.rawValue);
    deploymentSequences.remove(currentClient.rawValue);
    outbound.remove(currentClient.rawValue);
    try {
      TransportInterop.close(currentClient);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: failed to close client transport: ${error.message}\n');
    }
  }

  function findObserver(value:TransportHandle):Null<TransportHandle> {
    for (observer in observers) if (observer.rawValue == value.rawValue) return observer;
    return null;
  }

  function closeObserver(value:TransportHandle):Void {
    var index = -1;
    var candidateIndex = 0;
    for (candidate in observers) {
      if (candidate.rawValue == value.rawValue) {
        index = candidateIndex;
        break;
      }
      candidateIndex++;
    }
    if (index >= 0) observers.splice(index, 1);
    observerStreams.remove(value.rawValue);
    observerSessions.remove(value.rawValue);
    observerHello.remove(value.rawValue);
    principals.remove(value.rawValue);
    deploymentSequences.remove(value.rawValue);
    outbound.remove(value.rawValue);
    try {
      TransportInterop.close(value);
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('robotd: failed to close observer transport: ${error.message}\n');
    }
  }
}
