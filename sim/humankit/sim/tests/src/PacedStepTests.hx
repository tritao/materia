/**
 * The worker is fed on the simulation clock, one call per tick, so the owner's
 * frame pattern cannot change what a carried part does. A UI frame that stalls
 * for many ticks must leave the part on exactly the same path as smooth frames.
 */
class PacedStepTests {
  static inline final TICK_NS = 10000000;

  static function trace(framePattern:Array<Int>):Array<Array<Float>> {
    final scenario = RackScenario.build();
    final poses:Array<Array<Float>> = [];
    var frame = 0;
    while (poses.length < 900 && !scenario.worker.currentJobDone()) {
      final elapsed = std.Int64.ofInt(framePattern[frame++ % framePattern.length] * TICK_NS);
      final due = scenario.session.dueTicks(elapsed, 1000);
      for (_ in 0...due) poses.push(scenario.tick());
    }
    if (!scenario.worker.currentJobDone()) throw "Paced job did not finish: " + scenario.worker.currentJobFailure();
    if (scenario.worker.currentJobFailure() != null) throw "Paced job failed: " + scenario.worker.currentJobFailure();
    return poses;
  }

  public static function run():Void {
    final smooth = trace([1]);
    // Frames of 1 to 12 ticks, well past the old three-tick lead.
    final stalled = trace([1, 1, 12, 2, 1, 7, 1, 4]);
    final count = smooth.length < stalled.length ? smooth.length : stalled.length;
    if (Math.abs(smooth.length - stalled.length)
      > 12) {
      throw 'Frame pattern changed the job length: ${smooth.length} vs ${stalled.length} ticks';
    }
    var worst = 0.0;
    for (tick in 0...count) {
      for (axis in 0...3) {
        worst = Math.max(worst,
          Math.abs(smooth[tick][axis] - stalled[tick][axis]));
      }
    }
    if (worst > 1e-9) throw 'A stalled frame moved the carried part off its path by $worst m';
    println('paced stepping: ${smooth.length} ticks, stalled frames left the part path identical');
  }
}
