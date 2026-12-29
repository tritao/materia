import materia.motion.path.PathTimeLaw;
import materia.motion.path.PathTimeLaw.PathTimeStage;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.InputShaper;
import std.Int64;

class PathTimeShapingTests extends MotionKitTestSupport {
  function exercise():Void {
    final zv = InputShaper.named("zv", 25, 0.01);
    final zvd = InputShaper.named("zvd", 25, 0.01);
    for (scale in [0.85, 1.0, 1.15]) {
      for (damping in [0.005, 0.01, 0.03]) {
        final first = zv.impulses.residual(25 * scale, damping);
        near(zvd.impulses.residual(25 * scale, damping),
          first * first,
          "ZVD is the convolution of two ZV impulse sequences",
          1e-12);
      }
    }
    near(zvd.impulses.residual(25, 0.01), 0, "ZVD cancels its nominal mode", 1e-12);
    final stages:Array<PathTimeStage> = [];
    var position = 0.0;
    var velocity = 0.0;
    var acceleration = 0.0;
    final jerks = [1.0, -1.0, 0.0, -1.0, 1.0];
    final duration = 0.1;
    for (i in 0...jerks.length) {
      final jerk = jerks[i];
      stages.push(PathTimeStage(Int64.ofInt(i * 100000000),
        Int64.ofInt(100000000),
        position,
        {
          speed: velocity,
          acceleration: acceleration,
          jerk: jerk
        }));
      position += duration * (velocity + duration * (acceleration / 2 + duration * jerk / 6));
      velocity += duration * (acceleration + duration * jerk / 2);
      acceleration += duration * jerk;
    }
    final source = PathTimeLaw(stages);
    final impulses = zvd.impulses;
    final delays = [for (delay in impulses.delays) Math.ffloor(delay * 1e9 + 0.5) / 1e9];
    final times = [for (i in 0...257)(0.5 + delays[delays.length - 1]) * i / 256];
    final expected = [for (time in times) {
      var value = 0.0;
      for (i in 0...delays.length) value += impulses.amplitudes[i] * source.timesToDistances([time - delays[i]])[0];
      value;
    }];
    final shaped = source.shaped(impulses, 128);
    throws(() -> source.shaped(impulses, 1), "path shaping retains an explicit stage budget");
    source.dispose();
    final actual = shaped.timesToDistances(times);
    for (i in 0...times.length) {
      near(actual[i],
        expected[i],
        "owned scalar shaping survives release of its source",
        1e-12);
    }
    shaped.dispose();
    throws(() -> shaped.shaped(impulses, 128), "released laws cannot be shaped");
    final moving = PathTimeLaw([PathTimeStage(Int64.ofInt(0), Int64.ofInt(1000000000), 0,
      {speed: 1, acceleration: 0, jerk: 0})]);
    throws(() -> moving.shaped(impulses, 128), "artificial moving window edges cannot become shaping stops");
    moving.dispose();
  }
  function streaming():Void {
    final geometry = materia.motion.planner.JointPathSamples([0.0, 30.0], [[0.0], [30.0]], [[1.0], [1.0]], [
      [0.0],
      [0.0]
    ]);
    final limits = materia.motion.planner.PathTimingLimits([2.0],
      [1.0],
      [],
      {maxJerk: [5.0], jerkProvenance: ["analytic scalar-shaping fixture"]});
    final impulses = InputShaper.named("zvd", 25, 0.01).impulses;
    final raw = materia.motion.planner.AffinePathTiming(1e-8).time(geometry, limits);
    final shaped = materia.motion.planner.AffinePathTiming(1e-8, null, impulses).time(geometry, limits);
    final delays = [for (delay in impulses.delays) Math.ffloor(delay * 1e9 + 0.5) / 1e9];
    near(shaped.trajectory.durationSeconds(),
      raw.trajectory.durationSeconds() + delays[2],
      "streamed scalar shaping charges one final tail",
      2e-9);
    for (i in 0...257) {
      // Trajectory evaluation rounds requests to executable nanoseconds. Use
      // one clock sample before subtracting integer impulse delays; otherwise
      // independent half-tick rounding is not the same convolution oracle.
      final tick = materia.motion.trajectory.Trajectory.nanoseconds(shaped.trajectory.durationSeconds() * i / 256);
      final time = Int64.toFloat(tick) / 1e9;
      var expected = 0.0;
      for (k in 0...delays.length) {
        final sourceTime = Int64.toFloat(Int64.sub(tick,
          materia.motion.trajectory.Trajectory.nanoseconds(delays[k]))) / 1e9;
        final position = if (sourceTime <= 0) 0.0 else if (sourceTime >= raw.trajectory.durationSeconds()) 30.0
          else raw.trajectory.evaluate(sourceTime).positions[0];
        expected += impulses.amplitudes[k] * position;
      }
      near(shaped.trajectory.evaluate(time).positions[0],
        expected,
        "native streaming halo matches one scalar convolution",
        2e-10);
    }
    raw.releaseDistanceMap();
    raw.trajectory.dispose();
    shaped.releaseDistanceMap();
    shaped.trajectory.dispose();
  }
  public static function run():Void {
    final tests = PathTimeShapingTests();
    tests.exercise();
    tests.streaming();
  }
}
