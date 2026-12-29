package materia.kinematics;

import materia.kinematics.AssemblyConstraintSolver.AssemblyConstraintSolveResult;
import materia.kinematics.AssemblyConstraintSolver.CompiledConstraintSystem;
import materia.kinematics.AssemblyConstraintSolver.ConstraintBody;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMate;
import materia.kinematics.AssemblyConstraintSolver.ResolvedSolverSettings;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Optional settings for `AssemblyConstrainedDrag.start`. */
typedef AssemblyConstrainedDragOptions = {
  ?lengthUnit:String,
  ?positionTolerance:Float,
  ?angularTolerance:Float,
  ?maxIterations:Int,
  ?initialDamping:Float,
  ?rankTolerance:Float,
  /** Allow explicitly authored kinematic joints to move within their limits during interactive drag (default true). */
  ?releaseDrivenJoints:Bool,
  /** Optional mate IDs whose kinematic DOFs stay locked during this drag even when `releaseDrivenJoints` is true. */
  ?lockedJoints:Array<String>
}

/** Result of one live constrained-drag update (`AssemblyConstrainedDrag.moveTo`). */
typedef AssemblyConstrainedDragResult = {
  final poses:Map<String, Transform3>;
  final jointValues:Map<String, Float>;
  final grabbedPoint:Vec3;
  final residual:Float;
  final maxPositionError:Float;
  final maxAngularError:Float;
  final targetError:Float;
  final converged:Bool;
  final following:Bool;
  final iterations:Int;
  final message:String;
}

private typedef ConstrainedDragInit = {
  final draggedBodyId:String;
  final grabPointWorld:Vec3;
  final bodies:Array<ConstraintBody>;
  final compiled:CompiledConstraintSystem;
  final settings:ResolvedSolverSettings;
  final pullProblem:KinematicProblem;
  final pullTask:FrameTask;
  final state:KinematicState;
  final snapshot:KinematicSnapshot;
  final defaultMaxIterations:Int;
}

/**
 * Pure-data, kernel-free live constrained viewport drag engine.
 *
 * Starting from a solved rigid-body assembly state, drags a grabbed world point on a movable
 * occurrence toward live cursor targets while strictly honoring all active geometric mates,
 * closed kinematic loops, and joint limits via warm-started two-phase Levenberg-Marquardt:
 * 1. Hard-weighted constraints + soft pull toward `(targetX, targetY, targetZ)`.
 * 2. Hard manifold projection back onto exact mate/loop closures (zero drift).
 */
class AssemblyConstrainedDrag {
  static inline final DEFAULT_DRAG_MAX_ITERATIONS:Int = 40;

  public final draggedBodyId:String;
  public final grabPointWorld:Vec3;

  final bodies:Array<ConstraintBody>;
  final compiled:CompiledConstraintSystem;
  final settings:ResolvedSolverSettings;
  final pullProblem:KinematicProblem;
  final pullTask:FrameTask;
  final snapshot:KinematicSnapshot;
  final workspace:SolverWorkspace = SolverWorkspace();
  final defaultMaxIterations:Int;
  var currentState:KinematicState;

  private function new(init:ConstrainedDragInit) {
    draggedBodyId = init.draggedBodyId;
    grabPointWorld = init.grabPointWorld;
    bodies = init.bodies;
    compiled = init.compiled;
    settings = init.settings;
    pullProblem = init.pullProblem;
    pullTask = init.pullTask;
    currentState = init.state;
    snapshot = init.snapshot;
    defaultMaxIterations = init.defaultMaxIterations;
  }

