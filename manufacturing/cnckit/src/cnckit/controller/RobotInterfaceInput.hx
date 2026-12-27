package cnckit.controller;

/** One sampled PLC input image. Times are seconds from the controller cycle. */
class RobotInterfaceInput {
  /** The machine's air pressure switch: the supply holds enough pressure for the vise and door. */
  public final airPressureOk:Bool;

  public function new(public final requestDoorOpen:Bool,
      public final requestDoorClose:Bool,
      public final requestClamp:Bool,
      public final requestUnclamp:Bool,
      public final cycleStart:Bool,
      public final clear:Bool,
      public final faultReset:Bool,
      public final doorOpen:Bool,
      public final doorClosed:Bool,
      public final clamped:Bool,
      public final unclamped:Bool,
      public final partPresent:Bool,
      public final spindleStopped:Bool,
      public final axesAtLoad:Bool,
      public final cycleComplete:Bool,
      public final toolChangeRequired:Bool,
      airPressureOk:Bool = true) {
    this.airPressureOk = airPressureOk;
  }
}
