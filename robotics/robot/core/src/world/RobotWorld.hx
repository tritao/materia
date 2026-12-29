package materia.robot.world;

import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotHealthSummary;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.RobotThreadToken;
import materia.robot.core.StopMode;

import nativekit.ffi.NativeKit;
import std.thread.Guarded;

/**
 * Owns the logical robot composition for one Materia world.
 *
 * The world deliberately stores only the `Robot` boundary. A remote
 * robot and a simulated robot therefore participate in the same snapshots,
 * command routing, lifecycle, and change notifications without the world
 * knowing which transport or physics backend supplies them.
 */
class RobotWorld implements std.Disposable {
  final ownerThread:RobotThreadToken;
  final robotMap:Map<RobotId, Robot>;
  final pendingEvents = Guarded<Array<RobotWorldEvent>>([]);
  final observers:Array<(RobotWorldEvent) -> Void> = [];

  var sequence:Int = 0;
  var topologyRevision:Int = 0;
  var closed:Bool = false;

  public function new() {
    ownerThread = RobotThreadToken.current();
    robotMap = Map<RobotId, Robot>();
  }

  /** Takes ownership of the robot until detach() or close(). */
  public function attach(robot:Robot):Void {
    ensureOpen();
    ensureOwner();
    if (robot == null) throw "RobotWorld cannot attach a null robot";
    robot.setChangeListener(onRobotChanged);
    try {
      if (robotMap.exists(robot.id())) throw 'RobotWorld already contains "${robot.id()}"';
      robotMap.set(robot.id(), robot);
    } catch (error:Exception) {
      robot.setChangeListener(null);
      throw error;
    }
    topologyRevision++;
    sequence++;
    enqueue(RobotWorldEvent.RobotAttached(robot.id()));
  }

  /** Returns the robot currently attached under an ID, without transferring ownership. */
  public function robot(id:RobotId):Null<Robot> {
    ensureOwner();
    return robotMap.get(id);
  }

  /** Returns attached IDs in deterministic lexical order. */
  public function robotIds():Array<RobotId> {
    ensureOwner();
    final result:Array<RobotId> = [];
    for (id in robotMap.keys()) result.push(id);
    result.sort((left, right) -> std.Comparison.compare(left, right));
    return result;
  }

  /** Returns a copy of the attached robot collection. */
  public function robots():Array<Robot> {
    ensureOwner();
    return allRobots();
  }

  /** Detaches and returns a robot without closing it. */
  public function detach(id:RobotId):Null<Robot> {
    ensureOpen();
    ensureOwner();
    final robot = robotMap.get(id);
    if (robot == null) return null;
    robotMap.remove(id);
    robot.setChangeListener(null);
    topologyRevision++;
    sequence++;
    enqueue(RobotWorldEvent.RobotDetached(id));
    return robot;
  }

  /** Observes lifecycle and adapter changes; callbacks run during pump(). */
  public function subscribe(listener:(RobotWorldEvent) -> Void):RobotWorldSubscription {
    ensureOpen();
    ensureOwner();
    if (listener == null) throw "RobotWorld subscription requires a listener";
    observers.push(listener);
    return RobotWorldSubscription(() -> {
      final index = observers.indexOf(listener);
      if (index >= 0) observers.splice(index, 1);
    });
  }

  /** Returns descriptions in deterministic logical-ID order. */
  public function discover():Array<RobotDescription> {
    ensureOpen();
    ensureOwner();
    final result:Array<RobotDescription> = [];
    for (robot in allRobots()) result.push(robot.description());
    return result;
  }

  public function health():RobotHealthSummary {
    ensureOpen();
    ensureOwner();
    var ready = 0;
    var connecting = 0;
    var disconnected = 0;
    var faulted = 0;
    for (robot in allRobots()) {
      switch robot.status() {
        case Ready:
          ready++;
        case Connecting:
          connecting++;
        case Disconnected:
          disconnected++;
        case Fault:
          faulted++;
      }
    }
    var total = 0;
    for (_ in robotMap.keys()) total++;
    return RobotHealthSummary(total, ready, connecting, disconnected, faulted);
  }

