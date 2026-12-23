package robotkit.client;
import nativekit.ffi.NativeKitTypes;
import std.wire.MessagePack;

import nativekit.ffi.NativeKit;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.event.EventPump;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.app.Runtime;
import std.Int64;
import robotkit.protocol.ControlHeartbeat;
import robotkit.protocol.Fault;
import robotkit.protocol.Hello;
import robotkit.protocol.JointTarget;
import robotkit.protocol.JointTargetValue;
import robotkit.protocol.JointTargets;
import robotkit.protocol.RobotCapabilities;
import robotkit.protocol.CameraFrameData;
import robotkit.protocol.ImageDetectionObservationMsg;
import robotkit.protocol.RobotDescription;
import robotkit.protocol.RobotFrame;
import robotkit.protocol.RobotFrame.RobotFrameStream;
import robotkit.protocol.RobotMessageType;
import robotkit.protocol.RobotProtocol;
import robotkit.protocol.RobotStateMsg;
import robotkit.protocol.SafetyReset;
import robotkit.protocol.SensorFrameMsg;
import robotkit.protocol.Stop;
import robotkit.protocol.StreamSubscription;
import robotkit.protocol.PlanSubmission;
import robotkit.protocol.PathControl;
import haxeon.platform.interop.TransportInterop;

/**
 * Typed editor/CLI client for the RobotKit process boundary.
 *
 * The client owns only transport and protocol state. RobotRuntime state remains
 * authoritative in robotd and is delivered as immutable message values.
 */
class RobotClient implements std.Disposable {
  public final clientName:String;
  public final requestedRole:String;
  final credentials:Null<robotkit.auth.ClientCredentials>;
  public var subscribeSensors:Bool = true;
  public var welcome:Null<robotkit.protocol.Welcome> = null;
  public var description:Null<RobotDescription> = null;
  public var capabilities:Null<RobotCapabilities> = null;
  public var latestState:Null<RobotStateMsg> = null;
  public var lastFault:Null<Fault> = null;
  public var stateListener:Null<RobotStateMsg->Void> = null;
  public var faultListener:Null<Fault->Void> = null;
  public var sensorListener:Null<SensorFrameMsg->Void> = null;
  public var cameraListener:Null<CameraFrameData->Void> = null;
  public var imageDetectionListener:Null<ImageDetectionObservationMsg->Void> = null;
  public var subscribeObservations:Bool = false;
  public var statusListener:Null<Void->Void> = null;
  /** Add camera before connect when full images are needed. */
  public var subscribeCamera:Null<Bool> = null;
  public var sensorMaxRateHz:Float = 0.0;
  public var cameraMaxRateHz:Float = 0.0;

  var nativeRuntime:Null<Runtime> = null;
  var eventPump:Null<EventPump> = null;
  var owned:Null<OwnedTransportHandle> = null;
  var transport:Null<TransportHandle> = null;
  var subscription:Null<EventSubscription> = null;
  var stream = new RobotFrameStream();
  var sessionId:Int64 = Int64.ofInt(0);
  var commandSequence:Int64 = Int64.ofInt(0);
  var lastStateSequence:Int64 = Int64.ofInt(0);
  var leaseRenewalIntervalNs:Int64 = Int64.ofInt(0);
  var nextLeaseRenewalNs:Int64 = Int64.ofInt(0);
  var hasState:Bool = false;
  var connected:Bool = false;
  var failure:Null<String> = null;
  var closed:Bool = false;

  public function new(?clientName:String = "materia",
      ?requestedRole:String = "controller",
      ?credentials:robotkit.auth.ClientCredentials) {
    this.credentials = credentials;
    this.clientName = clientName;
    this.requestedRole = requestedRole;
  }

  function requireCredentials():robotkit.auth.ClientCredentials {
    if (credentials == null) throw "Robot connection requires explicit credentials";
    return credentials;
  }

  public function subscriptionLocked():Bool return subscription != null || nativeRuntime != null || owned != null;

