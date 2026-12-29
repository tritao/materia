package materia.cnc.controller;

typedef RobotInterfaceOutputsSpec = {
  ready:Bool,
  doorOpen:Bool,
  doorClosed:Bool,
  clamped:Bool,
  unclamped:Bool,
  partPresent:Bool,
  inCycle:Bool,
  cycleComplete:Bool,
  alarm:RobotInterfaceAlarm,
  doorCoilA:Bool,
  doorCoilB:Bool,
  viseCoilA:Bool,
  viseCoilB:Bool,
  startCycle:Bool,
  holdCycle:Bool
}

/** One complete output image after a RobotInterface update. */
class RobotInterfaceOutputs {
  public final ready:Bool;
  public final doorOpen:Bool;
  public final doorClosed:Bool;
  public final clamped:Bool;
  public final unclamped:Bool;
  public final partPresent:Bool;
  public final inCycle:Bool;
  public final cycleComplete:Bool;
  public final alarm:RobotInterfaceAlarm;
  public final doorCoilA:Bool;
  public final doorCoilB:Bool;
  public final viseCoilA:Bool;
  public final viseCoilB:Bool;
  public final startCycle:Bool;
  public final holdCycle:Bool;

  public function new(spec:RobotInterfaceOutputsSpec) {
    ready = spec.ready;
    doorOpen = spec.doorOpen;
    doorClosed = spec.doorClosed;
    clamped = spec.clamped;
    unclamped = spec.unclamped;
    partPresent = spec.partPresent;
    inCycle = spec.inCycle;
    cycleComplete = spec.cycleComplete;
    alarm = spec.alarm;
    doorCoilA = spec.doorCoilA;
    doorCoilB = spec.doorCoilB;
    viseCoilA = spec.viseCoilA;
    viseCoilB = spec.viseCoilB;
    startCycle = spec.startCycle;
    holdCycle = spec.holdCycle;
  }
}