  /** Copies all robot observations into one deterministic world snapshot. */
  public function snapshot():WorldSnapshot {
    ensureOpen();
    ensureOwner();
    pump();
    final source = Map<RobotId, RobotSnapshot>();
    final sourceTimestampNs = std.Int64.ofInt(0);
    for (robot in allRobots()) {
      final value = robot.snapshot();
      source.set(robot.id(), value);
    }
    // Some adapters discover a new sample while they are being observed. Apply
    // that notification before publishing the snapshot so its sequence describes
    // the state that was actually returned.
    pump();
    return WorldSnapshot(sequence, topologyRevision, sourceTimestampNs, source, NativeKit.nk_time_now_ns());
  }

  /** Enqueues an adapter notification for application by the world owner. */
  public function enqueue(event:RobotWorldEvent):Void {
    if (closed) return;
    if (event == null) throw "RobotWorld cannot enqueue a null event";
    pendingEvents.withVoid(queue -> queue.push(event));
  }

  /** Applies queued adapter events on the world owner's event-loop turn. */
  public function pump():Int {
    ensureOpen();
    ensureOwner();
    var applied = 0;
    while (true) {
      final event:Null<RobotWorldEvent> = pendingEvents.with(queue -> queue.length == 0 ? null : queue.shift());
      if (event == null) break;
      switch event {
        case RobotChanged(id):
          if (robotMap.exists(id)) {
            sequence++;
            applied++;
          }
        case RobotAttached(_):
        case RobotDetached(_):
      }
      publish(event);
    }
    return applied;
  }

  public function pendingEventCount():Int {
    return pendingEvents.with(queue -> queue.length);
  }

  /** Routes one command to the selected robot adapter. */
  public function submit(id:RobotId, command:RobotCommand):Void {
    ensureOpen();
    ensureOwner();
    requireRobot(id).submit(command);
  }

  /** Routes a normal or emergency stop to the selected robot adapter. */
  public function stop(id:RobotId, mode:StopMode):Void {
    ensureOpen();
    ensureOwner();
    requireRobot(id).stop(mode);
  }

  /** Explicitly acknowledges and clears the selected robot's latched safety stop. */
  public function resetSafety(id:RobotId):Void {
    ensureOpen();
    ensureOwner();
    requireRobot(id).resetSafety();
  }

  public function status():RobotStatus {
    ensureOwner();
    if (robotMap.keys().hasNext() == false) return Disconnected;
    var hasConnecting = false;
    for (robot in allRobots()) {
      final robotStatus = robot.status();
      switch (robotStatus) {
        case Fault:
          return Fault;
        case Ready:
        case Connecting:
          hasConnecting = hasConnecting || robotStatus == Connecting;
        case Disconnected:
          return Connecting;
      }
    }
    return hasConnecting ? Connecting : Ready;
  }

  /** Closes adapters while leaving externally owned Simulation objects alive. */
  public function close():Void {
    ensureOwner();
    if (closed) return;
    closed = true;
    for (robot in allRobots()) {
      robot.setChangeListener(null);
      robot.close();
    }
    for (id in robotIds()) robotMap.remove(id);
    observers.truncate(0);
  }

  public function dispose():Void {
    close();
  }

  function onRobotChanged(id:RobotId):Void {
    enqueue(RobotWorldEvent.RobotChanged(id));
  }

  function publish(event:RobotWorldEvent):Void {
    for (observer in observers.copy()) observer(event);
  }

  function ensureOpen():Void {
    if (closed) throw "RobotWorld has been closed";
  }

  function ensureOwner():Void {
    if (RobotThreadToken.current()
      != ownerThread) {
      throw "RobotWorld is single-owner; enqueue an event for the owner thread";
    }
  }

  function requireRobot(id:RobotId):Robot {
    final robot = robotMap.get(id);
    if (robot == null) throw 'RobotWorld does not contain "$id"';
    return robot;
  }

  function allRobots():Array<Robot> {
    final result:Array<Robot> = [];
    for (id in robotIds()) {
      final robot = robotMap.get(id);
      if (robot != null) result.push(robot);
    }
    return result;
  }
}
