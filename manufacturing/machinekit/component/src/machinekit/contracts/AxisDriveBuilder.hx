package machinekit.contracts;

import machinekit.component.MachineComponent;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Minimal assembly builder contract for placing modular drives (implemented by `AxisBuilder`). */
interface AxisDriveBuilder {
  function attach(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void;
  function hang(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void;
  function addMateOnAxis(id:String, kind:AssemblyJointType, parent:String, parentConnector:String, child:String,
      childConnector:String, axis:AssemblyVector, value:Float = 0, ?limits:AssemblyJointLimits):Void;
}
