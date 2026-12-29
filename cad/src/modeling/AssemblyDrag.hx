package materia.cad.modeling;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.assembly.JointDetents;
import materia.kinematics.ClosureTask;
import materia.kinematics.DampedLeastSquares;
import materia.kinematics.FrameOrientation;
import materia.kinematics.FrameTask;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.KinematicStatus;
import materia.kinematics.SolverWorkspace;
import materia.spatial.LengthUnit;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Why a drag update stopped where it did. */
enum abstract AssemblyDragStatus(String) to String {
  /** The grabbed frame is on its target (and every closure is closed). */
  var Following = "following";
  /** The target is beyond what the movable joints can reach from here. */
  var OutOfReach = "out-of-reach";
  /** A movable joint sits on its limit with the target still off. */
  var Limited = "limited";
  /** A closure (a pinned linkage) cannot stay closed at this target. */
  var ClosureBroken = "closure-broken";
}

/** One drag update: the preview coordinates and, when the frame is not on target, why. */
class AssemblyDragResult {
  /** A sentence for the user, e.g. `Joint "j3" is at its limit`. */
  public final message:String;
  /** Preview coordinate of every movable joint (the same order as `AssemblyDrag.movableJoints`). */
  public final coordinates:Array<Float>;
  /** Distance of the grabbed frame from the target, in the assembly's length unit. */
  public final positionError:Float;
  /** Angle between the grabbed frame and the target, in radians (0 when orientation is free). */
  public final orientationError:Float;

  public function new(public final status:AssemblyDragStatus,
      message:String,
      coordinates:Array<Float>,
      positionError:Float,
      orientationError:Float,
      public final limitedJoints:Array<String>,
      public final brokenClosures:Array<String>) {
    this.message = message;
    this.coordinates = coordinates;
    this.positionError = positionError;
    this.orientationError = orientationError;
  }
}

/**
 * Drags a frame of an assembly (an occurrence's origin, a point on it, or
 * one of its connectors) towards world targets by moving joints, for an
 * editor IK gizmo.
 *
 * The movable joints are the driving joints from the root to the grabbed
 * occurrence (a coupled joint contributes its leader), plus any `dependent`
 * joints — the ones the editor marks to keep closures closed. Every closure
 * of the assembly is part of the problem, so a pinned linkage stays together
 * while its end is dragged.
 *
 * Each update continues from the previous preview with damped least squares
 * (tracking: small, smooth joint motion), within the joints' limits. The
 * `AssemblyState` given is never modified: read the preview from
 * `previewPose`/`result.coordinates`, and call `commit` for the record to
 * apply as one undoable edit.
 */
class AssemblyDrag {
  public final connector:Null<String>;
  /** Joint IDs whose coordinates the drag may change, in the order of `AssemblyDragResult.coordinates`. */
  public final movableJoints:Array<String>;
  /** Place joints that have detents at their nearest detent (a switch clicks); false lets them turn freely. */
  public var snapToDetents:Bool = true;

  final kinematics:AssemblyKinematics;
  final problem:KinematicProblem;
  final task:FrameTask;
  final dofs:Array<Int>;
  final preview:KinematicState;
  final snapshot:KinematicSnapshot;
  final workspace = SolverWorkspace();
  final positionTolerance:Float;
  /** One metre in the assembly's length unit (caps prismatic steps like a tenth of a radian caps revolute ones). */
  final metre:Float;

  /**
   * `keepOrientation` holds the grabbed frame's orientation to the target's
   * (a tool keeps pointing the same way); otherwise only its position follows.
   * Without a connector, `grabPoint` (in the occurrence's own frame, in the
   * assembly's length unit) is the point that follows the target, e.g. where
   * the user pressed; the occurrence's origin by default.
   */
  public function new(public final state:AssemblyState,
      public final occurrence:String,
      ?connector:String,
      ?dependent:Array<String>,
      public final keepOrientation:Bool = true,
      ?grabPoint:Vec3) {
    if (connector != null && grabPoint != null) throw "Assembly drag grabs a connector or a point, not both";
    if (state == null) throw "Assembly drag needs a state";
    this.connector = connector;
    kinematics = state.kinematicModel();
    final model = kinematics.model;
    final body = kinematics.body(occurrence);

    dofs = [];
    for (joint in model.bodyChain[body]) addDof(dofs, model.jointDof[joint]);
    // Without an explicit list, the closures' derived dependents follow so every loop stays closed.
    if (dependent == null) dependent = state.dependentJoints();
    for (id in dependent) {
      final dof = model.dofIndex(id);
      if (dof < 0) throw 'Dependent assembly joint "$id" is not a driving tree joint';
      addDof(dofs, dof);
    }
    if (dofs.length == 0) throw 'Nothing moves "$occurrence": no driving joint lies between it and its root';
    movableJoints = [for (dof in dofs) model.dofId(dof)];

    final metresPerUnit = LengthUnit.metresPerUnit(state.definition.lengthUnit ?? "mm");
    // A micrometre and a hundredth of a degree: far below what a viewport shows.
    positionTolerance = 1e-6 / metresPerUnit;
    metre = 1.0 / metresPerUnit;
    final orientationTolerance = 1.7e-4;
    preview = state.kinematicSeed();
    snapshot = KinematicSnapshot(model);
    snapshot.evaluate(preview);
    final offset:Null<Transform3> = grabPoint == null ? null : Transform3.fromTranslation(grabPoint.x,
      grabPoint.y,
      grabPoint.z);
    final start = if (connector == null)(if (offset == null) snapshot.bodyPose(body)
      else snapshot.bodyPose(body).compose(offset)) else snapshot.framePose(kinematics.connectorFrame(occurrence,
      connector));
    final orientation = keepOrientation ? FrameOrientation.Full : FrameOrientation.Free;
    task = connector == null ? FrameTask(model,
      body,
      offset,
      start,
      positionTolerance,
      orientationTolerance, {positionAxes: FrameTask.ALL_AXES, orientation: orientation, name: occurrence})
      : FrameTask.atFrame(model,
      kinematics.connectorFrame(occurrence, connector),
      start,
      positionTolerance,
      orientationTolerance, {positionAxes: FrameTask.ALL_AXES, orientation: orientation});
    // Weigh position in metres whatever the drawing unit, so the damping means the same for a
    // millimetre assembly as for a robot in metres (otherwise a far target gets undamped steps).
    task.positionWeight = metresPerUnit;
    problem = KinematicProblem(model).setActiveDofs(dofs).add(task);
    for (closure in 0...model.closureCount()) {
      problem.add(ClosureTask(model,
        closure,
        positionTolerance,
        orientationTolerance));
    }
  }

