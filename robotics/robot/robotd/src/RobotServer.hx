package robotd;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import materia.robot.behavior.RobotBehavior;
import materia.robot.behavior.RobotBehaviorRunner;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotEventRing;
import materia.robot.deployment.PerceptionPipelineConfig;
import materia.robot.model.RobotModel;
import materia.robot.perception.PerceptionHost;
import materia.robot.perception.PerceptionPipelineRegistry;
import materia.robot.protocol.RobotFrame;
import materia.robot.protocol.RobotFrame.RobotFrameStream;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotSnapshot;
import materia.robot.runtime.RobotSnapshotMailbox;
import materia.robot.runtime.RuntimeRobotAdapter;
import materia.robot.simulation.SimulationHarness;
import nativekit.ffi.NativeKitTypes;
import std.Int64;
import std.bytes.Bytes;

enum ControlOwner {
  None;
  LocalBehavior;
  RemoteController(session:Int64);
}

/** Network listener, robot identity, authorization, and rate/budget limits for RobotServer. */
typedef RobotServerEndpoint = {
  port:Int,
  robotId:Int,
  authorization:materia.robot.auth.RobotAuthorization,
  ?listenAddress:String,
  ?bulkBudgetBytes:Int,
  ?velocityTargetExpiryMs:Int
}

/** Optional local behavior, test tick callback, and hosted perception pipelines for RobotServer. */
typedef RobotServerHooks = {
  ?behavior:RobotBehavior,
  ?fixtureTick:() -> Void,
  ?perceptionConfigs:Array<PerceptionPipelineConfig>
}

/** Authoritative robot process boundary. RobotRuntime ownership stays off the network path. */
class RobotServer implements std.Disposable {
  public static inline final CONTROL_LEASE_TIMEOUT_MS:Int = 3000;
  public static inline final VELOCITY_TARGET_EXPIRY_MS:Int = 100;

  internal final port:Int;
  internal final robotId:Int;
  internal final authorization:materia.robot.auth.RobotAuthorization;
  internal final listenAddress:String;
  internal final bulkBudgetBytes:Int;
  internal final nativeRuntime:Runtime;
  internal final listener:OwnedListenerHandle;
  internal final velocityTargetExpiryNs:Int64;
  internal final principals:Map<Int, materia.robot.auth.AuthPrincipal> = [];
  internal final deploymentSequences:Map<Int, Int64> = [];
  public private(set) var nextDeployment:Null<String> = null;
  internal var subscription:Null<EventSubscription> = null;
  internal final behaviorRunner:Null<RobotBehaviorRunner>;
  internal var client:Null<TransportHandle>;
  internal final observers:Array<TransportHandle> = [];
  internal final observerStreams:Map<Int, RobotFrameStream> = Map<Int, RobotFrameStream>();
  internal final observerSessions:Map<Int, Int64> = Map<Int, Int64>();
  internal final observerHello:Map<Int, Bool> = Map<Int, Bool>();
  internal final outbound:Map<Int, OutboundScheduler> = Map<Int, OutboundScheduler>();
  internal final fixtureTick:Null<() -> Void>;
  internal final perception:Null<PerceptionHost>;
  internal final perceptionConsumers:Map<String, Array<String>> = Map<String, Array<String>>();
  internal final perceptionSequences:Map<String, Int64> = Map<String, Int64>();
  internal final inferenceSequences:Map<String, materia.robot.protocol.StreamSequenceMsg> = [];
  internal final producedEvents = RobotEventRing();
  internal final hostedRobot:RuntimeRobotAdapter;
  internal var stream:RobotFrameStream = RobotFrameStream();
  internal final snapshots = RobotSnapshotMailbox();
  internal var sessionId:Int64 = Int64.ofInt(0);
  internal var nextSessionId:Int64 = Int64.ofInt(1);
  internal var controllerGranted:Bool = false;
  internal var lastRequestSequence:Int64 = Int64.ofInt(0);
  internal var lastSentSnapshotSequence:Int64 = Int64.ofInt(-1);
  internal var lastPublishedSnapshotSequence:Int64 = Int64.ofInt(-1);
  internal var helloComplete:Bool = false;
  internal var servedState:Bool = false;
  internal var onceMode:Bool = false;
  internal var behaviorPositions:Null<Array<Float>> = null;
  internal var controlOwner:ControlOwner = None;
  internal var runtimeSequence:Int64 = Int64.ofInt(0);
  internal var lastLeaseRenewalNs:Int64 = Int64.ofInt(0);
  internal var behaviorStopped:Bool = false;
  internal var disposed:Bool = false;

