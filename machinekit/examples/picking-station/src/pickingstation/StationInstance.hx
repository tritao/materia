package pickingstation;

import machinekit.component.MachineComponent;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** One named component occurrence in a virtual picking station. */
typedef StationInstance = {
  var id:String;
  var label:String;
  var component:MachineComponent;
  var pose:AssemblyFrame;
}