  /** Connects to robotd and starts the NativeKit event subscription. */
  public function connect(host:String, port:Int):Void {
    requireCredentials();
    if (subscription != null || nativeRuntime != null || owned != null) throw "RobotKit client is already connected";
    closed = false;
    failure = null;
    stream = new RobotFrameStream();
    sessionId = Int64.ofInt(0);
    commandSequence = Int64.ofInt(0);
    lastStateSequence = Int64.ofInt(0);
    resetLeaseRenewal();
    hasState = false;
    welcome = null;
    description = null;
    capabilities = null;
    latestState = null;
    lastFault = null;
    var runtime = Runtime.start();
    var connection:Null<OwnedTransportHandle> = null;
    try {
      var connectedTransport = TransportInterop.connect(host, port);
      connection = connectedTransport;
      nativeRuntime = runtime;
      eventPump = runtime.events;
      owned = connectedTransport;
      transport = connectedTransport.borrow();
      subscription = runtime.events.listen(onEvent);
    } catch (error:Exception) {
      if (connection != null) connection.close();
      nativeRuntime = null;
      eventPump = null;
      owned = null;
      transport = null;
      subscription = null;
      runtime.dispose();
      throw error;
    }
  }

  /**
   * Connects using an event pump owned by an embedding application.
   *
   * This keeps the editor's single NativeKit initialization and event loop
   * authoritative while retaining the same typed client API.
   */
  public function connectWithEvents(host:String, port:Int, events:EventPump):Void {
    requireCredentials();
    if (events == null) throw "RobotKit client requires a NativeKit event pump";
    if (subscription != null || nativeRuntime != null || owned != null) throw "RobotKit client is already connected";
    closed = false;
    failure = null;
    stream = new RobotFrameStream();
    sessionId = Int64.ofInt(0);
    commandSequence = Int64.ofInt(0);
    lastStateSequence = Int64.ofInt(0);
    resetLeaseRenewal();
    hasState = false;
    welcome = null;
    description = null;
    capabilities = null;
    latestState = null;
    lastFault = null;
    var connection:Null<OwnedTransportHandle> = null;
    try {
      var connectedTransport = TransportInterop.connect(host, port);
      connection = connectedTransport;
      eventPump = events;
      owned = connectedTransport;
      transport = connectedTransport.borrow();
      subscription = events.listen(onEvent);
    } catch (error:Exception) {
      if (connection != null) connection.close();
      eventPump = null;
      owned = null;
      transport = null;
      subscription = null;
      throw error;
    }
  }

  /** Pumps all currently queued NativeKit events and reports whether any ran. */
  public function poll():Bool {
    var events = eventPump;
    if (events == null) throw "RobotKit client is not connected";
    var hadEvent = false;
    while (events.poll()) hadEvent = true;
    renewControlLeaseIfDue();
    raiseFailure();
    return hadEvent;
  }

  /** Waits for transport activity; call poll() afterwards to dispatch it. */
  public function wait(timeoutSeconds:Float):Void {
    var events = eventPump;
    if (events == null) throw "RobotKit client is not connected";
    renewControlLeaseIfDue();
    var effectiveTimeout = timeoutSeconds;
    if (Int64.compare(leaseRenewalIntervalNs, Int64.ofInt(0)) > 0) {
      var remainingNs = Int64.sub(nextLeaseRenewalNs, NativeKit.nk_time_now_ns());
      var remainingSeconds = Int64.toFloat(remainingNs) / 1000000000.0;
      if (remainingSeconds < 0.0) remainingSeconds = 0.0;
      if (remainingSeconds < effectiveTimeout) effectiveTimeout = remainingSeconds;
    }
    events.wait(effectiveTimeout);
    renewControlLeaseIfDue();
  }

  public function isConnected():Bool return connected && !closed;

  public function isReady():Bool return isConnected() && Int64.compare(sessionId, Int64.ofInt(0)) != 0;

