package kinematicskit;

import kinematicskit.AssemblyMateInference.InferredMateJoint;
import kinematicskit.solve.ConstraintDiagnosis;
import kinematicskit.solve.SparseRow;
import spatialkit.LengthUnit;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** Supported geometric and kinematic mate kinds for `AssemblyConstraintSolver`. */
enum abstract ConstraintMateKind(String) from String to String {
  var Fixed = "fixed";
  var Coincident = "coincident";
  var Coaxial = "coaxial";
  var Planar = "planar";
  var Parallel = "parallel";
  var Perpendicular = "perpendicular";
  var Distance = "distance";
  var Angle = "angle";
  var Prismatic = "prismatic";
  var Revolute = "revolute";
  var Continuous = "continuous";
  var Spherical = "spherical";

  public static function parse(raw:String):Null<ConstraintMateKind> {
    return switch raw.trim().toLowerCase() {
      case "fixed": Fixed;
      case "coincident": Coincident;
      case "coaxial": Coaxial;
      case "planar": Planar;
      case "parallel": Parallel;
      case "perpendicular": Perpendicular;
      case "distance": Distance;
      case "angle": Angle;
      case "prismatic": Prismatic;
      case "revolute": Revolute;
      case "continuous": Continuous;
      case "spherical": Spherical;
      default: null;
    };
  }
}

/** One rigid-body occurrence with its initial seed pose, grounding flag, and local port frames. */
typedef ConstraintBody = {
  id:String,
  initialPose:Transform3,
  grounded:Bool,
  ports:Map<String, Transform3>
}

/** One geometric or kinematic mate connecting two body ports. */
typedef ConstraintMate = {
  id:String,
  fromBody:String,
  fromPort:String,
  toBody:String,
  toPort:String,
  kind:ConstraintMateKind,
  ?align:String,
  ?rollDeg:Float,
  ?offsetX:Float,
  ?offsetY:Float,
  ?offsetZ:Float,
  ?distance:Float,
  ?angleDeg:Float,
  ?axis:Vec3,
  ?min:Float,
  ?max:Float,
  ?value:Float,
  ?driven:Bool
}

/** Optional tolerances and solver settings for `AssemblyConstraintSolver.solve`. */
typedef AssemblyConstraintOptions = {
  ?lengthUnit:String,
  ?positionTolerance:Float,
  ?angularTolerance:Float,
  ?maxIterations:Int,
  ?initialDamping:Float,
  ?rankTolerance:Float
}

/** Data record used to construct an `AssemblyConstraintSolveResult`. */
typedef AssemblyConstraintSolveResultData = {
  status:String,
  converged:Bool,
  iterations:Int,
  maxResidual:Float,
  maxPositionError:Float,
  maxAngularError:Float,
  poses:Map<String, Transform3>,
  jointValues:Map<String, Float>,
  freeDofs:Int,
  movableBodies:Array<String>,
  impliedMates:Array<String>,
  conflictingMates:Array<String>,
  unsatisfiedMates:Array<String>,
  diagnosis:DiagnosisReport,
  degenerate:Bool,
  ?inferredJoints:Array<InferredMateJoint>
}

/** Structured outcome of `AssemblyConstraintSolver.solve`. */
class AssemblyConstraintSolveResult {
  public final status:String;
  public final converged:Bool;
  public final iterations:Int;
  public final maxResidual:Float;
  public final maxPositionError:Float;
  public final maxAngularError:Float;
  public final poses:Map<String, Transform3>;
  public final jointValues:Map<String, Float>;
  public final freeDofs:Int;
  public final movableBodies:Array<String>;
  public final impliedMates:Array<String>;
  public final conflictingMates:Array<String>;
  public final unsatisfiedMates:Array<String>;
  public final diagnosis:DiagnosisReport;
  public final degenerate:Bool;
  public final inferredJoints:ReadonlyArray<InferredMateJoint>;

  public function new(data:AssemblyConstraintSolveResultData) {
    status = data.status;
    converged = data.converged;
    iterations = data.iterations;
    maxResidual = data.maxResidual;
    maxPositionError = data.maxPositionError;
    maxAngularError = data.maxAngularError;
    poses = data.poses;
    jointValues = data.jointValues;
    freeDofs = data.freeDofs;
    movableBodies = data.movableBodies;
    impliedMates = data.impliedMates;
    conflictingMates = data.conflictingMates;
    unsatisfiedMates = data.unsatisfiedMates;
    diagnosis = data.diagnosis;
    degenerate = data.degenerate;
    inferredJoints = data.inferredJoints ?? [];
  }
}

internal typedef ResolvedSolverSettings = {
  positionTolerance:Float,
  angularTolerance:Float,
  maxIterations:Int,
  initialDamping:Float,
  rankTolerance:Float
} internal typedef CompiledConstraintSystem = {
  model:KinematicModel,
  problem:KinematicProblem,
  activeDofs:Array<Int>,
  freeRoots:Array<String>,
  bodyIndexById:Map<String, Int>,
  treeJointMates:Array<ConstraintMate>,
  closureMates:Array<ConstraintMate>,
  scale:Float
} internal typedef ClosureMateBinding = {
  builder:KinematicModelBuilder,
  mate:ConstraintMate,
  fromIdx:Int,
  toIdx:Int,
  fromPortT:Transform3,
  toPortT:Transform3,
  framePrefix:String
}

