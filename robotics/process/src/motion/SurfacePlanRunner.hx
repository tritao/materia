package materia.process.motion;

import materia.motion.MotionOptions;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.kinematics.IkTolerance;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.BranchIk;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.process.manipulation.ReachabilityChecker;
import materia.process.manipulation.WorkPatch;
import materia.process.path.Toolpath;
import materia.process.path.ToolpathPoint;
import materia.robot.core.Robot;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Optional revision pins and Cartesian sampling resolution for `SurfacePlanRunner.create`. */
typedef SurfacePlanRunnerOptions = {
  ?modelRevision:Int64,
  ?calibrationRevision:Int64,
  ?cartesianResolution:Float
}

/** Lowers one raster patch into approach, process and retract plans. */
class SurfacePlanRunner implements materia.process.skill.SurfacePlanRunner {

  public static function create(robot:Robot,
      manipulator:KinematicGroup,
      eventSource:() -> {events:Array<FiredProcessEvent>, overflow:Bool},
      feed:Float,
      planning:PlanningLimits,
      maxJointJump:Float,
      ?options:SurfacePlanRunnerOptions):SurfacePlanRunner {
    final modelRevision = options?.modelRevision;
    final calibrationRevision = options?.calibrationRevision;
    final cartesianResolution = options?.cartesianResolution ?? 0.01;
    final count = manipulator.group.count();
    planning.requireGroup(manipulator);
    final limits = planning.validation(modelRevision, calibrationRevision);
    final solver = ManipulatorKinematics(manipulator, 1e-8);
    final compiler = ProgramCompiler(solver,
      limits,
      "arm-base",
      {
        maxVelocity: planning.velocity,
        maxAcceleration: planning.acceleration,
        maxJerk: planning.jerk,
        jerkProvenance: planning.jerkProvenance,
        startTolerances: planning.startTolerances(0.005)
      },
      {
        cartesianResolution: Math.min(cartesianResolution, 0.0075),
        maxJointJump: maxJointJump,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        ikTolerance: IkTolerance(2e-3, 5e-3, 300, 0.03),
        jointPathPlanner: StructuredJointPathPlanner(manipulator)
      }) {
        planningAssumptions = planning.assumptions.copy(),
        planCheck = planning.check()
      };
    final indices = [for (target in manipulator.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    final motion = ManipulatorMotion(robot, compiler, _ -> null, eventSource, indices);
    return SurfacePlanRunner(motion, manipulator, "surface.process", feed);
  }

  public function new(public final motion:ManipulatorMotion, public final manipulator:KinematicGroup,
      public final channel:String, public final feed:Float) {
    if (motion == null || manipulator == null || channel == null || channel == ""
      || !Math.isFinite(feed) || feed <= 0.0) {
      throw "SurfacePlanRunner needs motion, manipulator, channel and feed";
    }
  }

  public function runPatch(patch:WorkPatch, base_T_work:Transform3, seed:Array<Float>):Void {
    motion.run(programForPatch(patch, base_T_work, seed));
  }

  public function programForPatch(patch:WorkPatch, base_T_work:Transform3, seed:Array<Float>):MotionProgram {
    if (patch == null
      || patch.toolpath.points.length < 2) {
      throw "Surface patch needs a path and base transform";
    }
    final points:Array<ToolpathPoint> = [];
    for (point in patch.toolpath.points) {
      points.push(ToolpathPoint(base_T_work.compose(point.work_T_tcp),
        point.feedRate,
        point.processOn,
        null,
        null,
        0.005,
        0.02));
    }
    final path = ToolpathPosePath.convert(Toolpath("arm-base", points), channel);
    final events = [for (event in path.events) PathEvent(event.distance,
      event.channel,
      event.value,
      event.leadSeconds,
      HoldPolicy.RestoreOnResume)];
    final start = points[0].work_T_tcp;
    final approach = approachConfiguration(start, seed);
    final localEnd = patch.toolpath.points[patch.toolpath.points.length - 1].work_T_tcp;
    final retractLocal = Transform3.from(localEnd.translation().add(Vec3(0.0, 0.0, 0.03)), localEnd.rotation());
    final retract = base_T_work.compose(retractLocal);
    return MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(approach), MotionOptions(), Blend.ExactStop),
      MotionOp.Dwell(0.6),
      MotionOp.FollowPath(path, "arm-base", feed, events),
      MotionOp.MoveL(retract, "arm-base", feed, Blend.ExactStop)
    ]);
  }

  function approachConfiguration(target:Transform3, seed:Array<Float>):Array<Float> {
    final backend = BranchIk.of(manipulator);
    if (backend.family() == "numeric-fallback") {
      final ik = ReachabilityChecker.solveApproach(manipulator, target, seed, 1e-8, 1e-8, 300, 0.03);
      if (!ik.converged)
        throw 'Surface patch approach pose is unreachable (position=${ik.positionError}, orientation=${ik.orientationError}, status=${ik.status})';
      return ik.q;
    }
    // The approach is the pinned start of the process curve. Use an exact
    // geometric branch rather than pinning a tolerance-sized IK residual.
    var best:Null<Array<Float>> = null;
    var cost = Math.POSITIVE_INFINITY;
    for (candidate in backend.branches(target, seed, materia.motion.path.OrientationPolicy.Fixed)) {
      var distance = 0.0;
      for (joint in 0...seed.length) {
        final delta = candidate.q[joint] - seed[joint];
        distance += delta * delta;
      }
      if (distance < cost) {
        best = candidate.q;
        cost = distance;
      }
    }
    if (best == null) throw "Surface patch approach pose is unreachable";
    return best.copy();
  }

  public function update(dtSeconds:Float):Void motion.update(dtSeconds);
  public function hold():Void motion.hold();
  public function resume():Void motion.resume();
  public function abort():Void motion.abort();
  public function running():Bool return motion.running;
  public function completed():Bool return motion.completed;
  public function failure():Null<String> return motion.failure;
  public function firedEvents():ReadonlyArray<FiredProcessEvent> return motion.firedEvents();
  public function jointIndices():ReadonlyArray<Int> return motion.jointIndices;
}