  public function hasControlLease():Bool return isReady() && welcome != null && welcome.controlGranted;

  /** Sends one joint target through the batch command protocol. */
  /** Requires the authenticated deployment grant; the host must have no active controller. */
  public function requestDeployment(name:String):Void {
    if (!isReady()) throw "RobotKit client is not ready";
    var current = welcome;
    if (current == null
      || current.permissions.indexOf("deployment") < 0) throw "RobotKit identity cannot change deployment";
    if (name == null || name.length == 0) throw "Deployment name is required";
    raiseFailure();
    send(new RobotFrame(RobotMessageType.DeploymentChange,
      MessagePack.encode(new robotkit.protocol.DeploymentChange(name)),
      0,
      null,
      sessionId,
      nextCommandSequence()));
  }

  public function sendJointTarget(joint:Int, mode:Int, target:Float, ?expiryNs:Int64):Int64 {
    var targetMode = switch mode {
      case 1:
        robotkit.core.JointTargetMode.Position;
      case 2:
        robotkit.core.JointTargetMode.Velocity;
      case 3:
        robotkit.core.JointTargetMode.Effort;
      case _:
        throw 'Unsupported joint target mode $mode';
    };
    return sendJointTargets([new robotkit.core.JointTarget(joint, targetMode, target)], expiryNs);
  }

  /** Sends a complete position/velocity/effort batch as one protocol frame. */
  public function sendJointTargets(targets:Array<robotkit.core.JointTarget>, ?expiryNs:Int64):Int64 {
    ensureReady();
    // Monotonic clocks on different hosts have no shared epoch.
    if (expiryNs != null && Int64.compare(expiryNs,
      Int64.ofInt(0)) != 0) throw "Remote absolute deadlines require clock synchronization";
    var batch = robotkit.core.JointTarget.copyBatch(targets);
    for (target in batch) if (target.mode
      == robotkit.core.JointTargetMode.Servo) throw "Servo joint targets are not carried by the robotd protocol yet";
    var sequence = nextCommandSequence();
    var wireTargets:Array<JointTargetValue> = [];
    for (target in batch) wireTargets.push(new JointTargetValue(target.joint, switch target.mode {
      case robotkit.core.JointTargetMode.Position:
        1;
      case robotkit.core.JointTargetMode.Velocity:
        2;
      case robotkit.core.JointTargetMode.Effort:
        3;
      case robotkit.core.JointTargetMode.Servo:
        throw "unreachable";
    }, target.target));
    var value = new JointTargets(robotId(), wireTargets, sequence, expiryNs == null ? Int64.ofInt(0) : expiryNs);
    send(RobotProtocol.jointTargets(value, sessionId, sequence, NativeKit.nk_time_now_ns()));
    return sequence;
  }

  public function stop(?reason:String = "client stop", ?emergency:Bool = false):Int64 {
    if (emergency) {
      // Emergency stop must always be transmissible on any authenticated session, even without
      // a control lease or after a fatal fault frame has been received.
      if (!isReady() || welcome == null) throw "RobotKit client is not ready; wait for Welcome first";
    } else {
      ensureReady();
    }
    var sequence = nextCommandSequence();
    var value = new Stop(robotId(), reason, emergency);
    send(RobotProtocol.stop(value, sessionId, sequence, NativeKit.nk_time_now_ns()));
    return sequence;
  }

  public function submitPlan(plan:robotkit.execution.ExecutionPlanSubmission):Int64 {
    ensureReady();
    var sequence = nextCommandSequence();
    send(RobotProtocol.planSubmission(PlanSubmission.fromWorld(robotId(), plan),
      sessionId,
      sequence,
      NativeKit.nk_time_now_ns()));
    return sequence;
  }

  public function hold():Int64 return sendPathControl(1);
  public function resume():Int64 return sendPathControl(2);
  public function abort():Int64 return sendPathControl(3);

