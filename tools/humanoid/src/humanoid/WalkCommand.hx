package humanoid;

import humanoid.WalkRun.WalkScenario;

/**
 * `walk <robot.json> <policy.json> <seconds> <vx> <vy> <wz> [--push <at-s> <fx> <fy> <duration-s>]
 *  [--record <file.mcap>] [--warmup <s>] [--truth]`: runs a policy on a humanoid and prints where it goes.
 * Exits nonzero when the robot falls.
 */
class WalkCommand {
  public static function run(args:Array<String>):Void {
    if (args.length < 6) {
      println("usage: walk <robot.json> <policy.json> <seconds> <vx> <vy> <wz> [--push <at-s> <fx> <fy> <duration-s>] "
        + "[--record <file.mcap>] [--warmup <s>] [--truth]");
      std.process.Environment.exit(2);
    }
    final pushes:Array<humanoid.WalkRun.Push> = [];
    var record:Null<String> = null;
    var truthObservations = false;
    var warmup = 0.0;
    var i = 6;
    while (i < args.length) {
      switch args[i] {
        case "--push":
          pushes.push({
            at: Float.parse(args[i + 1].trim()).unwrapOr(Float.NaN),
            force: [
              Float.parse(args[i + 2].trim()).unwrapOr(Float.NaN),
              Float.parse(args[i + 3].trim()).unwrapOr(Float.NaN),
              0.0
            ],
            duration: Float.parse(args[i + 4].trim()).unwrapOr(Float.NaN)
          });
          i += 5;
        case "--record":
          record = args[i + 1];
          i += 2;
        case "--warmup":
          warmup = Float.parse(args[i + 1].trim()).unwrapOr(Float.NaN);
          i += 2;
        case "--truth":
          truthObservations = true;
          i++;
        case other:
          println('unknown option $other');
          std.process.Environment.exit(2);
      }
    }
    final scenario:WalkScenario = {
      model: args[0],
      spec: args[1],
      seconds: Float.parse(args[2].trim()).unwrapOr(Float.NaN),
      commands: [{
        from: 0.0,
        vx: Float.parse(args[3].trim()).unwrapOr(Float.NaN),
        vy: Float.parse(args[4].trim()).unwrapOr(Float.NaN),
        wz: Float.parse(args[5].trim()).unwrapOr(Float.NaN)
      }],
      pushes: pushes,
      record: record,
      truthObservations: truthObservations,
      report: 1.0,
      warmup: warmup
    };
    final result = WalkRun.run(scenario);
    final last = result.samples[result.samples.length - 1];
    println('ran ${last.t} s: ended at (${last.x}, ${last.y}, ${last.z}), yaw ${last.yaw}, worst tilt ${result.worstTilt} rad, '
      + 'worst gravity-estimate error ${result.worstEstimateError} rad (mean bias ${result.meanEstimateError}), ${result.clampedTargets} targets clamped into joint travel, fell: ${result.fell}');
    if (result.fell) {
      println('FAIL: fell at t=${result.fallTime}');
      std.process.Environment.exit(1);
    }
    println("PASS: stayed up");
  }
}
