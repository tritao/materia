package materia.process.session;

import materia.assembly.AssemblyDefinition;
import materia.motion.MotionOptions;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.JointMotionPolicy;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.motion.robot.MotionProgramSkill;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.trajectory.ValidationLimits;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.robot.manipulation.Manipulator;
import materia.robot.skill.Skill;
import materia.sim.runtime.SessionAssemblyPlacement;
import materia.spatial.Transform3;
import std.Int64;
import std.collections.ReadonlyArray;

private typedef JointMotionContext = {
  var motion:ManipulatorMotion;
  var arm:Manipulator;
  var indices:Array<Int>;
}

/** A reusable motion controller and the native collision world its last plan ran in. */
internal class CachedJointMotion {
  public var space:Null<ManipulatorPlannerSpace> = null;

  public function new(public final motion:ManipulatorMotion) {}
}

/**
 * A mission robot's plain arm moves (`moveJoints` and `moveVia`), planned clear of the cell on the chain that ends at the
 * step's connector. Each chain keeps its motion controller between moves; the collision world is made anew for each.
 */
internal class MissionJointMotions {
  var jointMotions = Map<String, CachedJointMotion>();

  public function new(final robot:AssemblyRobot,
      final signals:MissionCellSignals,
      final collision:MissionCollision,
      final jointMotionPolicy:JointMotionPolicy,
      final assembly:Null<AssemblyDefinition>,
      final placement:Null<SessionAssemblyPlacement>,
      final metres:Float) {}

  /** Keeps another planner's motion under `name`, to be stopped and disposed with the rest by `clear`. */
  public function keep(name:String, motion:CachedJointMotion):Void jointMotions.set(name, motion);

  /** Disposes the native collision worlds owned by cached joint-motion planners. */
  public function clear():Void {
    for (name => value in jointMotions) {
      final cached = value;
      if (cached == null) continue;
      if (cached.motion.shutdownPlanning()
        != 0) {
        throw 'Joint-motion planner "$name" did not stop before collision-world teardown';
      }
      cached.space?.dispose();
    }
    jointMotions = Map<String, CachedJointMotion>();
  }

