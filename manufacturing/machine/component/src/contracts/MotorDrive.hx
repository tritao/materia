package materia.machine.contracts;

import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.machine.contracts.ElectricalRatings.ServoElectricalRating;

/** A motor part that can drive an assembly joint. */
interface MotorDrive {
  /** Winding data for a servo; steppers use their own pull-out/current model. */
  function electricalRating():Null<ServoElectricalRating>;
  function actuator(id:String, joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator;
}
