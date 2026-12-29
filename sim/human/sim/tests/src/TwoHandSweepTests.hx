/**
 * A wide part carried in both hands from a rack to a table, through the same gates as the one-handed job:
 * three surface heights and three turns of the layout. Each must finish, set the part down where it was
 * sent, keep both arms inside the motion-quality limits, and keep the belly off the rack and table.
 */
class TwoHandSweepTests {
  static var surfaces:Array<Float> = [1.0, 1.06, 1.16];
  static var yaws:Array<Float> = [0.0, 0.7, -1.1];

  public static function run():Void {
    final failures:Array<String> = [];
    final report:Array<String> = [];
    var runs = 0;
    for (surface in surfaces) {
      for (yaw in yaws) {
        final label = 'both hands surface=$surface yaw=$yaw';
        final scenario = RackScenario.build(true,
          {hand: "both", surface: surface, yaw: yaw, partSize: [0.18, 0.08, 0.04]});
        final worker = scenario.worker;
        final gate = JobGate(worker, scenario.session, scenario.limbs(), [scenario.rack, scenario.table]);
        var ticks = 0;
        while (!worker.currentJobDone() && ticks++ < 1500) {
          scenario.tick();
          gate.sample();
        }
        if (!worker.currentJobDone()) {
          failures.push('$label: the job did not finish');
          continue;
        }
        if (worker.currentJobFailure() != null) {
          failures.push('$label: the job failed: ${worker.currentJobFailure()}');
          continue;
        }
        var rest = scenario.tick();
        for (_ in 1...200) rest = scenario.tick();
        final miss = Math.sqrt(Math.pow(rest[0] - scenario.placePoint[0],
          2) + Math.pow(rest[1] - scenario.placePoint[1], 2));
        if (miss > 0.06 || Math.abs(rest[2] - scenario.placePoint[2]) > 0.03)
          failures.push('$label: the part came to rest ${miss.roundTo(3)} m off the place point, at height ${rest[2]}');
        // The planner reports whether it found a stance that clears the edge; for these layouts it must.
        final shortfall = worker.approachShortfall();
        if (shortfall > 0.05)
          failures.push('$label: the approach fell ${shortfall.roundTo(2)} m short of clearing the edge');
        gate.check(label, failures);
        final worst = gate.worst();
        report.push('$label clearance ${gate.clearance.roundTo(2)} lean ${gate.lean.roundTo(2)} turn ${worst.turn.roundTo(2)} speed ${worst.speed.roundTo(2)}');
        runs++;
      }
    }
    if (failures.length > 0) throw "Two-hand sweep failures:\n" + failures.join("\n") + "\n" + report.join("\n");
    println('two-hand sweep: $runs layouts within the gates');
  }
}
