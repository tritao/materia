package materia.robot.runtime;

/** Controller-owned digital release handshake. Physical effort and delays belong to the device. */
class RobotRuntimeBrakeBlueprint {

  public function new(public final joint:Int,
      public final releaseChannel:String,
      public final releasedSensor:String,
      public final releaseTimeoutNs:Int64,
      public final feedbackMaxAgeNs:Int64) {}
}
