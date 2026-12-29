package materia.cnc.controller;

/** Stable alarm codes published by a machine's robot interface. */
enum abstract RobotInterfaceAlarm(Int) from Int to Int {
  var None = 0;
  var ConflictingRequests = 1;
  var DoorOpenInterlock = 2;
  var DoorCloseInterlock = 3;
  var ClampInterlock = 4;
  var UnclampInterlock = 5;
  var CycleInterlock = 6;
  var DoorOpenTimeout = 7;
  var DoorCloseTimeout = 8;
  var ClampTimeout = 9;
  var UnclampTimeout = 10;
  var DoorOpenedDuringCycle = 11;
  var ToolChangeRequired = 12;
  /** The machine's robot zone was entered while the door closed or the machine cut. */
  var RobotInZone = 13;
  /** The machine's air supply fell below its pressure switch setpoint: the vise and door have no force. */
  var AirPressureLow = 14;
}

/** Reading PLC alarm codes back (Haxeon's enum abstracts declare values only). */
class RobotInterfaceAlarms {
  /** Whether `code` names an alarm, as read back from the PLC's alarm-code outputs. */
  public static function known(code:Int):Bool {
    for (alarm in [
      RobotInterfaceAlarm.ConflictingRequests,
      RobotInterfaceAlarm.DoorOpenInterlock,
      RobotInterfaceAlarm.DoorCloseInterlock,
      RobotInterfaceAlarm.ClampInterlock,
      RobotInterfaceAlarm.UnclampInterlock,
      RobotInterfaceAlarm.CycleInterlock,
      RobotInterfaceAlarm.DoorOpenTimeout,
      RobotInterfaceAlarm.DoorCloseTimeout,
      RobotInterfaceAlarm.ClampTimeout,
      RobotInterfaceAlarm.UnclampTimeout,
      RobotInterfaceAlarm.DoorOpenedDuringCycle,
      RobotInterfaceAlarm.ToolChangeRequired,
      RobotInterfaceAlarm.RobotInZone,
      RobotInterfaceAlarm.AirPressureLow
    ]) {
      if ((alarm:Int) == code) return true;
    }
    return false;
  }
}