  /** Plans absolute mechanical coordinates on the chain ending at the named connector. */
  public function jointMove(step:SceneArtifactMissionStep):Skill {
    final at = step.at;
    final targets = step.joints;
    if (at == null || targets == null) throw "Joint motion needs a mission frame and joint targets";
    final context = jointMotionContext(at);
    final q = startingJointPositions(context.motion, context.indices);
    setJointTargets(q, targets, context);
    return MotionProgramSkill(context.motion,
      MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(q), MotionOptions(0, 0, 0, true),
      Blend.ExactStop)]));
  }

  /** A sequence of exact-stop Cartesian or joint points certified as timed arm motion. */
  public function viaMove(step:SceneArtifactMissionStep):Skill {
    final at = step.at;
    final waypoints = step.poses;
    if (at == null || waypoints == null || waypoints.length == 0) throw "Via motion needs a frame and waypoints";
    final context = jointMotionContext(at);
    var q = startingJointPositions(context.motion, context.indices);
    final ops:Array<MotionOp> = [];
    for (waypointIndex in 0...waypoints.length) {
      final waypoint = waypoints[waypointIndex];
      if (waypoint.joints != null) {
        final goal = q.copy();
        setJointTargets(goal, waypoint.joints, context);
        // Pass intermediate joint waypoints without stopping where the compiler certifies the curve.
        final next = waypointIndex + 1 < waypoints.length ? waypoints[waypointIndex + 1] : null;
        final blend = next != null && next.joints != null ? Blend.FlyBy : Blend.ExactStop;
        ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(goal), MotionOptions(0, 0, 0, true), blend));
        q = goal;
      } else {
        final pose = waypoint.pose;
        if (pose == null) throw "Via waypoint has no target";
        ops.push(MotionOp.MoveJ(MoveTarget.PoseTarget(Transform3.fromArrays(pose.position, pose.rotation),
          MissionPlayer.FRAME, null),
          MotionOptions(0, 0, 0, true),
          Blend.ExactStop));
      }
    }
    return MotionProgramSkill(context.motion, MotionProgram(ops));
  }

  function jointMotionContext(at:SceneArtifactPlace):JointMotionContext {
    final name = AssemblyRobot.missionFrameName(at);
    final frame = robot.missionFrames.get(name);
    if (frame == null) throw 'The robot has no mission frame "$name"';
    final arm = Manipulator(robot.model, robot.model.links[0].id, frame.id);
    final count = arm.group.count();
    final indices = [for (target in arm.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    final revision = robot.runtime.snapshot();
    var cached = jointMotions.get(name);
    if (cached != null && (Int64.compare(cached.motion.compiler.limits.modelRevision,
      revision.modelRevision) != 0 || Int64.compare(cached.motion.compiler.limits.calibrationRevision,
      revision.calibrationRevision) != 0)) {
      if (cached.motion.shutdownPlanning()
        != 0) {
        throw 'Joint-motion planner "$name" did not stop before updating its reference';
      }
      cached.motion.reset();
      cached.space?.dispose();
      jointMotions.remove(name);
      cached = null;
    }
    var motion = cached?.motion;
    if (motion == null) {
      final limits = ValidationLimits(count, revision.modelRevision, revision.calibrationRevision);
      final velocities:Array<Float> = [];
      final accelerations:Array<Float> = [];
      final jerks:Array<Float> = [];
      for (i in 0...count) {
        final bound = arm.group.limitsOf(i);
        if (bound.lower < bound.upper) limits.position(i, bound.lower, bound.upper);
        final rates = jointMotionPolicy.rates(robot.model.joints[indices[i]].type, bound);
        velocities.push(rates.velocity);
        accelerations.push(rates.acceleration);
        jerks.push(rates.jerk);
        limits.velocity(i, rates.velocity);
        limits.acceleration(i, rates.acceleration);
        limits.jerk(i, rates.jerk);
      }
      // moveVia compiles planned MoveJ operations. The CL7 materia-collision motion
      // planner certifies each joint-space edge and the timed rest-to-rest
      // trajectory follows those same edges; do not re-check it with the
      // process-clearance world, whose adjacent-link policy is different.
      final compiler = ProgramCompiler(ManipulatorKinematics(arm, 1e-8),
        limits,
        MissionPlayer.FRAME,
        {
          maxVelocity: velocities,
          maxAcceleration: accelerations,
          maxJerk: jerks,
          jerkProvenance: [for (_ in jerks) "MissionPlayer configured joint-motion policy jerk input"],
          startTolerances: StartTolerances.uniform(count, 0.005, 0.02, 0.2)
        });
      motion = ManipulatorMotion(robot.robot,
        compiler,
        signals.wired,
        () -> robot.runtime.pollEvents(),
        indices);
      cached = CachedJointMotion(motion);
      jointMotions.set(name, cached);
    }
    if (cached == null) throw "Joint-motion cache was not created";
    if (motion.shutdownPlanning()
      != 0) {
      throw 'Joint-motion planner "$name" did not stop before replacing its collision world';
    }
    cached.space?.dispose();
    cached.space = null;
    motion.reset();
    final reference = startingJointPositions(motion, indices);
    // The controller and its limits are reusable; the door, loose inventory
    // and confirmed payload attachments belong to this move's live scene.
    final planned = collision.planner(arm, reference, collision.snapshot([]));
    cached.space = planned.space;
    motion.compiler.motionPlanner = planned.planner;
    motion.compiler.flyByCertificate = planned.space;
    return {motion: motion, arm: arm, indices: indices};
  }

  /** Where `motion` starts from: its last commanded positions, or the robot's setpoints before its first move. */
  public function startingJointPositions(motion:ManipulatorMotion, indices:ReadonlyArray<Int>):Array<Float> {
    var q = motion.commandedPositions();
    if (q == null) {
      // MotionProgramSkill compiles its first move from commanded setpoints.
      // The clearance partition must use that same start state; measured
      // positions can lag by a small tracking error and describe a different path.
      final positions = robot.robot.snapshot().setpointPositions;
      q = [for (index in indices) positions.get(index)];
    }
    return q;
  }

  function setJointTargets(q:Array<Float>,
      targets:Array<materia.project.SceneArtifact.SceneArtifactJointTarget>,
      context:JointMotionContext):Void {
    if (targets == null) throw "Joint motion has no targets";
    for (target in targets) {
      var found = false;
      for (i in 0...context.indices.length) {
        final joint = robot.model.joints[context.indices[i]];
        if (joint.name != target.joint) continue;
        if (placement == null || assembly == null) throw "Joint motion needs an assembly placement";
        final authored = [for (item in assembly.joints) if (item.id == target.joint) item];
        if (authored.length != 1) throw 'No mechanical joint "${target.joint}"';
        final scale = '${authored[0].type}' == "prismatic" ? metres : 1.0;
        var requested = target.position - placement.joint(target.joint) * scale;
        final limits = context.arm.group.limitsOf(i);
        if (limits.lower < limits.upper) {
          // Converting an authored absolute coordinate through its assembly
          // offset can put an exact stop target one ULP outside the model range.
          // Snap only that floating-point residue; reject any real overtravel.
          final tolerance = 1e-12 * Math.max(1.0, Math.max(Math.abs(limits.lower), Math.abs(limits.upper)));
          if (requested < limits.lower) {
            if (limits.lower - requested
              > tolerance) {
              throw 'Joint "${target.joint}" target $requested is below its limit ${limits.lower}';
            }
            requested = limits.lower;
          } else if (requested > limits.upper) {
            if (requested - limits.upper
              > tolerance) {
              throw 'Joint "${target.joint}" target $requested is above its limit ${limits.upper}';
            }
            requested = limits.upper;
          }
        }
        q[i] = requested;
        found = true;
      }
      if (!found) throw 'Joint "${target.joint}" is outside the selected mission chain';
    }
  }
}
