package materia.robot.simulation;
import RobotKitRuntime;
import materia.robot.runtime.NativeRuntimeEndpoint;
import materia.robot.runtime.RobotContact;
import materia.robot.runtime.RuntimeEndpoint;
/** Factories for simulation-owned cyclic and virtual scheduled endpoints.
    The shared Simulation constructs and drives their native owners. */
class SimulationEndpoints {
  public static function beginEpoch(endpoint:RuntimeEndpoint):Void {
    final native = endpoint as? NativeRuntimeEndpoint
      ?? throw Exception("SimulationEndpoints.beginEpoch requires NativeRuntimeEndpoint");
    native.beginSourceEpoch();
  }
  public static function simulation(owner:Ownedrk_robot_runtime,
      contacts:() -> Array<RobotContact>):RuntimeEndpoint return NativeRuntimeEndpoint(owner,
    materia.robot.time.SourceClock("robotkit.simulation"),
    contacts);
  public static function virtualDevice(owner:Ownedrk_robot_runtime,
      contacts:() -> Array<RobotContact>):RuntimeEndpoint return NativeRuntimeEndpoint(owner,
    materia.robot.time.SourceClock("robotkit.device"),
    contacts);
}
