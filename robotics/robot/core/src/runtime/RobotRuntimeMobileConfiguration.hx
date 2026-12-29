package materia.robot.runtime;

/** Immutable resolved configuration used to construct a user-facing MobileBase. */
class RobotRuntimeMobileConfiguration {

  public function new(public final drive:RobotRuntimeDriveConfiguration,
      public final maxLinearSpeed:Float,
      public final maxAngularSpeed:Float,
      public final maxLinearAcceleration:Float,
      public final maxAngularAcceleration:Float,
      public final footprintLength:Null<Float>,
      public final footprintWidth:Null<Float>) {}
}
