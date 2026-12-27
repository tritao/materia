import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.ToppraPathTiming;
import motionkit.trajectory.Trajectory;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * One move of a two-axis gantry between the same two points, timed two ways: TOPP-RA along a fixed quarter-circle
 * path, and Ruckig as a free, jerk-limited move that picks its own (straight) route. Same axis limits for both.
 */
class PathsVsTrajectories {
  static inline final RADIUS = 0.2;
  static inline final PATH_SAMPLES = 121;
  static inline final SAMPLE_SECONDS = 0.005;
  static final MAX_VELOCITY = [0.5, 0.5];
  static final MAX_ACCELERATION = [2.0, 2.0];
  static final MAX_JERK = [40.0, 40.0];

  public static function compute():JsonValue {
    var path = new ToppraPathTiming().time(arc(), new PathTimingLimits(MAX_VELOCITY, MAX_ACCELERATION));
    var free = Trajectory.generateStateToState([RADIUS, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [0.0, RADIUS],
      MAX_VELOCITY,
      MAX_ACCELERATION,
      MAX_JERK,
      true);
    var result = JsonValue.Object(JsonObject.of([
      new JsonField("figure", JsonValue.Text("paths-vs-trajectories")),
      new JsonField("generator", JsonValue.Text("docs/figures/src/PathsVsTrajectories.hx")),
      new JsonField("units", JsonValue.Object(JsonObject.of([
        new JsonField("position", JsonValue.Text("m")),
        new JsonField("velocity", JsonValue.Text("m/s")),
        new JsonField("acceleration", JsonValue.Text("m/s²")),
        new JsonField("jerk", JsonValue.Text("m/s³")),
        new JsonField("time", JsonValue.Text("s"))
      ]))),
      new JsonField("limits", JsonValue.Object(JsonObject.of([
        new JsonField("velocity", numbers(MAX_VELOCITY)),
        new JsonField("acceleration", numbers(MAX_ACCELERATION)),
        new JsonField("jerk", numbers(MAX_JERK))
      ]))),
      new JsonField("start", numbers([RADIUS, 0.0])),
      new JsonField("end", numbers([0.0, RADIUS])),
      new JsonField("methods", JsonValue.List([
        method("toppra",
          "Path timing (TOPP-RA)",
          "Follows the fixed arc; fastest timing within velocity and acceleration limits.",
          path.trajectory),
        method("ruckig", "Free move (Ruckig)", "Chooses its own straight route; jerk-limited.", free)
      ]))
    ]));
    path.trajectory.dispose();
    path.releaseDistanceMap();
    free.dispose();
    return result;
  }

  static function numbers(values:Array<Float>):JsonValue
    return JsonValue.List([for (v in values) DocsFigures.jsonNumber(v)]);

  /** Quarter circle about the origin from (r, 0) to (0, r), parameterised by arc length s = rθ. */
  static function arc():JointPathSamples {
    var s = [], q = [], qPrime = [], qDoublePrime = [];
    for (i in 0...PATH_SAMPLES) {
      var theta = Math.PI / 2 * i / (PATH_SAMPLES - 1);
      var cos = Math.cos(theta), sin = Math.sin(theta);
      s.push(RADIUS * theta);
      q.push([RADIUS * cos, RADIUS * sin]);
      qPrime.push([-sin, cos]);
      qDoublePrime.push([-cos / RADIUS, -sin / RADIUS]);
    }
    return new JointPathSamples(s, q, qPrime, qDoublePrime);
  }

  static function method(id:String, label:String, summary:String, trajectory:Trajectory):JsonValue {
    var duration = trajectory.durationSeconds();
    var samples:Array<JsonValue> = [];
    var steps = Math.ceil(duration / SAMPLE_SECONDS);
    for (step in 0...steps + 1) {
      var t = Math.min(step * SAMPLE_SECONDS, duration);
      var state = trajectory.evaluate(t);
      samples.push(numbers([for (value in [t].concat(state.positions)
        .concat(state.velocities).concat(state.accelerations).concat(state.jerks)) DocsFigures.round(value)]));
    }
    return JsonValue.Object(JsonObject.of([
      new JsonField("id", JsonValue.Text(id)),
      new JsonField("label", JsonValue.Text(label)),
      new JsonField("summary", JsonValue.Text(summary)),
      new JsonField("duration", DocsFigures.jsonNumber(DocsFigures.round(duration))),
      new JsonField("columns", JsonValue.List([
        for (c in ["t", "x", "y", "vx", "vy", "ax", "ay", "jx", "jy"]) JsonValue.Text(c)
      ])),
      new JsonField("samples", JsonValue.List(samples))
    ]));
  }
}
