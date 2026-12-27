package cnckit.controller;

/** One complete output image after a RobotInterface update. */
class RobotInterfaceOutputs {

  public function new(public final ready:Bool,
      public final doorOpen:Bool,
      public final doorClosed:Bool,
      public final clamped:Bool,
      public final unclamped:Bool,
      public final partPresent:Bool,
      public final inCycle:Bool,
      public final cycleComplete:Bool,
      public final alarm:RobotInterfaceAlarm,
      public final doorCoilA:Bool,
      public final doorCoilB:Bool,
      public final viseCoilA:Bool,
      public final viseCoilB:Bool,
      public final startCycle:Bool,
      public final holdCycle:Bool) {}
}