  public function feedOverride(scale:Float):Int64 {
    if (!Math.isFinite(scale) || scale <= 0) throw "Feed override must be finite and positive";
    return sendPathControl(4, scale);
  }

  function sendPathControl(action:Int, scale:Float = 1):Int64 {
    ensureReady();
    var sequence = nextCommandSequence();
    send(RobotProtocol.pathControl(new PathControl(robotId(), action, scale),
      sessionId,
      sequence,
      NativeKit.nk_time_now_ns()));
    return sequence;
  }

  /** Acknowledges the current safety stop and asks robotd to reset it. */
  public function resetSafety(?reason:String = "application acknowledged safety stop"):Int64 {
    ensureReady();
    var sequence = nextCommandSequence();
    send(RobotProtocol.safetyReset(new SafetyReset(robotId(),
      reason), sessionId, sequence, NativeKit.nk_time_now_ns()));
    return sequence;
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    connected = false;
    var statusChanged = statusListener;
    if (statusChanged != null) statusChanged();
    var currentSubscription = subscription;
    subscription = null;
    if (currentSubscription != null) currentSubscription.dispose();
    var currentOwned = owned;
    owned = null;
    transport = null;
    if (currentOwned != null) currentOwned.close();
    var runtime = nativeRuntime;
    nativeRuntime = null;
    eventPump = null;
    if (runtime != null) runtime.dispose();
  }

  public function dispose():Void {
    close();
  }

  function onEvent(value:PlatformEvent):Void {
    switch value {
      case Raw(kind, source, _, _, _, _, _):
        var currentTransport = transport;
        if (currentTransport != null && source.rawValue == currentTransport.rawValue) {
          if (kind == EventKind.TransportConnected) {
            connected = true;
            var statusChanged = statusListener;
            if (statusChanged != null) statusChanged();
            var requested = [new StreamSubscription("essential")];
            if (subscribeSensors) requested.push(new StreamSubscription("sensor", sensorMaxRateHz));
            if (subscribeCamera == true
              || (subscribeCamera == null && cameraListener != null)) requested.push(new StreamSubscription("camera",
              cameraMaxRateHz));
            if (subscribeObservations) requested.push(new StreamSubscription("observation"));
            var authenticated = requireCredentials();
            send(RobotProtocol.hello(new Hello(RobotFrame.VERSION,
              clientName,
              "robotkit-v3",
              requestedRole,
              requested,
              authenticated.identity,
              authenticated.token)));
          } else if (kind == EventKind.TransportData) {
            receive(currentTransport);
          } else if (kind == EventKind.TransportClosed || kind == EventKind.TransportFailed) {
            connected = false;
            failure = "robotd closed the TCP connection";
            resetLeaseRenewal();
            var statusChanged = statusListener;
            if (statusChanged != null) statusChanged();
          }
        }
      case _:
    }
    // connectWithEvents clients share an application event loop, so renew on
    // every dispatched event as well as through this client's poll()/wait().
    renewControlLeaseIfDue();
  }

  function resetLeaseRenewal():Void {
    leaseRenewalIntervalNs = Int64.ofInt(0);
    nextLeaseRenewalNs = Int64.ofInt(0);
  }

  function renewControlLeaseIfDue():Void {
    var currentWelcome = welcome;
    if (!connected || closed || currentWelcome == null || !currentWelcome.controlGranted
      || Int64.compare(leaseRenewalIntervalNs,
      Int64.ofInt(0)) <= 0 || Int64.compare(nextLeaseRenewalNs,
      Int64.ofInt(0)) <= 0) return;
    var now = NativeKit.nk_time_now_ns();
    if (Int64.compare(now, nextLeaseRenewalNs) < 0) return;
    send(RobotProtocol.controlHeartbeat(new ControlHeartbeat(currentWelcome.robotId, currentWelcome.leaseId),
      sessionId,
      now));
    nextLeaseRenewalNs = Int64.add(now, leaseRenewalIntervalNs);
  }

