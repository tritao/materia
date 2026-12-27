import cnckit.controller.RobotInterface;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceInput;
import cnckit.controller.RobotInterfaceOutputs;

class RobotInterfaceTests {
  static function input(requestDoorOpen:Bool = false,
      requestDoorClose:Bool = false,
      requestClamp:Bool = false,
      requestUnclamp:Bool = false,
      cycleStart:Bool = false,
      faultReset:Bool = false,
      doorOpen:Bool = false,
      doorClosed:Bool = true,
      clamped:Bool = true,
      unclamped:Bool = false,
      partPresent:Bool = true,
      spindleStopped:Bool = true,
      axesAtLoad:Bool = true,
      clear:Bool = true,
      cycleComplete:Bool = false,
      toolChangeRequired:Bool = false,
      airPressureOk:Bool = true):RobotInterfaceInput return new RobotInterfaceInput(requestDoorOpen,
    requestDoorClose,
    requestClamp,
    requestUnclamp,
    cycleStart,
    clear,
    faultReset,
    doorOpen,
    doorClosed,
    clamped,
    unclamped,
    partPresent,
    spindleStopped,
    axesAtLoad,
    cycleComplete,
    toolChangeRequired,
    airPressureOk);

  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function timesOut(request:RobotInterfaceInput,
      expected:RobotInterfaceAlarm,
      requestedCoil:(RobotInterfaceOutputs) -> Bool,
      message:String):Void {
    var fsm = new RobotInterface(0.03);
    var output = fsm.update(request, 0.01);
    check(output.alarm == RobotInterfaceAlarm.None && requestedCoil(output), '$message starts the physical request');
    for (_ in 0...3) output = fsm.update(request, 0.01);
    check(output.alarm == expected && !output.doorCoilA && !output.doorCoilB && !output.viseCoilA && !output.viseCoilB,
      '$message times out and de-energizes the valve');
  }