  /** The grabbed frame's world pose in the current preview. */
  public function grabbedPose():AssemblyFrame return AssemblyFrames.fromTransform(task.currentPose(snapshot));

  /** An occurrence's world pose in the current preview, for rendering it. */
  public function previewPose(occurrenceId:String):AssemblyFrame return AssemblyFrames.fromTransform(snapshot.bodyPose(kinematics.body(occurrenceId)));

  /** Moves the grabbed frame towards `target` (a world frame, in the assembly's length unit). */
  public function drag(target:AssemblyFrame, maxIterations:Int = 60):AssemblyDragResult {
    task.setTarget(AssemblyFrames.toTransform(target));
    // Capped steps: a target far outside the reach would otherwise swing joints by radians per iteration.
    final solution = DampedLeastSquares.solve(problem, preview, {
      maxIterations: maxIterations,
      damping: 0.02,
      rankTolerance: 1e-8,
      workspace: workspace,
      maxStep: 0.1,
      translationScale: metre
    });
    for (dof in dofs) preview.q[dof] = solution.state.q[dof];
    if (snapToDetents) {
      for (dof in dofs) {
        final limits = detentLimits(kinematics.model.dofId(dof));
        if (limits != null) preview.q[dof] = JointDetents.snap(limits, preview.q[dof]);
      }
    }
    snapshot.evaluate(preview);
    final model = kinematics.model;
    final grabbed = solution.tasks[0];
    final broken = [for (i in 1...solution.tasks.length) if (!solution.tasks[i].satisfied) solution.tasks[i].label];
    final limited = [for (dof in solution.limitHits) model.dofId(dof)];
    final coordinates = [for (dof in dofs) preview.q[dof]];
    var status:AssemblyDragStatus;
    var message:String;
    if (solution.status == KinematicStatus.Converged) {
      status = Following;
      message = "Following";
    } else if (broken.length > 0) {
      status = ClosureBroken;
      message = broken.length == 1
        ? 'Linkage "${broken[0]}" cannot stay closed here' : 'Linkages ${broken.join(", ")} cannot stay closed here';
    } else if (limited.length > 0) {
      status = Limited;
      message = limited.length
        == 1 ? 'Joint "${limited[0]}" is at its limit' : 'Joints ${limited.join(", ")} are at their limits';
    } else {
      status = OutOfReach;
      message = 'Out of reach: ${formatDistance(grabbed.positionError)} from the target';
    }
    return AssemblyDragResult(status,
      message,
      coordinates,
      grabbed.positionError,
      keepOrientation ? grabbed.orientationError : 0.0,
      limited,
      broken);
  }

  /**
   * The state with the preview applied: the record to store as one undoable
   * edit. Coupled joints follow their leaders.
   */
  public function commit():AssemblyStateRecord {
    // A drag changes coordinates, never topology. Keep each returned record independent
    // while sharing the immutable model already owned by the source state.
    final result = AssemblyState.fromModel(state.model, state.record());
    final model = kinematics.model;
    for (dof in dofs) result.setJoint(model.dofId(dof), preview.q[dof]);
    return result.record();
  }

  /** The limits of a joint that has detents, or null. */
  function detentLimits(jointId:String):Null<AssemblyJointLimits> {
    for (joint in state.definition.joints) {
      if (joint.id
        == jointId) {
        return JointDetents.has(joint.limits) ? joint.limits : null;
      }
    }
    return null;
  }

  static function addDof(dofs:Array<Int>, dof:Int):Void {
    if (dof >= 0 && !dofs.contains(dof)) dofs.push(dof);
  }

  function formatDistance(value:Float):String {
    final unit = state.definition.lengthUnit ?? "mm";
    return '${value.roundTo(1)} $unit';
  }
}
