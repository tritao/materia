package materia.motion.robot;

import materia.motion.event.PathEvent;
import materia.motion.event.TimedEvent;
import materia.motion.kinematics.AffineJointMap.AffineCoordinates;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.RedundantPathSolver;
import materia.motion.kinematics.RuledKinematics;
import materia.motion.kinematics.Twist6;
import materia.motion.path.CornerBlender;
import materia.motion.path.GeometricPath;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PathPoint;
import materia.motion.path.PoseDerivatives;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingBackend;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.StreamingPathTimingBackend;
import materia.motion.robot.ProgramCompiler.PendingMotion;
import materia.motion.robot.ProgramCompiler.PreparedProgramPath;
import materia.motion.trajectory.Trajectory;
import materia.spatial.Transform3;
import std.Int64;
import std.collections.ReadonlyArray;

/** Optional lowering metadata for `ProgramPathLowering.lowerPath`. */
typedef LowerPathOptions = {
  ?authoredPolyline:Array<Transform3>,
  ?blendTolerance:Float,
  ?preplannedCurve:JointPathSamples,
  ?eventOffset:Float,
  ?eventLast:Bool
}

/** Cartesian path sampling, differential kinematics, timing, and event lowering for `ProgramCompiler`. */
class ProgramPathLowering {
  /**
    Tool-point maps are also used by the Cartesian input shaper. Path planning
    selects a map for its own coordinate domain below.
   **/
  public static function toolPointMap(compiler:ProgramCompiler):Null<materia.motion.kinematics.AffineJointMap> {
    final map = compiler.solver.affineMap();
    return map != null && map.coordinates == AffineCoordinates.ToolPoint ? map : null;
  }

  public static function pathMap(compiler:ProgramCompiler,
      path:PosePath):Null<materia.motion.kinematics.AffineJointMap> {
    final ruled = PathSampler.ruled(path);
    final map = compiler.solver.affineMap();
    if (ruled && !(compiler.solver is RuledKinematics))
      throw "Ruled paths require kinematics that reports both station points";
    final coordinates = ruled ? AffineCoordinates.RuledStations : AffineCoordinates.ToolPoint;
    return map != null && map.coordinates == coordinates ? map : null;
  }

  /** C3's planar corner geometry, retained as a typed pose path for IK. */
  public static function blendLinear(compiler:ProgramCompiler,
      start:Transform3,
      corner:Transform3,
      end:Transform3,
      tolerance:Float,
      firstFeed:Float,
      secondFeed:Float):Null<PosePath> {
    if (PoseMath.distance(start, corner) <= 1e-8 || PoseMath.distance(corner,
      end) <= 1e-8 || Math.abs(start.z - corner.z) > 1e-8 || Math.abs(corner.z - end.z) > 1e-8 || PoseMath.angle(start,
      corner) > 1e-8 || PoseMath.angle(corner,
      end) > 1e-8) {
      return null;
    }
    final authored = GeometricPath.lines([
      PathPoint(start.x, start.y, start.z),
      PathPoint(corner.x, corner.y, corner.z),
      PathPoint(end.x, end.y, end.z)
    ]);
    final geometry = CornerBlender.blend(authored,
      tolerance * CornerBlender.GEOMETRY_SHARE,
      Math.PI * 5.0 / 6.0,
      0.0,
      compiler.timing.boundsJerk() ? Curvature : Tangent);
    if (geometry.path.primitives.length != 3 || geometry.diagnostics.length != 0) return null;
    return PosePath(compiler.frameId,
      [for (index in 0...geometry.path.primitives.length)
      materia.motion.path.PoseGeometry(geometry.path.primitives[index],
      if (index == 0) firstFeed else if (index == 2) secondFeed else Math.min(firstFeed, secondFeed),
      compiler.positionTolerance,
      compiler.orientationTolerance,
      start)]).withAuthoredGeometry(authored,
      tolerance,
      tolerance * CornerBlender.GEOMETRY_SHARE);
  }

