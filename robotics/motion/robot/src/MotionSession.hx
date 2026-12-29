package materia.motion.robot;

import materia.robot.core.RobotSnapshot;

/**
 * Motion lifecycle. The runtime owns physical rest; only update() may complete
 * a hold or stop after a snapshot confirms rest.
 *
 * State       Event                   Result
 * Idle        begin/hold              Running/Held
 * Running     hold                    Holding
 * Holding     rest                    Held
 * Holding     resume                  Holding (resume pending)
 * Held        resume                  Running
 * Running     replace/abort          Stopping(Replan/Discard)
 * Stopping    hold/resume             Stopping (no runtime command)
 * Stopping    rest                    Idle, then pending requests may begin
 * Any         runtime fault/rejection Faulted
 * Faulted     reset                   Idle, after runtime safety reset
 * The same transitions govern axis motion and manipulator programs. A program
 * waiting for a controlled stop is owned by its caller, not by this session.
 */
class MotionSession {
  public private(set) var state:SessionState = Idle;
  public private(set) var pending:Array<MotionRequest> = [];
  public private(set) var jogAxis:Null<String> = null;
  public private(set) var resumePending:Bool = false;
  public private(set) var faultCode:Int = 0;

  public function new() {}

  public function isFaulted():Bool return (switch (state) {
    case Faulted: true;
    default: false;
  });
  public function isActive():Bool return !(switch (state) {
    case Idle: true;
    default: false;
  }) && !(switch (state) {
    case Faulted: true;
    default: false;
  });
  public function isHolding():Bool return (switch (state) {
    case Holding: true;
    default: false;
  }) || (switch (state) {
    case Held: true;
    default: false;
  });
  public function isStopping():Bool return switch state {
    case Stopping(_):
      true;
    case _:
      false;
  }
  public function canStream():Bool return (switch (state) {
    case Running: true;
    default: false;
  }) || (switch (state) {
    case Idle: true;
    default: false;
  });
  public function hasPending():Bool return pending.length > 0;

  public function begin(?axis:String):Void {
    requireReady();
    state = Running;
    jogAxis = axis;
  }

  public function hold():Bool {
    resumePending = false;
    requireReady();
    if ((switch (state) {
      case Idle: true;
      default: false;
    })) {
      state = Held;
      return false;
    }
    if (!(switch (state) {
      case Running: true;
      default: false;
    })) {
      return false;
    }
    state = Holding;
    resumePending = false;
    return true;
  }

  public function resume():Bool {
    requireReady();
    return switch state {
      case Holding:
        resumePending = true;
        false;
      case Held:
        state = Running;
        resumePending = false;
        true;
      case _:
        false;
    }
  }

  public function stop(then:StopDisposition, requests:Array<MotionRequest>):Void {
    requireReady();
    state = Stopping(then);
    pending = requests;
    jogAxis = null;
    resumePending = false;
  }

  public function append(request:MotionRequest):Void {
    requireReady();
    pending.push(request);
  }

  public function observe(snapshot:RobotSnapshot):Void {
    if (snapshot.faultCode != 0) {
      faultCode = snapshot.faultCode;
      state = Faulted;
      pending = [];
    }
  }

  public function reject():Void {
    state = Faulted;
    pending = [];
  }

  /** Called only by MotionSystem.update after runtime rest is observed. */
  public function rest():Array<MotionRequest> {
    if (isFaulted()) return [];
    switch state {
      case Holding:
        state = Held;
        return [];
      case Stopping(then):
        state = Idle;
        final result = then == Replan ? pending : [];
        pending = [];
        return result;
      case _:
        return [];
    }
  }

  public function completed():Void {
    if ((switch (state) {
      case Running: true;
      default: false;
    })) {
      state = Idle;
    }
    jogAxis = null;
  }

  public function clear():Void {
    requireReady();
    state = Idle;
    pending = [];
    jogAxis = null;
    resumePending = false;
  }

  public function reset():Void {
    state = Idle;
    pending = [];
    jogAxis = null;
    resumePending = false;
    faultCode = 0;
  }

  public function requireReady():Void if (isFaulted())
    throw "Motion session is faulted; call reset() before new motion";
}
