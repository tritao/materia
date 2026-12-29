package tests;

import CadKit;
import std.test.Shards;

/** M6 acceptance tests for machinekit/cadbridge: CadKit Face and BimKit wall -> WorkSurface, and BIM hierarchy -> FrameTree3. */
class CadBridgeTests {
  public static function main():Void {
    final everything = Shards.run([
      {name: "CadBridgeCore", run: runCore},
      {name: "CellCollisionTests", run: CellCollisionTests.main},
      {name: "BeltResonanceTests", run: BeltResonanceTests.run},
      {name: "BendRunnerTests", run: BendRunnerTests.run}
    ]);
    if (everything) println('CadBridge tests passed (${CadBridgeTestSupport.assertions} assertions)');
  }

  static function runCore():Void {
    EndEffectorBridgeTests.run();
    EndEffectorRuntimeBridgeTests.run();
    AssemblySimulationBridgeTests.run();
    WorkSurfaceBridgeTests.run();
  }
}
