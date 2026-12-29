package materia.motion.robot;

import materia.motion.program.Blend;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.JointMotionPolicy.JointMotionRates;
import materia.motion.robot.ProgramCompiler.PendingMotion;
import materia.motion.trajectory.Trajectory;
import std.Int64;

/** Joint-space move resolution, free moves, planned routes, and fly-by chaining for `ProgramCompiler`. */
class ProgramJointMoves {
  public static function publishedJointScale(compiler:ProgramCompiler,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      jerk:Array<Float>,
      active:Array<Bool>):Float {
    final settings = compiler.publicationClock;
    if (settings == null) return 1;
    final physical = compiler.limits.nativeValue();
    var scale = 1.0;
    for (joint in 0...velocity.length) {
      if (active[joint]) {
        if ((physical.get_derivative_claimed(joint) & 7)
          != 7) {
          throw 'Published rapid joint $joint needs physical V/A/J claims';
        }
        scale = Math.min(scale,
          settings.sourceDerivativeScale(velocity[joint],
          acceleration[joint],
          jerk[joint],
          physical.get_max_velocity(joint),
          physical.get_max_acceleration(joint),
          physical.get_max_jerk(joint)));
      }
    }
    return scale;
  }

  public static function pathActiveJoints(path:Array<Array<Float>>):Array<Bool> {
    return [for (joint in 0...path[0].length) {
      var active = false;
      for (point in path) {
        if (point[joint] != path[0][joint]) active = true;
      }
      active;
    }];
  }

