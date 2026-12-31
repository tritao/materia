package materia.machine.sim.runtime;

import materia.robot.model.RobotModel;
import materia.robot.profile.RobotProfile;

/** Pre-resolved robot configuration passed into a simulation rebuild. */
typedef PreparedRobotModel = {
  var id:String;
  var model:RobotModel;
  var profile:RobotProfile;
  var position:Array<Float>;
  var rotation:Array<Float>;
}

/** The robots configured beside the project's own assembly, and the document revision they were read at. */
interface SimulationRobotSource {
  public function robotModels():Array<PreparedRobotModel>;
  public function documentRevision():Int;
}
