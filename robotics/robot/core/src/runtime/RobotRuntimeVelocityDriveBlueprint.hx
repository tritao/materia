package materia.robot.runtime;

/** Compiled analog process binding for one continuously rotating joint. */
class RobotRuntimeVelocityDriveBlueprint {

  public function new(public final joint:Int,
      public final speedChannel:String,
      public final directionChannel:String,
      public final radiansPerSpeedUnit:Float,
      public final maxEffort:Float,
      public final maxRate:Float) {}
}
