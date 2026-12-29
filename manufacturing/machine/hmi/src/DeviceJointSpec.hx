package materia.machine.hmi;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointType;

/**
 * A joint between two bodies of a device, about the device's own z axis through its origin: free (a wheel on its bearing) or
 * limited with detents (a rotary switch that clicks between its positions).
 */
class DeviceJointSpec {
  /** The id of the fixed body and of the one that turns. */
  public final parent:String;
  /** Travel limits and detents, in radians; null for a free joint. */
  public final limits:Null<AssemblyJointLimits>;

  public function new(public final id:String,
      public final kind:AssemblyJointType,
      parent:String,
      public final child:String,
      ?limits:AssemblyJointLimits,
      public final defaultValue:Float = 0.0) {
    this.parent = parent;
    this.limits = limits;
  }
}
