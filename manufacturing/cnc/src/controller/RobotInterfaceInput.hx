package materia.cnc.controller;

typedef RobotInterfaceInputSpec = {
  requestDoorOpen:Bool,
  requestDoorClose:Bool,
  requestClamp:Bool,
  requestUnclamp:Bool,
  cycleStart:Bool,
  clear:Bool,
  faultReset:Bool,
  doorOpen:Bool,
  doorClosed:Bool,
  clamped:Bool,
  unclamped:Bool,
  partPresent:Bool,
  spindleStopped:Bool,
  axesAtLoad:Bool,
  cycleComplete:Bool,
  toolChangeRequired:Bool,
  ?airPressureOk:Bool
}

/** One sampled PLC input image. Times are seconds from the controller cycle. */
class RobotInterfaceInput {
  public final requestDoorOpen:Bool;
  public final requestDoorClose:Bool;
  public final requestClamp:Bool;
  public final requestUnclamp:Bool;
  public final cycleStart:Bool;
  public final clear:Bool;
  public final faultReset:Bool;
  public final doorOpen:Bool;
  public final doorClosed:Bool;
  public final clamped:Bool;
  public final unclamped:Bool;
  public final partPresent:Bool;
  public final spindleStopped:Bool;
  public final axesAtLoad:Bool;
  public final cycleComplete:Bool;
  public final toolChangeRequired:Bool;
  /** The machine's air pressure switch: the supply holds enough pressure for the vise and door. */
  public final airPressureOk:Bool;

  public function new(spec:RobotInterfaceInputSpec) {
    requestDoorOpen = spec.requestDoorOpen;
    requestDoorClose = spec.requestDoorClose;
    requestClamp = spec.requestClamp;
    requestUnclamp = spec.requestUnclamp;
    cycleStart = spec.cycleStart;
    clear = spec.clear;
    faultReset = spec.faultReset;
    doorOpen = spec.doorOpen;
    doorClosed = spec.doorClosed;
    clamped = spec.clamped;
    unclamped = spec.unclamped;
    partPresent = spec.partPresent;
    spindleStopped = spec.spindleStopped;
    axesAtLoad = spec.axesAtLoad;
    cycleComplete = spec.cycleComplete;
    toolChangeRequired = spec.toolChangeRequired;
    airPressureOk = spec.airPressureOk ?? true;
  }
}
