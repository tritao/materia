package materia.process.motion;

import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ProgramCompiler;

import materia.motion.MotionOptions;
import materia.motion.kinematics.IkTolerance;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.process.path.Toolpath;
import materia.robot.core.Robot;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.KinematicGroup;

/** IK solver and joint-continuity tolerances for `ToolpathPlanRunner.create`. */
typedef ToolpathPlanConfig = {
  maxJointJump:Float,
  positionTolerance:Float,
  orientationTolerance:Float,
  ikMaxIterations:Int,
  ikDamping:Float
}

/** Plans joint moves through the authored poses of a toolpath. */
class ToolpathPlanRunner implements materia.process.skill.ToolpathPlanRunner {
  var cutActive:Bool = false;
  var processSpans:Array<Bool> = [];

  public static function create(robot:Robot,
      manipulator:KinematicGroup,
      frameId:String,
      planning:PlanningLimits,
      config:ToolpathPlanConfig):ToolpathPlanRunner {
    final maxJointJump = config.maxJointJump;
    final positionTolerance = config.positionTolerance;
    final orientationTolerance = config.orientationTolerance;
    final ikMaxIterations = config.ikMaxIterations;
    final ikDamping = config.ikDamping;
    final count = manipulator.group.count();
    planning.requireGroup(manipulator);
    final limits = planning.validation();
    final solver = ManipulatorKinematics(manipulator, 1e-8);
    final compiler = ProgramCompiler(solver,
      limits,
      frameId,
      {
        maxVelocity: planning.velocity,
        maxAcceleration: planning.acceleration,
        maxJerk: planning.jerk,
        jerkProvenance: planning.jerkProvenance,
        startTolerances: planning.startTolerances(positionTolerance)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: maxJointJump,
        positionTolerance: positionTolerance,
        orientationTolerance: orientationTolerance,
        ikTolerance: IkTolerance(positionTolerance, orientationTolerance, ikMaxIterations, ikDamping)
      }) {
        planningAssumptions = planning.assumptions.copy(),
        planCheck = planning.check()
      };
    final indices = [for (target in manipulator.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> null,
      function() return {events: [], overflow: false},
      indices);
    return ToolpathPlanRunner(motion,
      manipulator,
      positionTolerance,
      orientationTolerance,
      ikMaxIterations,
      ikDamping,
      maxJointJump);
  }

  public function new(public final motion:ManipulatorMotion,
      public final manipulator:KinematicGroup,
      public final positionTolerance:Float,
      public final orientationTolerance:Float,
      public final ikMaxIterations:Int,
      public final ikDamping:Float,
      public final maxJointJump:Float) {}

  public function run(toolpath:Toolpath, seed:Array<Float>):Void {
    if (toolpath == null || toolpath.points.length < 2) throw "Toolpath plan needs at least two points";
    if (toolpath.frameId
      != motion.compiler.frameId) {
      throw 'Toolpath frame ${toolpath.frameId} does not match ${motion.compiler.frameId}';
    }
    if (seed == null || seed.length != manipulator.group.count()) throw "Toolpath plan needs one seed value per joint";
    var previous = seed.copy();
    var previousPose = manipulator.tcpPose(seed);
    final ops:Array<MotionOp> = [];
    processSpans = [];
    for (index in 0...toolpath.points.length) {
      final point = toolpath.points[index];
      final ik = manipulator.solve(point.work_T_tcp,
        previous,
        IkOptions(positionTolerance, orientationTolerance, ikMaxIterations, ikDamping));
      if (!ik.converged) throw "Toolpath waypoint is unreachable";
      var jump = 0.0;
      for (joint in 0...previous.length) jump = Math.max(jump, Math.abs(ik.q[joint] - previous[joint]));
      if (jump > maxJointJump) throw 'Toolpath waypoint joint jump $jump exceeds $maxJointJump';
      final linearDistance = point.work_T_tcp.translation().sub(previousPose.translation()).norm();
      final angularDistance = previousPose.rotation().angularDistance(point.work_T_tcp.rotation()) * 0.1;
      final pathDistance = Math.sqrt(linearDistance * linearDistance + angularDistance * angularDistance);
      final jointSpeed = pathDistance > 1e-9 ? jump * point.feedRate / pathDistance : 0.0;
      ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(ik.q), MotionOptions(jointSpeed), Blend.ExactStop));
      // Spatial cutting is active only on engaged translation spans; a curl
      // at one position does not extend the swept cut area.
      processSpans.push(point.processOn && linearDistance > 1e-9);
      previous = ik.q;
      previousPose = point.work_T_tcp;
    }
    cutActive = false;
    motion.run(MotionProgram(ops));
  }

  public function update(dtSeconds:Float):Void {
    final before = motion.progress().op;
    motion.update(dtSeconds);
    // The observed interval belongs to the move active before advancement.
    // The next op may be an approach or retract reached exactly at this tick.
    cutActive = spanIsOn(before);
  }
  function spanIsOn(index:Int):Bool return index >= 0 && index < processSpans.length && processSpans[index];
  public function abort():Void {
    motion.abort();
    cutActive = false;
  }
  public function running():Bool return motion.running;
  public function completed():Bool return motion.completed;
  public function failure():Null<String> return motion.failure;
  public function cuttingMoveActive():Bool return cutActive;
}
