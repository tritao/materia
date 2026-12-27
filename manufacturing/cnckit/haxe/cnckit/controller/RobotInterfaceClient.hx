package cnckit.controller;

/** A reply the robot waits for after a request, and the alarm its absence raises. */
class RobotInterfaceConfirm {
  public final channel:String;
  public final value:Bool;
  public final alarm:RobotCellAlarm;

  public function new(channel:String, value:Bool, alarm:RobotCellAlarm) {
    this.channel = channel;
    this.value = value;
    this.alarm = alarm;
  }
}

/**
 * One robot request of the machine: assert `request`, wait for every confirm within
 * `timeoutSeconds`, release the request. A pure wait has no request.
 */
class RobotInterfaceExchange {
  public final request:Null<String>;
  public final confirms:Array<RobotInterfaceConfirm>;
  public final timeoutSeconds:Float;

  public function new(request:Null<String>, confirms:Array<RobotInterfaceConfirm>, timeoutSeconds:Float) {
    if (!(timeoutSeconds > 0)
      || !Math.isFinite(timeoutSeconds)) {
      throw "A robot interface exchange needs a finite timeout";
    }
    this.request = request;
    this.confirms = confirms;
    this.timeoutSeconds = timeoutSeconds;
  }
}

/**
 * The robot side of the CNC `RobotInterface`: which reply confirms each request, how long to wait for
 * it, and which cell alarm stands for a reply that never comes or a machine-side interlock alarm.
 */
class RobotInterfaceClient {
  /** The robot waits one controller round trip beyond the PLC's own request timeout, so the PLC alarms first. */
  public static inline final CONFIRM_TIMEOUT_SECONDS:Float = RobotInterface.DEFAULT_REQUEST_TIMEOUT_SECONDS + 1.0;

  public static function openDoor():RobotInterfaceExchange
    return new RobotInterfaceExchange(RobotInterfaceChannels.REQUEST_DOOR_OPEN,
      [new RobotInterfaceConfirm(RobotInterfaceChannels.DOOR_OPEN, true, DoorJam)],
      CONFIRM_TIMEOUT_SECONDS);

  /** The close request may be asserted before the robot leaves; the door moves once the zone is clear. */
  public static function closeDoor():RobotInterfaceExchange
    return new RobotInterfaceExchange(RobotInterfaceChannels.REQUEST_DOOR_CLOSE,
      [new RobotInterfaceConfirm(RobotInterfaceChannels.DOOR_CLOSED, true, DoorJam)],
      CONFIRM_TIMEOUT_SECONDS);

  public static function unclamp():RobotInterfaceExchange
    return new RobotInterfaceExchange(RobotInterfaceChannels.REQUEST_UNCLAMP,
      [new RobotInterfaceConfirm(RobotInterfaceChannels.UNCLAMPED, true, ViseFailure)],
      CONFIRM_TIMEOUT_SECONDS);

  /** A clamp is confirmed by the closed jaw and by the part the jaw closed on. */
  public static function clamp():RobotInterfaceExchange
    return new RobotInterfaceExchange(RobotInterfaceChannels.REQUEST_CLAMP,
      [
        new RobotInterfaceConfirm(RobotInterfaceChannels.CLAMPED, true, ViseFailure),
        new RobotInterfaceConfirm(RobotInterfaceChannels.PART_PRESENT, true, ClampWithoutPart)
      ],
      CONFIRM_TIMEOUT_SECONDS);

  public static function startCycle():RobotInterfaceExchange
    return new RobotInterfaceExchange(RobotInterfaceChannels.CYCLE_START,
      [new RobotInterfaceConfirm(RobotInterfaceChannels.IN_CYCLE, true, CncAlarm)],
      CONFIRM_TIMEOUT_SECONDS);

  /** The end of a cut the robot started: the cycle completes within `cycleSeconds`, then the machine is ready. */
  public static function cycleFinished(cycleSeconds:Float):Array<RobotInterfaceExchange> return [
    new RobotInterfaceExchange(null, [new RobotInterfaceConfirm(RobotInterfaceChannels.CYCLE_COMPLETE, true, CncAlarm)],
      cycleSeconds),
    new RobotInterfaceExchange(null, [new RobotInterfaceConfirm(RobotInterfaceChannels.CNC_READY, true, CncAlarm)],
      CONFIRM_TIMEOUT_SECONDS)
  ];

  /** The cell alarm for a machine-side interlock alarm; `partPresent` tells a missing part from a failed actuator. */
  public static function alarmFor(alarm:RobotInterfaceAlarm, partPresent:Bool):RobotCellAlarm return switch alarm {
    case RobotInterfaceAlarm.DoorOpenTimeout | RobotInterfaceAlarm.DoorCloseTimeout
      | RobotInterfaceAlarm.DoorOpenedDuringCycle:
      DoorJam;
    case RobotInterfaceAlarm.ClampInterlock:
      partPresent ? CncAlarm : ClampWithoutPart;
    case RobotInterfaceAlarm.ClampTimeout:
      partPresent ? ViseFailure : ClampWithoutPart;
    case RobotInterfaceAlarm.UnclampTimeout:
      ViseFailure;
    case RobotInterfaceAlarm.AirPressureLow:
      RobotCellAlarm.AirPressureLow;
    case _:
      CncAlarm;
  };
}
