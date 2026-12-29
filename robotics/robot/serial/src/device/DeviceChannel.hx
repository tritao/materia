package materia.robot.device;

/** One hardware channel, naming the model actuator it drives. */
class DeviceChannel {
  /** 1, or -1 when the driver is wired in reverse. */
  public final direction:Int;
  /** Largest tolerated disagreement after pulse counts are normalized to SI leader coordinates. */
  public final skewBound:Float;

  public function new(public final index:Int,
      public final actuator:String, direction:Int = 1, public final directionSetupTicks:Int = 0,
      skewBound:Float = 0.0) {
    this.direction = direction;
    this.skewBound = skewBound;
  }
}
