package materia.motion.robot;

import KinematicsKitNative;
import materia.kinematics.AvoidancePair;
import materia.kinematics.FrameVelocityTask;
import materia.kinematics.KinematicProblem;
import materia.kinematics.SolverWorkspace;
import materia.kinematics.StepLimits;
import materia.kinematics.native.DifferentialIk;
import materia.kinematics.native.NativeQpStep;
import materia.motion.kinematics.Twist6;
import materia.robot.manipulation.KinematicGroup;

/** Optional per-tick overrides and solver settings for `ManipulatorServo.step`. */
typedef ServoStepOptions = {
  ?velocityLimits:Array<Float>,
  ?maxIterations:Int,
  ?limitGain:Float,
  ?previousVelocity:Array<Float>,
  ?accelerationLimits:Array<Float>,
  ?ramped:Bool
}

/** One servo tick's answer. */
class ServoStep {
  /** Joint velocities, one per arm DOF, in `q` order. */
  public final velocity:Array<Float>;
  /** True when the QP did not solve and the clamped Haxe damped step was used instead. */
  public final fallback:Bool;
  /** Why the QP stopped (`KinematicsKitNativeConstants.KK_QP_*`), or -1 when it threw. */
  public final qpStatus:Int;
  /** Arm DOF indices whose step sits on a position or velocity bound. */
  public final limited:Array<Int>;
  /** Avoidance pairs that bounded the step, and those whose rows had to be relaxed (COLLISION.md CL5). */
  public final avoided:Array<AvoidancePair>;
  public final relaxed:Array<AvoidancePair>;

  public function new(velocity:Array<Float>,
      fallback:Bool,
      qpStatus:Int,
      public final iterations:Int,
      limited:Array<Int>,
      ?avoided:Array<AvoidancePair>,
      ?relaxed:Array<AvoidancePair>) {
    this.velocity = velocity;
    this.fallback = fallback;
    this.qpStatus = qpStatus;
    this.limited = limited;
    this.avoided = avoided ?? [];
    this.relaxed = relaxed ?? [];
  }
}

/**
 * Bounded differential IK for live servoing (jogging, teleoperation): each
 * tick turns a requested tool twist (at the TCP, in the group's reference
 * frame) into joint velocities for the next period `dt`. It is
 * materia-kinematics's `DifferentialIk` on the group's tool `FrameVelocityTask`,
 * natively on ProxQP:
 *
 *   minimize ½‖W·(J·Δ − twist·dt)‖² + ½λ²‖Δ‖²   subject to `StepLimits`
 *
 * `angularLength` gives angular error its metre-per-radian scale in W;
 * the default preserves the unit-weight metric.
 *
 * with the group's position limits, its velocity limits (`velocityLimits`
 * overrides them) and, given `previousVelocity`, its acceleration limits
 * (`accelerationLimits` overrides them), so the step also never approaches a
 * stop faster than it can brake. `limitGain` and `ramped` are StepLimits'
 * (a ramped step is a streamed plan chunk). If the QP does not solve, the
 * damped step clamped into the same bounds is used, and the answer says so.
 *
 * With `avoidance` set, each tick asks it for the pairs near the arm at `q`
 * (bodies of the group's model; another robot or the environment is -1) and
 * adds their velocity-damper rows (`materia.kinematics.AvoidanceRows`, closing at
 * most `avoidanceSpeed`): the servo stops short of obstacles and slides
 * along them instead of finding out afterwards (COLLISION.md CL5).
 *
 * Keep one per arm and reuse it: the QP warm-starts from the previous tick.
 */
class ManipulatorServo implements std.Disposable {
  final qp:NativeQpStep;
  final problem:KinematicProblem;
  final task:FrameVelocityTask;
  final workspace = SolverWorkspace();
  /** The pairs near the arm at a state of the group's model (COLLISION.md CL5), or null for none. */
  public var avoidance:Null<(materia.kinematics.KinematicState) -> Array<AvoidancePair>> = null;
  /** The speed avoidance rows let a pair close at, far from its safety margin. */
  public var avoidanceSpeed:Float = 0.1;

  public function new(public final manipulator:KinematicGroup, public final damping:Float = 1e-3,
      angularLength:Float = 1.0) {
    if (manipulator == null) throw "Servo requires a manipulator";
    if (!Math.isFinite(damping) || damping < 0.0) throw "Servo damping must be finite and non-negative";
    task = manipulator.toolVelocityTask();
    task.setAngularLength(angularLength);
    qp = NativeQpStep(manipulator.dofCount());
    problem = manipulator.problem().add(task);
  }

  public function step(q:Array<Float>,
      twist:Twist6,
      dt:Float,
      ?options:ServoStepOptions):ServoStep {
    final velocityLimits = options?.velocityLimits;
    final maxIterations = options?.maxIterations ?? 1000;
    final limitGain = options?.limitGain ?? 1.0;
    final previousVelocity = options?.previousVelocity;
    final accelerationLimits = options?.accelerationLimits;
    final ramped = options?.ramped ?? false;
    final n = manipulator.dofCount();
    if (q == null || q.length != n) throw 'Servo requires $n joint values';
    if (twist == null) throw "Servo requires a tool twist";
    if (!(dt > 0.0) || !Math.isFinite(dt)) throw "Servo period must be positive and finite";
    final limits = StepLimits {limitGain, ramped,
      velocity = velocityLimits?.copy() ?? [for (joint in 0...n) {
        final speed = manipulator.group.limitsOf(joint).velocity;
        speed ?? Math.POSITIVE_INFINITY;
      }]};
    if (previousVelocity != null) {
      limits.previousVelocity = previousVelocity.copy();
      limits.acceleration = accelerationLimits?.copy() ?? [for (joint in 0...n) {
        final acceleration = manipulator.group.limitsOf(joint).maxAcceleration;
        acceleration ?? Math.POSITIVE_INFINITY;
      }];
    }
    task.setTwist(twist.toArray(), dt);
    final state = manipulator.stateOf(q);
    final provider = avoidance;
    final pairs = provider == null ? null : provider(state);
    final solved = DifferentialIk.step(problem,
      state,
      dt,
      qp, {
        limits: limits,
        gain: 1.0,
        damping: damping,
        workspace: workspace,
        maxIterations: maxIterations,
        avoidance: pairs,
        xi: avoidanceSpeed
      });
    return ServoStep(solved.velocity,
      solved.fallback,
      solved.status,
      solved.iterations,
      solved.limited,
      solved.avoided,
      solved.relaxed);
  }

  public function dispose():Void qp.dispose();
}
