package materia.robot.simulation;

import materia.robot.core.RobotId;
import materia.robot.runtime.RuntimeRobotAdapter;

import materia.robot.runtime.RobotRuntime;

/** RobotWorld adapter over a runtime owned by an externally managed Simulation. */
class SimulatedRobot extends RuntimeRobotAdapter {
  public function new(id:RobotId, runtime:RobotRuntime, name:String, links:Array<String>, joints:Array<String>) {
    super(id, runtime, name, links, joints, {
      ownsRuntime: false,
      startRuntime: false,
      faultMessage: "simulated runtime fault"
    });
  }
}
