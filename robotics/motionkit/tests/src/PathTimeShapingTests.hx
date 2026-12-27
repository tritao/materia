import motionkit.path.PathTimeLaw;
import motionkit.path.PathTimeLaw.PathTimeStage;
import motionkit.testing.MotionKitTestSupport;
import motionkit.trajectory.InputShaper;
import std.Int64;

class PathTimeShapingTests extends MotionKitTestSupport {
  function exercise():Void {
    var zv = InputShaper.named("zv", 25, 0.01), zvd = InputShaper.named("zvd", 25, 0.01);
    for (scale in [0.85, 1.0, 1.15]) {
      for (damping in [0.005, 0.01, 0.03]) {
        var first = zv.impulses.residual(25 * scale, damping);
        near(zvd.impulses.residual(25 * scale, damping),
          first * first,
          "ZVD is the convolution of two ZV impulse sequences",
          1e-12);
      }
    }
    near(zvd.impulses.residual(25, 0.01), 0, "ZVD cancels its nominal mode", 1e-12);
    var stages:Array<PathTimeStage> = [], position = 0.0, velocity = 0.0, acceleration = 0.0;
    var jerks = [1.0, -1.0, 0.0, -1.0, 1.0], duration = 0.1;
    for (i in 0...jerks.length) {
      var jerk = jerks[i];
      stages.push(new PathTimeStage(Int64.ofInt(i * 100000000),
        Int64.ofInt(100000000),
        position,
        velocity,
        acceleration,
        jerk,
        0,
        0));
      position += duration * (velocity + duration * (acceleration / 2 + duration * jerk / 6));
      velocity += duration * (acceleration + duration * jerk / 2);
      acceleration += duration * jerk;
    }
    var source = new PathTimeLaw(stages), impulses = zvd.impulses;
    var delays = [for (delay in impulses.delays) Math.ffloor(delay * 1e9 + 0.5) / 1e9];
    var times = [for (i in 0...257)(0.5 + delays[delays.length - 1]) * i / 256];
    var expected = [for (time in times) {
      var value = 0.0;
      for (i in 0...delays.length) value += impulses.amplitudes[i] * source.timesToDistances([time - delays[i]])[0];
      value;
    }];
    var shaped = source.shaped(impulses, 128);
    throws(() -> source.shaped(impulses, 1), "path shaping retains an explicit stage budget");
    source.dispose();
    var actual = shaped.timesToDistances(times);
    for (i in 0...times.length) {
      near(actual[i],
        expected[i],
        "owned scalar shaping survives release of its source",
        1e-12);
    }
    shaped.dispose();
    throws(() -> shaped.shaped(impulses, 128), "released laws cannot be shaped");
    var moving = new PathTimeLaw([new PathTimeStage(Int64.ofInt(0), Int64.ofInt(1000000000), 0, 1, 0, 0, 0, 0)]);
    throws(() -> moving.shaped(impulses, 128), "artificial moving window edges cannot become shaping stops");
    moving.dispose();
  }
  function streaming():Void {
    var geometry = new motionkit.planner.JointPathSamples([0.0, 30.0], [[0.0], [30.0]], [[1.0], [1.0]], [[0.0], [0.0]]);
    var limits = new motionkit.planner.PathTimingLimits([2.0],
      [1.0],
      [],
      0.0,
      0.0,
      false,
      [5.0],
      ["analytic scalar-shaping fixture"]);
    var impulses = InputShaper.named("zvd", 25, 0.01).impulses;
    var raw = new motionkit.planner.AffinePathTiming(1e-8).time(geometry, limits);
    var shaped = new motionkit.planner.AffinePathTiming(1e-8, null, impulses).time(geometry, limits);
    var delays = [for (delay in impulses.delays) Math.ffloor(delay * 1e9 + 0.5) / 1e9];
    near(shaped.trajectory.durationSeconds(),
      raw.trajectory.durationSeconds() + delays[2],
      "streamed scalar shaping charges one final tail",
      2e-9);
    for (i in 0...257) {
      // Trajectory evaluation rounds requests to executable nanoseconds. Use
      // one clock sample before subtracting integer impulse delays; otherwise
      // independent half-tick rounding is not the same convolution oracle.
      var tick = motionkit.trajectory.Trajectory.nanoseconds(shaped.trajectory.durationSeconds() * i / 256);
      var time = Int64.toFloat(tick) / 1e9, expected = 0.0;
      for (k in 0...delays.length) {
        var sourceTime = Int64.toFloat(Int64.sub(tick, motionkit.trajectory.Trajectory.nanoseconds(delays[k]))) / 1e9;
        var position = sourceTime <= 0 ? 0.0
          : sourceTime >= raw.trajectory.durationSeconds() ? 30.0 : raw.trajectory.evaluate(sourceTime).positions[0];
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
    var tests = new PathTimeShapingTests();
    tests.exercise();
    tests.streaming();
  }
}
