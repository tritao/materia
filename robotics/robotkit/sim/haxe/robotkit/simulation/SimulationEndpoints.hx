package robotkit.simulation;
import RobotKitRuntime;
import robotkit.runtime.NativeRuntimeEndpoint;
import robotkit.runtime.RobotContact;
import robotkit.runtime.RuntimeEndpoint;
/** Factories for simulation-owned cyclic and virtual scheduled endpoints.
    The shared Simulation constructs and drives their native owners. */
class SimulationEndpoints {
  public static function beginEpoch(endpoint:RuntimeEndpoint):Void {
    var native = endpoint as? NativeRuntimeEndpoint
      ?? throw new Exception("SimulationEndpoints.beginEpoch requires NativeRuntimeEndpoint");
    native.beginSourceEpoch();
  }
  public static function simulation(owner:Ownedrk_robot_runtime,
      contacts:Void->Array<RobotContact>):RuntimeEndpoint return new NativeRuntimeEndpoint(owner,
    new robotkit.time.SourceClock("robotkit.simulation"),
    contacts);
  public static function virtualDevice(owner:Ownedrk_robot_runtime,
      contacts:Void->Array<RobotContact>):RuntimeEndpoint return new NativeRuntimeEndpoint(owner,
    new robotkit.time.SourceClock("robotkit.device"),
    contacts);
}