private typedef SparseRowSystem = {
  rows:Array<SparseRow>,
  width:Int,
  owners:Array<String>,
  residual:Array<Float>
}

/**
 * Pure-data, kernel-free rigid-body assembly constraint and mate solver.
 *
 * Compiles grounded and floating occurrences, kinematic spanning trees, geometric mates
 * (`coincident`, `coaxial`, `planar`, `parallel`, `perpendicular`, `distance`, `angle`, `spherical`),
 * and closed kinematic loops into `KinematicModel` + `ClosureTask` equalities, solves via
 * `LevenbergMarquardt`, and runs witness-verified `ConstraintDiagnosis` to distinguish valid
 * overlapping mates (`planar` + `coaxial`) from truly implied (0-rank) redundant mates and
 * incompatible conflicting mates.
 */
class AssemblyConstraintSolver {
  static inline final DEFAULT_POSITION_TOLERANCE_METRES:Float = 1e-6;
  static inline final DEFAULT_ANGULAR_TOLERANCE:Float = 1e-6;
  static inline final DEFAULT_MAX_ITERATIONS:Int = 200;
  static inline final DEFAULT_DAMPING:Float = 1e-3;
  static inline final DEFAULT_RANK_TOLERANCE:Float = 1e-8;
  static inline final NEGLIGIBLE:Float = 1e-6;
  static inline final WITNESS_STEP:Float = 1e-3;
  static inline final DEG_TO_RAD:Float = Math.PI / 180.0;
  static inline final RAD_TO_DEG:Float = 180.0 / Math.PI;

  /**
   * Build a `Transform3` from a 12-float rigid frame (`ox, oy, oz` plus column-major 3x3 rotation
   * `[xx, xy, xz, yx, yy, yz, zx, zy, zz]`, matching `BlueprintPose`).
   */
  public static function transformFromFrame12(ox:Float, oy:Float, oz:Float, rotColumnMajor:Array<Float>):Transform3 {
    final q = Quat.fromColumnMajorMatrix(rotColumnMajor);
    return Transform3(ox, oy, oz, q.x, q.y, q.z, q.w);
  }

