package processkit.session;

import materia.assembly.AssemblyDefinition;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import motionkit.MotionOptions;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.JointMotionPolicy;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.ManipulatorPlannerSpace;
import motionkit.robot.MotionProgramSkill;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.trajectory.ValidationLimits;
import robotkit.manipulation.Manipulator;
import robotkit.skill.Skill;
import spatialkit.Transform3;
import std.Int64;
import std.collections.ReadonlyArray;

private typedef JointMotionContext = {
  var motion:ManipulatorMotion;
  var arm:Manipulator;
  var indices:Array<Int>;
}

/** A reusable motion controller and the native collision world its last plan ran in. */
internal class CachedJointMotion {
  public final motion:ManipulatorMotion;
  public var space:Null<ManipulatorPlannerSpace> = null;

  public function new(motion:ManipulatorMotion) {
    this.motion = motion;
  }
}

/**
 * A mission robot's plain arm moves (`moveJoints` and `moveVia`), planned clear of the cell on the chain that ends at the
 * step's connector. Each chain keeps its motion controller between moves; the collision world is made anew for each.
 */
internal class MissionJointMotions {
  final robot:AssemblyRobot;
  final signals:MissionCellSignals;
  final collision:MissionCollision;
  final jointMotionPolicy:JointMotionPolicy;
  final assembly:Null<AssemblyDefinition>;
  final placement:Null<SessionAssemblyPlacement>;
  final metres:Float;
  var jointMotions = new Map<String, CachedJointMotion>();

  public function new(robot:AssemblyRobot,
      signals:MissionCellSignals,
      collision:MissionCollision,
      jointMotionPolicy:JointMotionPolicy,
      assembly:Null<AssemblyDefinition>,
      placement:Null<SessionAssemblyPlacement>,
      metres:Float) {
    this.robot = robot;
    this.signals = signals;
    this.collision = collision;
    this.jointMotionPolicy = jointMotionPolicy;
    this.assembly = assembly;
    this.placement = placement;
    this.metres = metres;
  }

  /** Keeps another planner's motion under `name`, to be stopped and disposed with the rest by `clear`. */
  public function keep(name:String, motion:CachedJointMotion):Void jointMotions.set(name, motion);

  /** Disposes the native collision worlds owned by cached joint-motion planners. */
  public function clear():Void {
    for (name in jointMotions.keys()) {
      var cached = jointMotions.get(name);
      if (cached == null) continue;
      if (cached.motion.shutdownPlanning()
        != 0) throw 'Joint-motion planner "$name" did not stop before collision-world teardown';
      if (cached.space != null) cached.space.dispose();
    }
    jointMotions = new Map<String, CachedJointMotion>();
  }

