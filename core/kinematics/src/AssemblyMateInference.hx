package materia.kinematics;

import materia.kinematics.AssemblyConstraintSolver.AssemblyConstraintOptions;
import materia.kinematics.AssemblyConstraintSolver.AssemblyConstraintSolveResult;
import materia.kinematics.AssemblyConstraintSolver.ConstraintBody;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMate;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMateKind;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Kinematic joint kind automatically inferred from a free body's 1-DOF geometric mate null space. */
enum abstract InferredJointKind(String) from String to String {
  var Revolute = "revolute";
  var Prismatic = "prismatic";
}

/** Data record used to construct an `InferredMateJoint`. */
typedef InferredMateJointData = {
  final id:String;
  final kind:InferredJointKind;
  final parentBody:String;
  final childBody:String;
  final pivot:Vec3;
  final axis:Vec3;
  final parentPivot:Vec3;
  final parentAxis:Vec3;
  final childPivot:Vec3;
  final childAxis:Vec3;
  final mateIds:Array<String>;
}

/**
 * A 1-DOF kinematic joint (`Revolute` or `Prismatic`) inferred purely from the rigid-body
 * null space of geometric mates holding `childBody` to a single `parentBody`.
 */
class InferredMateJoint {
  public final id:String;
  public final kind:InferredJointKind;
  public final parentBody:String;
  public final childBody:String;
  /** World-space point on the joint axis (in assembly length units). */
  public final pivot:Vec3;
  /** World-space unit direction of the joint axis. */
  public final axis:Vec3;
  /** Parent-body-local point on the joint axis (in assembly length units). */
  public final parentPivot:Vec3;
  /** Parent-body-local unit direction of the joint axis. */
  public final parentAxis:Vec3;
  /** Child-body-local point on the joint axis (in assembly length units). */
  public final childPivot:Vec3;
  /** Child-body-local unit direction of the joint axis. */
  public final childAxis:Vec3;
  /** Mate IDs whose combined geometric constraints produce this inferred joint. */
  public final mateIds:ReadonlyArray<String>;

  public function new(data:InferredMateJointData) {
    id = data.id;
    kind = data.kind;
    parentBody = data.parentBody;
    childBody = data.childBody;
    pivot = data.pivot;
    axis = data.axis;
    parentPivot = data.parentPivot;
    parentAxis = data.parentAxis;
    childPivot = data.childPivot;
    childAxis = data.childAxis;
    mateIds = data.mateIds;
  }
}

/** Per-body null-space freedom classification returned by `AssemblyMateInference.inferBody`. */
typedef BodyFreedomInference = {
  final bodyId:String;
  final parentBody:Null<String>;
  final freeDofs:Int;
  final joint:Null<InferredMateJoint>;
  final reason:String;
  final mateIds:ReadonlyArray<String>;
}

/**
 * Pure-data, kernel-free mate-to-joint inference engine.
 *
 * For any ungrounded free body mated to a single parent body via geometric mates, computes the
 * 6-DOF rigid-body null space of its active mate Jacobian rows (holding all other bodies still):
 * - `nullity == 1` with pure rotation (`|omega| > 0`, `|pitch| ≈ 0`) -> `InferredJointKind.Revolute`
 *   with exact world/parent/child pivot and unit axis (e.g. `planar + coaxial -> revolute`).
 * - `nullity == 1` with pure translation (`|omega| ≈ 0`, `|v| > 0`) -> `InferredJointKind.Prismatic`
 *   with exact unit slide axis (e.g. `2x non-parallel planar -> prismatic`).
 * - `nullity == 0` (e.g. `fixed`/`coincident`) or `nullity >= 2` (e.g. `coaxial` alone) -> no
 *   1-DOF inferred joint; `inferBody` still reports the exact `freeDofs` count and reason.
 */
class AssemblyMateInference {
  /** Relative eigenvalue threshold of scaled `J^T J` below which a mode counts as free (sv ratio 1e-6). */
  static inline final NULL_RATIO:Float = 1e-12;
  /** Maximum screw pitch per radian (as a fraction of assembly scale) still accepted as pure rotation. */
  static inline final PITCH_RATIO:Float = 1e-6;

