package materia.robot.runtime;
import RobotKitRuntime;
/** Factories for core runtime endpoints. Transport adapters provide their own factories. */
class RuntimeEndpoints {
  public static function inMemory(blueprint:RobotRuntimeBlueprint):RuntimeEndpoint {
    if (blueprint == null) throw "Endpoint requires a compiled blueprint";
    final result = RobotKitRuntime.rk_robot_runtime_create(blueprint.nativeValue());
    RobotRuntime.check(result.status, "inMemoryEndpoint.create");
    return NativeRuntimeEndpoint(result.out_runtime, materia.robot.time.SourceClock("robotkit.monotonic"));
  }
}
