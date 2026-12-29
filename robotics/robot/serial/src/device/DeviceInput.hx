package materia.robot.device;

/** Deployment wiring for a physical switch; thresholds remain machine-model data. */
class DeviceInput {

  public function new(public final index:Int, public final switchId:String, public final actuator:String,
      public final activeHigh:Bool, public final pin:String = "") {}
}
