package materia.cnc.controller;

/** Pure, one-cycle PLC state machine for a robot-tended CNC enclosure and vise. */
class RobotInterface {
  /** Internal PLC timeout; the robot mission waits one extra signal round trip before its own deadline. */
  public static inline final DEFAULT_REQUEST_TIMEOUT_SECONDS = 5.0;
  /**
   * How long a door-close request waits for the robot to leave its zone. It bounds the robot's exit route, which
   * may pass the vise and the opening, not a mechanism's travel, so it is longer than the request timeout.
   */
  public static inline final DEFAULT_CLEAR_TIMEOUT_SECONDS = 20.0;
  static inline final IDLE = 0;
  static inline final OPENING_DOOR = 1;
  static inline final CLOSING_DOOR = 2;
  static inline final CLAMPING = 3;
  static inline final UNCLAMPING = 4;
  /** A door-close request waits, coils off, until the measured robot zone is clear. */
  static inline final AWAITING_CLEAR = 5;

  var state:Int = IDLE;
  var elapsed:Float = 0.0;
  var activeCycle:Bool = false;
  var complete:Bool = false;
  var alarmCode:RobotInterfaceAlarm = RobotInterfaceAlarm.None;
  var previous:Null<RobotInterfaceInput> = null;
  var holdRequested:Bool = false;
  /** The alarm held the active cycle: its reset leaves the cycle, and its progress, to the held program. */
  var cycleHeld:Bool = false;

  public function new(public final requestTimeoutSeconds:Float = DEFAULT_REQUEST_TIMEOUT_SECONDS,
      public final clearTimeoutSeconds:Float = DEFAULT_CLEAR_TIMEOUT_SECONDS) {
    if (!(requestTimeoutSeconds > 0.0) || !Math.isFinite(requestTimeoutSeconds) || !(clearTimeoutSeconds > 0.0)
      || !Math.isFinite(clearTimeoutSeconds)) {
      throw "Robot interface timeouts must be finite and positive";
    }
  }

