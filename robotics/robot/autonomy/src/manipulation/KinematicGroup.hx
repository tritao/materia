package materia.robot.manipulation;

import materia.kinematics.DampedLeastSquares;
import materia.kinematics.DofDampingTask;
import materia.kinematics.FrameTask;
import materia.kinematics.FrameVelocityTask;
import materia.kinematics.JacobianLayout;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.KinematicStatus;
import materia.kinematics.LevenbergMarquardt;
import materia.kinematics.PostureTask;
import materia.kinematics.PrioritizedSolver;
import materia.kinematics.RootDampingTask;
import materia.kinematics.RootMotion;
import materia.kinematics.SolverWorkspace;
import materia.kinematics.SwivelTask;
import materia.robot.core.JointTarget;
import materia.robot.kinematics.RobotKinematics;
import materia.robot.manipulation.IkOptions.IkMethod;
import materia.robot.model.Frame;
import materia.robot.model.FrameId;
import materia.robot.model.Joint;
import materia.robot.model.JointId;
import materia.robot.model.LinkId;
import materia.robot.model.RobotModel;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.thread.ThreadLocal;

/** Typed inverse-kinematics outcomes returned by `KinematicGroup.trySolveIK`. */
enum IkError {
  InvalidInput(message:String);
  SolverFailure(message:String);
  NotConverged(result:IKResult);
}

/** Human-readable formatting helpers for `IkError`. */
class IkErrors {
  public static function format(error:IkError):String return switch error {
    case InvalidInput(message): message;
    case SolverFailure(message): message;
    case NotConverged(result): 'Inverse kinematics did not converge (${result.status})';
  };
}

/** Optional swivel, external-axis damping, compiled kinematics, and profile for KinematicGroup. */
typedef KinematicGroupOptions = {
  ?swivel:ArmSwivel,
  ?externalAxes:Array<JointId>,
  ?externalWeight:Float,
  ?compiled:KinematicModel,
  ?profile:materia.robot.profile.RobotProfile
}

/**
 * The joints that move a tool, solved together: those from `rootLink` to
 * the link carrying the `flangeFrame` (a rail under an arm, then the arm),
 * and with a `workFrame`, those from `rootLink` to it (a positioner holding
 * the workpiece). Kinematics run on the whole robot compiled by
 * `RobotKinematics`, so joint couplings apply; robot DOFs outside the group
 * stay at their defaults.
 *
 * Every pose, Jacobian and IK target is expressed in the group's reference
 * frame: the work frame when there is one (so a path on the workpiece stays
 * on it however the positioner turns it), else the root link's frame.
 * `Manipulator` is the common case: a fixed arm, poses in its base frame.
 *
 * `q` holds the flange path's DOFs (base first), then the work path's that
 * the flange path does not share; each is a movable joint driving its own
 * DOF or the leader of a coupled one. External axes (the work path's
 * joints, plus any named `externalAxes`) are damped in every solve, so they
 * move for what the arm cannot do alone; the damping shapes the steps,
 * never the answer.
 *
 * A redundant arm has a `swivel` naming its extra motion: given, or for a
 * 7-DOF arm (external axes aside) by default through the pivots of its 2nd,
 * 4th and 6th joints.
 *
 * One solve entry point, `solve`, takes its settings as `IkOptions`
 * (tracking or reaching, TCP or flange target, swivel, posture, moving base).
 * The group itself never changes once built; what an evaluation writes
 * (the model state, its snapshot, solver scratch) is `KinematicGroupData`.
 * Each query takes the data to work in, by default this thread's own, so a
 * group can be shared between threads (a planner and the frame loop).
 */
class KinematicGroup {
  /** The whole robot, compiled. */
  public final model:KinematicModel;
  public final flangeLink:LinkId;
  /** Frame poses are expressed in; null for the root link's frame. */
  public final workFrame:Null<FrameId>;
  public final flangeTTcp:Transform3;
  /** The group DOFs' driving joints and their limits, in `q` order. */
  public final group:JointGroup;
  /** True for each group DOF that is an external axis (damped), in `q` order. */
  public final external:Array<Bool>;
  /** How the swivel (elbow) angle of a redundant arm is measured; null when none is defined. */
  public final swivel:Null<ArmSwivel>;
  /** Weight of an external axis's step damping, in the units of the tool task (1 m weighs like 1 rad). */
  public final externalWeight:Float;

