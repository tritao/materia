package robotd;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import nativekit.ffi.NativeKitTypes;
import robotkit.behavior.RobotBehavior;
import robotkit.behavior.RobotBehaviorRunner;
import robotkit.core.RobotEvent;
import robotkit.core.RobotEventRing;
import robotkit.deployment.PerceptionPipelineConfig;
import robotkit.model.RobotModel;
import robotkit.perception.PerceptionHost;
import robotkit.perception.PerceptionPipelineRegistry;
import robotkit.protocol.RobotFrame;
import robotkit.protocol.RobotFrame.RobotFrameStream;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotSnapshot;
import robotkit.runtime.RobotSnapshotMailbox;
import robotkit.runtime.RuntimeRobotAdapter;
import robotkit.simulation.SimulationHarness;
import std.Int64;
import std.bytes.Bytes;

enum ControlOwner {
  None;
  LocalBehavior;
  RemoteController(session:Int64);
}

/** Authoritative robot process boundary. RobotRuntime ownership stays off the network path. */
@:allow(robotd)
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

  public function run(?once:Bool = false):Void {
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
    var scheduler = outbound.get(connectionId);
    return scheduler == null ? 0 : scheduler.dropCount(family);
  }

  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return hostedRobot.events(afterOrdinal, max);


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

  function pollPerception():Void RobotServerTelemetry.pollPerception(this);
  function publishSnapshot(forceSend:Bool):Void RobotServerTelemetry.publishSnapshot(this, forceSend);
  function flushBulk():Void RobotServerTelemetry.flushBulk(this);
  function sendState(snapshot:RobotSnapshot):Void RobotServerTelemetry.sendState(this, snapshot);
  function sendStateTo(target:Null<TransportHandle>, targetSession:Int64, snapshot:RobotSnapshot):Void
    RobotServerTelemetry.sendStateTo(this, target, targetSession, snapshot);
  function sendFault(code:Int, message:String, fatal:Bool):Void
    RobotServerTelemetry.sendFault(this, code, message, fatal);
  function send(frame:RobotFrame):Void RobotServerTelemetry.send(this, frame);
  function sendTo(target:Null<TransportHandle>, targetSession:Int64, frame:RobotFrame):Void
    RobotServerTelemetry.sendTo(this, target, targetSession, frame);
  function handleFrame(frame:RobotFrame):Void RobotServerCommands.handleFrame(this, frame);
  function handleObserverFrame(transport:TransportHandle, frame:RobotFrame):Void
    RobotServerAuth.handleObserverFrame(this, transport, frame);
  function handleHello(value:robotkit.protocol.Hello):Void RobotServerAuth.handleHello(this, value);
  function handleDeploymentChange(transport:TransportHandle, targetSession:Int64, frame:RobotFrame):Void
    RobotServerAuth.handleDeploymentChange(this, transport, targetSession, frame);
  function handleStop(transport:TransportHandle, targetSession:Int64, frame:RobotFrame):Void
    RobotServerCommands.handleStop(this, transport, targetSession, frame);
  function checkControlLeaseTimeout():Void RobotServerCommands.checkControlLeaseTimeout(this);
  function releaseRemoteOwner():Void RobotServerCommands.releaseRemoteOwner(this);
}
