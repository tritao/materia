import std.collections.ReadonlyArray;
import std.process.Command;

/** Independent seven-phase estimate checked against native Ruckig samples.
 * Straight moves use a scalar path whose largest axis displacement is length.
 */
class SheetRouterAtcTiming {
  /** Jerk limit of every tool-change move, for the estimate and the native planner alike. */
  static inline final JERK_MM_PER_S3 = 20000.0;

  public final start:Array<Float>;
  public final target:Array<Float>;
  public final durationS:Float;
  public final estimatedS:Float;
  public final pathLengthMm:Float;
  public final pathSpeedMmPerS:Float;
  final rows:Array<Array<Float>> = [];

  public static function estimate(distanceMm:Float, speedMmPerS:Float):Float {
    if (distanceMm <= 1e-9) return 0;
    final acceleration = 3000.0;
    final jerk = JERK_MM_PER_S3;
    var tj = acceleration / jerk;
    var ta = 0.0;
    if (speedMmPerS < acceleration * tj) tj = Math.sqrt(speedMmPerS / jerk);
    else ta = speedMmPerS / acceleration - tj;
    final accelerationTime = 2 * tj + ta;
    final critical = speedMmPerS * accelerationTime;
    if (distanceMm >= critical) return 2 * accelerationTime + (distanceMm - critical) / speedMmPerS;
    tj = acceleration / jerk;
    if (distanceMm < 2 * jerk * tj * tj * tj) {
      tj = Math.pow(distanceMm / (2 * jerk), 1.0 / 3);
      ta = 0;
    } else {
      ta = (Math.sqrt(tj * tj + 4 * distanceMm / acceleration) - 3 * tj) / 2;
    }
    return 4 * tj + 2 * ta;
  }
  public function new(start:Array<Float>,
      target:Array<Float>,
      feedMmPerS:Float,
      sampler:String,
      initialSpeedMmPerS:Float = 0) {
    this.start = start.copy();
    this.target = target.copy();
    var length = 0.0;
    for (i in 0...3) length = Math.max(length, Math.abs(target[i] - start[i]));
    pathLengthMm = length;
    var speed = feedMmPerS;
    for (i in 0...3) {
      if (Math.abs(target[i] - start[i]) > 1e-9) {
        speed = Math.min(speed,
          (i == 2 ? 10000 / 60 : 40000 / 60) * length / Math.abs(target[i] - start[i]));
      }
    }
    pathSpeedMmPerS = speed;
    if (initialSpeedMmPerS == 0) {
      estimatedS = estimate(length, speed);
    }
    else {
      final stoppingDistance = initialSpeedMmPerS * Math.sqrt(initialSpeedMmPerS / JERK_MM_PER_S3);
      if (Math.abs(length - stoppingDistance)
        > 1e-7) {
        throw "Only the minimum-distance probe stop accepts nonzero initial speed";
      }
      estimatedS = 2 * Math.sqrt(initialSpeedMmPerS / JERK_MM_PER_S3);
    }
    if (length < 1e-9) {
      durationS = 0;
    } else {
      // The retained sampler has its own native-library RUNPATH. The host's
      // HashLink provider path must not override it with another ABI.
      final result = Command("/usr/bin/env").args([
        "-u",
        "LD_LIBRARY_PATH",
        sampler,
        "ruckig",
        '${length / 1000}',
        '${speed / 1000}',
        '${initialSpeedMmPerS / 1000}',
        "0",
        '${JERK_MM_PER_S3 / 1000}',
        "0.005"
      ]).output().unwrap();
      if (!result.succeeded()) throw 'Native ATC planner failed: ${result.stderrText()}';
      final output = result.stdoutText();
      var duration = Math.NaN;
      for (line in output.split("\n")) {
        line = line.trim();
        if (line.startsWith("# duration ")) {
          duration = Float.parse(line.removePrefix("# duration ").trim()).unwrapOr(Float.NaN);
        }
        else {
          final values = [for (value in line.split(",")) Float.parse(value.trim()).unwrapOr(Float.NaN)];
          if (values.length < 5 || !Math.isFinite(values[0])) continue;
          if (Math.abs(values[2]) > speed / 1000 + 1e-6 || Math.abs(values[3]) > 3.00001
            || Math.abs(values[4]) > JERK_MM_PER_S3 / 1000 + 1e-5) {
            throw "ATC native planner exceeds configured limits";
          }
          rows.push(values);
        }
      }
      if (!Math.isFinite(duration) || rows.length < 2
        || Math.abs(duration - estimatedS) > 1e-6) {
        throw 'ATC estimate/native timing mismatch: $estimatedS / $duration';
      }
      durationS = duration;
    }
  }
  public function at(timeS:Float):ReadonlyArray<Float> {
    if (durationS == 0 || timeS >= durationS) return target;
    if (timeS <= 0) return start;
    var low = 0;
    var high = rows.length - 1;
    while (high - low > 1) {
      final mid = ((low + high) / 2).toInt();
      if (rows[mid][0] <= timeS) low = mid;
      else high = mid;
    }
    final a = rows[low];
    final b = rows[high];
    final fraction = (timeS - a[0]) / (b[0] - a[0]);
    final position = (a[1] + fraction * (b[1] - a[1])) * 1000 / pathLengthMm;
    return [for (i in 0...3) start[i] + position * (target[i] - start[i])];
  }
}