  public final profile:materia.robot.profile.RobotProfile;
  final path:Array<Joint>;
  final dofs:Array<Int>;
  final jointModelIndices:Array<Int>;
  final layout:JacobianLayout;
  final flangeBody:Int;
  final flangeFrameIndex:Int;
  final rootBody:Int;
  /** Reference frame: a body and the frame's pose on it. */
  final referenceBody:Int;
  final referenceOffset:Transform3;
  final damping:Array<Float>;
  final swivelBodies:Array<Int> = [];
  final swivelPoints:Array<Vec3> = [];
  var swivelReference:Null<Vec3> = null;

  /**
   * `options.externalAxes` names further joints on the flange path to treat as
   * external (a rail under the arm); the work path's joints always are.
   */
  public function new(public final robot:RobotModel,
      public final rootLink:LinkId,
      public final flangeFrame:FrameId,
      ?workFrame:FrameId,
      ?flangeTTcp:Transform3,
      ?options:KinematicGroupOptions) {
    final swivel = options?.swivel;
    final externalAxes = options?.externalAxes;
    final externalWeight = options?.externalWeight ?? 0.3;
    final compiled = options?.compiled;
    final profile = options?.profile;
    if (robot == null) throw "A kinematic group requires a robot model";
    this.profile = profile ?? materia.robot.profile.RobotProfile();
    if (!(externalWeight >= 0.0) || !Math.isFinite(externalWeight)) throw "External axis weight must be non-negative";
    final flange = frameOf(robot, flangeFrame);
    this.model = compiled ?? RobotKinematics.compile(robot);
    this.flangeLink = flange.link.id;
    this.workFrame = workFrame;
    this.flangeTTcp = flangeTTcp ?? Transform3.identity();
    this.externalWeight = externalWeight;
    rootBody = model.bodyIndex(rootLink);
    if (rootBody < 0) throw 'Kinematic group root link "$rootLink" is not part of the model';
    flangeBody = model.bodyIndex(flangeLink);
    flangeFrameIndex = model.frameIndex(flangeFrame);
    path = walk(robot, rootLink, flangeLink);

    dofs = [];
    external = [];
    final named = externalAxes ?? ExternalAxes.derive(robot, rootLink, flangeFrame);
    for (joint in path) appendDof(model, dofs, external, joint, named.contains(joint.id));
    for (id in named) {
      var found = false;
      for (joint in path) {
        if (joint.id == id) found = true;
      }
      if (!found) throw 'External axis "$id" is not on the path to the flange';
    }
    if (workFrame != null) {
      final work = frameOf(robot, workFrame);
      for (joint in walk(robot, rootLink, work.link.id)) appendDof(model, dofs, external, joint, true);
      final index = model.frameIndex(workFrame);
      referenceBody = model.frameBody[index];
      referenceOffset = model.frameTransform(index);
    } else {
      referenceBody = rootBody;
      referenceOffset = Transform3.identity();
    }
    if (dofs.length == 0) throw 'Nothing moves the tool of "$flangeFrame" from "$rootLink"';
    layout = JacobianLayout(model, dofs);
    final drivers:Array<Joint> = [for (dof in dofs) findJoint(robot, model.dofId(dof))];
    group = JointGroup([for (joint in drivers) joint.id], [for (joint in drivers) joint.limits]);
    jointModelIndices = [for (joint in drivers) robot.joints.indexOf(joint)];
    damping = [for (_ in 0...model.dofCount()) 0.0];
    for (i in 0...dofs.length) {
      if (external[i]) damping[dofs[i]] = externalWeight;
    }

    final arm = [for (i in 0...drivers.length) if (!external[i]) drivers[i]];
    this.swivel = swivel ?? (if (arm.length == 7) ArmSwivel.throughJoints(arm[1], arm[3], arm[5]) else null);
    if (this.swivel != null) {
      final definition:ArmSwivel = this.swivel;
      for (link in [definition.shoulderLink, definition.elbowLink, definition.wristLink]) {
        final body = model.bodyIndex(link);
        if (body < 0) throw 'Arm swivel link "$link" is not part of the model';
        swivelBodies.push(body);
      }
      for (point in [definition.shoulder, definition.elbow, definition.wrist]) {
        swivelPoints.push(Vec3(point.x,
          point.y,
          point.z));
      }
      // The reference is given in the root link's frame, which the arm does not move.
      final initial = KinematicSnapshot(model);
      initial.evaluate(KinematicState(model));
      final r = definition.reference;
      final root = initial.bodyPose(rootBody);
      final tip = root.compose(Transform3.fromTranslation(r.x, r.y, r.z));
      swivelReference = Vec3(tip.x - root.x, tip.y - root.y, tip.z - root.z);
    }
  }