  /** Plans absolute mechanical coordinates on the chain ending at the named connector. */
  public function jointMove(step:SceneArtifactMissionStep):Skill {
    var at = step.at;
    var targets = step.joints;
    if (at == null || targets == null) throw "Joint motion needs a mission frame and joint targets";
    var context = jointMotionContext(at);
    var q = startingJointPositions(context.motion, context.indices);
    setJointTargets(q, targets, context);
    return new MotionProgramSkill(context.motion,
      new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(q), new MotionOptions(0, 0, 0, true),
      Blend.ExactStop)]));
  }

  /** A sequence of exact-stop Cartesian or joint points certified as timed arm motion. */
  public function viaMove(step:SceneArtifactMissionStep):Skill {
    var at = step.at;
    var waypoints = step.poses;
    if (at == null || waypoints == null || waypoints.length == 0) throw "Via motion needs a frame and waypoints";
    var context = jointMotionContext(at);
    var q = startingJointPositions(context.motion, context.indices);
    var ops:Array<MotionOp> = [];
    for (waypointIndex in 0...waypoints.length) {
      var waypoint = waypoints[waypointIndex];
      if (waypoint.joints != null) {
        var goal = q.copy();
        setJointTargets(goal, waypoint.joints, context);
        // Pass intermediate joint waypoints without stopping where the compiler certifies the curve.
        var next = waypointIndex + 1 < waypoints.length ? waypoints[waypointIndex + 1] : null;
        var blend = next != null && next.joints != null ? Blend.FlyBy : Blend.ExactStop;
        ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(0, 0, 0, true), blend));
        q = goal;
      } else {
        var pose = waypoint.pose;
        if (pose == null) throw "Via waypoint has no target";
        ops.push(MotionOp.MoveJ(MoveTarget.PoseTarget(Transform3.fromArrays(pose.position, pose.rotation),
          MissionPlayer.FRAME, null),
          new MotionOptions(0, 0, 0, true),
          Blend.ExactStop));
      }
    }
    return new MotionProgramSkill(context.motion, new MotionProgram(ops));
  }

  function jointMotionContext(at:SceneArtifactPlace):JointMotionContext {
    var name = AssemblyRobot.missionFrameName(at);
    var frame = robot.missionFrames.get(name);
    if (frame == null) throw 'The robot has no mission frame "$name"';
    var arm = new Manipulator(robot.model, robot.model.links[0].id, frame.id);
    var count = arm.group.count();
    var indices = [for (target in arm.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    var revision = robot.runtime.snapshot();
    var cached = jointMotions.get(name);
    if (cached != null && (Int64.compare(cached.motion.compiler.limits.modelRevision,
      revision.modelRevision) != 0 || Int64.compare(cached.motion.compiler.limits.calibrationRevision,
      revision.calibrationRevision) != 0)) {
      if (cached.motion.shutdownPlanning()
        != 0) throw 'Joint-motion planner "$name" did not stop before updating its reference';
      cached.motion.reset();
      if (cached.space != null) cached.space.dispose();
      jointMotions.remove(name);
      cached = null;
    }
    var motion = cached == null ? null : cached.motion;
    if (motion == null) {
      var limits = new ValidationLimits(count, revision.modelRevision, revision.calibrationRevision);
      var velocities:Array<Float> = [];
      var accelerations:Array<Float> = [];
      var jerks:Array<Float> = [];
      for (i in 0...count) {
        var bound = arm.group.limitsOf(i);
        if (bound.lower < bound.upper) limits.position(i, bound.lower, bound.upper);
        var rates = jointMotionPolicy.rates(robot.model.joints[indices[i]].type, bound);
        velocities.push(rates.velocity);
        accelerations.push(rates.acceleration);
        jerks.push(rates.jerk);
        limits.velocity(i, rates.velocity);
        limits.acceleration(i, rates.acceleration);
        limits.jerk(i, rates.jerk);
      }
      // moveVia compiles planned MoveJ operations. The CL7 collisionkit motion
      // planner certifies each joint-space edge and the timed rest-to-rest
      // trajectory follows those same edges; do not re-check it with the
      // process-clearance world, whose adjacent-link policy is different.
      var compiler = new ProgramCompiler(new ManipulatorKinematics(arm, 1e-8),
        limits,
        MissionPlayer.FRAME,
        velocities,
        accelerations,
        jerks,
        [for (_ in jerks) "MissionPlayer configured joint-motion policy jerk input"],
        StartTolerances.uniform(count, 0.005, 0.02, 0.2));
      motion = new ManipulatorMotion(robot.robot,
        compiler,
        signals.wired,
        () -> robot.runtime.pollEvents(),
        indices);
      cached = new CachedJointMotion(motion);
      jointMotions.set(name, cached);
    }
    if (cached == null) throw "Joint-motion cache was not created";
    if (motion.shutdownPlanning()
      != 0) throw 'Joint-motion planner "$name" did not stop before replacing its collision world';
    if (cached.space != null) cached.space.dispose();
    cached.space = null;
    motion.reset();
    var reference = startingJointPositions(motion, indices);
    // The controller and its limits are reusable; the door, loose inventory
    // and confirmed payload attachments belong to this move's live scene.
    var planned = collision.planner(arm, reference, collision.snapshot([]));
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
      var positions = robot.robot.snapshot().setpointPositions;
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
        var joint = robot.model.joints[context.indices[i]];
        if (joint.name != target.joint) continue;
        if (placement == null || assembly == null) throw "Joint motion needs an assembly placement";
        var authored = [for (item in assembly.joints) if (item.id == target.joint) item];
        if (authored.length != 1) throw 'No mechanical joint "${target.joint}"';
        var scale = '${authored[0].type}' == "prismatic" ? metres : 1.0;
        var requested = target.position - placement.joint(target.joint) * scale;
        var limits = context.arm.group.limitsOf(i);
        if (limits.lower < limits.upper) {
          // Converting an authored absolute coordinate through its assembly
          // offset can put an exact stop target one ULP outside the model range.
          // Snap only that floating-point residue; reject any real overtravel.
          var tolerance = 1e-12 * Math.max(1.0, Math.max(Math.abs(limits.lower), Math.abs(limits.upper)));
          if (requested < limits.lower) {
            if (limits.lower - requested
              > tolerance) throw 'Joint "${target.joint}" target $requested is below its limit ${limits.lower}';
            requested = limits.lower;
          } else if (requested > limits.upper) {
            if (requested - limits.upper
              > tolerance) throw 'Joint "${target.joint}" target $requested is above its limit ${limits.upper}';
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