  /** Infer all unambiguous 1-DOF geometric-mate joints from a converged `AssemblyConstraintSolveResult`. */
  public static function inferFromResult(bodies:Array<ConstraintBody>, mates:Array<ConstraintMate>,
      result:AssemblyConstraintSolveResult, ?options:AssemblyConstraintOptions):Array<InferredMateJoint> {
    if (!result.converged) return [];
    return inferAll(bodies, mates, result.poses, options);
  }

  /** Infer all unambiguous 1-DOF geometric-mate joints at solved `poses`. */
  public static function inferAll(bodies:Array<ConstraintBody>, mates:Array<ConstraintMate>,
      poses:Map<String, Transform3>, ?options:AssemblyConstraintOptions):Array<InferredMateJoint> {
    final inferred:Array<InferredMateJoint> = [];
    final bodyIndexById = Map<String, Int>();
    final bodyById = Map<String, ConstraintBody>();
    for (i in 0...bodies.length) {
      bodyIndexById.set(bodies[i].id, i);
      bodyById.set(bodies[i].id, bodies[i]);
    }

    // Track emitted edges so two ungrounded bodies mated only to each other never emit a 2-cycle.
    final emittedPairs = Map<String, Bool>();
    for (i in 0...bodies.length) {
      final body = bodies[i];
      if (body.grounded) continue;
      final report = inferBody(bodies, mates, poses, body.id, options);
      final joint = report.joint;
      if (joint == null) continue;

      final parent = bodyById.get(joint.parentBody);
      if (parent != null && !parent.grounded) {
        final pairKey = joint.parentBody < joint.childBody
          ? '${joint.parentBody}\n${joint.childBody}'
          : '${joint.childBody}\n${joint.parentBody}';
        if (emittedPairs.exists(pairKey)) continue;
        // Prefer making the later-declared body the child when both endpoints are ungrounded.
        final parentIdx = bodyIndexById.get(joint.parentBody) ?? -1;
        if (parentIdx > i && hasSingleMateNeighbor(mates, joint.parentBody, joint.childBody)) continue;
        emittedPairs.set(pairKey, true);
      }

      inferred.push(joint);
    }
    return inferred;
  }