  public function dofCount():Int return dofs.length;

  public function jointIds():ReadonlyArray<JointId> return group.jointIds;

  /** The runtime (compiled `RobotModel.joints`) index of each group DOF's driving joint, in `q` order. */
  public function jointIndices():ReadonlyArray<Int> return jointModelIndices;

  /** Every joint from the root link to the flange link (fixed ones included), root first. */
  public function pathJoints():ReadonlyArray<Joint> return path;

  /** True when an arm has more DOFs than a tool pose fixes and a swivel names the extra one. */
  public function redundant():Bool {
    var arm = 0;
    for (value in external) {
      if (!value) arm++;
    }
    return swivel != null && arm > 6;
  }

  /**
   * How the robot's base may move in a solve with `IkOptions.rootPose`:
   * `Floating` for a `floatingBase` robot, `Planar` (x, y, yaw on the floor)
   * for a `mobileBase` one, `Fixed` otherwise. Planar treats the base as able
   * to reach any floor pose, which is right for deciding where to stand, not
   * for instantaneous motion of a differential drive.
   */
  public function baseMotion():RootMotion return if (robot.floatingBase) RootMotion.Floating
    else if (profile.mobileBase != null) RootMotion.Planar else RootMotion.Fixed;

  /** Each thread's working data for the groups it evaluated most recently, the latest first. */
  @:threadScoped("per-thread state via ThreadLocal")
  static final threadData = ThreadLocal<Array<KinematicGroupData>>();
  static inline final THREAD_CACHED_GROUPS = 8;

  /**
   * This thread's working data for the group: what every query uses unless given its own. Kept for
   * the few groups the thread used last; one evicted and needed again starts afresh, which no
   * query notices, as each writes the state it reads.
   */
  public function threadLocalData():KinematicGroupData {
    var cache = threadData.value;
    if (cache == null) {
      cache = [];
      threadData.value = cache;
    }
    for (i in 0...cache.length) {
      final found = cache[i];
      if (found.group != this) continue;
      if (i > 0) {
        cache.splice(i, 1);
        cache.unshift(found);
      }
      return found;
    }
    final created = newData();
    cache.unshift(created);
    if (cache.length > THREAD_CACHED_GROUPS) cache.pop();
    return created;
  }

  /** Fresh working data for the group, for a caller that keeps its own (a planner, a hot loop). */
  public function newData():KinematicGroupData return KinematicGroupData(this,
    swivel == null ? null : swivelTask(0.0, 1.0, false));

  /** The flange's pose in the reference frame. */
  public function forwardKinematics(q:Array<Float>, ?data:KinematicGroupData):Transform3 {
    final d = evaluate(q, data);
    return referencePose(d).inverse().compose(d.snapshot.framePose(flangeFrameIndex));
  }

  /**
   * The poses of the bodies of `links` in the reference frame at joint values `q`, in one evaluation: for placing what
   * the links carry (collision hulls) as the arm moves.
   */
  public function linkPoses(q:Array<Float>, links:Array<LinkId>, ?data:KinematicGroupData):Array<Transform3> {
    final d = evaluate(q, data);
    final inverse = referencePose(d).inverse();
    return [for (link in links) {
      final body = model.bodyIndex(link);
      if (body < 0) throw 'Link "$link" is not part of the model';
      inverse.compose(d.snapshot.bodyPose(body));
    }];
  }

