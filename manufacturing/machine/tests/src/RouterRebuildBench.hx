import materia.machine.testing.CncRouterFixture;

/** Stable geometry rebuild benchmark; run the same entry before and after the pose-context change. */
class RouterRebuildBench {
  public static function main():Void {
    for (belts in [false, true]) {
      final router = CncRouterFixture(belts);
      router.describe();
      final started = std.time.Clock.unixTime();
      for (_ in 0...3) {
        router.describe();
      }
      println((belts ? "belt" : "screw") + " router: " + (std.time.Clock.unixTime() - started) / 3 + " s/rebuild");
    }
  }
}
