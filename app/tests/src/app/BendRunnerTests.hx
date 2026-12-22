package app;

/** Robot-side handshake with a wire fixture and the real assembled arm's execution-plan runtime. */
class BendRunnerTests {
  public static function main():Void run();

  public static function run():Void {
    RegripLifecycleChecks.run();
    BendFollowRuntimeChecks.run(true);
  }
}