  /**
    Ruckig keeps its normal geometry/synchronization. Uniform derivative
    scaling reserves the complete published/rest-start chain before generation.
   **/
  public static function freeMove(compiler:ProgramCompiler,
      from:Array<Float>,
      to:Array<Float>,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      jerk:Array<Float>):Trajectory {
    final motors = compiler.motorSpace;
    final settings = compiler.publicationClock;
    final scale = motors != null && settings != null ? motors.publicationScale(from,
      to,
      velocity,
      acceleration,
      jerk,
      compiler.limits,
      settings) : publishedJointScale(compiler,
      velocity,
      acceleration,
      jerk,
      [for (joint in 0...from.length) from[joint] != to[joint]]);
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MOTIONKIT_MEASURE_DERIVATIVES") #end)
      == "1") {
      println("PUBLICATION_RAPID_RESERVE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("scale", std.json.JsonValue.Number(scale)),
          std.json.JsonField("motorRows",
            std.json.JsonValue.Integer(Int64.ofInt(motors?.rows?.length ?? 0)))
        ]))));
    }
    if (motors != null) return motors.move(from, to, velocity, acceleration, jerk, scale);
    final zero = zeros(compiler);
    return Trajectory.generateStateToState({position: from, velocity: zero, acceleration: zero},
      to,
      {
        velocity: [for (value in velocity) value * scale],
        acceleration: [for (value in acceleration)(value * scale) * scale],
        jerk: [for (value in jerk)((value * scale) * scale) * scale]
      },
      {phase: compiler.projection != null && !compiler.projection.isEmpty()});
  }

  /**
    The stopped joint transition used for free path entry/exit checks.
    Caller owns and must dispose the returned trajectory.
   **/
  public static function generateEntry(compiler:ProgramCompiler, from:Array<Float>, to:Array<Float>):Trajectory {
    if (from == null || to == null || from.length != compiler.solver.jointCount()
      || to.length != from.length) {
      throw "Generated entry requires aligned joint configurations";
    }
    for (q in [from,
      to]) {
      for (value in q) {
        if (!Math.isFinite(value)) throw "Generated entry requires finite joint positions";
      }
    }
    var moved = false;
    for (joint in 0...from.length) {
      if (Math.abs(from[joint] - to[joint]) > 1e-7) moved = true;
    }
    if (!moved) {
      return Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Trajectory.nanoseconds(compiler.controllerPeriodSeconds),
        coefficients: [for (position in from) [position, 0.0]]
      }]);
    }
    final generated = freeMove(compiler, from, to, compiler.maxVelocity, compiler.maxAcceleration, compiler.maxJerk);
    if (compiler.projection != null) {
      defer generated.dispose();
      final projected = compiler.projectCouplings(generated);
      return projected;
    }
    return generated;
  }

  /** The lower (or upper) position bound each joint is claimed to keep to, unbounded where none is claimed. */
  public static function positionBounds(compiler:ProgramCompiler, count:Int, upper:Bool):Array<Float> {
    final claims = compiler.limits.nativeValue();
    return [for (joint in 0...count) if (claims.get_position_claimed(joint)
      == 0)(if (upper) Math.POSITIVE_INFINITY else Math.NEGATIVE_INFINITY) else if (upper)
      claims.get_position_upper(joint) else claims.get_position_lower(joint)];
  }

  /**
   * A planned joint move (COLLISION.md CL7): the motion planner's waypoints,
   * each edge timed rest to rest with phase synchronization, so the timed path
   * runs along the straight edges that were checked. Validation (CL4b) then
   * checks the whole motion again.
   */
  public static function plannedMove(compiler:ProgramCompiler,
      from:Array<Float>,
      to:Array<Float>,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      jerk:Array<Float>,
      index:Int):Trajectory {
    final planner = compiler.motionPlanner;
    if (planner
      == null) {
      throw 'Motion program op $index asks for a planned move, but the compiler has no motion planner';
    }
    if (compiler.motorSpace != null) throw 'Motion program op $index: planned moves in motor space are not supported';
    final plan = planner.plan(from, to);
    profileJointRoute(index, plan);
    final path = plan.waypoints;
    if (path == null) throw 'Motion program op $index has no planned path: ${plan.failure}';
    final scale = publishedJointScale(compiler, velocity, acceleration, jerk, pathActiveJoints(path));
    final timing =
      JointPathTiming([for (joint in 0...velocity.length) JointMotionRates(velocity: velocity[joint] * scale,
      acceleration: (acceleration[joint] * scale) * scale, jerk: ((jerk[joint] * scale) * scale) * scale)]);
    return timing.trajectory(path);
  }

  /** The last op of the planned joint moves joined by fly-bys from `index`, or `index` when none can fly by. */
  public static function flyByChainEnd(compiler:ProgramCompiler, program:MotionProgram, index:Int):Int {
    if (compiler.motionPlanner == null || compiler.flyByCertificate == null || compiler.motorSpace != null)
      return index;
    var end = index;
    while (end + 1 < program.ops.length) {
      final joins = switch program.ops[end] {
        case MoveJ(JointTarget(_), options, FlyBy):
          options.planned;
        case _:
          false;
      }
      if (!joins) break;
      final next = switch program.ops[end + 1] {
        case MoveJ(JointTarget(_), options, _):
          options.planned;
        case _:
          false;
      }
      if (!next) break;
      end++;
    }
    return end;
  }

  /**
   * Planned joint moves `first` to `last` as one motion: each edge planned and certified as for
   * a single planned move, the joined path timed through its waypoints by
   * `JointPathTiming.blended`, which certifies the curved motion near each waypoint with
   * `flyByCertificate` or stops there. Uses the strictest limits of the joined moves.
   */
  public static function flyBy(compiler:ProgramCompiler,
      program:MotionProgram,
      first:Int,
      last:Int,
      start:Array<Float>):PendingMotion {
    final planner = compiler.motionPlanner;
    final space = compiler.flyByCertificate;
    if (planner == null || space == null) throw 'Motion program op $first fly-by needs a motion planner and its space';
    final path = [start.copy()];
    var at = start;
    final velocity = compiler.maxVelocity.copy();
    final acceleration = compiler.maxAcceleration.copy();
    final jerk = compiler.maxJerk.copy();
    for (index in first...last + 1) {
      switch program.ops[index] {
        case MoveJ(target, options, _):
          final goal = resolveTarget(compiler, target, at, index);
          ProgramPathLowering.checkJointPosition(compiler, goal, index, null);
          final v = effective(compiler.maxVelocity, options.maxVelocity);
          final a = effective(compiler.maxAcceleration, options.maxAcceleration);
          final j = effective(compiler.maxJerk, options.maxJerk);
          for (joint in 0...velocity.length) {
            velocity[joint] = Math.min(velocity[joint], v[joint]);
            acceleration[joint] = Math.min(acceleration[joint], a[joint]);
            jerk[joint] = Math.min(jerk[joint], j[joint]);
          }
          final plan = planner.plan(at, goal);
          profileJointRoute(index, plan);
          final waypoints = plan.waypoints;
          if (waypoints == null) throw 'Motion program op $index has no planned path: ${plan.failure}';
          for (waypoint in 1...waypoints.length) path.push(waypoints[waypoint]);
          at = goal;
        case _:
          throw 'Motion program op $index cannot fly by';
      }
    }
    final scale = publishedJointScale(compiler, velocity, acceleration, jerk, pathActiveJoints(path));
    final timing =
      JointPathTiming([for (joint in 0...velocity.length) JointMotionRates(velocity: velocity[joint] * scale,
      acceleration: (acceleration[joint] * scale) * scale, jerk: ((jerk[joint] * scale) * scale) * scale)]);
    final began = std.time.Clock.unixTime();
    final trajectory = timing.blended(path, space);
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
      println("JOINT_MOTION_FLY_BY " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(first))),
        std.json.JsonField("lastOp", std.json.JsonValue.Integer(Int64.ofInt(last))),
        std.json.JsonField("waypoints", std.json.JsonValue.Integer(Int64.ofInt(path.length))),
        std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
        std.json.JsonField("durationSeconds", std.json.JsonValue.Number(trajectory.durationSeconds()))
      ]))));
    }
    return PendingMotion(first, start, at, trajectory, [], null, null);
  }

  /** Opt-in route diagnostics use the same profiling switch as Cartesian compilation. */
  public static function profileJointRoute(index:Int, plan:materia.motion.planner.MotionPlan):Void {
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) != "1")
      return;
    println("JOINT_MOTION_ROUTE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(index))),
      std.json.JsonField("found", std.json.JsonValue.Bool(plan.found())),
      std.json.JsonField("failure", std.json.JsonValue.Text(plan.failure)),
      std.json.JsonField("iterations", std.json.JsonValue.Integer(Int64.ofInt(plan.iterations))),
      std.json.JsonField("nodes", std.json.JsonValue.Integer(Int64.ofInt(plan.nodes))),
      std.json.JsonField("edges", std.json.JsonValue.Integer(Int64.ofInt(plan.edgeChecks))),
      std.json.JsonField("collisionSeconds", std.json.JsonValue.Number(plan.checkSeconds)),
      std.json.JsonField("seconds", std.json.JsonValue.Number(plan.totalSeconds)),
      std.json.JsonField("waypoints",
        std.json.JsonValue.Integer(Int64.ofInt(plan.waypoints?.length ?? 0)))
    ]))));
  }

  public static function resolveTarget(compiler:ProgramCompiler,
      target:MoveTarget,
      start:Array<Float>,
      index:Int):Array<Float> {
    return switch target {
      case JointTarget(joints):
        if (joints.length != compiler.solver.jointCount()) throw 'Motion program op $index joint count mismatch';
        joints.copy();
      case JointPosition(joint, position):
        if (joint
          >= start.length) {
          throw 'Motion program op $index joint position names a joint the machine does not have';
        }
        final moved = start.copy();
        moved[joint] = position;
        compiler.completeCoupled(moved);
        moved;
      case JointOffset(joint, delta):
        if (joint
          >= start.length) {
          throw 'Motion program op $index joint offset names a joint the machine does not have';
        }
        final moved = start.copy();
        moved[joint] += delta;
        compiler.completeCoupled(moved);
        moved;
      case PoseTarget(pose, requestedFrame, _):
        ProgramPathLowering.requireFrame(compiler, requestedFrame, index);
        var candidates:Array<Array<Float>>;
        if (compiler.configurationConstraint != null) {
          candidates = compiler.configurationConstraint.candidates(pose, start);
        } else {
          // Preserve the locally reached branch before enumerating alternatives.
          final seeded = compiler.solver.solvePose(pose, start, compiler.ikTolerance, null);
          if (seeded != null) return seeded;
          candidates = compiler.solver.sampleCandidates(pose, 32, compiler.ikTolerance, null);
        }
        if (candidates.length == 0) throw 'Motion program op $index unreachable pose';
        var best:Null<Array<Float>> = null;
        var bestCost = Math.POSITIVE_INFINITY;
        for (candidate in candidates) {
          if (candidate == null || candidate.length != start.length) continue;
          var cost = 0.0;
          for (joint in 0...start.length) {
            final distance = (candidate[joint] - start[joint]) / compiler.maxVelocity[joint];
            cost += distance * distance;
          }
          if (cost < bestCost) {
            bestCost = cost;
            best = candidate;
          }
        }
        if (best == null) throw 'Motion program op $index unreachable pose';
        best.copy();
    };
  }

  public static function zeros(compiler:ProgramCompiler):Array<Float>
    return [for (_ in 0...compiler.solver.jointCount()) 0.0];

  public static function effective(machine:Array<Float>, requested:Float):Array<Float>
    return [for (limit in machine) requested > 0.0 ? Math.min(limit, requested) : limit];

  public static function noteBlend(blend:Blend, index:Int, sink:ProgramSink):Void {
    switch blend {
      case ToleranceBlend(_):
        sink.note('Motion program op $index tolerance blend uses exact stop');
      case FlyBy:
        sink.note('Motion program op $index fly-by uses exact stop');
      case ExactStop:
    }
  }
}