  function receive(currentTransport:TransportHandle):Void {
    while (true) {
      var data = TransportInterop.receive(currentTransport);
      if (data.length == 0) return;
      for (frame in stream.push(data)) handleFrame(frame);
    }
  }

  function handleFrame(frame:RobotFrame):Void switch frame.messageType {
    case RobotMessageType.Welcome:
      var value = RobotProtocol.decodeWelcome(frame);
      if (Int64.compare(frame.sessionId, value.sessionId) != 0) {
        failure = "RobotKit Welcome session mismatch";
        return;
      }
      if (value.identity != requireCredentials().identity) {
        failure = "RobotKit Welcome identity mismatch";
        return;
      }
      welcome = value;
      sessionId = value.sessionId;
      resetLeaseRenewal();
      if (value.controlGranted && value.leaseTimeoutMs > 0) {
        var intervalMs = (value.leaseTimeoutMs / 3).toInt();
        if (intervalMs < 1) intervalMs = 1;
        leaseRenewalIntervalNs = Int64.fromFloat(intervalMs * 1000000.0);
        nextLeaseRenewalNs = Int64.add(NativeKit.nk_time_now_ns(), leaseRenewalIntervalNs);
      }
    case RobotMessageType.RobotDescription:
      if (!validSession(frame)) return;
      description = RobotProtocol.decodeDescription(frame);
    case RobotMessageType.RobotCapabilities:
      if (!validSession(frame)) return;
      capabilities = RobotProtocol.decodeCapabilities(frame);
    case RobotMessageType.RobotState:
      var value = RobotProtocol.decodeState(frame);
      if (Int64.compare(frame.sessionId, sessionId) != 0) return;
      if (hasState && Int64.compare(value.sequence, lastStateSequence) <= 0) return;
      hasState = true;
      lastStateSequence = value.sequence;
      latestState = value;
      var listener = stateListener;
      if (listener != null) listener(value);
    case RobotMessageType.Fault:
      if (welcome != null && !validSession(frame)) return;
      var value = RobotProtocol.decodeFault(frame);
      lastFault = value;
      var listener = faultListener;
      if (listener != null) listener(value);
      if (value.fatal) failure = value.message;
    case RobotMessageType.SensorFrame:
      if (!validSession(frame)) return;
      var sensor = RobotProtocol.decodeSensorFrame(frame);
      var listener = sensorListener;
      if (listener != null) listener(sensor);
    case RobotMessageType.CameraFrame:
      if (!validSession(frame)) return;
      var camera = RobotProtocol.decodeCameraFrame(frame);
      var listener = cameraListener;
      if (listener != null) listener(camera);
    case RobotMessageType.ImageDetectionObservation:
      if (!validSession(frame)) return;
      var observation = RobotProtocol.decodeImageDetectionObservation(frame);
      var listener = imageDetectionListener;
      if (listener != null) listener(observation);
    case _:
  }

  function nextCommandSequence():Int64 {
    commandSequence = Int64.add(commandSequence, Int64.ofInt(1));
    return commandSequence;
  }

  function robotId():Int64 {
    var value = welcome;
    if (value == null) throw "RobotKit client has not received Welcome";
    return value.robotId;
  }

  function validSession(frame:RobotFrame):Bool return Int64.compare(frame.sessionId, sessionId) == 0
    && Int64.compare(sessionId,
    Int64.ofInt(0)) != 0;

  function ensureReady():Void {
    if (!isReady()) throw "RobotKit client is not ready; wait for Welcome first";
    if (!hasControlLease()) throw "RobotKit client does not hold the control lease";
    raiseFailure();
    renewControlLeaseIfDue();
  }

  function raiseFailure():Void {
    var value = failure;
    if (value != null) throw value;
  }

  function send(frame:RobotFrame):Void {
    var currentTransport = transport;
    if (currentTransport == null) throw "RobotKit client is not connected";
    TransportInterop.send(currentTransport, frame.encode());
  }
}
