/** Runs the binding probe, which returns 42 when it passes and otherwise the number of the check that failed. */
class SimBindingTests {
  static function main():Void {
    final result = @:privateAccess SimBindingRuntime.main();
    if (result != 42) throw 'Check $result failed';
    println("SimKit core bindings passed");
  }
}