  /**
   * Convert a `Transform3` into a 12-float rigid frame (`[ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz]`,
   * matching `BlueprintPose`).
   */
  public static function transformToFrame12(t:Transform3):Array<Float> {
    final m = t.rotation().toColumnMajorMatrix();
    return [t.x, t.y, t.z, m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]];
  }

  /** Build the local alignment transform for `align` (`coincident` | `face_to_face`), Z-roll (deg), and offset. */
  public static function mateAlignmentTransform(align:Null<String>, rollDeg:Float, offsetX:Float, offsetY:Float,
      offsetZ:Float):Transform3 {
    final flip = align != null && align.trim().toLowerCase() == "face_to_face";
    if (!flip && rollDeg == 0.0 && offsetX == 0.0 && offsetY == 0.0 && offsetZ == 0.0) {
      return Transform3.identity();
    }
    final rad = rollDeg * DEG_TO_RAD;
    final rotZ = Quat.axisAngle(0.0, 0.0, 1.0, rad);
    final rot = flip ? rotZ.multiply(Quat(1.0, 0.0, 0.0, 0.0)) : rotZ;
    return Transform3(offsetX, offsetY, offsetZ, rot.x, rot.y, rot.z, rot.w);
  }

  /** Solve a rigid-body assembly constraint system and diagnose degrees of freedom, redundancy, and conflicts. */
  public static function solve(bodies:Array<ConstraintBody>, mates:Array<ConstraintMate>,
      ?options:AssemblyConstraintOptions):AssemblyConstraintSolveResult {
    final settings = resolveSettings(options);
    final compiled = compileSystem(bodies, mates, settings);
    final model = compiled.model;
    final problem = compiled.problem;
    final scale = compiled.scale;

    if (model.closureCount() == 0) {
      final seed = KinematicState(model);
      final snapshot = KinematicSnapshot.of(seed);
      final poses = extractPoses(bodies, compiled.bodyIndexById, snapshot);
      final jointValues = extractJointValues(compiled.treeJointMates, model, snapshot);
      final width = problem.layout().width;
      final emptyReport = DiagnosisReport(width, 0, [], [], [], false, []);
      final movable = computeMovableWhenUnconstrained(bodies, compiled, model);
      return AssemblyConstraintSolveResult({
        status: "converged",
        converged: true,
        iterations: 0,
        maxResidual: 0.0,
        maxPositionError: 0.0,
        maxAngularError: 0.0,
        poses: poses,
        jointValues: jointValues,
        freeDofs: width,
        movableBodies: movable,
        impliedMates: [],
        conflictingMates: [],
        unsatisfiedMates: [],
        diagnosis: emptyReport,
        degenerate: false,
        inferredJoints: []
      });
    }

    final seed = prepareSeed(compiled);
    var solution = runLm(problem, seed, settings, scale);

    if (!solution.converged() && problem.layout().width > 0) {
      for (attempt in 0...2) {
        final perturbed = perturbForEscape(compiled, seed, attempt);
        final candidate = runLm(problem, perturbed, settings, scale);
        if (candidate.converged() || candidate.residualNorm < solution.residualNorm) {
          solution = candidate;
          if (solution.converged()) break;
        }
      }
    }

    var report = diagnoseProblem(problem, solution.state, scale);
    var degenerate = false;
    if (solution.converged() && report.rank < report.variables && report.dependencyGroups.length > 0) {
      for (sign in [1.0, -1.0]) {
        final nearby = witnessState(compiled, solution.state, sign);
        final generic = runLm(problem, nearby, settings, scale);
        if (!generic.converged()) continue;
        final genericReport = diagnoseProblem(problem, generic.state, scale);
        if (genericReport.rank > report.rank) {
          report = genericReport;
          degenerate = true;
        }
        break;
      }
    }

    final status = solutionStatus(solution);
    final converged = solution.converged();
    final unsatisfied = solution.unsatisfied();
    final redundant = report.redundantOwners();
    final implied = if (converged && redundant.length > 0) {
      findImpliedOwners(problem, solution.state, scale, redundant);
    } else {
      [];
    };

    final conflicting = report.conflictingOwners();
    if (!converged && status == "conflicting") {
      for (id in unsatisfied) {
        if (!conflicting.contains(id)) conflicting.push(id);
      }
      std.Comparison.sort(conflicting);
    }

    var maxPositionError = 0.0;
    var maxAngularError = 0.0;
    for (task in solution.tasks) {
      if (task.positionError > maxPositionError) maxPositionError = task.positionError;
      if (task.orientationError > maxAngularError) maxAngularError = task.orientationError;
    }
    final maxResidual = Math.max(maxPositionError, maxAngularError);

    final snapshot = KinematicSnapshot.of(solution.state);
    final poses = extractPoses(bodies, compiled.bodyIndexById, snapshot);
    final jointValues = extractJointValues(compiled.treeJointMates, model, snapshot);
    final movable = if (converged && report.degreesOfFreedom > 0) {
      movableBodyIds(bodies, compiled, solution.state);
    } else {
      [];
    };
    final inferredJoints = converged ? AssemblyMateInference.inferAll(bodies, mates, poses, options) : [];

    return AssemblyConstraintSolveResult({
      status: status,
      converged: converged,
      iterations: solution.iterations,
      maxResidual: maxResidual,
      maxPositionError: maxPositionError,
      maxAngularError: maxAngularError,
      poses: poses,
      jointValues: jointValues,
      freeDofs: report.degreesOfFreedom,
      movableBodies: movable,
      impliedMates: implied,
      conflictingMates: conflicting,
      unsatisfiedMates: unsatisfied,
      diagnosis: report,
      degenerate: degenerate,
      inferredJoints: inferredJoints
    });
  }

  internal static function resolveSettings(options:Null<AssemblyConstraintOptions>):ResolvedSolverSettings {
    final lengthUnit = options?.lengthUnit ?? "mm";
    final metresPerUnit = LengthUnit.metresPerUnit(lengthUnit);
    final positionTolerance = options?.positionTolerance ?? (DEFAULT_POSITION_TOLERANCE_METRES / metresPerUnit);
    final angularTolerance = options?.angularTolerance ?? DEFAULT_ANGULAR_TOLERANCE;
    final maxIterations = options?.maxIterations ?? DEFAULT_MAX_ITERATIONS;
    final initialDamping = options?.initialDamping ?? DEFAULT_DAMPING;
    final rankTolerance = options?.rankTolerance ?? DEFAULT_RANK_TOLERANCE;
    if (!(positionTolerance > 0.0) || !Math.isFinite(positionTolerance) || !(angularTolerance > 0.0)
      || !Math.isFinite(angularTolerance) || maxIterations <= 0 || !(initialDamping > 0.0)
      || !Math.isFinite(initialDamping) || !(rankTolerance > 0.0) || !Math.isFinite(rankTolerance)) {
      throw "AssemblyConstraintSolver settings must be finite and positive";
    }
    return {
      positionTolerance: positionTolerance,
      angularTolerance: angularTolerance,
      maxIterations: maxIterations,
      initialDamping: initialDamping,
      rankTolerance: rankTolerance
    };
  }

  internal static function compileSystem(bodies:Array<ConstraintBody>, mates:Array<ConstraintMate>,
      settings:ResolvedSolverSettings):CompiledConstraintSystem {
    final builder = KinematicModelBuilder();
    final bodyById = Map<String, ConstraintBody>();
    final bodyIndexById = Map<String, Int>();
    for (body in bodies) {
      final idx = builder.addBody(body.id);
      bodyById.set(body.id, body);
      bodyIndexById.set(body.id, idx);
    }

    // Build spanning forest of kinematic/fixed mates rooted at grounded bodies first.
    final hasParent = Map<String, Bool>();
    final usedAsTree = [for (_ in 0...mates.length) false];
    final treeJointMates:Array<ConstraintMate> = [];

    function canBeTreeMate(mate:ConstraintMate):Bool {
      return mate.kind == ConstraintMateKind.Fixed || mate.kind == ConstraintMateKind.Prismatic
        || mate.kind == ConstraintMateKind.Revolute || mate.kind == ConstraintMateKind.Continuous;
    }

    function tryAttachTreeEdge(mateIndex:Int, mate:ConstraintMate, parentId:String, childId:String,
        reversed:Bool):Bool {
      final parentBody = bodyById.get(parentId);
      final childBody = bodyById.get(childId);
      if (parentBody == null || childBody == null) return false;
      if (childBody.grounded || hasParent.exists(childId)) return false;
      final parentIdx = bodyIndexById.get(parentId);
      final childIdx = bodyIndexById.get(childId);
      if (parentIdx == null || childIdx == null || parentIdx == childIdx) return false;

      final fromPortT = bodyById.get(mate.fromBody)?.ports?.get(mate.fromPort);
      final toPortT = bodyById.get(mate.toBody)?.ports?.get(mate.toPort);
      if (fromPortT == null || toPortT == null) return false;

      final alignT = mateAlignmentTransform(mate.align, mate.rollDeg ?? 0.0, mate.offsetX ?? 0.0, mate.offsetY ?? 0.0,
        mate.offsetZ ?? 0.0);
      if (reversed) {
        if (mate.kind != ConstraintMateKind.Fixed) return false;
        builder.addFixedJoint(mate.id, parentIdx, childIdx, toPortT.compose(alignT.inverse()), fromPortT.inverse());
      } else {
        final parentTJoint = fromPortT.compose(alignT);
        final jointTChild = toPortT.inverse();
        switch mate.kind {
          case ConstraintMateKind.Fixed:
            builder.addFixedJoint(mate.id, parentIdx, childIdx, parentTJoint, jointTChild);
          case ConstraintMateKind.Prismatic:
            final axis = mate.axis ?? Vec3(0.0, 0.0, 1.0);
            builder.addJoint(mate.id, JointKind.Prismatic, parentIdx, childIdx, parentTJoint, jointTChild, {
              axis: axis,
              lower: mate.min,
              upper: mate.max,
              defaultValue: mate.value ?? 0.0,
              continuous: false
            });
          case ConstraintMateKind.Revolute, ConstraintMateKind.Continuous:
            final axis = mate.axis ?? Vec3(0.0, 0.0, 1.0);
            final lo = mate.min != null ? mate.min * DEG_TO_RAD : null;
            final hi = mate.max != null ? mate.max * DEG_TO_RAD : null;
            final defRad = (mate.value ?? 0.0) * DEG_TO_RAD;
            builder.addJoint(mate.id, JointKind.Revolute, parentIdx, childIdx, parentTJoint, jointTChild, {
              axis: axis,
              lower: lo,
              upper: hi,
              defaultValue: defRad,
              continuous: mate.kind == ConstraintMateKind.Continuous
            });
          default:
            return false;
        }
      }
      hasParent.set(childId, true);
      usedAsTree[mateIndex] = true;
      treeJointMates.push(mate);
      return true;
    }

    final visited = Map<String, Bool>();
    function expandFromSeeds(seeds:Array<String>):Void {
      final queue:Array<String> = [];
      for (id in seeds) {
        if (visited.exists(id)) continue;
        visited.set(id, true);
        queue.push(id);
      }
      var head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        // Forward tree edges first so parent -> child order stays deterministic.
        for (i in 0...mates.length) {
          if (usedAsTree[i]) continue;
          final mate = mates[i];
          if (!canBeTreeMate(mate)) continue;
          if (mate.fromBody == cur && !visited.exists(mate.toBody)) {
            if (tryAttachTreeEdge(i, mate, cur, mate.toBody, false)) {
              visited.set(mate.toBody, true);
              queue.push(mate.toBody);
            }
          }
        }
        // Reversed fixed edges second.
        for (i in 0...mates.length) {
          if (usedAsTree[i]) continue;
          final mate = mates[i];
          if (mate.kind != ConstraintMateKind.Fixed) continue;
          if (mate.toBody == cur && !visited.exists(mate.fromBody)) {
            if (tryAttachTreeEdge(i, mate, cur, mate.fromBody, true)) {
              visited.set(mate.fromBody, true);
              queue.push(mate.fromBody);
            }
          }
        }
      }
    }

    final groundedSeeds = [for (body in bodies) if (body.grounded) body.id];
    expandFromSeeds(groundedSeeds);

    // Remaining floating components connected by tree-eligible mates get rooted at an in-degree-0 body.
    final remInDeg = Map<String, Int>();
    for (i in 0...mates.length) {
      if (usedAsTree[i]) continue;
      final mate = mates[i];
      if (!canBeTreeMate(mate)) continue;
      if (!visited.exists(mate.fromBody) && !visited.exists(mate.toBody)) {
        remInDeg.set(mate.toBody, (remInDeg.get(mate.toBody) ?? 0) + 1);
      }
    }
    for (body in bodies) {
      if (!visited.exists(body.id) && (remInDeg.get(body.id) ?? 0) == 0) {
        expandFromSeeds([body.id]);
      }
    }
    for (body in bodies) {
      if (!visited.exists(body.id)) {
        expandFromSeeds([body.id]);
      }
    }

    final freeRoots:Array<String> = [];
    for (body in bodies) {
      if (!hasParent.exists(body.id)) {
        final idx = bodyIndexById.get(body.id);
        if (idx != null) builder.setRootPose(idx, body.initialPose);
        if (!body.grounded) freeRoots.push(body.id);
      }
    }

    // Remaining mates (all geometric mates + loop-closing kinematic/fixed mates) become closures.
    final closureMates:Array<ConstraintMate> = [];
    var frameCounter = 0;
    for (i in 0...mates.length) {
      if (usedAsTree[i]) continue;
      final mate = mates[i];
      final fromBody = bodyById.get(mate.fromBody);
      final toBody = bodyById.get(mate.toBody);
      final fromIdx = bodyIndexById.get(mate.fromBody);
      final toIdx = bodyIndexById.get(mate.toBody);
      if (fromBody == null || toBody == null || fromIdx == null || toIdx == null) continue;
      final fromPortT = fromBody.ports.get(mate.fromPort);
      final toPortT = toBody.ports.get(mate.toPort);
      if (fromPortT == null || toPortT == null) continue;

      final closureIdx = addClosureMate({
        builder: builder,
        mate: mate,
        fromIdx: fromIdx,
        toIdx: toIdx,
        fromPortT: fromPortT,
        toPortT: toPortT,
        framePrefix: 'c_${frameCounter++}'
      });
      if (closureIdx >= 0) closureMates.push(mate);
    }

    final model = builder.build();
    final activeDofs:Array<Int> = [];
    for (mate in treeJointMates) {
      if (mate.driven == true) continue;
      final dof = model.dofIndex(mate.id);
      if (dof >= 0) activeDofs.push(dof);
    }

    final problem = KinematicProblem(model).setActiveDofs(activeDofs);
    for (id in freeRoots) {
      final idx = bodyIndexById.get(id);
      if (idx != null) problem.setRootMotion(idx, RootMotion.Floating);
    }
    for (closure in 0...model.closureCount()) {
      problem.add(ClosureTask(model, closure, settings.positionTolerance, settings.angularTolerance));
    }

    return {
      model: model,
      problem: problem,
      activeDofs: activeDofs,
      freeRoots: freeRoots,
      bodyIndexById: bodyIndexById,
      treeJointMates: treeJointMates,
      closureMates: closureMates,
      scale: characteristicScale(bodies)
    };
  }

  internal static function addClosureMate(binding:ClosureMateBinding):Int {
    final builder = binding.builder;
    final mate = binding.mate;
    final fromIdx = binding.fromIdx;
    final toIdx = binding.toIdx;
    final fromPortT = binding.fromPortT;
    final toPortT = binding.toPortT;
    final ox = mate.offsetX ?? 0.0;
    final oy = mate.offsetY ?? 0.0;
    final oz = mate.offsetZ ?? 0.0;
    final rollDeg = mate.rollDeg ?? 0.0;
    final axis = mate.axis ?? Vec3(0.0, 0.0, 1.0);
    final alignNorm = mate.align != null ? mate.align.trim().toLowerCase() : "";
    final explicitSign = if (alignNorm == "face_to_face") -1.0 else if (alignNorm == "coincident") 1.0 else 0.0;

    final fAId = '${binding.framePrefix}_a';
    final fBId = '${binding.framePrefix}_b';
    var closureIdx = -1;
    switch mate.kind {
      case ConstraintMateKind.Fixed, ConstraintMateKind.Coincident:
        final alignT = mateAlignmentTransform(mate.align, rollDeg, ox, oy, oz);
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(alignT));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Fixed, frameA, frameB);
      case ConstraintMateKind.Coaxial:
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(Transform3.fromTranslation(ox, oy, oz)));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Cylindrical, frameA, frameB, axis);
        if (explicitSign != 0.0) builder.setClosureAxisSign(closureIdx, explicitSign);
      case ConstraintMateKind.Planar:
        final targetDist = mate.distance ?? oz;
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(Transform3.fromTranslation(ox, oy, 0.0)));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Planar, frameA, frameB, axis, null, targetDist);
        if (explicitSign != 0.0) builder.setClosureAxisSign(closureIdx, explicitSign);
      case ConstraintMateKind.Parallel:
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT);
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Parallel, frameA, frameB, axis);
        if (explicitSign != 0.0) builder.setClosureAxisSign(closureIdx, explicitSign);
      case ConstraintMateKind.Perpendicular:
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT);
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Perpendicular, frameA, frameB, axis);
      case ConstraintMateKind.Distance:
        final rawDist = mate.distance ?? (mate.value ?? 0.0);
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(Transform3.fromTranslation(ox, oy, oz)));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        if (Math.abs(rawDist) <= 1e-9) {
          closureIdx = builder.addClosure(mate.id, ClosureKind.Spherical, frameA, frameB);
        } else {
          closureIdx = builder.addClosure(mate.id, ClosureKind.Distance, frameA, frameB, null, null,
            Math.abs(rawDist));
        }
      case ConstraintMateKind.Angle:
        final targetDeg = mate.angleDeg ?? (mate.value ?? 0.0);
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT);
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Angle, frameA, frameB, axis, null,
          targetDeg * DEG_TO_RAD);
      case ConstraintMateKind.Spherical:
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(Transform3.fromTranslation(ox, oy, oz)));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Spherical, frameA, frameB);
      case ConstraintMateKind.Prismatic:
        final alignT = mateAlignmentTransform(mate.align, rollDeg, ox, oy, oz);
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(alignT));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Prismatic, frameA, frameB, axis);
      case ConstraintMateKind.Revolute, ConstraintMateKind.Continuous:
        final alignT = mateAlignmentTransform(mate.align, rollDeg, ox, oy, oz);
        final frameA = builder.addFrame(fAId, fromIdx, fromPortT.compose(alignT));
        final frameB = builder.addFrame(fBId, toIdx, toPortT);
        closureIdx = builder.addClosure(mate.id, ClosureKind.Revolute, frameA, frameB, axis);
    }
    return closureIdx;
  }

  internal static function characteristicScale(bodies:Array<ConstraintBody>):Float {
    var minX = 0.0;
    var minY = 0.0;
    var minZ = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;
    var reach = 0.0;
    var first = true;
    for (body in bodies) {
      final p = body.initialPose;
      if (first) {
        minX = p.x;
        maxX = p.x;
        minY = p.y;
        maxY = p.y;
        minZ = p.z;
        maxZ = p.z;
        first = false;
      } else {
        if (p.x < minX) minX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.z < minZ) minZ = p.z;
        if (p.x > maxX) maxX = p.x;
        if (p.y > maxY) maxY = p.y;
        if (p.z > maxZ) maxZ = p.z;
      }
      for (_ => port in body.ports) {
        final r = Math.sqrt(port.x * port.x + port.y * port.y + port.z * port.z);
        if (r > reach) reach = r;
      }
    }
    final dx = maxX - minX;
    final dy = maxY - minY;
    final dz = maxZ - minZ;
    final diagonal = Math.sqrt(dx * dx + dy * dy + dz * dz);
    return Math.max(1.0, diagonal + 2.0 * reach);
  }

  /**
   * Break exact-singularity initial seeds (antipodal face_to_face axes, parallel axes on Angle/Perpendicular,
   * or coincident points on positive Distance) on floating root bodies before running LM.
   */
  static function prepareSeed(compiled:CompiledConstraintSystem):KinematicState {
    final model = compiled.model;
    final seed = KinematicState(model);
    if (compiled.freeRoots.length == 0) return seed;

    final isFreeRoot = Map<Int, Bool>();
    for (id in compiled.freeRoots) {
      final idx = compiled.bodyIndexById.get(id);
      if (idx != null) isFreeRoot.set(idx, true);
    }

    final snapshot = KinematicSnapshot(model);
    final adjustedRoot = Map<Int, Bool>();
    for (c in 0...model.closureCount()) {
      snapshot.evaluate(seed);
      final frameA = model.closureFrameA[c];
      final frameB = model.closureFrameB[c];
      final rootA = model.bodyRoot[model.frameBody[frameA]];
      final rootB = model.bodyRoot[model.frameBody[frameB]];
      final targetRoot = if (isFreeRoot.exists(rootB) && !adjustedRoot.exists(rootB)) rootB
        else if (isFreeRoot.exists(rootA) && !adjustedRoot.exists(rootA)) rootA
        else -1;
      if (targetRoot < 0) continue;

      final poseA = snapshot.framePose(frameA);
      final poseB = snapshot.framePose(frameB);
      final c3 = c * 3;
      final localAxis = Vec3(model.closureAxis[c3], model.closureAxis[c3 + 1], model.closureAxis[c3 + 2]);
      final axisA = poseA.transformVectorVec(localAxis);
      final axisB = poseB.transformVectorVec(localAxis);
      final dot = axisA.x * axisB.x + axisA.y * axisB.y + axisA.z * axisB.z;
      final kind = model.closureKind[c];
      final axisSign = model.closureAxisSign[c];
      final targetVal = model.closureValue[c];

      var deltaRot:Null<Quat> = null;
      var deltaTrans:Null<Vec3> = null;

      if (axisSign != 0.0 && axisSign * dot < -0.99) {
        final perp = perpendicularUnit(axisA);
        deltaRot = Quat.axisAngle(perp.x, perp.y, perp.z, Math.PI);
      } else if (kind == ClosureKind.Angle && Math.abs(Math.sin(targetVal)) > 1e-3 && Math.abs(dot) > 0.999) {
        final perp = perpendicularUnit(axisA);
        final angle = dot < 0.0 ? Math.PI - targetVal : targetVal;
        deltaRot = Quat.axisAngle(perp.x, perp.y, perp.z, angle);
      } else if (kind == ClosureKind.Perpendicular && Math.abs(dot) > 0.999) {
        final perp = perpendicularUnit(axisA);
        deltaRot = Quat.axisAngle(perp.x, perp.y, perp.z, Math.PI * 0.5);
      } else if (kind == ClosureKind.Distance && targetVal > 1e-6) {
        final dx = poseB.x - poseA.x;
        final dy = poseB.y - poseA.y;
        final dz = poseB.z - poseA.z;
        if (Math.sqrt(dx * dx + dy * dy + dz * dz) < 1e-4) {
          final sign = targetRoot == rootB ? 1.0 : -1.0;
          final dir = poseA.transformVectorVec(Vec3(0.0, 0.0, 1.0));
          deltaTrans = Vec3(dir.x * targetVal * sign, dir.y * targetVal * sign, dir.z * targetVal * sign);
        }
      }

      if (deltaRot != null) {
        final current = seed.rootPose(targetRoot);
        final nextRot = deltaRot.multiply(current.rotation()).normalized();
        seed.setRootPose(targetRoot, Transform3(current.x, current.y, current.z, nextRot.x, nextRot.y, nextRot.z,
          nextRot.w));
        adjustedRoot.set(targetRoot, true);
      } else if (deltaTrans != null) {
        final current = seed.rootPose(targetRoot);
        seed.setRootPose(targetRoot, Transform3(current.x + deltaTrans.x, current.y + deltaTrans.y,
          current.z + deltaTrans.z, current.qx, current.qy, current.qz, current.qw));
        adjustedRoot.set(targetRoot, true);
      }
    }
    return seed;
  }

  static function perpendicularUnit(v:Vec3):Vec3 {
    final ax = Math.abs(v.x);
    final ay = Math.abs(v.y);
    final az = Math.abs(v.z);
    final ref = if (ax <= ay && ax <= az) Vec3(1.0, 0.0, 0.0)
      else if (ay <= az) Vec3(0.0, 1.0, 0.0)
      else Vec3(0.0, 0.0, 1.0);
    final cx = v.y * ref.z - v.z * ref.y;
    final cy = v.z * ref.x - v.x * ref.z;
    final cz = v.x * ref.y - v.y * ref.x;
    final len = Math.sqrt(cx * cx + cy * cy + cz * cz);
    if (len <= 1e-12) return Vec3(1.0, 0.0, 0.0);
    return Vec3(cx / len, cy / len, cz / len);
  }

  static function perturbForEscape(compiled:CompiledConstraintSystem, base:KinematicState,
      attempt:Int):KinematicState {
    final model = compiled.model;
    final scale = compiled.scale;
    final sign = attempt == 0 ? 1.0 : -1.0;
    final next = base.copy();
    var k = 0;
    for (dof in compiled.activeDofs) {
      final step = sign * (0.25 + 0.07 * (k % 3)) * (model.dofIsAngular(dof) ? 1.0 : scale * 0.1);
      final target = next.q[dof] + step;
      next.q[dof] = Math.min(Math.max(target, model.dofLower[dof]), model.dofUpper[dof]);
      k++;
    }
    for (id in compiled.freeRoots) {
      final body = compiled.bodyIndexById.get(id);
      if (body == null) continue;
      final pose = next.rootPose(body);
      final tStep = sign * 0.05 * scale;
      final rStep = sign * 0.25;
      final tx = tStep * (1.0 + 0.3 * (k % 3));
      final ty = tStep * (0.7 + 0.2 * ((k + 1) % 3));
      final tz = tStep * (0.5 + 0.4 * ((k + 2) % 3));
      final rot = Quat.fromRollPitchYaw(rStep * 0.8, rStep * 0.6, rStep * 0.9);
      final nextPose = pose.compose(Transform3(tx, ty, tz, rot.x, rot.y, rot.z, rot.w));
      next.setRootPose(body, nextPose);
      k += 3;
    }
    return next;
  }

  static function witnessState(compiled:CompiledConstraintSystem, solved:KinematicState,
      sign:Float):KinematicState {
    final model = compiled.model;
    final scale = compiled.scale;
    final nudged = solved.copy();
    var k = 0;
    for (dof in compiled.activeDofs) {
      final step = sign * witnessNudge(k++) * (model.dofIsAngular(dof) ? 1.0 : scale);
      nudged.q[dof] = Math.min(Math.max(nudged.q[dof] + step, model.dofLower[dof]), model.dofUpper[dof]);
    }
    for (id in compiled.freeRoots) {
      final body = compiled.bodyIndexById.get(id);
      if (body == null) continue;
      final pose = nudged.rootPose(body);
      final hx = sign * witnessNudge(k + 3) * 0.5;
      final hy = sign * witnessNudge(k + 4) * 0.5;
      final hz = sign * witnessNudge(k + 5) * 0.5;
      final norm = Math.sqrt(1.0 + hx * hx + hy * hy + hz * hz);
      final turn = Transform3(sign * witnessNudge(k) * scale, sign * witnessNudge(k + 1) * scale,
        sign * witnessNudge(k + 2) * scale, hx / norm, hy / norm, hz / norm, 1.0 / norm);
      nudged.setRootPose(body, pose.compose(turn));
      k += 6;
    }
    return nudged;
  }

  static function witnessNudge(k:Int):Float {
    final pattern = [1.0, 0.6, 0.8];
    return WITNESS_STEP * pattern[k % 3];
  }

  static function runLm(problem:KinematicProblem, seed:KinematicState, settings:ResolvedSolverSettings,
      scale:Float):KinematicSolution {
    return LevenbergMarquardt.solve(problem, seed, {
      maxIterations: settings.maxIterations,
      initialDamping: settings.initialDamping,
      rankTolerance: settings.rankTolerance,
      translationScale: scale,
      levenberg: true
    });
  }

  static function solutionStatus(solution:KinematicSolution):String {
    if (solution.converged()) return "converged";
    return switch solution.status {
      case KinematicStatus.LimitBlocked: "limit-blocked";
      case KinematicStatus.Conflicting: "conflicting";
      default: "nonconvergent";
    };
  }

  static function diagnoseProblem(problem:KinematicProblem, state:KinematicState, scale:Float):DiagnosisReport {
    final system = buildSparseRows(problem, state, scale);
    return ConstraintDiagnosis.diagnoseSparse(system.rows, system.width, system.owners, system.residual,
      ConstraintDiagnosis.DEFAULT_RANK_TOLERANCE);
  }

  static function findImpliedOwners(problem:KinematicProblem, state:KinematicState, scale:Float,
      candidates:Array<String>):Array<String> {
    final system = buildSparseRows(problem, state, scale);
    final fullRank = ConstraintDiagnosis.diagnoseSparse(system.rows, system.width, system.owners, system.residual,
      ConstraintDiagnosis.DEFAULT_RANK_TOLERANCE).rank;
    final implied:Array<String> = [];
    for (candidate in candidates) {
      final kept = [for (row in 0...system.rows.length) if (system.owners[row] != candidate) row];
      if (kept.length == system.rows.length) continue;
      final rankWithout = ConstraintDiagnosis.diagnoseSparse([for (row in kept) system.rows[row]], system.width,
        [for (row in kept) system.owners[row]], [for (row in kept) system.residual[row]],
        ConstraintDiagnosis.DEFAULT_RANK_TOLERANCE).rank;
      if (rankWithout == fullRank) implied.push(candidate);
    }
    return implied;
  }

  static function buildSparseRows(problem:KinematicProblem, state:KinematicState, scale:Float):SparseRowSystem {
    final model = problem.model;
    final layout = problem.layout();
    final width = layout.width;
    final rowCount = problem.rowCount();
    final residual = [for (_ in 0...rowCount) 0.0];
    final jacobian = [for (_ in 0...rowCount * width) 0.0];
    problem.evaluate(state, KinematicSnapshot(model), residual, jacobian);

    final owners:Array<String> = [];
    for (task in problem.tasks) {
      final ownerId = (task is ClosureTask) ? model.closureIds[task.closure] : task.label();
      for (_ in 0...task.rowCount()) owners.push(ownerId);
    }

    final range = [for (_ in 0...width) 1.0];
    for (column in 0...layout.dofs.length) {
      if (!model.dofIsAngular(layout.dofs[column])) range[column] = scale;
    }
    for (block in 0...layout.rootBodies.length) {
      final first = layout.rootColumns[block];
      final linear = layout.rootModes[block] == RootMotion.Planar ? 2 : 3;
      for (k in 0...linear) range[first + k] = scale;
    }

    final sparse = [for (row in 0...rowCount) {
      final index:Array<Int> = [];
      final value:Array<Float> = [];
      for (column in 0...width) {
        final entry = jacobian[row * width + column];
        if (Math.abs(entry) * range[column] > NEGLIGIBLE) {
          index.push(column);
          value.push(entry);
        }
      }
      SparseRow(index:, value:);
    }];
    return {rows: sparse, width: width, owners: owners, residual: residual};
  }

  static function movableBodyIds(bodies:Array<ConstraintBody>, compiled:CompiledConstraintSystem,
      state:KinematicState):Array<String> {
    final system = buildSparseRows(compiled.problem, state, compiled.scale);
    final freedom = ConstraintDiagnosis.freedom(system.rows, system.width);
    final layout = compiled.problem.layout();
    final model = compiled.model;
    final result:Array<String> = [];
    for (body in bodies) {
      final idx = compiled.bodyIndexById.get(body.id);
      if (idx == null) continue;
      var moves = false;
      final block = layout.blockOfRoot[model.bodyRoot[idx]];
      if (block >= 0) {
        final firstColumn = layout.rootColumns[block];
        final cols = JacobianLayout.columnsFor(layout.rootModes[block]);
        for (k in 0...cols) {
          if (freedom[firstColumn + k] > ConstraintDiagnosis.FREE_TOLERANCE) {
            moves = true;
            break;
          }
        }
      }
      if (!moves) {
        for (joint in model.bodyChain[idx]) {
          for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
            final col = layout.columnOfDof[model.jointTermDof[term]];
            if (col >= 0 && freedom[col] > ConstraintDiagnosis.FREE_TOLERANCE) {
              moves = true;
              break;
            }
          }
          if (moves) break;
        }
      }
      if (moves) result.push(body.id);
    }
    return result;
  }

  static function computeMovableWhenUnconstrained(bodies:Array<ConstraintBody>, compiled:CompiledConstraintSystem,
      model:KinematicModel):Array<String> {
    final layout = compiled.problem.layout();
    final result:Array<String> = [];
    for (body in bodies) {
      final idx = compiled.bodyIndexById.get(body.id);
      if (idx == null) continue;
      var moves = layout.blockOfRoot[model.bodyRoot[idx]] >= 0;
      if (!moves) {
        for (joint in model.bodyChain[idx]) {
          for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
            if (layout.columnOfDof[model.jointTermDof[term]] >= 0) {
              moves = true;
              break;
            }
          }
          if (moves) break;
        }
      }
      if (moves) result.push(body.id);
    }
    return result;
  }

  internal static function extractPoses(bodies:Array<ConstraintBody>, bodyIndexById:Map<String, Int>,
      snapshot:KinematicSnapshot):Map<String, Transform3> {
    final poses = Map<String, Transform3>();
    for (body in bodies) {
      final idx = bodyIndexById.get(body.id);
      if (idx != null) poses.set(body.id, snapshot.bodyPose(idx));
    }
    return poses;
  }

  internal static function extractJointValues(treeJointMates:Array<ConstraintMate>, model:KinematicModel,
      snapshot:KinematicSnapshot):Map<String, Float> {
    final values = Map<String, Float>();
    for (mate in treeJointMates) {
      final jointIdx = model.jointIndex(mate.id);
      if (jointIdx < 0) continue;
      final kind = model.jointKind[jointIdx];
      if (kind == JointKind.Fixed) continue;
      final raw = snapshot.jointValue(jointIdx);
      final converted = kind == JointKind.Revolute ? raw * RAD_TO_DEG : raw;
      values.set(mate.id, converted);
    }
    return values;
  }
}