  public function new(internal final robot:RobotModel,
      internal final blueprint:RobotRuntimeBlueprint,
      internal final runtime:RobotRuntime,
      internal final simulation:Null<SimulationHarness>,
      endpoint:RobotServerEndpoint,
      ?hooks:RobotServerHooks) {
    final port = endpoint.port;
    final robotId = endpoint.robotId;
    final authorization = endpoint.authorization;
    final listenAddress = endpoint.listenAddress ?? "127.0.0.1";
    final bulkBudgetBytes = endpoint.bulkBudgetBytes ?? 0;
    final velocityTargetExpiryMs = endpoint.velocityTargetExpiryMs ?? VELOCITY_TARGET_EXPIRY_MS;
    final behavior = hooks?.behavior;
    final fixtureTick = hooks?.fixtureTick;
    final perceptionConfigs = hooks?.perceptionConfigs;
    if (authorization == null) throw "RobotServer requires authorization configuration";
    if (velocityTargetExpiryMs <= 0 || velocityTargetExpiryMs > CONTROL_LEASE_TIMEOUT_MS) {
      throw "RobotServer velocity target expiry must be positive and within the control lease timeout";
    }
    this.port = port;
    this.robotId = robotId;
    this.authorization = authorization;
    this.listenAddress = listenAddress;
    this.bulkBudgetBytes = bulkBudgetBytes;
    this.velocityTargetExpiryNs = Int64.fromFloat(velocityTargetExpiryMs * 1000000.0);
    hostedRobot = RuntimeRobotAdapter("robotd",
      runtime,
      robot.name,
      [for (link in robot.links) link.name],
      [for (joint in robot.joints) joint.name]);
    this.fixtureTick = fixtureTick;
    materia.robot.inference.ObjectDetectorPipeline.install();
    final pipelines:Array<materia.robot.perception.PerceptionPipeline> = [];
    if (perceptionConfigs != null) {
      for (config in perceptionConfigs) {
        if (config.host == "robotd") {
          pipelines.push(PerceptionPipelineRegistry.create(config, "robotd/" + config.id));
          perceptionConsumers.set(config.id, config.consumers.copy());
        }
      }
    }
    perception = pipelines.length == 0 ? null : PerceptionHost(pipelines);
    behaviorRunner = behavior == null ? null : RobotBehaviorRunner(behavior);
    if (behaviorRunner != null) controlOwner = LocalBehavior;
    nativeRuntime = Runtime.start();
    listener = try {
      if (simulation != null) simulation.start();
      else runtime.start();
      TransportInterop.listen(port, listenAddress);
    } catch (error:Exception) {
      var stopError:Null<Exception> = null;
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
      var stopError:Null<Exception> = null;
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

  public function run(once:Bool = false):Void {
    onceMode = once;
    println('robotd: listening on $listenAddress:$port');
    defer dispose();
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
    final scheduler = outbound.get(connectionId);
    return scheduler?.dropCount(family) ?? 0;
  }

  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return hostedRobot.events(afterOrdinal, max);

  public function dispose():Void {
    if (disposed) return;
    hostedRobot.close();
    disposed = true;
    final activeSubscription = subscription;
    if (activeSubscription != null) {
      activeSubscription.dispose();
      subscription = null;
    }
    final currentClient = client;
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
    perception?.dispose();
    listener.close();
    if (simulation != null) simulation.stop();
    else runtime.stop();
    nativeRuntime.dispose();
  }

  function onEvent(value:PlatformEvent):Void switch value {
    case Raw(kind, source, _, _, _, _, data):
      final currentClient = client;
      if (kind == EventKind.TransportAccepted && source.rawValue == listener.borrow().rawValue) {
        accept(data);
      } else if (kind == EventKind.TransportData
        && currentClient != null && source.rawValue == currentClient.rawValue) {
        receive(currentClient);
      } else if (kind == EventKind.TransportData) {
        final observer = findObserver(source.rawValue);
        if (observer != null) receiveObserver(observer);
      } else if ((kind == EventKind.TransportClosed || kind == EventKind.TransportFailed)
        && currentClient != null && source.rawValue == currentClient.rawValue) {
        closeClient(currentClient);
      } else if (kind == EventKind.TransportClosed || kind == EventKind.TransportFailed) {
        final observer = findObserver(source.rawValue);
        if (observer != null) closeObserver(observer);
      }
    case _:
  }

  function accept(data:Bytes):Void {
    if (data.length < 32) throw "Transport event payload is truncated";
    final accepted = TransportHandle(data.getInt32(4));
    if (!accepted.isValid()) return;
    var scheduler:OutboundScheduler;
    try scheduler = OutboundScheduler(accepted, bulkBudgetBytes) catch (error:Exception) {
      println('robotd: rejecting connection: $error');
      TransportInterop.close(accepted);
      return;
    }
    if (client == null) {
      client = accepted;
      outbound.set(accepted.rawValue, scheduler);
      stream = RobotFrameStream();
      servedState = false;
      helloComplete = false;
      controllerGranted = false;
      sessionId = nextSessionId;
      nextSessionId = Int64.add(nextSessionId, Int64.ofInt(1));
      lastRequestSequence = Int64.ofInt(0);
      lastSentSnapshotSequence = Int64.ofInt(-1);
    } else {
      observers.push(accepted);
      outbound.set(accepted.rawValue, scheduler);
      observerStreams.set(accepted.rawValue, RobotFrameStream());
      observerSessions.set(accepted.rawValue, nextSessionId);
      observerHello.set(accepted.rawValue, false);
      nextSessionId = Int64.add(nextSessionId, Int64.ofInt(1));
    }
  }

  function receive(transport:TransportHandle):Void {
    while (true) {
      var bytes:Bytes;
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
    final observerStream = observerStreams.get(transport.rawValue);
    if (observerStream == null) return;
    while (true) {
      var bytes:Bytes;
      try {
        bytes = TransportInterop.receive(transport);
      } catch (error:Exception) {
        _ = std.io.Stdio.stderr().writeText('robotd: observer receive failed: ${error.message}\n');
        closeObserver(transport);
        return;
      }
      if (bytes.length == 0) return;
      final frames = observerStream.push(bytes);
      for (frame in frames) handleObserverFrame(transport, frame);
    }
  }

  internal function setNextDeployment(path:Null<String>):Void nextDeployment = path;

  internal function closeClient(currentClient:TransportHandle):Void {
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

  function findObserver(rawValue:Int):Null<TransportHandle> {
    for (observer in observers) {
      if (observer.rawValue == rawValue) return observer;
    }
    return null;
  }

  internal function closeObserver(value:TransportHandle):Void {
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

  internal function pollPerception():Void RobotServerTelemetry.pollPerception(this);
  internal function publishSnapshot(forceSend:Bool):Void RobotServerTelemetry.publishSnapshot(this, forceSend);
  internal function flushBulk():Void RobotServerTelemetry.flushBulk(this);
  internal function sendState(snapshot:RobotSnapshot):Void RobotServerTelemetry.sendState(this, snapshot);
  internal function sendStateTo(target:Null<TransportHandle>, targetSession:Int64, snapshot:RobotSnapshot):Void
    RobotServerTelemetry.sendStateTo(this, target, targetSession, snapshot);
  internal function sendFault(code:Int, message:String, fatal:Bool):Void
    RobotServerTelemetry.sendFault(this, code, message, fatal);
  internal function send(frame:RobotFrame):Void RobotServerTelemetry.send(this, frame);
  internal function sendTo(target:Null<TransportHandle>, targetSession:Int64, frame:RobotFrame):Void
    RobotServerTelemetry.sendTo(this, target, targetSession, frame);
  internal function handleFrame(frame:RobotFrame):Void RobotServerCommands.handleFrame(this, frame);
  internal function handleObserverFrame(transport:TransportHandle, frame:RobotFrame):Void
    RobotServerAuth.handleObserverFrame(this, transport, frame);
  internal function handleHello(value:materia.robot.protocol.Hello):Void RobotServerAuth.handleHello(this, value);
  internal function handleDeploymentChange(transport:TransportHandle, targetSession:Int64, frame:RobotFrame):Void
    RobotServerAuth.handleDeploymentChange(this, transport, targetSession, frame);
  internal function handleStop(transport:TransportHandle, targetSession:Int64, frame:RobotFrame):Void
    RobotServerCommands.handleStop(this, transport, targetSession, frame);
  internal function checkControlLeaseTimeout():Void RobotServerCommands.checkControlLeaseTimeout(this);
  internal function releaseRemoteOwner():Void RobotServerCommands.releaseRemoteOwner(this);
}