  /** Whether the link moves when one of the group's joints does (it is carried by such a joint, however far out). */
  public function moves(link:LinkId):Bool {
    final body = model.bodyIndex(link);
    if (body < 0) throw 'Link "$link" is not part of the model';
    for (joint in model.bodyChain[body]) {
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
        if (model.jointTermScale[term] != 0.0
          && dofs.contains(model.jointTermDof[term])) {
          return true;
        }
      }
    }
    return false;
  }

  /** The tool centre point's pose in the reference frame (the flange composed with `flange_T_tcp`). */
  public function tcpPose(q:Array<Float>,
      ?data:KinematicGroupData):Transform3 return forwardKinematics(q, data).compose(flangeTTcp);

  /** The work frame's pose in the root link's frame (the root link's own pose without a work frame). */
  public function workPose(q:Array<Float>, ?data:KinematicGroupData):Transform3 {
    final d = evaluate(q, data);
    return d.snapshot.bodyPose(rootBody).inverse().compose(referencePose(d));
  }

  /** Geometric Jacobian at the flange, 6 x n (rows 0..2 linear, 3..5 angular), in the reference frame. */
  public function jacobian(q:Array<Float>, ?data:KinematicGroupData):Array<Array<Float>> {
    final flat = pointJacobian(q, Vec3.zero(), data);
    final n = dofs.length;
    return [for (row in 0...6) [for (column in 0...n) flat[row * n + column]]];
  }

  /**
   * As `jacobian`, flat row-major, for the point `flangeTPoint` on the
   * flange (e.g. the TCP): its velocity relative to the reference frame
   * (which moves with a positioner), expressed in it.
   */
  public function pointJacobian(q:Array<Float>, flangeTPoint:Vec3, ?data:KinematicGroupData):Array<Float> {
    final d = evaluate(q, data);
    final snapshot = d.snapshot;
    final point = snapshot.framePose(flangeFrameIndex).transformPoint(flangeTPoint.x, flangeTPoint.y, flangeTPoint.z);
    final n = dofs.length;
    final flat = [for (_ in 0...6 * n) 0.0];
    snapshot.pointJacobianColumns(flangeBody, point.x, point.y, point.z, layout, flat);
    final reference = referencePose(d);
    if (workFrame != null) {
      // The reference body's own motion at that point.
      final moving = [for (_ in 0...6 * n) 0.0];
      snapshot.pointJacobianColumns(referenceBody, point.x, point.y, point.z, layout, moving);
      for (i in 0...6 * n) flat[i] -= moving[i];
    }
    final inverse = Transform3(0.0, 0.0, 0.0, -reference.qx, -reference.qy, -reference.qz, reference.qw);
    for (block in 0...2) {
      for (c in 0...n) {
        final v = inverse.transformVector(flat[(3 * block) * n + c],
          flat[(3 * block + 1) * n + c],
          flat[(3 * block + 2) * n + c]);
        flat[(3 * block) * n + c] = v.x;
        flat[(3 * block + 1) * n + c] = v.y;
        flat[(3 * block + 2) * n + c] = v.z;
      }
    }
    return flat;
  }

  /** The Jacobian of the tool centre point: linear rows at the TCP, in the reference frame. */
  public function tcpJacobian(q:Array<Float>, ?data:KinematicGroupData):Array<Float> return pointJacobian(q,
    flangeTTcp.translation(),
    data);

  /**
   * The swivel angle at `q` in radians (see `ArmSwivel`), or NaN without a
   * swivel or where it is undefined (the elbow straight, or the
   * shoulder-wrist line along the reference).
   */
  public function swivelAngle(q:Array<Float>, ?data:KinematicGroupData):Float {
    if (swivel == null) return Math.NaN;
    final d = evaluate(q, data);
    final probe = d.swivelProbe;
    if (probe == null) return Math.NaN;
    try return probe.angle(d.snapshot) catch (_:Exception) return Math.NaN;
  }

  /**
   * The swivel angle's gradient at `q`, one value per group DOF (dψ = G · dq), or null without a
   * swivel or where the angle is undefined.
   */
  public function swivelJacobian(q:Array<Float>, ?data:KinematicGroupData):Null<Array<Float>> {
    if (swivel == null) return null;
    final d = evaluate(q, data);
    final probe = d.swivelProbe;
    if (probe == null) return null;
    final width = layout.width;
    final residual = [0.0];
    final row = [for (_ in 0...width) 0.0];
    try probe.evaluate(d.state, d.snapshot, layout, residual, row, 0) catch (_:Exception) return null;
    final gradient = [for (i in 0...dofs.length) row[i]];
    for (value in gradient) {
      if (!Math.isFinite(value)) return null;
    }
    return gradient;
  }

  /** Diagnostic count for this thread (or explicit context), without sharing mutable counters between planners. */
  public function numericSolveCount(?data:KinematicGroupData):Int return dataFor(data).numericSolves;

  /*
   * Inverse kinematics: joint values that put the tool centre point (or the
   * flange, `options.atFlange`) at `target`, in the reference frame, or with
   * `options.rootPose` in the world while the base moves too. Within the
   * group's limits (`lower >= upper` means unlimited). Non-convergence is
   * reported, never thrown, also where a swivel is undefined along the way.
   */
  /**
   * Non-throwing inverse kinematics seam returning `Ok(result)` on convergence
   * or a typed `IkError` on invalid inputs, solver exceptions, or non-convergence.
   */
  public function trySolveIK(target:Transform3, seed:Array<Float>, ?options:IkOptions,
      ?data:KinematicGroupData):Result<IKResult, IkError> {
    if (target == null) return Err(InvalidInput("Inverse kinematics requires a target"));
    final o = options ?? IkOptions();
    final n = dofs.length;
    final start = seed ?? [for (_ in 0...n) 0.0];
    if (start.length != n) return Err(InvalidInput('Kinematic group requires $n values, got ${start.length}'));
    if (o.swivel != null && swivel == null) return Err(InvalidInput("Solving at a swivel angle needs an arm swivel"));
    if (o.swivel != null && !Math.isFinite(o.swivel)) return Err(InvalidInput("Swivel angle must be finite"));
    final d = dataFor(data);
    d.numericSolves++;
    if (o.rootPose != null) {
      if (!(o.baseCost >= 0.0)) return Err(InvalidInput("Base cost must be non-negative"));
      return try {
        final result = solveWithBase(target, start, o, d);
        result.converged ? Ok(result) : Err(NotConverged(result));
      } catch (error:Exception) {
        Err(SolverFailure(error.message));
      };
    }
    final state = d.state;
    for (i in 0...n) state.q[dofs[i]] = start[i];
    // Held DOFs sit at their values and leave the solve.
    final excluded = [for (_ in 0...n) false];
    final heldIndices = o.held;
    if (heldIndices != null) {
      final values = o.heldValues;
      if (values == null || values.length != heldIndices.length)
        return Err(InvalidInput("Held DOFs must be group DOFs with finite values"));
      for (k in 0...heldIndices.length) {
        if (heldIndices[k] < 0 || heldIndices[k] >= n || !Math.isFinite(values[k]))
          return Err(InvalidInput("Held DOFs must be group DOFs with finite values"));
        excluded[heldIndices[k]] = true;
        state.q[dofs[heldIndices[k]]] = values[k];
      }
    }
    d.snapshot.evaluate(state);
    final problem = limitedProblem(excluded);
    problem.add(toolTask(target, o, d));
    if (hasExternal()) problem.add(DofDampingTask(model, damping));
    if (o.swivel != null) problem.add(swivelTask(o.swivel, o.swivelTolerance, !o.swivelExact));
    var method = o.method;
    if (o.orientationPreference != null) {
      problem.add(orientationPreferenceTask(target, o, d));
      method = IkMethod.Prioritized;
    }
    final posture = o.posture;
    if (posture != null) {
      if (posture.length != n) return Err(InvalidInput('Preferred posture needs $n values'));
      // The arm is drawn towards its posture; the external axes take up the rest.
      final targets = [for (_ in 0...model.dofCount()) 0.0];
      final weights = [for (_ in 0...model.dofCount()) 0.0];
      for (i in 0...n) {
        if (!external[i]) {
          targets[dofs[i]] = posture[i];
          weights[dofs[i]] = 1.0;
        }
      }
      problem.add(PostureTask(model, targets, o.postureWeight, weights));
      method = IkMethod.Prioritized;
    }
    return try {
      final solution = run(problem, state, o, method, d.workspace);
      final tip = solution.tasks[0];
      final result = IKResult(solution.status == KinematicStatus.Converged,
        [for (dof in dofs) solution.state.q[dof]],
        tip.positionError,
        tip.orientationError,
        solution.iterations,
        solution.status);
      result.converged ? Ok(result) : Err(NotConverged(result));
    } catch (error:Exception) {
      Err(SolverFailure(error.message));
    };
  }

  public function solve(target:Transform3, seed:Array<Float>, ?options:IkOptions, ?data:KinematicGroupData):IKResult {
    return switch trySolveIK(target, seed, options, data) {
      case Ok(result): result;
      case Err(NotConverged(result)): result;
      case Err(InvalidInput(message)): throw message;
      case Err(SolverFailure(message)):
        _ = std.io.Stdio.stderr().writeText('KinematicGroup.solve: IK solver threw: $message\n');
        final fallback = seed?.copy() ?? [for (_ in 0...dofs.length) 0.0];
        IKResult(false, fallback, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, 0,
          KinematicStatus.NumericalFailure);
    };
  }

  /**
   * A problem over the group's DOFs within their limits, columns in `q`
   * order: for differential steps (`materia.kinematics.native.DifferentialIk`) and
   * other solves the group's own `solve` does not cover.
   */
  public function problem():KinematicProblem return limitedProblem();

  /* A model state holding `q` on the group's DOFs (the rest at their defaults). */
  /** Merge selected coordinates into a complete held state, or the model defaults. */
  public function stateOf(q:Array<Float>, ?held:Array<Float>):KinematicState {
    if (q == null || q.length
      != dofs.length) {
      throw 'Kinematic group requires ${dofs.length} joint values, got ${q?.length ?? 0}';
    }
    final result = KinematicState(model, held);
    for (i in 0...dofs.length) result.q[dofs[i]] = q[i];
    return result;
  }

  /** The tool centre point's twist task, in the reference frame (`FrameVelocityTask.setTwist` sets it). */
  public function toolVelocityTask():FrameVelocityTask {
    final task = FrameVelocityTask.atFrame(model, flangeFrameIndex, flangeTTcp);
    return workFrame == null ? task.relativeTo(model,
      rootBody) : task.relativeTo(model, referenceBody, referenceOffset);
  }

  /** Position targets for every group DOF's driving joint, indexed by its compiled RobotModel position. */
  public function toJointTargets(q:Array<Float>):Array<JointTarget> {
    if (q == null || q.length != jointModelIndices.length)
      throw 'Kinematic group requires ${jointModelIndices.length} joint values, got ${q?.length ?? 0}';
    return [for (i in 0...q.length) JointTarget.position(jointModelIndices[i], q[i])];
  }

  function run(problem:KinematicProblem, seed:KinematicState,
      o:IkOptions, method:IkMethod,
      workspace:SolverWorkspace):materia.kinematics.KinematicSolution return switch method {
        case Reaching:
          LevenbergMarquardt.solve(problem,
            seed, {
              maxIterations: o.maxIterations,
              initialDamping: o.damping > 0.0 ? o.damping : 1e-3,
              rankTolerance: 1e-8,
              translationScale: 1.0,
              workspace: workspace
            });
        case Prioritized:
          PrioritizedSolver.solve(problem, seed, {
            maxIterations: o.maxIterations,
            damping: o.damping > 0.0 ? o.damping : 0.02,
            rankTolerance: 1e-8,
            workspace: workspace
          });
        default:
          DampedLeastSquares.solve(problem, seed, {
            maxIterations: o.maxIterations,
            damping: o.damping,
            rankTolerance: 1e-8,
            workspace: workspace
          });
      };

  /**
   * The base moves as well as the joints (`baseMotion`); the target is in
   * the world frame and the result says where the root went. A reaching
   * solve (KINEMATICS.md KK-D11), tolerances at the TCP or flange.
   */
  function solveWithBase(target:Transform3, start:Array<Float>, o:IkOptions, d:KinematicGroupData):IKResult {
    if (!(o.baseCost >= 0.0)) throw "Base cost must be non-negative";
    final root = model.bodyRoot[rootBody];
    final problem = limitedProblem();
    // The tool task first, so the result reports it.
    problem.add(FrameTask.atFrame(model,
      flangeFrameIndex,
      target,
      o.positionTolerance,
      o.orientationTolerance, {
        extraOffset: o.atFlange ? null : flangeTTcp,
        positionAxes: o.positionAxes,
        orientation: o.orientation
      }));
    if (hasExternal()) problem.add(DofDampingTask(model, damping));
    final motion = baseMotion();
    if (motion != RootMotion.Fixed) {
      problem.setRootMotion(root, motion);
      if (o.baseCost > 0.0) problem.add(RootDampingTask(model, root, o.baseCost));
    }
    final seedState = KinematicState(model);
    for (i in 0...dofs.length) seedState.q[dofs[i]] = start[i];
    final rootPose = o.rootPose;
    if (rootPose != null) seedState.setRootPose(root, rootPose);
    problem.clamp(seedState.q);
    if (o.orientationPreference != null) problem.add(orientationPreferenceTask(target, o, d, true));
    final solution = o.orientationPreference == null ? LevenbergMarquardt.solve(problem,
      seedState, {
        maxIterations: o.maxIterations,
        initialDamping: 1e-3,
        rankTolerance: 1e-8,
        translationScale: 1.0,
        workspace: d.workspace
      }) : PrioritizedSolver.solve(problem, seedState, {
        maxIterations: o.maxIterations,
        damping: o.damping > 0 ? o.damping : 0.02,
        rankTolerance: 1e-8,
        workspace: d.workspace
      });
    final tip = solution.tasks[0];
    return IKResult(solution.status == KinematicStatus.Converged,
      [for (dof in dofs) solution.state.q[dof]],
      tip.positionError,
      tip.orientationError,
      solution.iterations,
      solution.status,
      solution.state.rootPose(root));
  }

  /**
   * The tool frame at `target` in the reference frame. A work frame moves
   * with the solve, so the task follows it; the root link does not, so its
   * pose (from the snapshot in `d`) turns the target into a world target.
   */
  function toolTask(target:Transform3, o:IkOptions, d:KinematicGroupData):FrameTask {
    final offset = o.atFlange ? null : flangeTTcp;
    if (workFrame == null) {
      return FrameTask.atFrame(model,
        flangeFrameIndex,
        referencePose(d).compose(target),
        o.positionTolerance,
        o.orientationTolerance, {extraOffset: offset, positionAxes: o.positionAxes, orientation: o.orientation});
    }
    return FrameTask.atFrame(model,
      flangeFrameIndex,
      target,
      o.positionTolerance,
      o.orientationTolerance,
      {extraOffset: offset, positionAxes: o.positionAxes, orientation: o.orientation}).relativeTo(model,
      referenceBody,
      referenceOffset);
  }

  function orientationPreferenceTask(target:Transform3,
      o:IkOptions, d:KinematicGroupData, world:Bool = false):FrameTask {
    final pref = o.orientationPreference;
    final preferred = Transform3.from(target.translation(), pref ?? target.rotation());
    final soft = o.copy().freedom(materia.kinematics.FrameOrientation.Full, 0);
    final task = world ? FrameTask.atFrame(model,
      flangeFrameIndex,
      preferred,
      o.positionTolerance,
      o.orientationTolerance, {
        extraOffset: o.atFlange ? null : flangeTTcp,
        positionAxes: 0,
        orientation: materia.kinematics.FrameOrientation.Full
      }) : toolTask(preferred,
      soft,
      d);
    task.orientationWeight = o.orientationPreferenceWeight;
    return task.asPreference();
  }

  function hasExternal():Bool {
    for (value in external) {
      if (value) return true;
    }
    return false;
  }

  function swivelTask(target:Float, tolerance:Float, soft:Bool):SwivelTask return SwivelTask(model, {
    shoulderBody: swivelBodies[0],
    shoulder: swivelPoints[0],
    elbowBody: swivelBodies[1],
    elbow: swivelPoints[1],
    wristBody: swivelBodies[2],
    wrist: swivelPoints[2]
  }, target, tolerance, {
    reference: swivelReference,
    soft: soft,
    name: "swivel"
  });

  /** A problem over the group's DOFs (but `excluded` ones) within their limits. */
  function limitedProblem(?excluded:Array<Bool>):KinematicProblem {
    final problem = KinematicProblem(model).setActiveDofs(excluded
      == null ? dofs : [for (i in 0...dofs.length) if (!excluded[i]) dofs[i]]);
    for (i in 0...dofs.length) {
      final limits = group.limitsOf(i);
      if (limits.lower < limits.upper) problem.setLimits(dofs[i], limits.lower, limits.upper);
      else problem.setLimits(dofs[i], Math.NEGATIVE_INFINITY, Math.POSITIVE_INFINITY);
    }
    return problem;
  }

  function referencePose(d:KinematicGroupData):Transform3 return d.snapshot.bodyPose(referenceBody)
    .compose(referenceOffset);

  static function appendDof(model:KinematicModel,
      dofs:Array<Int>, external:Array<Bool>, joint:Joint, isExternal:Bool):Void {
    final dof = model.jointDof[model.jointIndex(joint.id)];
    if (dof < 0) return;
    final existing = dofs.indexOf(dof);
    if (existing >= 0) {
      if (isExternal) external[existing] = true;
      return;
    }
    dofs.push(dof);
    external.push(isExternal);
  }

  function dataFor(data:Null<KinematicGroupData>):KinematicGroupData {
    if (data == null) return threadLocalData();
    if (data.group != this) throw "Kinematic group data belongs to another group";
    return data;
  }

  /** `q` evaluated in `data` (this thread's by default), which it returns. */
  function evaluate(q:Array<Float>, data:Null<KinematicGroupData>):KinematicGroupData {
    if (q == null || q.length
      != dofs.length) {
      throw 'Kinematic group requires ${dofs.length} joint values, got ${q?.length ?? 0}';
    }
    final d = dataFor(data);
    for (i in 0...dofs.length) d.state.q[dofs[i]] = q[i];
    d.snapshot.evaluate(d.state);
    return d;
  }

  /** The joints from `baseLink` to `tipLink`, base first; throws when the tip is not below the base. */
  public static function walk(robot:RobotModel, baseLink:LinkId, tipLink:LinkId):Array<Joint> {
    final joints:Array<Joint> = [];
    var current = tipLink;
    var guard = 0;
    while (current != baseLink) {
      if (guard++ > robot.links.length) throw "Kinematic group walk did not terminate; check the model topology";
      var incoming:Null<Joint> = null;
      for (joint in robot.joints) {
        if (joint != null && joint.child != null && joint.child.id == current) {
          incoming = joint;
          break;
        }
      }
      if (incoming == null) throw 'No path from link "$baseLink" to link "$current"';
      joints.push(incoming);
      current = incoming.parent.id;
    }
    joints.reverse();
    return joints;
  }

  static function frameOf(robot:RobotModel, id:FrameId):Frame {
    for (candidate in robot.frames) {
      if (candidate != null
        && candidate.id == id && candidate.link != null) {
        return candidate;
      }
    }
    throw 'Frame "$id" is not part of the model';
  }

  static function findJoint(robot:RobotModel, id:JointId):Joint {
    for (joint in robot.joints) {
      if (joint != null && joint.id == id) return joint;
    }
    throw 'Joint "$id" is not part of the model';
  }
}