  /**
   * Inspect the 6-DOF rigid-body null space of `bodyId` under its incident geometric mates (holding
   * all other bodies still) and classify it as a 1-DOF `Revolute` or `Prismatic` joint when applicable.
   */
  public static function inferBody(bodies:Array<ConstraintBody>, mates:Array<ConstraintMate>,
      poses:Map<String, Transform3>, bodyId:String, ?options:AssemblyConstraintOptions):BodyFreedomInference {
    final bodyById = Map<String, ConstraintBody>();
    for (b in bodies) bodyById.set(b.id, b);

    final childBody = bodyById.get(bodyId);
    if (childBody == null) {
      return {
        bodyId: bodyId,
        parentBody: null,
        freeDofs: 0,
        joint: null,
        reason: 'Unknown body "$bodyId"',
        mateIds: []
      };
    }
    if (childBody.grounded) {
      return {
        bodyId: bodyId,
        parentBody: null,
        freeDofs: 0,
        joint: null,
        reason: '"$bodyId" is grounded',
        mateIds: []
      };
    }

    final incident:Array<ConstraintMate> = [];
    for (mate in mates) {
      if (mate.fromBody == mate.toBody) continue;
      if (mate.fromBody == bodyId || mate.toBody == bodyId) incident.push(mate);
    }
    if (incident.length == 0) {
      return {
        bodyId: bodyId,
        parentBody: null,
        freeDofs: 6,
        joint: null,
        reason: '"$bodyId" has no mates',
        mateIds: []
      };
    }

    final allIds = [for (m in incident) m.id];
    var parentId:Null<String> = null;
    for (mate in incident) {
      if (isExplicitKinematicKind(mate.kind)) {
        return {
          bodyId: bodyId,
          parentBody: null,
          freeDofs: 0,
          joint: null,
          reason: '"$bodyId" already has an explicit kinematic mate "${mate.id}"',
          mateIds: allIds
        };
      }
      final other = mate.fromBody == bodyId ? mate.toBody : mate.fromBody;
      if (parentId == null) {
        parentId = other;
      } else if (parentId != other) {
        return {
          bodyId: bodyId,
          parentBody: null,
          freeDofs: -1,
          joint: null,
          reason: '"$bodyId" is mated to more than one body',
          mateIds: allIds
        };
      }
    }

    if (parentId == null) {
      return {
        bodyId: bodyId,
        parentBody: null,
        freeDofs: 6,
        joint: null,
        reason: '"$bodyId" has no valid parent body',
        mateIds: allIds
      };
    }

    final parentBody = bodyById.get(parentId);
    if (parentBody == null) {
      return {
        bodyId: bodyId,
        parentBody: null,
        freeDofs: 6,
        joint: null,
        reason: 'Parent body "$parentId" not found',
        mateIds: allIds
      };
    }

    final settings = AssemblyConstraintSolver.resolveSettings(options);
    final scale = AssemblyConstraintSolver.characteristicScale(bodies);
    final parentPose = poses.get(parentId) ?? parentBody.initialPose;
    final childPose = poses.get(bodyId) ?? childBody.initialPose;

    final builder = KinematicModelBuilder();
    final parentIdx = builder.addBody(parentId);
    final childIdx = builder.addBody(bodyId);
    builder.setRootPose(parentIdx, parentPose);
    builder.setRootPose(childIdx, childPose);

    final validMates:Array<ConstraintMate> = [];
    final validMateIds:Array<String> = [];
    var frameCounter = 0;
    for (mate in incident) {
      final fromIsParent = mate.fromBody == parentId;
      final fromIdx = fromIsParent ? parentIdx : childIdx;
      final toIdx = fromIsParent ? childIdx : parentIdx;
      final fromPortT = (fromIsParent ? parentBody : childBody).ports.get(mate.fromPort);
      final toPortT = (fromIsParent ? childBody : parentBody).ports.get(mate.toPort);
      if (fromPortT == null || toPortT == null) continue;
      final closureIdx = AssemblyConstraintSolver.addClosureMate({
        builder: builder,
        mate: mate,
        fromIdx: fromIdx,
        toIdx: toIdx,
        fromPortT: fromPortT,
        toPortT: toPortT,
        framePrefix: 'inf_${frameCounter++}'
      });
      if (closureIdx >= 0) {
        validMates.push(mate);
        validMateIds.push(mate.id);
      }
    }

    if (validMates.length == 0) {
      return {
        bodyId: bodyId,
        parentBody: parentId,
        freeDofs: 6,
        joint: null,
        reason: '"$bodyId" has no resolved mate ports',
        mateIds: []
      };
    }

    final model = builder.build();
    final problem = KinematicProblem(model).setActiveDofs([]);
    problem.setRootMotion(childIdx, RootMotion.Floating);
    for (c in 0...model.closureCount()) {
      problem.add(ClosureTask(model, c, settings.positionTolerance, settings.angularTolerance));
    }

    final rows = problem.rowCount();
    final width = problem.layout().width;
    final residual = [for (_ in 0...rows) 0.0];
    final jacobian = [for (_ in 0...(rows * width)) 0.0];
    problem.evaluate(KinematicState(model), KinematicSnapshot(model), residual, jacobian);

    // Build scaled 6x6 normal matrix N = S * J^T * J * S over (v / scale, omega).
    final normal = [for (_ in 0...36) 0.0];
    for (i in 0...6) {
      final si = i < 3 ? scale : 1.0;
      for (j in 0...6) {
        final sj = j < 3 ? scale : 1.0;
        var sum = 0.0;
        for (r in 0...rows) sum += jacobian[r * width + i] * jacobian[r * width + j];
        normal[i * 6 + j] = sum * si * sj;
      }
    }

    final eigen = symmetricEigen6(normal);
    var largest = 0.0;
    for (value in eigen.values) {
      if (value > largest) largest = value;
    }
    final threshold = NULL_RATIO * Math.max(largest, 1e-300);
    final freeIndices = [for (k in 0...6) if (eigen.values[k] <= threshold) k];

    if (freeIndices.length == 0) {
      return {
        bodyId: bodyId,
        parentBody: parentId,
        freeDofs: 0,
        joint: null,
        reason: 'Mates fix "$bodyId" completely',
        mateIds: validMateIds
      };
    }
    if (freeIndices.length != 1) {
      return {
        bodyId: bodyId,
        parentBody: parentId,
        freeDofs: freeIndices.length,
        joint: null,
        reason: 'Mates leave "$bodyId" ${freeIndices.length} free motions, not one',
        mateIds: validMateIds
      };
    }

    final k = freeIndices[0];
    final vx = eigen.vectors[0 * 6 + k] * scale;
    final vy = eigen.vectors[1 * 6 + k] * scale;
    final vz = eigen.vectors[2 * 6 + k] * scale;
    final wx = eigen.vectors[3 * 6 + k];
    final wy = eigen.vectors[4 * 6 + k];
    final wz = eigen.vectors[5 * 6 + k];

    final turn = Math.sqrt(wx * wx + wy * wy + wz * wz);
    final slide = Math.sqrt(vx * vx + vy * vy + vz * vz);
    final invParent = parentPose.inverse();
    final invChild = childPose.inverse();

    if (turn <= 1e-9 * Math.max(1.0, slide / scale)) {
      if (slide <= 1e-12) {
        return {
          bodyId: bodyId,
          parentBody: parentId,
          freeDofs: 0,
          joint: null,
          reason: 'Degenerate zero null-space vector for "$bodyId"',
          mateIds: validMateIds
        };
      }
      final axis = canonicalizeAxis(Vec3(vx / slide, vy / slide, vz / slide), null);
      final pivot = Vec3(childPose.x, childPose.y, childPose.z);
      final joint = InferredMateJoint({
        id: 'inferred_$bodyId',
        kind: InferredJointKind.Prismatic,
        parentBody: parentId,
        childBody: bodyId,
        pivot: pivot,
        axis: axis,
        parentPivot: invParent.transformPointVec(pivot),
        parentAxis: normalizeVec(invParent.transformVectorVec(axis)),
        childPivot: invChild.transformPointVec(pivot),
        childAxis: normalizeVec(invChild.transformVectorVec(axis)),
        mateIds: validMateIds
      });
      return {
        bodyId: bodyId,
        parentBody: parentId,
        freeDofs: 1,
        joint: joint,
        reason: "",
        mateIds: validMateIds
      };
    }

    final rawAxis = Vec3(wx / turn, wy / turn, wz / turn);
    final pitch = (vx * rawAxis.x + vy * rawAxis.y + vz * rawAxis.z) / turn;
    if (Math.abs(pitch) > PITCH_RATIO * scale) {
      return {
        bodyId: bodyId,
        parentBody: parentId,
        freeDofs: 1,
        joint: null,
        reason: 'Mates leave "$bodyId" a screw motion, not a pure rotation or translation',
        mateIds: validMateIds
      };
    }

    // Closest point on the rotation axis to the child origin: p = o + (omega x v) / |omega|^2.
    final cx = wy * vz - wz * vy;
    final cy = wz * vx - wx * vz;
    final cz = wx * vy - wy * vx;
    final turnSq = turn * turn;
    final pivot = Vec3(childPose.x + cx / turnSq, childPose.y + cy / turnSq, childPose.z + cz / turnSq);

    final refAxis = preferredReferenceAxis(validMates, parentBody, parentPose, childBody, childPose);
    final axis = canonicalizeAxis(rawAxis, refAxis);

    final joint = InferredMateJoint({
      id: 'inferred_$bodyId',
      kind: InferredJointKind.Revolute,
      parentBody: parentId,
      childBody: bodyId,
      pivot: pivot,
      axis: axis,
      parentPivot: invParent.transformPointVec(pivot),
      parentAxis: normalizeVec(invParent.transformVectorVec(axis)),
      childPivot: invChild.transformPointVec(pivot),
      childAxis: normalizeVec(invChild.transformVectorVec(axis)),
      mateIds: validMateIds
    });
    return {
      bodyId: bodyId,
      parentBody: parentId,
      freeDofs: 1,
      joint: joint,
      reason: "",
      mateIds: validMateIds
    };
  }

