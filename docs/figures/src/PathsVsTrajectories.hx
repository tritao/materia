import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.trajectory.Trajectory;
import std.collections.ReadonlyArray;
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
  static final MAX_VELOCITY:ReadonlyArray<Float> = [0.5, 0.5];
  static final MAX_ACCELERATION:ReadonlyArray<Float> = [2.0, 2.0];
  static final MAX_JERK:ReadonlyArray<Float> = [40.0, 40.0];

  public static function compute():JsonValue {
    final path = ToppraPathTiming().time(arc(), PathTimingLimits(MAX_VELOCITY.copy(), MAX_ACCELERATION.copy()));
    final free = Trajectory.generateStateToState({
      position: [RADIUS, 0.0],
      velocity: [0.0, 0.0],
      acceleration: [0.0, 0.0]
    },
      [0.0, RADIUS],
      {velocity: MAX_VELOCITY.copy(), acceleration: MAX_ACCELERATION.copy(), jerk: MAX_JERK.copy()},
      {phase: true});
    final result = JsonValue.Object(JsonObject.of([
      JsonField("figure", JsonValue.Text("paths-vs-trajectories")),
      JsonField("generator", JsonValue.Text("docs/figures/src/PathsVsTrajectories.hx")),
      JsonField("units", JsonValue.Object(JsonObject.of([
        JsonField("position", JsonValue.Text("m")),
        JsonField("velocity", JsonValue.Text("m/s")),
        JsonField("acceleration", JsonValue.Text("m/s²")),
        JsonField("jerk", JsonValue.Text("m/s³")),
        JsonField("time", JsonValue.Text("s"))
      ]))),
      JsonField("limits", JsonValue.Object(JsonObject.of([
        JsonField("velocity", numbers(MAX_VELOCITY)),
        JsonField("acceleration", numbers(MAX_ACCELERATION)),
        JsonField("jerk", numbers(MAX_JERK))
      ]))),
      JsonField("start", numbers([RADIUS, 0.0])),
      JsonField("end", numbers([0.0, RADIUS])),
      JsonField("methods", JsonValue.List([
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

  static function numbers(values:ReadonlyArray<Float>):JsonValue
    return JsonValue.List([for (v in values) DocsFigures.jsonNumber(v)]);

  /** Quarter circle about the origin from (r, 0) to (0, r), parameterised by arc length s = rθ. */
  static function arc():JointPathSamples {
    final s = [];
    final q = [];
    final qPrime = [];
    final qDoublePrime = [];
    for (i in 0...PATH_SAMPLES) {
      final theta = Math.PI / 2 * i / (PATH_SAMPLES - 1);
      final cos = Math.cos(theta);
      final sin = Math.sin(theta);
      s.push(RADIUS * theta);
      q.push([RADIUS * cos, RADIUS * sin]);
      qPrime.push([-sin, cos]);
      qDoublePrime.push([-cos / RADIUS, -sin / RADIUS]);
    }
    return JointPathSamples(s, q, qPrime, qDoublePrime);
  }

  static function method(id:String, label:String, summary:String, trajectory:Trajectory):JsonValue {
    final duration = trajectory.durationSeconds();
    final samples:Array<JsonValue> = [];
    final steps = Math.ceil(duration / SAMPLE_SECONDS);
    for (step in 0...steps + 1) {
      final t = Math.min(step * SAMPLE_SECONDS, duration);
      final state = trajectory.evaluate(t);
      samples.push(numbers([for (value in [t].concat(state.positions)
        .concat(state.velocities).concat(state.accelerations).concat(state.jerks)) DocsFigures.round(value)]));
    }
    return JsonValue.Object(JsonObject.of([
      JsonField("id", JsonValue.Text(id)),
      JsonField("label", JsonValue.Text(label)),
      JsonField("summary", JsonValue.Text(summary)),
      JsonField("duration", DocsFigures.jsonNumber(DocsFigures.round(duration))),
      JsonField("columns", JsonValue.List([
        for (c in ["t", "x", "y", "vx", "vy", "ax", "ay", "jx", "jy"]) JsonValue.Text(c)
      ])),
      JsonField("samples", JsonValue.List(samples))
    ]));
  }
}
