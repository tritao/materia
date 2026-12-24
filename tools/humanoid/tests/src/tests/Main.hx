package tests;

/** Humanoid policy runtime tests: `haxeon run --project tools/humanoid/haxeon.tests.toml`. */
class Main {
  public static function main():Void {
    OnnxPolicyTests.run();
    PolicyRuntimeTests.run();
    PolicyHxonTests.run();
    WalkTests.run();
    println("humanoid tests passed");
  }
}
