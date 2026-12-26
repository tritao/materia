package machinekit.contracts;

import machinekit.contracts.ElectricalRatings.ServoElectricalRating;
import materia.assembly.AssemblyDefinition.AssemblyActuator;

/** A motor part that can drive an assembly joint. */
interface MotorDrive {
  /** Winding data for a servo; steppers use their own pull-out/current model. */
  function electricalRating():Null<ServoElectricalRating>;
  function actuator(id:String, joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator;
}