  static function isExplicitKinematicKind(kind:ConstraintMateKind):Bool {
    return kind == ConstraintMateKind.Prismatic || kind == ConstraintMateKind.Revolute
      || kind == ConstraintMateKind.Continuous;
  }

  static function hasSingleMateNeighbor(mates:Array<ConstraintMate>, bodyId:String, expectedNeighbor:String):Bool {
    var count = 0;
    for (mate in mates) {
      if (mate.fromBody == mate.toBody) continue;
      if (mate.fromBody != bodyId && mate.toBody != bodyId) continue;
      final other = mate.fromBody == bodyId ? mate.toBody : mate.fromBody;
      if (other != expectedNeighbor) return false;
      count++;
    }
    return count > 0;
  }

  static function preferredReferenceAxis(mates:Array<ConstraintMate>, parentBody:ConstraintBody,
      parentPose:Transform3, childBody:ConstraintBody, childPose:Transform3):Null<Vec3> {
    for (mate in mates) {
      if (mate.kind != ConstraintMateKind.Coaxial && mate.kind != ConstraintMateKind.Planar) continue;
      final isParentFrom = mate.fromBody == parentBody.id;
      final body = isParentFrom ? parentBody : childBody;
      final pose = isParentFrom ? parentPose : childPose;
      final portT = body.ports.get(mate.fromPort);
      if (portT == null) continue;
      final localAxis = mate.axis ?? Vec3(0.0, 0.0, 1.0);
      final worldPort = pose.compose(portT);
      return normalizeVec(worldPort.transformVectorVec(localAxis));
    }
    return null;
  }

