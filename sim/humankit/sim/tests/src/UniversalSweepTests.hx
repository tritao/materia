import RackScenario.RackLayout;

/**
 * The rack-to-table job with the Universal Animation Library character, whose rig has proper leg chains
 * and longer arms for its height than the bundled worker. It runs through the same gates as the bundled
 * worker's layouts, for either hand, to show the planner does not depend on one rig's proportions. The
 * surfaces run down to half a metre, which the bundled worker cannot reach: this one crouches for them, and
 * must not for a shelf.
 */
class UniversalSweepTests {
  /** The library character; HUMANKIT_CHARACTER names another rig of the same skeleton (relative to the assets folder) to run the same layouts on. */
  static var library:String = "quaternius-ual/ual-work.glb";

  /**
   * Runs the layouts on `character` (default: HUMANKIT_CHARACTER, else the library's). The library character must do every layout.
   * Another character with shorter arms may refuse a low shelf, saying the part is beyond its hold: that is listed, not failed.
   */
  public static function run(?named:String):Void {
    final envCharacter = std.process.Environment.variable("HUMANKIT_CHARACTER");
    final character = named ?? (if (envCharacter != null) envCharacter else library);
    final mayRefuse = character != library;
    final refused:Array<String> = [];
    final began = std.time.Clock.unixTime();
    final failures:Array<String> = [];
    final report:Array<String> = [];
    var runs = 0;
    var tilt = 0.0;
    var footJerk = 0.0;
    var skate = 0.0;
    var margin = Math.POSITIVE_INFINITY;
    var pelvisJerk = 0.0;
    var wristJerk = 0.0;
    var floor = 0.0;
    for (hand in ["right", "left", "both"]) {
      for (half in [0.2, 0.4]) {
        for (surface in [
          0.3,
          0.4,
          0.5,
          0.6,
          0.7,
          0.85,
          1.0,
          1.06,
          1.16
        ]) {
          for (yaw in [
            0.0,
            0.7
          ]) {
            // Two hands carry a long part: at table height and above, on 0.4 m tops.
            if (hand == "both" && (half > 0.3 || surface < 1.0 || yaw > 0.3)) continue;
            final label = 'universal hand=$hand surface=$surface half=$half yaw=$yaw';
            final layout:RackLayout = {
              hand: hand,
              surface: surface,
              yaw: yaw,
              surfaceHalf: half,
              character: character,
              partSize: hand == "both" ? [0.18, 0.08, 0.04] : null
            };
            final scenario = RackScenario.build(true, layout);
            final worker = scenario.worker;
            final gate = JobGate(worker, scenario.session, scenario.limbs(), [scenario.rack, scenario.table]);
            gate.slideLimit = 0.09;
            // Shorter arms lean and hinge to their limits on a low shelf, which puts the mass further past the feet (-0.13 m against the library's -0.08).
            if (mayRefuse) gate.supportLimit = -0.14;
            var ticks = 0;
            var deepest = 0.0;
            var kneeled = 0.0;
            var hinged = 0.0;
            while (!worker.currentJobDone() && ticks++ < 1500) {
              scenario.tick();
              gate.sample();
              deepest = Math.max(deepest, worker.body.crouchAmount());
              kneeled = Math.max(kneeled, worker.body.kneelAmount());
              hinged = Math.max(hinged, worker.body.character.spineHinge());
            }
            if (!worker.currentJobDone()) {
              failures.push('$label: the job did not finish');
              continue;
            }
            final failure = worker.currentJobFailure();
            if (failure != null && mayRefuse && failure.contains("beyond the")) {
              refused.push('$label: ${failure}');
              continue;
            }
            if (failure != null) {
              failures.push('$label: the job failed: $failure');
              continue;
            }
            var rest = scenario.tick();
            for (_ in 1...150) rest = scenario.tick();
            final miss = Math.sqrt(Math.pow(rest[0] - scenario.placePoint[0],
              2) + Math.pow(rest[1] - scenario.placePoint[1], 2));
            if (miss > 0.05 || Math.abs(rest[2] - scenario.placePoint[2]) > 0.03)
              failures.push('$label: the part came to rest ${miss.roundTo(3)} m off the place point, at height ${rest[2]}');
            gate.check(label, failures);
            if (surface <= 0.6 && Math.max(deepest, kneeled)
              < 0.4) {
              failures.push('$label: the worker only crouched ${deepest.roundTo(2)} for a low surface');
            }
            if (surface >= 1.0 && deepest > 0.35)
              failures.push('$label: the worker crouched ${deepest.roundTo(2)} for a surface at standing height');
            skate = Math.max(skate, gate.naturalness.maxSlide);
            margin = Math.min(margin, gate.naturalness.minSupportMargin);
            pelvisJerk = Math.max(pelvisJerk, gate.naturalness.maxPelvisJerk);
            wristJerk = Math.max(wristJerk, gate.naturalness.maxWristJerk);
            floor = Math.max(floor, gate.naturalness.floorPenetration);
            footJerk = Math.max(footJerk, gate.naturalness.maxFootJerk);
            tilt = Math.max(tilt, gate.naturalness.maxFootTilt);
            if (gate.naturalness.maxSlide > 0.055) println('SLIDE $label: ${gate.slideReport()}');
            final worst = gate.worst();
            report.push('$label clearance ${gate.clearance.roundTo(2)} lean ${gate.lean.roundTo(2)} crouch ${deepest.roundTo(2)} kneel ${kneeled.roundTo(2)} hinge ${hinged.roundTo(2)} turn ${worst.turn.roundTo(2)} speed ${worst.speed.roundTo(2)}');
            runs++;
          }
        }
      }
    }
    println(report.join("\n"));
    if (failures.length > 0) throw "Universal sweep failures:\n" + failures.join("\n");
    println('universal sweep took ${(std.time.Clock.unixTime() - began).roundTo(1)} s for $runs jobs');
    println('universal sweep naturalness (worst of $runs): slide ${skate.roundTo(2)} m, support margin ${margin.roundTo(2)} m, floor ${floor.roundTo(2)} m, jerk pelvis ${Math.round(pelvisJerk)} wrist ${Math.round(wristJerk)} foot ${Math.round(footJerk)} m/s3, foot tilt ${Math.round(tilt)} deg');
    for (line in refused) println('REFUSED $line');
    println('universal sweep ($character): $runs layouts within the gates' + (refused.length
      > 0 ? ', ${refused.length} out of reach' : ""));
  }
}
