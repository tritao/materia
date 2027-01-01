package materia.project.authoring;

import materia.component.Blueprint.BlueprintPose;
import materia.kinematics.AssemblyConstrainedDrag;
import materia.kinematics.AssemblyConstrainedDrag.AssemblyConstrainedDragOptions;
import materia.kinematics.AssemblyConstraintSolver.AssemblyConstraintSolveResult;
import materia.kinematics.solve.ConstraintDiagnosis.DiagnosisReport;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Result of one live constrained-drag frame on an `EvaluatedAssembly`. */
typedef ConstrainedAssemblyDragUpdate = {
  final assembly:EvaluatedAssembly;
  final poses:Map<String, BlueprintPose>;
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

private typedef ConstrainedAssemblyDragInit = {
  final baseAssembly:EvaluatedAssembly;
  final occurrenceId:String;
  final grabPoint:Vec3;
  final inner:AssemblyConstrainedDrag;
  final solverIdToMateKey:Map<String, String>;
  final explicitValueMateKeys:Map<String, Bool>;
  final hasClosures:Bool;
  final initialPoses:Map<String, BlueprintPose>;
  final initialJointValues:Map<String, Float>;
}

/**
 * Pure-data, Wasm-GC-safe live constrained drag session on an `EvaluatedAssembly`.
 *
 * Wraps `materia.kinematics.AssemblyConstrainedDrag` with authoring-space `BlueprintPose` conversion,
 * zero-reparse `EvaluatedAssembly` preview updates, and atomic HXON commit source generation
 * (persisting updated kinematic joint values and/or ungrounded free occurrence poses).
 */
class ConstrainedAssemblyDrag {
  public final occurrenceId:String;
  public final grabPoint:Vec3;

  final baseAssembly:EvaluatedAssembly;
  final inner:AssemblyConstrainedDrag;
  final solverIdToMateKey:Map<String, String>;
  final explicitValueMateKeys:Map<String, Bool>;
  final hasClosures:Bool;
  final initialPoses:Map<String, BlueprintPose>;
  final initialJointValues:Map<String, Float>;
  var latestAssembly:EvaluatedAssembly;

  private function new(init:ConstrainedAssemblyDragInit) {
    baseAssembly = init.baseAssembly;
    occurrenceId = init.occurrenceId;
    grabPoint = init.grabPoint;
    inner = init.inner;
    solverIdToMateKey = init.solverIdToMateKey;
    explicitValueMateKeys = init.explicitValueMateKeys;
    hasClosures = init.hasClosures;
    initialPoses = init.initialPoses;
    initialJointValues = init.initialJointValues;
    latestAssembly = init.baseAssembly;
  }

  internal static function begin(assembly:EvaluatedAssembly, occId:String, grabPoint:Vec3,
      ?options:AssemblyConstrainedDragOptions):Result<ConstrainedAssemblyDrag, String> {
    if (assembly.occurrence(occId) == null) return Err('Unknown component #$occId');
    if (!Math.isFinite(grabPoint.x) || !Math.isFinite(grabPoint.y) || !Math.isFinite(grabPoint.z)) {
      return Err("Constrained drag grab point must be finite");
    }

    final built = ComponentAssemblyEval.buildConstraintSystem(assembly.resolved, assembly.mates,
      assembly.resolvedPortFramesByOcc, true);

    final solvedPoses = Map<String, Transform3>();
    final initialPoses = Map<String, BlueprintPose>();
    for (occ in assembly.resolved) {
      solvedPoses.set(occ.id, occ.pose.toTransform3());
      initialPoses.set(occ.id, occ.pose);
    }

    final solvedJoints = Map<String, Float>();
    final initialJointValues = Map<String, Float>();
    final solverIdToMateKey = Map<String, String>();
    final explicitValueMateKeys = Map<String, Bool>();
    var hasGeometricOrLoop = false;
    for (mate in built.mates) {
      final meta = built.metaBySolverId.get(mate.id);
      if (meta == null) continue;
      solverIdToMateKey.set(mate.id, meta.mateKey);
      if (meta.explicitValue) explicitValueMateKeys.set(meta.mateKey, true);
      if (meta.isKinematic) {
        final v = mate.value ?? 0.0;
        solvedJoints.set(mate.id, v);
        initialJointValues.set(meta.mateKey, v);
      } else if (meta.isGeometric) {
        hasGeometricOrLoop = true;
      }
    }

    final seedResult = AssemblyConstraintSolveResult({
      status: "converged",
      converged: true,
      iterations: 0,
      maxResidual: 0.0,
      maxPositionError: 0.0,
      maxAngularError: 0.0,
      poses: solvedPoses,
      jointValues: solvedJoints,
      freeDofs: assembly.freeDofs,
      movableBodies: [for (id in assembly.movableOccurrences) id],
      impliedMates: [],
      conflictingMates: [],
      unsatisfiedMates: [],
      diagnosis: assembly.constraintDiagnosis ?? DiagnosisReport(0, 0, [], [], [], false, []),
      degenerate: false
    });

    final mergedOptions:AssemblyConstrainedDragOptions = {
      lengthUnit: options?.lengthUnit ?? assembly.lengthUnit,
      positionTolerance: options?.positionTolerance,
      angularTolerance: options?.angularTolerance,
      maxIterations: options?.maxIterations,
      initialDamping: options?.initialDamping,
      rankTolerance: options?.rankTolerance,
      releaseDrivenJoints: options?.releaseDrivenJoints ?? true,
      lockedJoints: options?.lockedJoints
    };

    final inner = try AssemblyConstrainedDrag.start(built.bodies, built.mates, seedResult, occId, grabPoint,
      mergedOptions);

    if (!hasGeometricOrLoop && built.mates.length > inner.activeJointIds().length) {
      hasGeometricOrLoop = true;
    }

    return Ok(ConstrainedAssemblyDrag({
      baseAssembly: assembly,
      occurrenceId: occId,
      grabPoint: grabPoint,
      inner: inner,
      solverIdToMateKey: solverIdToMateKey,
      explicitValueMateKeys: explicitValueMateKeys,
      hasClosures: hasGeometricOrLoop,
      initialPoses: initialPoses,
      initialJointValues: initialJointValues
    }));
  }

  /** Move the grabbed world point toward `(targetX, targetY, targetZ)` and return the live updated assembly. */
  public function moveTo(targetX:Float, targetY:Float, targetZ:Float,
      ?maxIterations:Int):ConstrainedAssemblyDragUpdate {
    final step = inner.moveTo(targetX, targetY, targetZ, maxIterations);
    final bpPoses = toBlueprintPoses(step.poses);
    final mappedJoints = mapJointValues(step.jointValues);
    if (step.converged) {
      latestAssembly = ComponentAssemblyExport.withDragPoses(baseAssembly, bpPoses, mappedJoints);
    }
    return {
      assembly: latestAssembly,
      poses: bpPoses,
      jointValues: mappedJoints,
      grabbedPoint: step.grabbedPoint,
      residual: step.residual,
      maxPositionError: step.maxPositionError,
      maxAngularError: step.maxAngularError,
      targetError: step.targetError,
      converged: step.converged,
      following: step.following,
      iterations: step.iterations,
      message: step.message
    };
  }

  /** Convenience `Vec3` overload for `moveTo`. */
  public function moveToVec(target:Vec3, ?maxIterations:Int):ConstrainedAssemblyDragUpdate {
    return moveTo(target.x, target.y, target.z, maxIterations);
  }

  /** Latest zero-reparse preview `EvaluatedAssembly`. */
  public function currentAssembly():EvaluatedAssembly return latestAssembly;

  /** Current solved occurrence poses in authoring coordinates (`BlueprintPose`). */
  public function currentPoses():Map<String, BlueprintPose> return toBlueprintPoses(inner.currentPoses());

  /** Current solved kinematic mate values keyed by canonical mate key. */
  public function currentJointValues():Map<String, Float> return mapJointValues(inner.currentJointValues());

  /** Ungrounded free-root occurrences whose pose moved beyond tolerance from the drag start. */
  public function movedFreeOccurrences(positionTol:Float = 1e-4,
      angleTolRad:Float = 1e-4):Map<String, BlueprintPose> {
    final moved = Map<String, BlueprintPose>();
    final poses = currentPoses();
    for (freeId in inner.freeRootIds()) {
      final after = poses.get(freeId);
      final before = initialPoses.get(freeId);
      if (after == null || before == null) continue;
      if (after.positionError(before) > positionTol || after.rotationErrorRad(before) > angleTolRad) {
        moved.set(freeId, after);
      }
    }
    return moved;
  }

  /** Kinematic mate values that changed beyond `tol` from the drag start, keyed by canonical mate key. */
  public function changedJointValues(tol:Float = 1e-4):Map<String, Float> {
    final changed = Map<String, Float>();
    final coupledDriven = Map<String, Bool>();
    for (c in baseAssembly.couples) coupledDriven.set(c.driven, true);

    var anyExplicit = false;
    for (_ in explicitValueMateKeys.keys()) {
      anyExplicit = true;
      break;
    }

    final current = currentJointValues();
    for (key => val in current) {
      if (coupledDriven.exists(key)) continue;
      if (hasClosures && anyExplicit && !explicitValueMateKeys.exists(key)) continue;
      final before = initialJointValues.get(key) ?? 0.0;
      if (Math.abs(val - before) > tol) {
        changed.set(key, val);
      }
    }
    return changed;
  }

  /**
   * Produce a single validated `.assembly.hxon` source candidate persisting all changed kinematic
   * joint values and/or free occurrence poses from this drag.
   */
  public function buildCommitSource(source:String):Result<String, String> {
    var nextSource = source;
    final jointChanges = changedJointValues();
    var hasJointChanges = false;
    for (_ in jointChanges.keys()) {
      hasJointChanges = true;
      break;
    }
    if (hasJointChanges) {
      nextSource = try ComponentAssembly.setMateValues(nextSource, jointChanges);
    }

    final freeMoved = movedFreeOccurrences();
    final freeIds = ComponentAssemblyEditHelpers.sortedKeys(freeMoved);
    for (occId in freeIds) {
      final pose = freeMoved.get(occId);
      if (pose == null) continue;
      final euler = pose.toEulerDeg();
      final hasRot = Math.abs(euler.yaw) > 1e-6 || Math.abs(euler.pitch) > 1e-6 || Math.abs(euler.roll) > 1e-6;
      nextSource = if (hasRot) {
        try ComponentAssembly.setPose(nextSource, occId, pose.ox, pose.oy, pose.oz, {
          yaw: euler.yaw,
          pitch: euler.pitch,
          roll: euler.roll
        });
      } else {
        try ComponentAssembly.setPose(nextSource, occId, pose.ox, pose.oy, pose.oz);
      };
      final origOcc = baseAssembly.occurrence(occId);
      if (origOcc != null && origOcc.grounded == null) {
        nextSource = try ComponentAssemblyComponentEdits.setGrounded(nextSource, occId, false);
      }
    }

    return Ok(nextSource);
  }

  function toBlueprintPoses(raw:Map<String, Transform3>):Map<String, BlueprintPose> {
    final out = Map<String, BlueprintPose>();
    for (occId => t in raw) {
      out.set(occId, BlueprintPose.fromTransform3(t));
    }
    return out;
  }

  function mapJointValues(raw:Map<String, Float>):Map<String, Float> {
    final out = Map<String, Float>();
    for (solverId => val in raw) {
      final key = solverIdToMateKey.get(solverId) ?? solverId;
      out.set(key, val);
    }
    return out;
  }
}
