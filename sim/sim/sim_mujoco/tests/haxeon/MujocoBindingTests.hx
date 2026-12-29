import std.test.Shards;

/** Runs the binding probes, which return 42 when they pass and otherwise the number of the check that failed. */
class MujocoBindingTests {
  static function main():Void {
    Shards.run([
      {name: "MujocoBindingRuntime", run: () -> passed(@: privateAccess MujocoBindingRuntime.main())},
      {name: "SimulationFidelityRuntime", run: () -> passed(@: privateAccess SimulationFidelityRuntime.main())}
    ]);
  }

  static function passed(result:Int):Void {
    if (result != 42) throw 'Check $result failed';
  }
}
