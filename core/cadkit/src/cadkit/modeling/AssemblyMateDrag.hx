package cadkit.modeling;

import cadkit.modeling.AssemblyMateSolver.AssemblyMateSetup;
import kinematicskit.FrameOrientation;
import kinematicskit.FrameTask;
import kinematicskit.KinematicProblem;
import kinematicskit.KinematicSnapshot;
import kinematicskit.KinematicState;
import kinematicskit.LevenbergMarquardt;
import kinematicskit.SolverWorkspace;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** One update of a mate drag: whether the grabbed point reached its target, and if not how far off it stayed. */
class AssemblyMateDragResult {
  /** The grabbed point is on its target (within the assembly's position tolerance, scaled to the drag). */
  public final following:Bool;
  /** "Following", or what holds the part back, for the user. */
  public final message:String;
  /** Distance of the grabbed point from the target, in the assembly's length unit. */
  public final positionError:Float;

  public function new(following:Bool, message:String, positionError:Float) {
    this.following = following;
    this.message = message;
    this.positionError = positionError;
  }
}

/**
  Drags a point of a mated part towards world targets while every mate and
  closure holds (plan C4.5d), for the editor: a pin in a bore turns about its
  axis when pulled sideways, a part on a plane slides on it.

  Each update solves twice from the previous preview, both with
  Levenberg-Marquardt's minimal steps: first the mates and closures at their
  full (tolerance-scaled) weight with a light pull of the grabbed point
  towards the target, which finds the nearest placement the mates allow;
  then the mates and closures alone, which puts the preview exactly on them.
  The movable coordinates are the mate solver's (`AssemblyMateSolver.setup`):
  free roots and the joints between mated parts and their roots.
 */
class AssemblyMateDrag {
  final start:AssemblyStateRecord;
  final setup:AssemblyMateSetup;
  final pull:KinematicProblem;
  final task:FrameTask;
  final snapshot:KinematicSnapshot;
  final workspace = SolverWorkspace();
  var preview:KinematicState;

  /**
    `definition` with its mates (nested definitions are flattened, and `occurrence` is then a flattened id),
    `state` the configuration to start from, `grabPoint` the point that follows the targets, in the occurrence's
    own frame and the assembly's length unit. Throws when the mates cannot move the occurrence.
   */
  public function new(final definition:AssemblyDefinition, state:AssemblyStateRecord, public final occurrence:String,
      grabPoint:Vec3) {
    this.start = state;
    setup = AssemblyMateSolver.setup(definition, state);
    final kinematics = setup.kinematics;
    final model = kinematics.model;
    final body = kinematics.body(occurrence);
    if (!moves(setup, body)) throw 'The mates do not move "$occurrence"';
    preview = setup.seed.copy();
    snapshot = KinematicSnapshot(model);
    snapshot.evaluate(preview);
    final offset = Transform3.fromTranslation(grabPoint.x, grabPoint.y, grabPoint.z);
    task = FrameTask(model,
      body,
      offset,
      snapshot.bodyPose(body).compose(offset),
      setup.settings.positionTolerance,
      setup.settings.angularTolerance, {
        positionAxes: FrameTask.ALL_AXES,
        orientation: FrameOrientation.Free,
        name: occurrence
      });
    // A wish, not a constraint: the pull's rows are the distance (length unit), the mates' are divided by their
    // tolerance (a micrometre), so the weighted optimum bends a mate by about a tolerance-squared share of the
    // distance in any unit, and the projection that follows removes even that.
    task.positionWeight = 1.0;
    pull = KinematicProblem(model).setActiveDofs(setup.dofs);
    for (id in setup.freeRoots) pull.setRootMotion(kinematics.body(id), kinematicskit.RootMotion.Floating);
    for (mateTask in setup.problem.tasks) pull.add(mateTask);
    pull.add(task);
  }

  /** Where the grabbed point is in the current preview (world, assembly length unit). */
  public function grabbedPoint():Vec3 {
    final pose = task.currentPose(snapshot);
    return Vec3(pose.x, pose.y, pose.z);
  }

  /** An occurrence's world pose in the current preview (flattened id). */
  public function previewPose(occurrenceId:String):AssemblyFrame return AssemblyFrames.fromTransform(snapshot.bodyPose(setup.kinematics
    .body(occurrenceId)));

  /** Moves the grabbed point towards `target` (world, assembly length unit) as far as the mates let it. */
  public function drag(target:Vec3, maxIterations:Int = 40):AssemblyMateDragResult {
    task.setTarget(Transform3.fromTranslation(target.x, target.y, target.z));
    final settings = setup.settings;
    final pulled = LevenbergMarquardt.solve(pull,
      preview, {
        maxIterations: maxIterations,
        initialDamping: settings.initialDamping,
        rankTolerance: settings.rankTolerance,
        translationScale: setup.scale,
        workspace: workspace,
        levenberg: true
      });
    final held = LevenbergMarquardt.solve(setup.problem,
      pulled.state, {
        maxIterations: maxIterations,
        initialDamping: settings.initialDamping,
        rankTolerance: settings.rankTolerance,
        translationScale: setup.scale,
        workspace: workspace,
        levenberg: true
      });
    if (held.converged()) {
      preview = held.state.copy();
      snapshot.evaluate(preview);
    }
    final point = grabbedPoint();
    final dx = point.x - target.x;
    final dy = point.y - target.y;
    final dz = point.z - target.z;
    final distance = Math.sqrt(dx * dx + dy * dy + dz * dz);
    // On target to a thousandth of the assembly's size: the cursor's own precision, not the solver's.
    if (distance <= 1e-3 * setup.scale) return AssemblyMateDragResult(true, "Following", distance);
    final unit = setup.flat.lengthUnit ?? "mm";
    return AssemblyMateDragResult(false,
      held.converged()
      ? 'Held by its mates ${distance.roundTo(1)} $unit from the cursor' : "The mates cannot hold here",
      distance);
  }

  /** The configuration with the preview applied (every coordinate the mates do not move kept): the record to store. */
  public function commit():AssemblyStateRecord {
    final placed = setup.placement(preview);
    return AssemblyMateSolver.merge(definition, start, placed.rootPoses, placed.jointCoordinates);
  }

  /** Whether a free root or a movable joint carries `body`. */
  static function moves(setup:AssemblyMateSetup, body:Int):Bool {
    final kinematics = setup.kinematics;
    final model = kinematics.model;
    for (id in setup.freeRoots) {
      if (model.bodyRoot[body] == kinematics.body(id)) return true;
    }
    for (joint in model.bodyChain[body]) {
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint
        + 1]) {
        if (setup.dofs.contains(model.jointTermDof[term])) return true;
      }
    }
    return false;
  }
}
