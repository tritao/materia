package materia.machine.process.program;

import materia.motion.MotionOptions;
import materia.motion.event.EventValue;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.JointKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotorSpaceConstraints;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.trajectory.ValidationLimits;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionMember;
import materia.project.SceneArtifact.SceneArtifactAxisProgram;
import nativekit.sim.SimSession;
import std.Int64;

/** Executes the generated independent-axis program through the normal robot plan stream. */
class MachineProgramPlayer implements SessionMember {
  /**
   * The share of each axis limit the program is planned to. A controller checks its own rounded copy of the plan, which
   * a plan at the limit itself would exceed.
   */
  static inline final LIMIT_SHARE = 0.95;

  final cellInput:Null<(String) -> Null<EventValue>>;
  final compiler:ProgramCompiler;
  final indices:Array<Int>;
  final program:MotionProgram;
  final tolerance:Float;
  final synchronizationDelay:Float;
  var readyAt:Float;
  public private(set) var motion:ManipulatorMotion;
  public private(set) var passes:Int = 0;
  public private(set) var failure:Null<String> = null;
  var started = false;
  var finished = false;

  public function new(final authored:SceneArtifactAxisProgram,
      final robot:AssemblyRobot,
      final session:SimSession,
      virtualDevice:Bool = false,
      ?cellInput:(String) -> Null<EventValue>) {
    this.cellInput = cellInput;
    tolerance = authored.positionTolerance ?? 1e-5;
    // Two deterministic time-sync replies establish the board's host clock mapping.
    synchronizationDelay = virtualDevice ? 0.15 : 0.0;
    readyAt = session.simulationTime() + synchronizationDelay;
    indices = [];
    final origins:Array<Float> = [];
    final velocities:Array<Float> = [];
    final accelerations:Array<Float> = [];
    final jerks:Array<Float> = [];
    final sources:Array<String> = [];
    final limits = ValidationLimits(authored.axes.length,
      Int64.ofInt(robot.blueprint.revision),
      Int64.ofInt(robot.blueprint.calibrationRevision));
    for (i in 0...authored.axes.length) {
      final found = [for (j in 0...robot.model.joints.length) if (robot.model.joints[j].id == authored.axes[i]) j];
      if (found.length != 1) throw "Machine program axis is missing";
      indices.push(found[0]);
      final joint = robot.model.joints[found[0]];
      final bound = joint.limits;
      if ([for (coupling in robot.model.couplings) if (coupling.follower
        == joint.id) coupling].length > 0) {
        throw "Machine programs must plan independent axes";
      }
      velocities.push(bound.requireVelocity() * LIMIT_SHARE);
      accelerations.push(bound.requireAcceleration() * LIMIT_SHARE);
      jerks.push(bound.requireJerk() * LIMIT_SHARE);
      sources.push(bound.jerkSource);
      if (bound.lower < bound.upper) limits.position(i, bound.lower, bound.upper);
      limits.velocity(i, velocities[i]);
      limits.acceleration(i, accelerations[i]);
      limits.jerk(i, jerks[i]);
      final placed = robot.jointPlacements.get(joint.id);
      if (placed == null) throw 'Machine program axis ${joint.id} has no assembly placement';
      origins.push(placed);
      for (w in 0...authored.waypoints.length) {
        final at = authored.waypoints[w][i];
        if (bound.lower < bound.upper && (at - placed < bound.lower || at - placed > bound.upper))
          throw 'Machine program waypoint $w puts axis ${joint.id} at $at, outside its travel ${bound.lower + placed} to ${bound.upper + placed}';
      }
    }
    compiler = ProgramCompiler(JointKinematics(indices.length),
      limits,
      "machine-axes",
      {
        maxVelocity: velocities,
        maxAcceleration: accelerations,
        maxJerk: jerks,
        jerkProvenance: sources,
        startTolerances: StartTolerances.uniform(indices.length, tolerance, 0.02, 0.02)
      });
    compiler.motorSpace = MotorSpaceConstraints.of(robot.model, authored.axes, LIMIT_SHARE);
    compiler.planCheck = PlanCheck(robot.model, authored.axes);
    // The program names axis coordinates as the machine does; the robot's joints count from where the assembly was placed.
    program = MotionProgram([for (point in authored.waypoints)
      MotionOp.MoveJ(MoveTarget.JointTarget([for (i in 0...point.length) point[i] - origins[i]]),
      MotionOptions(),
      Blend.ExactStop)]);
    motion = newMotion();
  }

  function newMotion():ManipulatorMotion return ManipulatorMotion(robot.robot,
    compiler,
    channel -> cellInput == null ? null : cellInput(channel),
    () -> robot.runtime.pollEvents(),
    indices,
    {completionPositionTolerance: [for (_ in indices) tolerance]});

  public function feed():Void {
    if (failure != null || finished || session.simulationTime() < readyAt) return;
    if (!started) {
      motion.run(program);
      started = true;
    }
    motion.update(session.fixedTimestep());
    failure = motion.failure;
    if (motion.completed) {
      passes++;
      if (authored.loop) {
        started = false;
        motion = newMotion();
      } else {
        finished = true;
      }
    }
  }

  /** Retiring stops what runs, as before a reset. */
  public function dispose(?releases:Array<() -> Void>):Void beforeReset();

  public function beforeReset():Void {
    if (motion.running) motion.abort();
  }
  public function reset():Void {
    motion = newMotion();
    started = false;
    finished = false;
    passes = 0;
    failure = null;
    readyAt = session.simulationTime() + synchronizationDelay;
  }
  public function present():Void {}
}