  /**
   * Initialize a warm-started constrained drag session on `draggedBodyId` at world-space `grabPoint`.
   * Returns `Err` if `draggedBodyId` is unknown or completely immobilized by grounding/fixed mates.
   */
  public static function start(bodies:Array<ConstraintBody>, mates:Array<ConstraintMate>,
      solved:AssemblyConstraintSolveResult, draggedBodyId:String, grabPoint:Vec3,
      ?options:AssemblyConstrainedDragOptions):Result<AssemblyConstrainedDrag, String> {
    if (!Math.isFinite(grabPoint.x) || !Math.isFinite(grabPoint.y) || !Math.isFinite(grabPoint.z)) {
      return Err("Constrained drag grab point must be finite");
    }

    final dragMaxIters = options?.maxIterations ?? DEFAULT_DRAG_MAX_ITERATIONS;
    final settings = AssemblyConstraintSolver.resolveSettings({
      lengthUnit: options?.lengthUnit,
      positionTolerance: options?.positionTolerance,
      angularTolerance: options?.angularTolerance,
      maxIterations: dragMaxIters,
      initialDamping: options?.initialDamping,
      rankTolerance: options?.rankTolerance
    });

    final releaseDriven = options?.releaseDrivenJoints ?? true;
    final lockedSet = Map<String, Bool>();
    final locked = options?.lockedJoints;
    if (locked != null) {
      for (id in locked) lockedSet.set(id, true);
    }

    // Seed bodies at their exact solved poses and kinematic mates at their solved values.
    final seededBodies:Array<ConstraintBody> = [
      for (body in bodies) {
        id: body.id,
        initialPose: solved.poses.get(body.id) ?? body.initialPose,
        grounded: body.grounded,
        ports: body.ports
      }
    ];
    final dragMates:Array<ConstraintMate> = [
      for (mate in mates) {
        id: mate.id,
        fromBody: mate.fromBody,
        fromPort: mate.fromPort,
        toBody: mate.toBody,
        toPort: mate.toPort,
        kind: mate.kind,
        align: mate.align,
        rollDeg: mate.rollDeg,
        offsetX: mate.offsetX,
        offsetY: mate.offsetY,
        offsetZ: mate.offsetZ,
        distance: mate.distance,
        angleDeg: mate.angleDeg,
        axis: mate.axis,
        min: mate.min,
        max: mate.max,
        value: solved.jointValues.get(mate.id) ?? mate.value,
        driven: if (lockedSet.exists(mate.id)) true else if (releaseDriven) false else mate.driven
      }
    ];

    final compiled = AssemblyConstraintSolver.compileSystem(seededBodies, dragMates, settings);
    final bodyIdx = compiled.bodyIndexById.get(draggedBodyId);
    if (bodyIdx == null) return Err('Unknown body "$draggedBodyId"');
    if (!canBodyMove(compiled, bodyIdx)) {
      return Err('Body "$draggedBodyId" is fixed and cannot move');
    }

    final model = compiled.model;
    final state = KinematicState(model);
    final snapshot = KinematicSnapshot(model);
    snapshot.evaluate(state);

    final bodyPose = snapshot.bodyPose(bodyIdx);
    final localGrab = bodyPose.inverse().transformPointVec(grabPoint);
    final offset = Transform3.fromTranslation(localGrab.x, localGrab.y, localGrab.z);
    final pullTask = FrameTask(model, bodyIdx, offset, Transform3.fromTranslation(grabPoint.x, grabPoint.y,
      grabPoint.z), settings.positionTolerance, settings.angularTolerance, {
        positionAxes: FrameTask.ALL_AXES,
        orientation: FrameOrientation.Free,
        name: draggedBodyId
      });
    // Soft pull relative to ClosureTask rows (which are scaled by 1 / tolerance, i.e. ~1e3..1e6x higher).
    pullTask.positionWeight = 1.0;

    final pullProblem = KinematicProblem(model).setActiveDofs(compiled.activeDofs);
    for (id in compiled.freeRoots) {
      final rootIdx = compiled.bodyIndexById.get(id);
      if (rootIdx != null) pullProblem.setRootMotion(rootIdx, RootMotion.Floating);
    }
    for (task in compiled.problem.tasks) pullProblem.add(task);
    pullProblem.add(pullTask);

    return Ok(AssemblyConstrainedDrag({
      draggedBodyId: draggedBodyId,
      grabPointWorld: grabPoint,
      bodies: seededBodies,
      compiled: compiled,
      settings: settings,
      pullProblem: pullProblem,
      pullTask: pullTask,
      state: state,
      snapshot: snapshot,
      defaultMaxIterations: dragMaxIters
    }));
  }

