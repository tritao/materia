package materia.motion.robot;

import materia.motion.kinematics.PathRequest;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.CandidateProblem.CandidateSamplingOptions;
import materia.motion.robot.StructuredLadder.CoarseSearchOptions;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.KinematicGroup;

/** Optional collision, cost, retreat and contact policies for `StructuredJointPathPlanner`. */
typedef StructuredPlannerOptions = {
  ?collisionRounds:Int,
  ?contact:Bool,
  ?stateCost:(Int, materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float,
  ?retreat:Array<Float>,
  ?weights:Array<Float>,
  ?rollWeight:Float,
  ?preferenceSource:ManipulatorKinematics,
  ?contactPose:(materia.spatial.Transform3) -> Bool,
  ?contactGuard:(materia.spatial.Transform3, Float) -> Bool
}

/** Native ladder selection followed by analytic geometric refinement.
 * Unsupported families use explicitly diagnosed numeric continuation.
 * contactPose is a pure worker-safe policy over TCP poses in the task frame;
 * it overrides contact at every clearance sample, including swept interiors. */
class StructuredJointPathPlanner implements JointPathPlanner {
  public final group:KinematicGroup;
  /** Cost of the last successfully selected complete discrete route. */
  public private(set) var selectionCost:Null<Float> = null;
  public private(set) var fallbackDiagnostic:Null<String> = null;
  final sampling:Null<CandidateSamplingOptions>;
  final coarse:Null<CoarseSearchOptions>;
  final clearance:Null<ClearanceWorld>;
  final collisionRounds:Int;
  final contact:Bool;
  final contactPose:Null<(materia.spatial.Transform3) -> Bool>;
  /** Proves contact permission throughout a TCP position ball. */
  final contactGuard:Null<(materia.spatial.Transform3, Float) -> Bool>;
  final retreat:Null<Array<Float>>;
  final weights:Null<Array<Float>>;
  final rollWeight:Float;
  final preferenceSource:Null<ManipulatorKinematics>;
  final stateCost:Null<(Int, materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float>;
  public function new(group:KinematicGroup,
      ?sampling:CandidateSamplingOptions,
      ?coarse:CoarseSearchOptions,
      ?clearance:ClearanceWorld,
      ?options:StructuredPlannerOptions) {
    final collisionRounds = options?.collisionRounds ?? 8;
    final contact = options?.contact ?? false;
    final stateCost = options?.stateCost;
    final retreat = options?.retreat;
    final weights = options?.weights;
    final rollWeight = options?.rollWeight ?? 0;
    final preferenceSource = options?.preferenceSource;
    final contactPose = options?.contactPose;
    final contactGuard = options?.contactGuard;
    if (group == null
      || collisionRounds < 1) {
      throw "Joint path planner requires a compiled group and positive collision round budget";
    }
    if (!Math.isFinite(rollWeight) || rollWeight < 0) throw "Roll motion cost must be finite and nonnegative";
    if (weights != null) {
      if (weights.length != group.group.count()) throw "Joint motion weights must match compiled joints";
      for (weight in weights) {
        if (!Math.isFinite(weight)
          || weight < 0) {
          throw "Joint motion weights must be finite and nonnegative";
        }
      }
    }
    if (preferenceSource != null
      && preferenceSource.manipulator != group) {
      throw "Planner preferences must belong to its compiled group";
    }
    this.preferenceSource = preferenceSource;
    this.contactPose = contactPose;
    this.contactGuard = contactGuard;
    this.weights = weights?.copy();
    this.rollWeight = rollWeight;
    if (retreat != null) {
      if (retreat.length != group.group.count()) throw "Retreat target must match compiled joints";
      for (joint in 0...retreat.length) {
        final limits = group.group.limitsOf(joint);
        if (!Math.isFinite(retreat[joint]) || (limits.lower < limits.upper && (retreat[joint] < limits.lower
          || retreat[joint] > limits.upper))) {
          throw 'Retreat target violates joint $joint planning limits';
        }
      }
    }
    this.retreat = retreat?.copy();
    this.group = group;
    this.sampling = sampling;
    this.coarse = coarse;
    this.clearance = clearance;
    this.collisionRounds = collisionRounds;
    this.contact = contact;
    this.stateCost = stateCost;
  }
  /** Default cost of external-axis motion against the arm's. */
  public static inline final EXTERNAL_MOTION_COST = 0.1;
  /**
   * The planner a group gets by default. External axes, a rail or a
   * positioner carrying the work frame, search their whole planning ranges
   * with the arm. Their motion costs a tenth of the arm's, so they bring the
   * work to the arm: where a wrist axis parallels a positioner axis, the
   * positioner turns. `preferences` supplies posture and orientation costs.
   */
  public static function forGroup(group:KinematicGroup, ?preferences:ManipulatorKinematics):StructuredJointPathPlanner {
    final sampling = CandidateSamplingOptions(12, 3, 8, true, {searchExternals: true});
    final weights = !group.external.contains(true) ? null : [
      for (external in group.external) external ? EXTERNAL_MOTION_COST : 1.0
    ];
    return StructuredJointPathPlanner(group, sampling, null, null, {weights: weights, preferenceSource: preferences});
  }
  public function withConfiguration(configuration:materia.motion.kinematics.SixAxisConfiguration):JointPathPlanner {
    if (configuration == null) throw "Configuration pin is required";
    final original = sampling ?? CandidateSamplingOptions();
    final existing = original.configuration;
    if (existing != null) {
      final geometric = materia.motion.kinematics.SixAxisConfiguration(configuration.shoulder,
        configuration.elbow,
        configuration.wrist);
      if (!geometric.accepts(existing) || (existing.turns != null && configuration.turns != null
        && !existing.accepts(configuration))) {
        throw "Conflicting planner and program configuration pins";
      }
      if (configuration.turns == null) configuration = existing;
    }
    final settings = original.withConfiguration(configuration);
    return StructuredJointPathPlanner(group,
      settings,
      coarse,
      clearance,
      {
        collisionRounds: collisionRounds,
        contact: contact,
        stateCost: stateCost,
        retreat: retreat,
        weights: weights,
        rollWeight: rollWeight,
        preferenceSource: preferenceSource,
        contactPose: contactPose,
        contactGuard: contactGuard
      });
  }
  public function withSolver(solver:materia.motion.kinematics.KinematicsSolver):JointPathPlanner {
    var workerGroup:KinematicGroup;
    switch solver {
      case adapter is ManipulatorKinematics:
        workerGroup = adapter.manipulator;
      case adapter is EaikKinematics:
        workerGroup = adapter.manipulator;
      case _:
        throw "Structured planner worker requires compiled group kinematics";
    }
    return StructuredJointPathPlanner(workerGroup,
      sampling,
      coarse,
      clearance?.withGroup(workerGroup),
      {
        collisionRounds: collisionRounds,
        contact: contact,
        stateCost: stateCost,
        retreat: retreat,
        weights: weights,
        rollWeight: rollWeight,
        preferenceSource: if (preferenceSource == null) null else if (solver is ManipulatorKinematics) solver
          else throw "Planner preference worker requires manipulator kinematics",
        contactPose: contactPose,
        contactGuard: contactGuard
      });
  }
  public static function sameFreedom(a:materia.motion.path.OrientationPolicy,
      b:materia.motion.path.OrientationPolicy):Bool {
    return switch a {
      case Fixed | Interpolated:
        ToolFreedom.isFull(b);
      case FreeAboutTool:
        switch b {
          case FreeAboutTool:
            true;
          default:
            false;
        };
      case Free:
        switch b {
          case Free:
            true;
          default:
            false;
        };
      case Cone(_, _):
        a == b;
    };
  }
  public function retreatTarget():Null<Array<Float>> return retreat?.copy();
  public function allowsFreeStart():Bool return sampling != null && !sampling.pinStart;
  function contactAt(q:Array<Float>):Bool {
    if (contactPose == null) return contact;
    final fk = group.tcpPose(q);
    return contactPose(materia.spatial.Transform3(fk.translation().x,
      fk.translation().y,
      fk.translation().z,
      fk.rotation().x,
      fk.rotation().y,
      fk.rotation().z,
      fk.rotation().w));
  }
  public function checkPathClearance(path:JointPathSamples, tolerance:Array<Float>):Bool {
    if (clearance == null) return true;
    if (contactPose != null && contactGuard == null) return false;
    final retained = path.clearanceProof as? JointCurveClearance;
    if (retained != null && retained.samePolicy(clearance, contact, contactPose, contactGuard)
      && retained.covers(path, tolerance)) {
      return true;
    }
    final proof = JointCurveClearance(clearance,
      path, tolerance, contact, contactPose, contactGuard);
    final began = std.time.Clock.unixTime();
    if (!proof.check()) {
      final failure = proof.failure;
      if (failure == null) throw 'refined curve clearance failed at span ${proof.failedSpan}';
      throw 'refined curve clearance (${failure.a}, ${failure.b}): ${failure.distance} < ${failure.required} at span ${proof.failedSpan}';
    }
    path.clearanceProof = proof;
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1") {
      println("PROCESS_PATH_GEOMETRY_CLEARANCE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
          std.json.JsonField("spans", std.json.JsonValue.Integer(std.Int64.ofInt(path.s.length - 1))),
          std.json.JsonField("queries", std.json.JsonValue.Integer(std.Int64.ofInt(proof.queries))),
          std.json.JsonField("loweringTolerance", std.json.JsonValue.List([for (value in tolerance)
            std.json.JsonValue.Number(value)])),
          std.json.JsonField("maximumBodyDelta", std.json.JsonValue.Number(proof.maximumDelta))
        ]))));
    }
    return true;
  }
  public function proveMotion(trajectory:materia.motion.trajectory.Trajectory,
      velocity:Array<Float>,
      events:Array<ClearanceEvent>,
      depthLimit:Int):Null<TrajectoryClearanceProof> {
    final world = clearance;
    if (world == null) return null;
    final guard = contactGuard;
    var neighbourhood:Null<(Array<Float>, Float) -> Bool> = null;
    if (guard != null) {
      final activeGuard = guard;
      neighbourhood = (q:Array<Float>, reach:Float) -> {
        final fk = group.tcpPose(q);
        return activeGuard(materia.spatial.Transform3(fk.translation().x,
          fk.translation().y,
          fk.translation().z,
          fk.rotation().x,
          fk.rotation().y,
          fk.rotation().z,
          fk.rotation().w),
          reach);
      };
    }
    return TrajectoryClearanceProof.run(world,
      trajectory,
      velocity,
      contact,
      {
        contactAt: contactPose == null ? null : contactAt,
        neighbourhood: neighbourhood,
        events: events,
        depthLimit: depthLimit
      });
  }
  public function clearanceWorld():Null<ClearanceWorld> return clearance;
  public function checkMotion(trajectory:materia.motion.trajectory.Trajectory):Null<ClearanceViolation> return clearance
    == null ? null : TrajectoryClearance.violation(clearance,
    trajectory,
    contact,
    0.01,
    contactPose == null ? null : contactAt);
  public function plan(path:PosePath,
      request:PathRequest,
      ?pinStart:Bool,
      ?entryCheck:(Array<Float>, Array<Float>) -> Null<ClearanceViolation>,
      ?exitCheck:(Array<Float>) -> Null<ClearanceViolation>):JointPathSamples {
    return planSections([path], request, pinStart, entryCheck, exitCheck)[0];
  }

  /** One ladder over all timing sections; stop derivatives remain per section. */
  public function planSections(paths:Array<PosePath>,
      request:PathRequest,
      ?pinStart:Bool,
      ?entryCheck:(Array<Float>, Array<Float>) -> Null<ClearanceViolation>,
      ?exitCheck:(Array<Float>) -> Null<ClearanceViolation>):Array<JointPathSamples> {
    if (paths == null || paths.length == 0 || request == null || request.distances.length < 2
      || request.distances[0] != 0) {
      throw "Joint path sections require a complete sampled request";
    }
    final offsets:Array<Float> = [];
    final providers:Array<PosePathRefinement> = [];
    var total = 0.0;
    for (path in paths) {
      if (path == null) throw "Missing authored path section";
      if (path.frameId != paths[0].frameId) throw "Joint path sections must share a task frame";
      offsets.push(total);
      providers.push(PosePathRefinement(path));
      total += path.length();
    }
    if (request.distances[request.distances.length - 1]
      != total) {
      throw "Joint path request must span all authored sections";
    }
    // Require every stop as a ladder knot. At a stop, the outgoing task is
    // sampled; the incoming task must describe the same hard geometry.
    for (section in 1...paths.length) {
      if (!request.distances.contains(offsets[section])) throw "Timing stop must be a sampled route knot";
      final incoming = paths[section - 1].primitives[paths[section - 1].primitives.length - 1];
      final outgoing = paths[section].primitives[0];
      if (!sameFreedom(incoming.orientationPolicy(), outgoing.orientationPolicy())
        || PoseMath.distance(incoming.endWaypoint().pose,
        outgoing.startWaypoint().pose) > request.tolerance.position
        || ToolFreedom.orientationError(incoming.endWaypoint().pose,
        outgoing.startWaypoint().pose,
        outgoing.orientationPolicy()) > request.tolerance.orientation) {
        throw "Timing sections must share their hard endpoint task";
      }
    }
    for (i in 0...request.distances.length) {
      var section = paths.length - 1;
      for (k in 1...paths.length) {
        if (request.distances[i] < offsets[k]) {
          section = k - 1;
          break;
        }
      }
      final local = Math.max(0.0, Math.min(paths[section].length(), request.distances[i] - offsets[section]));
      final task = providers[section].at(local);
      if (!sameFreedom(task.freedom,
        request.freedoms[i])) {
        throw 'Joint path request differs from authored freedom at sample $i';
      }
      if (PoseMath.distance(task.pose, request.poses[i]) > request.tolerance.position
        || ToolFreedom.orientationError(task.pose,
        request.poses[i],
        task.freedom) > request.tolerance.orientation) {
        throw 'Joint path request differs from authored geometry at sample $i';
      }
    }
    final tasks:Array<AnalyticPathRefiner.RefinementTarget> = [];
    for (distance in request.distances) {
      var section = paths.length - 1;
      for (k in 1...paths.length) {
        if (distance < offsets[k]) {
          section = k - 1;
          break;
        }
      }
      tasks.push(providers[section].at(Math.max(0.0, Math.min(paths[section].length(), distance - offsets[section]))));
    }
    final sections = [for (section in 0...paths.length) {
      first: request.distances.indexOf(offsets[section]),
      last: section + 1 < paths.length ? request.distances.indexOf(offsets[section + 1]) : request.distances.length - 1
    }];
    return select(request, pinStart, entryCheck, exitCheck, tasks, sections, (refiner, section) -> {
      final offset = offsets[section],
        end = section + 1 < paths.length ? offsets[section + 1] : request.distances[request.distances.length - 1];
      final distances = [for (distance in request.distances) if (distance >= offset && distance <= end) distance];
      final provider = providers[section], length = paths[section].length();
      final curve = refiner.refineSection(distances,
        distance -> provider.at(Math.max(0.0, Math.min(length, distance - offset))));
      final local = [for (distance in curve.s) Math.max(0.0, Math.min(length, distance - offset))];
      local[local.length - 1] = length;
      return JointPathSamples(local,
        curve.q,
        curve.qPrime,
        curve.qDoublePrime,
        curve.qDoublePrimeBefore,
        curve.pieces);
    });
  }

  /**
   * One ladder and refinement over discrete task samples, for a caller with
   * poses rather than authored geometry. The samples are the task: its rates
   * at each knot are central differences along the given distances.
   */
  public function planSamples(request:PathRequest, ?pinStart:Bool):JointPathSamples {
    if (request == null || request.distances.length < 2) throw "Joint path samples require at least two poses";
    final n = request.distances.length;
    final tasks:Array<AnalyticPathRefiner.RefinementTarget> = [];
    for (i in 0...n) {
      final a = request.poses[i > 0 ? i - 1 : 0];
      final b = request.poses[i + 1 < n ? i + 1 : n - 1];
      final span = request.distances[i + 1 < n ? i + 1 : n - 1] - request.distances[i > 0 ? i - 1 : 0];
      final turn = materia.spatial.Quat(b.qx, b.qy, b.qz, b.qw)
        .multiply(materia.spatial.Quat(a.qx, a.qy, a.qz, a.qw).conjugate());
      final sign = turn.w < 0 ? -1.0 : 1.0;
      final length = Math.sqrt(turn.x * turn.x + turn.y * turn.y + turn.z * turn.z);
      final factor = (length > 1e-12 ? sign * 2 * Math.atan2(length, sign * turn.w) / length : 2.0) / span;
      tasks.push(AnalyticPathRefiner.RefinementTarget(request.poses[i],
        request.freedoms[i],
        [(b.x - a.x) / span, (b.y - a.y) / span, (b.z - a.z) / span, factor * turn.x, factor * turn.y, factor * turn.z],
        [0.0, 0, 0, 0, 0, 0]));
    }
    return select(request, pinStart, null, null, tasks, [{first: 0, last: n - 1}],
      (refiner, _) -> refiner.refinePath(request.distances, distance -> tasks[request.distances.indexOf(distance)]))[0];
  }

  function select(request:PathRequest,
      pinStart:Null<Bool>,
      entryCheck:Null<(Array<Float>, Array<Float>) -> Null<ClearanceViolation>>,
      exitCheck:Null<(Array<Float>) -> Null<ClearanceViolation>>,
      tasks:Array<AnalyticPathRefiner.RefinementTarget>,
      sections:Array<{first:Int, last:Int}>,
      sectionCurve:(AnalyticPathRefiner, Int) -> JointPathSamples):Array<JointPathSamples> {
    selectionCost = null;
    var settings = sampling;
    if (pinStart != null) {
      final original = settings ?? CandidateSamplingOptions();
      settings = original.withPinStart(pinStart);
    }
    final profile = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    final buildStarted = profile ? std.time.Clock.unixTime() : 0.0;
    final preferences = preferenceSource == null ? null : JointPathPreferences(preferenceSource);
    var orientationAtTarget:Null<(materia.spatial.Transform3) -> Null<materia.spatial.Transform3>> = null;
    if (preferences != null) {
      final activePreferences = preferences;
      orientationAtTarget = target -> activePreferences.orientationAt(target);
    }
    final problem = CandidateProblem(group,
      request,
      settings,
      true,
      weights,
      orientationAtTarget);
    problem.pruneUnreachableBounds();
    final buildSeconds = profile ? std.time.Clock.unixTime() - buildStarted : 0.0;
    var refinementSeconds = 0.0, refinementAttempts = 0;
    fallbackDiagnostic = problem.diagnostic;
    var refined:Null<Array<JointPathSamples>> = null;
    function refine(route:materia.motion.robot.StructuredLadder.LadderSelection):Array<JointPathSamples> {
      final refiner = AnalyticPathRefiner(group, problem, route, weights, preferences);
      refiner.constrain(tasks, sections);
      return [for (section in 0...sections.length) sectionCurve(refiner, section)];
    }
    final world = clearance;
    final preferenceCost:(Int,
      materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float = preferences?.forProblem(group,
      problem) ?? ((sample,
      candidate) -> 0.0);
    final baseCost:(Int, materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float = stateCost
      ?? ((_, _) -> 0.0);
    var cost:Null<(Int, materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float> = preferences == null
      ? stateCost : (sample:Int,
      candidate:materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> baseCost(sample,
      candidate) + preferenceCost(sample, candidate);
    if (exitCheck != null && retreat != null) {
      final destination:Array<Float> = retreat.copy();
      final precedingCost:(Int, materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float = cost
        ?? ((_, _) -> 0.0);
      cost = (sample:Int,
        candidate:materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> {
          var value = precedingCost(sample, candidate);
          if (sample == problem.samples.length - 1) {
            for (joint in 0...destination.length) {
              value += (weights
                == null ? 1.0 : weights[joint]) * Math.abs(destination[joint] - candidate.q[joint])
                / request.velocity[joint];
            }
          }
          return value;
        };
    }
    function moved(a:Array<Float>, b:Array<Float>):Bool {
      for (j in 0...a.length) {
        if (Math.abs(a[j] - b[j]) > 1e-7) return true;
      }
      return false;
    }
    final continuousClearance = contactPose == null || contactGuard != null;
    final searchStarted = profile ? std.time.Clock.unixTime() : 0.0;
    var selected:materia.motion.robot.StructuredLadder.LadderSelection;
    if (world == null) {
      selected = StructuredLadder.search(problem, weights, rollWeight, cost, coarse);
    } else {
      final activeWorld = world;
      final entry:Null<(Array<Float>, Array<Float>) -> Null<ClearanceViolation>> = problem.pinnedStart ? null
        : entryCheck ?? ((from, to) -> activeWorld.sweep(from,
        to,
        contact,
        0.02,
        null,
        contactPose == null ? null : contactAt));
      // The continuous certificate rejects the actual refined path and feeds
      // its failed span back to lazy edge blocking. Checking the discarded
      // sampled ladder path first duplicates work and can reject a safe fit.
      final candidateCheck:(Array<Float>) -> Null<ClearanceViolation> = continuousClearance
        ? q -> null : q -> activeWorld.violation(q, contactAt(q));
      final candidateSweep:Null<(Array<Float>, Array<Float>) -> Null<ClearanceViolation>> = continuousClearance
        ? null : (from, to) -> activeWorld.sweep(from, to, contact, 0.02, null, contactAt, true);
      final activeEntry = entry;
      final activeExitCheck = exitCheck;
      selected = LazyCollisionLadder.selectWithChecks(problem,
        candidateCheck,
        collisionRounds,
        {sweep: candidateSweep,
        coarse: coarse,
        refinedCheck: route -> {
          final refinementStarted = profile ? std.time.Clock.unixTime() : 0.0;
          final curves = refine(route);
          if (profile) {
            refinementSeconds += std.time.Clock.unixTime() - refinementStarted;
            refinementAttempts++;
          }
          for (section in 0...curves.length) {
            final curve = curves[section], base = sections[section].first;
            if (continuousClearance) {
              final proofBegan = std.time.Clock.unixTime(),
                proof = JointCurveClearance(activeWorld,
                  curve,
                  [for (_ in 0...curve.jointCount) 1e-6],
                  contact,
                  contactPose,
                  contactGuard);
              if (!proof.check()) {
                final failure = proof.failure;
                if (failure == null) throw 'refined curve clearance failed at span ${proof.failedSpan}';
                return materia.motion.robot.LazyCollisionLadder.RefinedCollision(base + proof.failedSpan + 1,
                  true,
                  failure);
              }
              curve.clearanceProof = proof;
              if (profile) {
                println("PROCESS_PATH_GEOMETRY_CLEARANCE "
                  + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
                    std.json.JsonField("section", std.json.JsonValue.Integer(std.Int64.ofInt(section))),
                    std.json.JsonField("seconds",
                      std.json.JsonValue.Number(std.time.Clock.unixTime() - proofBegan)),
                    std.json.JsonField("spans", std.json.JsonValue.Integer(std.Int64.ofInt(curve.s.length - 1))),
                    std.json.JsonField("queries", std.json.JsonValue.Integer(std.Int64.ofInt(proof.queries))),
                    std.json.JsonField("loweringTolerance", std.json.JsonValue.Number(1e-6)),
                    std.json.JsonField("maximumBodyDelta", std.json.JsonValue.Number(proof.maximumDelta))
                  ]))));
              }
            } else {
              for (i in 0...curve.q.length) {
                var sample = base + i, failure = activeWorld.violation(curve.q[i], contactAt(curve.q[i]));
                if (failure != null) {
                  return materia.motion.robot.LazyCollisionLadder.RefinedCollision(sample, false,
                    failure);
                }
                if (i > 0) {
                  failure = activeWorld.sweep(curve.q[i - 1], curve.q[i], contact, 0.02, null, contactAt);
                  if (failure != null) {
                    return materia.motion.robot.LazyCollisionLadder.RefinedCollision(sample, true,
                      failure);
                  }
                }
              }
            }
          }
          // Entry and exit motions were checked against the route's end
          // states; refinement may move a free one. Check what is executed.
          final first = curves[0].q[0],
            lastCurve = curves[curves.length - 1],
            end = lastCurve.q[lastCurve.q.length - 1];
          final entryFn = activeEntry;
          if (entryFn != null && moved(first, route.candidates[0].q)) {
            final failure = entryFn(request.startQ, first);
            if (failure != null) return materia.motion.robot.LazyCollisionLadder.RefinedCollision(0, false, failure);
          }
          final exitFn = activeExitCheck;
          if (exitFn != null && moved(end, route.candidates[route.candidates.length - 1].q)) {
            final failure = exitFn(end);
            if (failure != null) {
              return materia.motion.robot.LazyCollisionLadder.RefinedCollision(route.candidates.length - 1, false,
                failure);
            }
          }
          refined = curves;
          return null;
        },
          stateCost: cost,
          entrySweep: entry,
          exitCheck: exitCheck,
          weights: weights,
          rollWeight: rollWeight});
    }
    if (selected.diagnostic != null)
      throw 'Joint path selection failed at sample ${selected.failedSample}, distance ${selected.failedDistance}: ${selected.diagnostic}';
    final searchAndChecksSeconds = profile ? std.time.Clock.unixTime() - searchStarted - refinementSeconds : 0.0;
    var finalCurves = refined;
    if (finalCurves == null) {
      final refinementStarted = profile ? std.time.Clock.unixTime() : 0.0;
      finalCurves = refine(selected);
      if (profile) {
        refinementSeconds += std.time.Clock.unixTime() - refinementStarted;
        refinementAttempts++;
      }
    }
    if (profile) {
      var candidates = 0;
      for (layer in problem.samples) candidates += layer.candidates.length;
      println("PROCESS_PATH_PROFILE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("family", std.json.JsonValue.Text(problem.family)),
        std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(problem.samples.length))),
        std.json.JsonField("candidates", std.json.JsonValue.Integer(std.Int64.ofInt(candidates))),
        std.json.JsonField("buildSeconds", std.json.JsonValue.Number(buildSeconds)),
        std.json.JsonField("searchAndChecksSeconds", std.json.JsonValue.Number(searchAndChecksSeconds)),
        std.json.JsonField("refinementSeconds", std.json.JsonValue.Number(refinementSeconds)),
        std.json.JsonField("refinementAttempts", std.json.JsonValue.Integer(std.Int64.ofInt(refinementAttempts)))
      ]))));
    }
    selectionCost = selected.cost;
    return finalCurves;
  }
}