  static function canonicalizeAxis(raw:Vec3, reference:Null<Vec3>):Vec3 {
    final unit = normalizeVec(raw);
    if (reference != null) {
      final dot = unit.x * reference.x + unit.y * reference.y + unit.z * reference.z;
      if (Math.abs(dot) > 1e-3) {
        return dot < 0.0 ? Vec3(-unit.x, -unit.y, -unit.z) : unit;
      }
    }
    if (Math.abs(unit.z) > 1e-6) {
      return unit.z < 0.0 ? Vec3(-unit.x, -unit.y, -unit.z) : unit;
    }
    if (Math.abs(unit.y) > 1e-6) {
      return unit.y < 0.0 ? Vec3(-unit.x, -unit.y, -unit.z) : unit;
    }
    return unit.x < 0.0 ? Vec3(-unit.x, -unit.y, -unit.z) : unit;
  }

  static function normalizeVec(v:Vec3):Vec3 {
    final len = Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    if (!Math.isFinite(len) || len <= 1e-12) return Vec3(0.0, 0.0, 1.0);
    return Vec3(v.x / len, v.y / len, v.z / len);
  }

  /** Cyclic Jacobi eigensolver for a symmetric 6x6 row-major matrix; columns of `vectors` are unit eigenvectors. */
  static function symmetricEigen6(matrix:Array<Float>):{values:Array<Float>, vectors:Array<Float>} {
    final n = 6;
    final a = matrix.copy();
    final vectors = [for (i in 0...(n * n)) i % (n + 1) == 0 ? 1.0 : 0.0];
    for (_ in 0...100) {
      var off = 0.0;
      for (p in 0...n) {
        for (q in (p + 1)...n) {
          final v = a[p * n + q];
          off += v * v;
        }
      }
      if (off <= 1e-30) break;
      for (p in 0...n) {
        for (q in (p + 1)...n) {
          final apq = a[p * n + q];
          if (Math.abs(apq) <= 1e-300) continue;
          final theta = (a[q * n + q] - a[p * n + p]) / (2.0 * apq);
          final sign = theta >= 0.0 ? 1.0 : -1.0;
          final t = sign / (Math.abs(theta) + Math.sqrt(theta * theta + 1.0));
          final c = 1.0 / Math.sqrt(t * t + 1.0);
          final s = t * c;
          for (k in 0...n) {
            final akp = a[k * n + p];
            final akq = a[k * n + q];
            a[k * n + p] = c * akp - s * akq;
            a[k * n + q] = s * akp + c * akq;
          }
          for (k in 0...n) {
            final apk = a[p * n + k];
            final aqk = a[q * n + k];
            a[p * n + k] = c * apk - s * aqk;
            a[q * n + k] = s * apk + c * aqk;
          }
          for (k in 0...n) {
            final vkp = vectors[k * n + p];
            final vkq = vectors[k * n + q];
            vectors[k * n + p] = c * vkp - s * vkq;
            vectors[k * n + q] = s * vkp + c * vkq;
          }
        }
      }
    }
    return {
      values: [for (i in 0...n) a[i * n + i]],
      vectors: vectors
    };
  }
}