  /** Move the grabbed point toward world `(targetX, targetY, targetZ)` while keeping all mates and loops satisfied. */
  public function moveTo(targetX:Float, targetY:Float, targetZ:Float,
      ?maxIterations:Int):AssemblyConstrainedDragResult {
    if (!Math.isFinite(targetX) || !Math.isFinite(targetY) || !Math.isFinite(targetZ)) {
      return {
        poses: currentPoses(),
        jointValues: currentJointValues(),
        grabbedPoint: grabbedPoint(),
        residual: Math.POSITIVE_INFINITY,
        maxPositionError: Math.POSITIVE_INFINITY,
        maxAngularError: Math.POSITIVE_INFINITY,
        targetError: Math.POSITIVE_INFINITY,
        converged: false,
        following: false,
        iterations: 0,
        message: "Constrained drag target must be finite"
      };
    }

    final iters = maxIterations ?? defaultMaxIterations;
    pullTask.setTarget(Transform3.fromTranslation(targetX, targetY, targetZ));

    final pulled = LevenbergMarquardt.solve(pullProblem, currentState, {
      maxIterations: iters,
      initialDamping: settings.initialDamping,
      rankTolerance: settings.rankTolerance,
      translationScale: compiled.scale,
      workspace: workspace,
      levenberg: true
    });

    var maxPosErr = 0.0;
    var maxAngErr = 0.0;
    var converged = true;
    var totalIters = pulled.iterations;

    if (compiled.model.closureCount() == 0) {
      currentState = pulled.state.copy();
      snapshot.evaluate(currentState);
    } else {
      final held = LevenbergMarquardt.solve(compiled.problem, pulled.state, {
        maxIterations: iters,
        initialDamping: settings.initialDamping,
        rankTolerance: settings.rankTolerance,
        translationScale: compiled.scale,
        workspace: workspace,
        levenberg: true
      });
      totalIters += held.iterations;
      for (task in held.tasks) {
        if (task.positionError > maxPosErr) maxPosErr = task.positionError;
        if (task.orientationError > maxAngErr) maxAngErr = task.orientationError;
      }
      converged = held.converged();
      if (converged) {
        currentState = held.state.copy();
        snapshot.evaluate(currentState);
      }
    }

    final pt = grabbedPoint();
    final dx = pt.x - targetX;
    final dy = pt.y - targetY;
    final dz = pt.z - targetZ;
    final targetError = Math.sqrt(dx * dx + dy * dy + dz * dz);
    final following = converged && targetError <= 1e-3 * compiled.scale;
    final msg = if (following) {
      "Following";
    } else if (converged) {
      'Constrained by mates (${targetError.roundTo(2)} from target)';
    } else {
      "Mates cannot close at target";
    };

    return {
      poses: currentPoses(),
      jointValues: currentJointValues(),
      grabbedPoint: pt,
      residual: Math.max(maxPosErr, maxAngErr),
      maxPositionError: maxPosErr,
      maxAngularError: maxAngErr,
      targetError: targetError,
      converged: converged,
      following: following,
      iterations: totalIters,
      message: msg
    };
  }

  /** Convenience `Vec3` overload for `moveTo`. */
  public function moveToVec(target:Vec3, ?maxIterations:Int):AssemblyConstrainedDragResult {
    return moveTo(target.x, target.y, target.z, maxIterations);
  }

  /** Current world-space position of the grabbed point on the dragged body. */
  public function grabbedPoint():Vec3 {
    final pose = pullTask.currentPose(snapshot);
    return Vec3(pose.x, pose.y, pose.z);
  }

  /** Current world-space poses of every body in the drag system. */
  public function currentPoses():Map<String, Transform3> {
    return AssemblyConstraintSolver.extractPoses(bodies, compiled.bodyIndexById, snapshot);
  }

  /** Current kinematic joint values (degrees for revolute/continuous, length unit for prismatic). */
  public function currentJointValues():Map<String, Float> {
    return AssemblyConstraintSolver.extractJointValues(compiled.treeJointMates, compiled.model, snapshot);
  }

  /** IDs of ungrounded free-root bodies participating in this drag. */
  public function freeRootIds():ReadonlyArray<String> return compiled.freeRoots;

  /** IDs of active tree kinematic mates participating in this drag. */
  public function activeJointIds():Array<String> {
    final ids:Array<String> = [];
    for (mate in compiled.treeJointMates) {
      final dof = compiled.model.dofIndex(mate.id);
      if (dof >= 0 && compiled.activeDofs.contains(dof)) ids.push(mate.id);
    }
    return ids;
  }

  static function canBodyMove(compiled:CompiledConstraintSystem, bodyIdx:Int):Bool {
    final model = compiled.model;
    final root = model.bodyRoot[bodyIdx];
    for (id in compiled.freeRoots) {
      if (compiled.bodyIndexById.get(id) == root) return true;
    }
    for (joint in model.bodyChain[bodyIdx]) {
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
        if (compiled.activeDofs.contains(model.jointTermDof[term])) return true;
      }
    }
    return false;
  }
}
