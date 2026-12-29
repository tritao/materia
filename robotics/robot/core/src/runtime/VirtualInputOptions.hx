package materia.robot.runtime;

/** A physical virtual switch bound to an actuator's actual step counter. */
class VirtualInputOptions {
  public function new(public final switchId:String, public final actuator:Int, public final thresholdSteps:Int64,
      public final activeAbove:Bool, public final activeHigh:Bool) {
    if (switchId == null || switchId == "" || switchId.byteLength() > 63
      || actuator < 0 || actuator >= 64) {
      throw "Virtual switch requires an ID and actuator channel";
    }
  }
}
