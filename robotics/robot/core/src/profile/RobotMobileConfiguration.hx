package materia.robot.profile;

/** Mobile-base roles, command limits, and optional rectangular footprint. */
class RobotMobileConfiguration {
  public final footprintLength:Null<Float>;
  public final footprintWidth:Null<Float>;

  public function new(public final drive:RobotDriveConfiguration,
      public final maxLinearSpeed:Float,
      public final maxAngularSpeed:Float,
      public final maxLinearAcceleration:Float = 1.0e300,
      public final maxAngularAcceleration:Float = 1.0e300,
      ?footprintLength:Float,
      ?footprintWidth:Float) {
    this.footprintLength = footprintLength;
    this.footprintWidth = footprintWidth;
  }
}
