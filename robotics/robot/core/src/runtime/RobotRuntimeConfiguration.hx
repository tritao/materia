package materia.robot.runtime;

/** User-layer semantic configuration compiled alongside native runtime data. */
class RobotRuntimeConfiguration {

  public function new(public final mobileBase:Null<RobotRuntimeMobileConfiguration>,
      public final forks:Null<RobotRuntimeForkConfiguration>) {}
}
