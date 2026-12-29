package materia.robot.runtime;

/** Immutable resolved configuration used to construct a user-facing Forks view. */
class RobotRuntimeForkConfiguration {

  public function new(public final lift:RobotRuntimeForkAxisConfiguration,
      public final tilt:Null<RobotRuntimeForkAxisConfiguration>,
      public final spread:Null<RobotRuntimeForkAxisConfiguration>,
      public final maxMassKg:Float,
      public final maxLoadMomentKgMeters:Float,
      public final maxLiftHeightMeters:Float) {}
}
