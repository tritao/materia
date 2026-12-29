package materia.machine.contracts;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.MachineComponent;

/** Axis direction, initial coordinate, and optional limits for a mated joint. */
typedef AxisMateSpec = {
  axis:AssemblyVector,
  ?value:Float,
  ?limits:AssemblyJointLimits
}

/** Minimal assembly builder contract for placing modular drives (implemented by `AxisBuilder`). */
interface AxisDriveBuilder {
  function attach(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void;
  function hang(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void;
  function addMateOnAxis(id:String, kind:AssemblyJointType, parent:String, parentConnector:String, child:String,
      childConnector:String, mate:AxisMateSpec):Void;
}
