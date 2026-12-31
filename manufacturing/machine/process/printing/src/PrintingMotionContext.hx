package materia.machine.process.printing;

import materia.assembly.AssemblyDefinition;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.toolpath.motion.ToolpathChannels;

/** Assembly placement and execution context; initial positions are in authored assembly units. */
typedef PrintingMotionContext = {
  var definition:AssemblyDefinition;
  var initialPositions:Array<Float>;
  var metresPerUnit:Float;
  var model:RobotModel;
  var runtime:RobotRuntimeBlueprint;
  var fixedTimestepSeconds:Float;
  var channels:ToolpathChannels;
  var steady:SteadyLoads;
}