  public static function run():Void {
    timesOut(input(true), RobotInterfaceAlarm.DoorOpenTimeout, output -> output.doorCoilA, "door open");
    timesOut(input(false, true, false, false, false, false, true, false, true, false, true),
      RobotInterfaceAlarm.DoorCloseTimeout,
      output -> output.doorCoilB,
      "door close");
    timesOut(input(false, false, true, false, false, false, true, false, false, false, true),
      RobotInterfaceAlarm.ClampTimeout,
      output -> output.viseCoilA,
      "vise clamp");
    timesOut(input(false, false, false, true, false, false, true, false, true, false, true),
      RobotInterfaceAlarm.UnclampTimeout,
      output -> output.viseCoilB,
      "vise unclamp");

    var fsm = new RobotInterface();
    var output = fsm.update(input(true), 0.01);

    fsm = new RobotInterface();
    output = fsm.update(input(true, false, false, false, false, false, false, true, true, false, true, false), 0.01);
    check(output.alarm == RobotInterfaceAlarm.DoorOpenInterlock && !output.doorCoilA,
      "door opening is refused while the spindle is running");

    fsm = new RobotInterface();
    output = fsm.update(input(true, false, false, false, false, false, false, false, true, false, true, true, true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.None && output.doorCoilA,
      "a safe open request continues a door from a partially open position");

    fsm = new RobotInterface();
    output = fsm.update(input(false, false, true, false, false, false, true, false, false, false, false), 0.01);
    check(output.alarm == RobotInterfaceAlarm.ClampInterlock, "clamping is refused when no blank is present");

    fsm = new RobotInterface();
    output = fsm.update(input(false, false, false, false, true, false, false, false, true, false, true), 0.01);
    check(output.alarm == RobotInterfaceAlarm.CycleInterlock && !output.startCycle,
      "a cycle is refused unless all door, vise, presence and clearance interlocks are true");

    fsm = new RobotInterface();
    output = fsm.update(input(false, true, false, false, false, false, false, false, false, false, true, true, true,
      true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.None && output.doorCoilB,
      "a door stopped partway closes again: closing is safe from any position");
    fsm = new RobotInterface();
    output = fsm.update(input(false, true, false, false, false, false, true, false, false, false, true, false, true,
      true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.DoorCloseInterlock && !output.doorCoilB,
      "closing is refused while the spindle turns");

    // The robot may request closing while it leaves; the door waits for the measured zone.
    function closing(clear:Bool):RobotInterfaceInput return input(false,
      true,
      false,
      false,
      false,
      false,
      true,
      false,
      true,
      false,
      true,
      true,
      true,
      clear);
    fsm = new RobotInterface(0.03);
    output = fsm.update(closing(false), 0.01);
    check(output.alarm == RobotInterfaceAlarm.None && !output.doorCoilB,
      "a close request inside the robot zone waits with the door coil off");
    output = fsm.update(closing(false), 0.01);
    output = fsm.update(closing(true), 0.01);
    check(output.alarm == RobotInterfaceAlarm.None && output.doorCoilB,
      "the waiting door closes on the first clear zone reading");
    var intrusion = input(false, true, false, false, false, false, false, false, true, false, true, true, true, false);
    output = fsm.update(intrusion, 0.01);
    check(output.alarm == RobotInterfaceAlarm.RobotInZone && output.doorCoilA && !output.doorCoilB && !output.holdCycle,
      "a robot entering during closure commands the latched valve to reopen");
    output = fsm.update(intrusion, 0.01);
    check(output.doorCoilA && !output.doorCoilB, "the intrusion alarm keeps reversing until open feedback");
    output = fsm.update(input(false, false, false, false, false, true, true, false, true, false, true, true, true,
      false),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.RobotInZone,
      "a robot-zone alarm cannot reset while the zone is occupied");
    output = fsm.update(input(false, false, false, false, false, false, true, false, true, false, true, true, true,
      true),
      0.01);
    output = fsm.update(input(false, false, false, false, false, true, true, false, true, false, true, true, true,
      true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.None, "a robot-zone alarm resets once the zone is clear");

    // A latched door-jam alarm must not suppress the occupied-zone response.
    fsm = new RobotInterface(0.03);
    var partialClose = input(false, true, false, false, false, false, false, false, true, false, true, true, true,
      true);
    for (_ in 0...4) output = fsm.update(partialClose, 0.01);
    check(output.alarm == RobotInterfaceAlarm.DoorCloseTimeout, "the partial closing door has a latched jam alarm");
    output = fsm.update(intrusion, 0.01);
    check(output.alarm == RobotInterfaceAlarm.DoorCloseTimeout && output.doorCoilA && !output.doorCoilB,
      "an intrusion after a door jam reopens the latched valve while preserving the original alarm");

    // The robot has the clear timeout, not the request timeout, to leave.
    fsm = new RobotInterface(0.03, 0.06);
    for (_ in 0...4) output = fsm.update(closing(false), 0.01);
    check(output.alarm == RobotInterfaceAlarm.None && !output.doorCoilB,
      "a close request waits past the request timeout while the robot leaves");
    for (_ in 0...3) output = fsm.update(closing(false), 0.01);
    check(output.alarm == RobotInterfaceAlarm.DoorCloseInterlock && !output.doorCoilB,
      "a close request alarms when the robot never leaves the zone");

    fsm = new RobotInterface();
    output = fsm.update(input(false, false, false, false, true), 0.01);
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, true, true,
      false),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.RobotInZone && output.holdCycle && !output.doorCoilA && !output.doorCoilB,
      "a robot entering the zone during a cut holds the cycle and keeps the door closed");

    fsm = new RobotInterface();
    output = fsm.update(input(false, false, false, false, true), 0.01);
    check(output.startCycle && output.inCycle, "a valid cycle request starts one CNC pass");
    output = fsm.update(input(false, false, false, true), 0.01);
    check(output.alarm == RobotInterfaceAlarm.UnclampInterlock && !output.viseCoilB,
      "unclamping is refused during a CNC cycle");

    fsm = new RobotInterface();
    fsm.update(input(false, false, false, false, true), 0.01);
    output = fsm.update(input(false, false, false, false, false, false, false, false, true, true, true, true, true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.DoorOpenedDuringCycle && output.holdCycle,
      "losing the closed-door switch during a cycle requests a hold and alarms");

    fsm = new RobotInterface();
    output = fsm.update(input(false, false, false, false, true), 0.01);
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, true, true,
      true, false, true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.ToolChangeRequired && output.holdCycle && output.inCycle,
      "a tool-change request during a cut holds the cycle and raises the CNC alarm");
    output = fsm.update(input(false, false, false, false, false, true, false, true, true, false, true, true, true,
      true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.None && output.inCycle && !output.ready,
      "after the tool-change cause is removed, a safe fault reset clears the CNC alarm and keeps the held cycle");
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, true, true,
      true, true),
      0.01);
    check(output.cycleComplete && !output.inCycle && output.ready,
      "the resumed program's completion ends the held cycle");

    // Loss of air: the vise and door lose their force, so the machine alarms and holds a cut.
    fsm = new RobotInterface();
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, true, true,
      true, false, false, false),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.AirPressureLow && !output.holdCycle && !output.ready,
      "an idle machine that loses its air alarms");
    output = fsm.update(input(false, false, true, false, false, true, false, true, true, false, true, true, true, true,
      false, false, false),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.AirPressureLow && !output.viseCoilA,
      "a fault reset without air keeps the alarm and refuses requests");
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, true, true,
      true),
      0.01);
    output = fsm.update(input(false, false, false, false, false, true, false, true, true, false, true, true, true,
      true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.None && output.ready, "restored air and a fault reset clear the alarm");

    fsm = new RobotInterface();
    output = fsm.update(input(false, false, false, false, true), 0.01);
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, false, false,
      true, false, false, false),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.AirPressureLow && output.holdCycle && output.inCycle,
      "losing air during a cut holds the cycle and alarms");
    output = fsm.update(input(false, false, false, false, false, true, false, true, true, false, true, false, false,
      true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.AirPressureLow,
      "the alarm stays until the held program has stopped at its load position");
    output = fsm.update(input(false, false, false, false, false, false, false, true, true, false, true, true, true,
      true, true),
      0.01);
    output = fsm.update(input(false, false, false, false, false, true, false, true, true, false, true, true, true,
      true, true),
      0.01);
    check(output.alarm == RobotInterfaceAlarm.None && output.cycleComplete && output.ready,
      "after air returns and the operator resumes the cut, its completion survives the fault reset");
  }
}
