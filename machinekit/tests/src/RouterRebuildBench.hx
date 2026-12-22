/** Stable geometry rebuild benchmark; run the same entry before and after the pose-context change. */
class RouterRebuildBench {
  public static function main():Void {
    for (belts in [false, true]) {
      var router = new CncRouter(belts);
      var warm = router.describe();
      var started = std.time.Clock.unixTime();
      for (_ in 0...3) {
        var result = router.describe();
      }
      println((belts ? "belt" : "screw") + " router: " + (std.time.Clock.unixTime() - started) / 3 + " s/rebuild");
    }
  }
}
