package tests;

/** Humanoid policy runtime tests: `haxeon run --project tools/humanoid/tests/haxeon.toml`. */
class Main {
  public static function main():Void {
    OnnxPolicyTests.run();
    PolicyRuntimeTests.run();
    PolicyHxdTests.run();
    WalkTests.run();
    println("humanoid tests passed");
  }
}