  public static function preparePath(compiler:ProgramCompiler,
      path:PosePath,
      startQ:Array<Float>,
      feed:Float,
      index:Int,
      ?preplannedCurve:JointPathSamples):PreparedProgramPath {
    final profile = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    final samplingBegan = profile ? std.time.Clock.unixTime() : 0.0;
    final samplingCpuBegan = profile ? std.time.Clock.processCpuTime() : 0.0;
    if (path.length() <= 0.0) throw 'Motion program op $index has zero path length';
    final samples = pathSamples(compiler, path);
    final distanceColumns = DistanceDriveColumns.forPath(path, startQ, compiler.solver, compiler.projection);
    final exactMap = pathMap(compiler, path);
    final count = samples.length - 1;
    PathSampler.requireBudget(count, exactMap != null, index);
    final distances = [for (sample in samples) sample.distance];
    final positions:Array<Array<Float>> = [];
    final caps:Array<Float> = [];
    var previous = startQ.copy();
    final pathPoses = [for (sample in samples) sample.primitive.waypointAt(sample.local).pose];
    final freedoms = [for (sample in samples) sample.primitive.orientationPolicy()];
    var selected:Array<Null<Array<Float>>> = [];
    var redundancyRates:Null<Array<Array<Float>>> = null;
    var refined:Null<JointPathSamples> = null;
    final planner = compiler.jointPathPlanner;
    if (planner != null) {
      refined = preplannedCurve ?? planner.plan(path,
        PathRequest(distances,
        pathPoses,
        startQ,
        compiler.ikTolerance,
        compiler.perJointMaxJump,
        compiler.maxVelocity,
        {maxCandidates: 48, freedoms: freedoms}),
        true);
      if (refined == null || refined.jointCount != startQ.length || refined.s.length
        != distances.length) {
        throw 'Motion program op $index joint planner returned incompatible samples';
      }
      for (sample in 0...distances.length) {
        if (refined.s[sample]
          != distances[sample]) {
          throw 'Motion program op $index joint planner changed path distance at sample $sample';
        }
      }
      distanceColumns?.applyOwned(refined);
      for (joint in 0...startQ.length) {
        if (Math.abs(refined.q[0][joint] - startQ[joint])
          > 1e-7) {
          throw 'Motion program op $index joint planner changed the pinned start';
        }
      }
      for (q in refined.q) selected.push(q);
    } else {
      final request = PathRequest(distances,
        pathPoses,
        startQ,
        compiler.ikTolerance,
        compiler.perJointMaxJump,
        compiler.maxVelocity,
        {maxCandidates: 48, freedoms: freedoms});
      // A redundant solver also reports how its redundancy changes along the path it chose, exactly.
      final redundant = compiler.solver as? RedundantPathSolver;
      if (redundant != null) {
        final solved = redundant.solvePathWithRates(request);
        selected = solved.configurations;
        redundancyRates = solved.redundancyRates;
      } else {
        selected = compiler.solver.solvePath(request);
      }
    }
    for (sample in 0...(count + 1)) {
      final distance = distances[sample];
      var solved = selected[sample];
      if (solved == null || solved.length != startQ.length)
        throw 'Motion program op $index unreachable pose at path distance $distance${solverFailure(compiler)}';
      if (refined == null && distanceColumns != null) {
        solved = solved.copy();
        distanceColumns.position(solved, distance);
      }
      checkJointPosition(compiler, solved, index, distance, startQ);
      if (sample > 0) {
        // An exact affine map has one solution per pose: no branch to flip, and a long piece is one span.
        if (exactMap == null) {
          for (joint in 0...startQ.length) {
            if ((distanceColumns == null
              || !distanceColumns.affects(joint)) && Math.abs(solved[joint] - previous[joint])
              > compiler.perJointMaxJump[joint]) {
              throw 'Motion program op $index IK discontinuity at path distance $distance';
            }
          }
        }
        final middle = (distance + distances[sample - 1]) * 0.5;
        final primitiveIndex = path.indexAfter(middle);
        final primitive = path.primitives[primitiveIndex];
        caps.push(PathSampler.stationFeed(primitive, middle - path.startOf(primitiveIndex),
          Math.min(feed, primitiveSpeedAt(path, middle))));
      }
      positions.push(solved.copy());
      previous = solved;
    }
    // Joint derivatives come from each primitive's own geometry through the
    // differential kinematics, so they are exact whatever the sample spacing.
    final first:Array<Array<Float>> = [];
    final second:Array<Array<Float>> = [];
    final secondBefore:Array<Array<Float>> = [];
    if (refined == null) {
      for (k in 0...samples.length) {
        final sample = samples[k];
        final q = positions[k];
        final leaving = sample.primitive.derivativesAt(sample.local);
        final redundancy = redundancyRates == null ? null : redundancyRates[k];
        final rate = jointRate(compiler, q, leaving.linear, leaving.angular, redundancy, freedoms[k]);
        if (rate
          == null) {
          throw 'Motion program op $index has no joint velocity along the path at distance ${sample.distance}${solverFailure(compiler)}';
        }
        distanceColumns?.velocity(rate, sample.distance);
        first.push(rate);
        second.push(jointCurvature(compiler, q, rate, leaving, redundancy, freedoms[k]));
        distanceColumns?.acceleration(second[k], sample.distance, true);
        final arriving = sample.arriving;
        if (arriving == null) {
          secondBefore.push(distanceColumns == null ? second[k] : second[k].copy());
          distanceColumns?.acceleration(secondBefore[k], sample.distance, false);
        } else {
          final before = arriving.primitive.derivativesAt(arriving.local);
          final pose = compiler.solver.forward(q);
          final beforeAngular = ToolFreedom.requiredAngular(pose, before.angular,
            arriving.primitive.orientationPolicy());
          final leavingAngular = ToolFreedom.requiredAngular(pose, leaving.angular,
            sample.primitive.orientationPolicy());
          var turn = 0.0;
          for (axis in 0...3) {
            turn = Math.max(turn,
              Math.max(Math.abs(before.linear[axis] - leaving.linear[axis]),
              Math.abs(beforeAngular[axis] - leavingAngular[axis])));
          }
          if (turn
            > 1e-6) {
            throw 'Motion program op $index turns a corner at path distance ${sample.distance}: blend it or stop there';
          }
          secondBefore.push(jointCurvature(compiler, q, rate, before, redundancy,
            arriving.primitive.orientationPolicy()));
          distanceColumns?.acceleration(secondBefore[k], sample.distance, false);
        }
      }
    }
    final jointPath = refined ?? JointPathSamples(distances,
      positions,
      first,
      second,
      secondBefore,
      materia.motion.planner.PathPieceMetadata.of(path, distances));
    var geometryClearance = false;
    final nativeTiming = compiler.timing as? StreamingPathTimingBackend;
    if (planner != null && nativeTiming != null && compiler.projection == null) {
      geometryClearance = planner.checkPathClearance(jointPath,
        nativeTiming.loweringJointTolerances(jointPath.jointCount));
    }
    final clockAdmission = compiler.timing.boundsJerk() ? compiler.limits.clockAdmission() : null;
    clockAdmission?.validateCoordinates(compiler.jointIds);
    final timingLimits = PathTimingLimits(compiler.maxVelocity,
      compiler.maxAcceleration,
      caps,
      {
        requireFeasiblePath: compiler.requireFeasiblePath != null && compiler.requireFeasiblePath(index),
        maxJerk: compiler.timing.boundsJerk() ? compiler.maxJerk : null,
        jerkProvenance: compiler.timing.boundsJerk() ? compiler.jerkProvenance : null,
        positionBounds: [for (joint in 0...startQ.length) compiler.limits.admittedBounds(joint,
          startQ[joint],
          compiler.startTolerances.position[joint])],
        clockAdmission: clockAdmission
      });
    if (profile) {
      println("PROCESS_PATH_STAGE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("stage", std.json.JsonValue.Text("geometry_ik_sampling")),
          std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - samplingBegan)),
          std.json.JsonField("cpuSeconds",
            std.json.JsonValue.Number(std.time.Clock.processCpuTime() - samplingCpuBegan))
        ]))));
    }
    return {
      jointPath: jointPath,
      limits: timingLimits,
      positions: positions,
      distances: distances,
      geometryClearance: geometryClearance,
      refined: refined != null
    };
  }

  public static function lowerPath(compiler:ProgramCompiler,
      path:PosePath,
      startQ:Array<Float>,
      feed:Float,
      authoredEvents:Array<PathEvent>,
      index:Int,
      ?options:LowerPathOptions):PendingMotion {
    final authoredPolyline = options?.authoredPolyline;
    final blendTolerance = options?.blendTolerance ?? 0.0;
    final preplannedCurve = options?.preplannedCurve;
    final eventOffset = options?.eventOffset ?? 0.0;
    final eventLast = options?.eventLast ?? true;
    final profile = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    final prepared = preparePath(compiler, path, startQ, feed, index, preplannedCurve);
    final jointPath = prepared.jointPath;
    final timingLimits = prepared.limits;
    final distances = prepared.distances;
    final positions = prepared.positions;
    final count = positions.length - 1;
    final motors = compiler.motorSpace;
    final timingBegan = std.time.Clock.unixTime();
    final clock = compiler.publicationClock;
    final backend:PathTimingBackend = if (clock == null) compiler.timing else {
      final streaming = compiler.timing as? StreamingPathTimingBackend
        ?? throw Exception("Published path timing requires a streaming timing backend");
      PublishedPathTiming(streaming, compiler.limits, clock);
    };
    final timed = motors?.time(backend, jointPath, timingLimits) ?? backend.time(jointPath, timingLimits);
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
      println("PROCESS_PATH_TIME_LAW "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(index))),
          std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - timingBegan))
        ]))));
    }
    final contractBegan = profile ? std.time.Clock.unixTime() : 0.0;
    var retainedTiming:Null<materia.motion.planner.PathTimingSnapshot> = null;
    var released = false;
    final releaseSource = () -> {
      if (released) return;
      released = true;
      final retained = retainedTiming;
      retained?.dispose();
    };
    try {
      final events:Array<TimedEvent> = [];
      final timeMap = [for (distance in distances) timed.distanceToTime(distance)];
      final schedule = compiler.pathEventSchedule;
      if (schedule != null) {
        final scheduled = schedule(index,
          eventOffset,
          eventLast,
          [for (distance in distances) distance + eventOffset],
          timeMap.copy(),
          [for (event in authoredEvents) PathEvent(event.distance + eventOffset,
          event.channel,
          event.value,
          event.leadSeconds,
          event.holdPolicy)]);
        if (scheduled == null) throw "Path event schedule must return events";
        authoredEvents = [];
        for (event in scheduled) {
          if (event == null || event.distance < eventOffset || event.distance
            > eventOffset + path.length()) {
            throw "Scheduled event lies outside its timed path section";
          }
          authoredEvents.push(PathEvent(Math.min(path.length(), Math.max(0.0, event.distance - eventOffset)),
            event.channel,
            event.value,
            event.leadSeconds,
            event.holdPolicy));
        }
      }
      for (event in authoredEvents) {
        final seconds = Math.max(0.0, timed.distanceToTime(event.distance) - event.leadSeconds);
        events.push(TimedEvent(Trajectory.nanoseconds(seconds), event.channel, event.value, event.holdPolicy));
      }
      // The task-space check inspects the path between samples too. Time the inspected distances exactly:
      // interpolating between sample times is wrong where the path speed changes fast, e.g. braking to rest
      // over the last sample interval, where distance goes with the square of time.
      final checkSamples = authoredPolyline == null
        ? distances.length * 2 - 1 : Math.max(distances.length * 2 - 1,
        Math.ceil(path.length() / (blendTolerance / 8.0)) + 1).toInt();
      final checkDistances = [for (sample in 0...checkSamples) path.length() * sample / (checkSamples - 1)];
      final checkTimes = [for (distance in checkDistances) timed.distanceToTime(distance)];
      // Axis machines map a path to joints exactly, so the executed position can differ from the path's only by
      // the lowering tolerance, which the lowering itself bounds: the clock need not be sampled every millisecond
      // (a long print has millions), the path's own samples above are checked.
      final timeSteps = toolPointMap(compiler) != null ? 1 : Math.max(1,
        Math.ceil(timed.trajectory.durationSeconds() / 0.001)).toInt();
      var taskSampleDistances:Array<Float> = [];
      if (timed.hasDirectInverse()) {
        // The time law inverts in closed form: one native call covers every 1 ms sample, where a bisection
        // per sample cost 24 round trips each.
        final duration = timed.trajectory.durationSeconds();
        taskSampleDistances = timed.timesToDistances([for (sample in 0...(timeSteps
          + 1)) duration * sample / timeSteps]);
        taskSampleDistances[0] = 0.0;
        taskSampleDistances[timeSteps] = path.length();
      } else {
        var interval = 0;
        for (sample in 0...(timeSteps + 1)) {
          final time = timed.trajectory.durationSeconds() * sample / timeSteps;
          while (interval + 1 < timeMap.length - 1 && timeMap[interval + 1] < time) interval++;
          var lower = distances[interval];
          var upper = distances[interval + 1];
          if (sample == 0) taskSampleDistances.push(0.0);
          else if (sample == timeSteps) {
            taskSampleDistances.push(path.length());
          }
          else {
            for (_ in 0...24) {
              final middle = (lower + upper) * 0.5;
              if (timed.distanceToTime(middle) < time) lower = middle;
              else upper = middle;
            }
            taskSampleDistances.push((lower + upper) * 0.5);
          }
        }
      }
      timed.outputJoints();
      if (toolPointMap(compiler) != null) {
        retainedTiming = timed.retainTimingSnapshot();
      }
      timed.releaseDistanceMap();
      final made = PendingMotion(index,
        startQ,
        positions[count],
        timed.trajectory,
        events,
        path,
        {
          distances: distances,
          times: timeMap,
          authoredPolyline: authoredPolyline,
          blendTolerance: blendTolerance,
          taskSampleDistances: taskSampleDistances,
          checkDistances: checkDistances,
          checkTimes: checkTimes
        }) {
          geometryClearance = prepared.geometryClearance,
          geometryCurve = jointPath,
          geometryRefined = prepared.refined,
          feed
        };
      final capturedTiming = retainedTiming;
      if (capturedTiming != null) {
        final timingSnapshot = capturedTiming;
        final filters = compiler.filterSettings(jointPath);
        final lag = Trajectory.nanoseconds(filters.shaping == null ? 0.0 : filters.shapingDelay);
        final reservedRetiming = compiler.retimingBudget();
        made.retainContext = executed -> {
          if (released) throw "Whole-path source context was retired";
          return PathExecutionContext.capture(timingSnapshot,
            {beginNs: Int64.ofInt(0), endNs: executed.durationNanoseconds(), lagNs: lag},
            {
              path: path,
              curve: jointPath,
              distanceOffset: made.distanceOffset,
              feed: feed,
              authoredPolyline: authoredPolyline,
              blendTolerance: blendTolerance
            },
            {
              opIndex: index,
              shaped: filters.shaping != null,
              retimingBudget: reservedRetiming
            });
        };
        made.accept = plan -> releaseSource();
        made.abandon = releaseSource;
      }
      if (profile) {
        println("PROCESS_PATH_STAGE "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("stage", std.json.JsonValue.Text("haxe_path_contract")),
            std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - contractBegan))
          ]))));
      }
      return made;
    } catch (error:Exception) {
      releaseSource();
      timed.releaseDistanceMap();
      timed.trajectory.dispose();
      throw error;
    }
  }

  public static function requireFrame(compiler:ProgramCompiler, requested:String, index:Int):Void {
    if (requested != compiler.frameId)
      throw 'Motion program op $index frame "$requested" does not match "${compiler.frameId}"';
  }

  /**
    A joint may sit at its `start` position even just outside its bound, within the start tolerance
    (a stepper homed onto a limit comes to rest a step or two past it): the validator's rule, ValidationLimits.admittedBounds.
   **/
  public static function checkJointPosition(compiler:ProgramCompiler,
      q:Array<Float>,
      index:Int,
      distance:Null<Float>,
      ?start:Array<Float>):Void {
    final nativeLimits = compiler.limits.nativeValue();
    for (joint in 0...q.length) {
      if (nativeLimits.get_position_claimed(joint) != 0) {
        var lower = nativeLimits.get_position_lower(joint);
        var upper = nativeLimits.get_position_upper(joint);
        // Only a position outside the claimed bounds can need the start-at-limit rule (a call into the validator).
        if (start != null && (q[joint] < lower - 1e-9 || q[joint] > upper + 1e-9)) {
          final bounds = compiler.limits.admittedBounds(joint, start[joint], compiler.startTolerances.position[joint]);
          lower = bounds.lower;
          upper = bounds.upper;
        }
        if (q[joint] < lower - 1e-9 || q[joint] > upper + 1e-9) {
          final location = distance == null ? "" : ' at path distance $distance';
          throw 'Motion program op $index joint limit $joint$location';
        }
      }
    }
  }

  public static function pathSamples(compiler:ProgramCompiler,
      path:PosePath):Array<materia.motion.robot.PathSampler.PathSample>
    return PathSampler.samples(path,
      compiler.cartesianResolution,
      compiler.angularResolution,
      pathMap(compiler, path) != null);

  public static function requireFixedOrientation(compiler:ProgramCompiler,
      start:Transform3,
      targets:Array<Transform3>,
      freedom:Null<OrientationPolicy>,
      index:Int):Void {
    if (freedom.match(Fixed)) {
      for (target in targets) {
        final residual = PoseMath.angle(start, target);
        if (residual
          > compiler.orientationTolerance) {
          throw 'Motion program op $index fixed orientation differs from its start: position residual 0 m; orientation residual $residual rad';
        }
      }
    }
  }

  public static function solverFailure(compiler:ProgramCompiler):String {
    final numeric = compiler.solver as? ManipulatorKinematics;
    if (numeric != null) {
      return numeric.lastFailure == null ? "" : ': ${numeric.lastFailure}';
    }
    return "";
  }

  /** dq/ds for a pose moving at `linear` and `angular` per metre of path, or null at a singularity. */
  public static function jointRate(compiler:ProgramCompiler,
      q:Array<Float>,
      linear:ReadonlyArray<Float>,
      angular:ReadonlyArray<Float>,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> return compiler.solver.solveDifferential(q,
    Twist6(linear[0], linear[1], linear[2], angular[0], angular[1], angular[2]),
    redundancyRate,
    freedom);

  /**
    d²q/ds²: how dq/ds changes along the path, from the pose's second
    derivative and the kinematics' change between nearby configurations.
    Exact for a Cartesian machine, whose kinematics do not change.
   **/
  public static function jointCurvature(compiler:ProgramCompiler,
      q:Array<Float>,
      rate:Array<Float>,
      pose:PoseDerivatives,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Array<Float> {
    final step = 1e-6;
    function at(sign:Float):Null<Array<Float>> return jointRate(compiler,
      [for (joint in 0...q.length) q[joint] + sign * step * rate[joint]],
      [for (axis in 0...3) pose.linear[axis] + sign * step * pose.linearSecond[axis]],
      [for (axis in 0...3) pose.angular[axis] + sign * step * pose.angularSecond[axis]],
      redundancyRate,
      freedom);
    final ahead = at(1.0);
    final behind = at(-1.0);
    if (ahead == null || behind == null) return [for (_ in q) 0.0];
    return [for (joint in 0...q.length)(ahead[joint] - behind[joint]) / (2.0 * step)];
  }

  public static function primitiveSpeedAt(path:PosePath, distance:Float):Float
    return path.primitives[path.indexAt(distance)].speedLimit();

  public static function orientationError(actual:Transform3, desired:Transform3, policy:OrientationPolicy):Float
    return ToolFreedom.orientationError(actual, desired, policy);
}