  /** Consume one 10 ms controller image and return the complete output image. */
  public function update(input:RobotInterfaceInput, dt:Float):RobotInterfaceOutputs {
    if (input == null
      || !(dt > 0.0) || !Math.isFinite(dt)) {
      throw "Robot interface needs finite positive controller time";
    }
    final old = previous;
    final openEdge = edge(input.requestDoorOpen, old?.requestDoorOpen ?? false);
    final closeEdge = edge(input.requestDoorClose, old?.requestDoorClose ?? false);
    final clampEdge = edge(input.requestClamp, old?.requestClamp ?? false);
    final unclampEdge = edge(input.requestUnclamp, old?.requestUnclamp ?? false);
    final startEdge = edge(input.cycleStart, old?.cycleStart ?? false);
    final resetEdge = edge(input.faultReset, old?.faultReset ?? false);
    final wasActive = activeCycle;
    previous = input;
    holdRequested = false;

    if (alarmCode == RobotInterfaceAlarm.None && !input.airPressureOk) fail(AirPressureLow, activeCycle);
    else if (alarmCode == RobotInterfaceAlarm.None && activeCycle && !input.doorClosed) {
      fail(DoorOpenedDuringCycle,
        true);
    }
    else if (alarmCode == RobotInterfaceAlarm.None && activeCycle && input.toolChangeRequired) {
      fail(ToolChangeRequired,
        true);
    }
    else if (alarmCode == RobotInterfaceAlarm.None && activeCycle && unclampEdge) fail(UnclampInterlock, false);
    else if (alarmCode == RobotInterfaceAlarm.None && activeCycle && !input.clear) fail(RobotInZone, true);
    else if (alarmCode == RobotInterfaceAlarm.None && state == CLOSING_DOOR && !input.clear) fail(RobotInZone, false);

    if (alarmCode != RobotInterfaceAlarm.None && resetEdge && safeToReset(input)) {
      alarmCode = RobotInterfaceAlarm.None;
      holdRequested = false;
      state = IDLE;
      elapsed = 0.0;
      // A reset clears the alarm, not a held cycle: the operator resumes the held program, and its
      // completion still reaches the robot.
      if (!cycleHeld) {
        activeCycle = false;
        complete = false;
      }
      cycleHeld = false;
    }

    final requestCount = (openEdge
      ? 1 : 0) + (closeEdge ? 1 : 0) + (clampEdge ? 1 : 0) + (unclampEdge ? 1 : 0) + (startEdge ? 1 : 0);
    if (alarmCode == RobotInterfaceAlarm.None && requestCount > 1) fail(ConflictingRequests, false);

    if (alarmCode == RobotInterfaceAlarm.None && state == AWAITING_CLEAR && input.clear) begin(CLOSING_DOOR);
    if (alarmCode == RobotInterfaceAlarm.None && state != IDLE) {
      elapsed += dt;
      if (requestReached(input)) {
        state = IDLE;
        elapsed = 0.0;
      } else if (elapsed >= (state == AWAITING_CLEAR ? clearTimeoutSeconds : requestTimeoutSeconds)) {
        fail(timeoutCode(), false);
      }
    }

    if (alarmCode == RobotInterfaceAlarm.None && state == IDLE && !activeCycle) {
      if (openEdge) {
        if (input.doorOpen) {}
        // Opening is safe from any partially open position once the spindle is
        // stopped and the axes are parked; requiring the closed switch here
        // would prevent recovery after a door jam just beyond that switch.
        else if (!input.spindleStopped || !input.axesAtLoad) fail(DoorOpenInterlock, false);
        else begin(OPENING_DOOR);
      } else if (closeEdge) {
        // The robot may ask while it leaves: the door moves only once the zone reads clear. Closing is
        // safe from any position, so a door that jammed partway closes again once the jam is cleared.
        if (input.doorClosed) {} else if (!input.spindleStopped) fail(DoorCloseInterlock, false);
        else begin(input.clear ? CLOSING_DOOR : AWAITING_CLEAR);
      } else if (clampEdge) {
        if (input.clamped && input.partPresent) {} else if (!input.doorOpen || !input.partPresent) {
          fail(ClampInterlock,
            false);
        }
        else {
          begin(CLAMPING);
        }
      } else if (unclampEdge) {
        if (input.unclamped) {} else if (!input.doorOpen || !input.spindleStopped
          || !input.axesAtLoad) {
          fail(UnclampInterlock, false);
        }
        else {
          begin(UNCLAMPING);
        }
      } else if (startEdge) {
        if (!input.doorClosed
          || !input.clamped || !input.partPresent || !input.clear || !input.spindleStopped
          || !input.axesAtLoad) {
          fail(CycleInterlock,
            false);
        }
        else {
          activeCycle = true;
          complete = false;
        }
      }
    }

    final startCycle = activeCycle && !wasActive && alarmCode == RobotInterfaceAlarm.None;
    if (activeCycle && input.cycleComplete) {
      activeCycle = false;
      complete = true;
    }

    // The door's 5/2 valve latches its last direction: coils off would keep
    // closing. Reverse a closing-door intrusion until open feedback, including
    // an intrusion after another fault already latched. Never open a held cut.
    final reverseClosingDoor = !input.doorOpen && input.spindleStopped && input.airPressureOk && !activeCycle
      && !cycleHeld && ((alarmCode == RobotInterfaceAlarm.RobotInZone && !holdRequested)
      || (alarmCode != RobotInterfaceAlarm.None && !input.clear));

    return RobotInterfaceOutputs({
      ready: alarmCode == RobotInterfaceAlarm.None
        && state == IDLE && !activeCycle && input.spindleStopped && input.axesAtLoad,
      doorOpen: input.doorOpen,
      doorClosed: input.doorClosed,
      clamped: input.clamped,
      unclamped: input.unclamped,
      partPresent: input.partPresent,
      inCycle: activeCycle,
      cycleComplete: complete,
      alarm: alarmCode,
      doorCoilA: (alarmCode == RobotInterfaceAlarm.None && state == OPENING_DOOR) || reverseClosingDoor,
      doorCoilB: alarmCode == RobotInterfaceAlarm.None && state == CLOSING_DOOR,
      viseCoilA: alarmCode == RobotInterfaceAlarm.None && state == CLAMPING,
      viseCoilB: alarmCode == RobotInterfaceAlarm.None && state == UNCLAMPING,
      startCycle: startCycle,
      holdCycle: holdRequested
    });
  }

  function begin(next:Int):Void {
    state = next;
    elapsed = 0.0;
  }

  function requestReached(input:RobotInterfaceInput):Bool return switch state {
    case OPENING_DOOR:
      input.doorOpen;
    case CLOSING_DOOR:
      input.doorClosed;
    case CLAMPING:
      input.clamped && input.partPresent;
    case UNCLAMPING:
      input.unclamped;
    default:
      false;
  };

  function timeoutCode():RobotInterfaceAlarm return switch state {
    case AWAITING_CLEAR:
      DoorCloseInterlock;
    case OPENING_DOOR:
      DoorOpenTimeout;
    case CLOSING_DOOR:
      DoorCloseTimeout;
    case CLAMPING:
      ClampTimeout;
    case UNCLAMPING:
      UnclampTimeout;
    default:
      RobotInterfaceAlarm.None;
  };

  function fail(code:RobotInterfaceAlarm, hold:Bool):Void {
    alarmCode = code;
    state = IDLE;
    elapsed = 0.0;
    if (!hold) complete = false;
    holdRequested = hold;
    cycleHeld = hold && activeCycle;
  }

  function safeToReset(input:RobotInterfaceInput):Bool return !input.toolChangeRequired
    && input.spindleStopped && input.axesAtLoad && input.airPressureOk
    && (alarmCode != RobotInterfaceAlarm.DoorOpenedDuringCycle || input.doorClosed)
    && (alarmCode != RobotInterfaceAlarm.RobotInZone || input.clear);

  static function edge(current:Bool, prior:Bool):Bool return current && !prior;
}
