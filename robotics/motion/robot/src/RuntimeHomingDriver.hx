package materia.motion.robot;

import materia.motion.AxisTarget;
import materia.motion.MotionOptions;
import materia.motion.axis.MotionAxis;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.robot.HomingDriver.HomingObservation;
import materia.motion.robot.HomingGroupDriver.HomingGroupTarget;
import materia.motion.trajectory.Trajectory;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.core.StopMode;
import materia.robot.execution.ExecutionPlanPurpose;
import materia.robot.runtime.RobotRuntime;
import std.Int64;

/** Optional stop hook, coupling projection and trajectory check for `RuntimeHomingDriver`. */
typedef RuntimeHomingOptions = {
  ?deviceStop:() -> Bool,
  ?derived:CouplingProjection,
  ?trajectoryCheck:(Trajectory) -> Void
}

/** Execute seek/backoff/approach as bounded homing plans and native controlled stops. */
class RuntimeHomingDriver implements HomingGroupDriver {
  @:processWide("thread-safe monotonic plan tag counter via Guarded")
  static final tags = PlanTagCounter(Int64.ofInt(200000000));
  final observer:RuntimeHomingObserver;
  final planner:AxisPlanner;
  final axes:Map<Int, HomingAxis> = Map();
  final mappings:Map<Int, MotionAxis> = Map();
  final deviceStop:Null<() -> Bool>;
  final trajectoryCheck:Null<(Trajectory) -> Void>;

  /** afterLatch resets the caller-owned encoder and stepper-slip monitors. */
  public function new(final robot:Robot,
      final runtime:RobotRuntime,
      homes:Array<HomingAxis>,
      motionAxes:Array<MotionAxis>,
      final afterLatch:() -> Void,
      ?options:RuntimeHomingOptions) {
    if (robot == null || runtime == null || homes == null || homes.length == 0
      || motionAxes == null || afterLatch == null) {
      throw "Homing driver requires runtime, axes and latch monitor reset";
    }
    this.deviceStop = options?.deviceStop;
    this.trajectoryCheck = options?.trajectoryCheck;
    final derived = options?.derived;
    final expanded:Array<MotionAxis> = [];
    final names = robot.description().joints;
    if (homes[0] == null) throw "Homing driver has a null home axis";
    final timestep = homes[0].timestep;
    for (home in homes) {
      if (home == null || axes.exists(home.joint)
        || home.timestep != timestep) {
        throw "Homing driver requires distinct axes on one owner timestep";
      }
      axes.set(home.joint, home);
    }
    for (axis in motionAxes) {
      if (axis == null) throw "Homing driver has a null motion axis";
      final home = axes.get(axis.jointIndices[0]);
      if (home != null && (axis.id != home.id
        || axis.jointScale(0) != 1.0)) {
        throw "Homing requires the independent joint in SI coordinates";
      }
      if (home != null) mappings.set(home.joint, axis);
      expanded.push(MotionAxis(MotionAxisBlueprint(axis.id,
        axis.jointIds,
        home == null ? axis.lowerLimit : home.lowerTravel - axis.jointOffset(0),
        home == null ? axis.upperLimit : home.upperTravel - axis.jointOffset(0),
        axis.maxVelocity,
        axis.maxAcceleration,
        {
          homePosition: axis.homePosition,
          jointScales: [for (i in 0...axis.jointIndices.length) axis.jointScale(i)],
          jointOffsets: [for (i in 0...axis.jointIndices.length) axis.jointOffset(i)]
        }),
        names));
    }
    for (home in homes) {
      var matched = false;
      for (axis in expanded) {
        if (axis.jointIndices[0] == home.joint) matched = true;
      }
      if (!matched) throw "Homing driver has no physical motion mapping";
    }
    planner = AxisPlanner(expanded, timestep, derived);
    // Runtime positions are already logical; captured edges stay endpoint coordinates.
    observer = RuntimeHomingObserver(robot, homes, (joint, position) -> position, (joint, edge) -> edge);
  }

  public function observe(joint:Int):HomingObservation return observer.observe(joint);

  public function velocity(joint:Int, velocity:Float, acceleration:Float):Void {
    final axis = requireAxis(joint);
    if (!Math.isFinite(velocity) || velocity == 0.0) throw "Homing seek needs nonzero finite velocity";
    move(axis, velocity < 0.0 ? axis.lowerTravel : axis.upperTravel, Math.abs(velocity), acceleration);
  }

  public function stop(joint:Int, acceleration:Float):Void {
    requireAxis(joint);
    final stopDevice = deviceStop;
    if (stopDevice != null && stopDevice()) return;
    robot.stop(StopMode.Normal);
  }

  public function latch(switchId:String, counterPosition:Float, leaderCounterPosition:Null<Float>):Void {
    runtime.latchHome(switchId, counterPosition, leaderCounterPosition);
    afterLatch();
  }

  public function moveTo(joint:Int, position:Float, velocity:Float, acceleration:Float):Void move(requireAxis(joint),
    position,
    velocity,
    acceleration);

  public function returnHome(joint:Int, position:Float, velocity:Float,
      acceleration:Float):Void move(requireAxis(joint),
    position,
    velocity,
    acceleration);

  function requireAxis(joint:Int):HomingAxis {
    final axis = axes.get(joint);
    if (axis == null) throw "Unknown homing drive joint";
    return axis;
  }

  function move(axis:HomingAxis, position:Float, velocity:Float, acceleration:Float):Void
    moveGroup([HomingGroupTarget(joint: axis.joint, position:)], velocity, acceleration);

  public function stopGroup(joints:Array<Int>, acceleration:Float):Void {
    if (joints == null || joints.length == 0) throw "Homing stop needs its group";
    for (joint in joints) requireAxis(joint);
    stop(joints[0], acceleration);
  }

  public function moveGroup(targets:Array<HomingGroupTarget>, velocity:Float, acceleration:Float):Void {
    if (targets == null || targets.length == 0 || !Math.isFinite(velocity) || velocity <= 0
      || !Math.isFinite(acceleration) || acceleration <= 0) {
      throw "Homing group needs finite targets and positive motion limits";
    }
    final mapped:Array<AxisTarget> = [];
    final seen = Map<Int, Bool>();
    var boundedVelocity = velocity;
    var boundedAcceleration = acceleration;
    var boundedJerk = Math.POSITIVE_INFINITY;
    for (target in targets) {
      if (target == null || !Math.isFinite(target.position)
        || seen.exists(target.joint)) {
        throw "Homing group targets must be finite and distinct";
      }
      final axis = requireAxis(target.joint);
      final mapping = mappings.get(target.joint);
      if (mapping == null) throw "Homing group has no physical axis mapping";
      seen.set(target.joint, true);
      mapped.push(AxisTarget(axis.id, target.position - mapping.jointOffset(0)));
      boundedVelocity = Math.min(boundedVelocity, mapping.maxVelocity);
      final axisAcceleration = Math.min(mapping.maxAcceleration,
        Math.min(acceleration, axis.dynamics.planAcceleration(boundedVelocity)));
      boundedAcceleration = Math.min(boundedAcceleration, axisAcceleration);
      boundedJerk = Math.min(boundedJerk,
        Math.min(axis.dynamics.planJerk(boundedVelocity), axisAcceleration / axis.dynamics.timestep));
    }
    final snapshot = robot.snapshot();
    // Common limits give equal-displacement members the same rest-to-rest law.
    // The complete joint projection, including passive followers, stays intact.
    final trajectory = planner.plan(snapshot.setpointPositions.toArray(),
      {
        targets: mapped,
        options: MotionOptions(boundedVelocity, boundedAcceleration, boundedJerk)
      }).trajectory;
    try {
      final check = trajectoryCheck;
      if (check != null) check(trajectory);
      final stream = TrajectoryStream(robot);
      final segments = trajectory.segments();
      stream.begin(segments, trajectory.durationSeconds());
      final native = runtime.snapshot();
      final tag = tags.take();
      final tolerances = [for (_ in snapshot.positions.toArray()) 1e-6];
      final plan = stream.motionSubmission(trajectory,
        {first: 0, last: segments.length, tag: tag, startNs: Int64.ofInt(0)},
        {
          modelRevision: native.modelRevision,
          calibrationRevision: native.calibrationRevision,
          jerkUnchecked: false,
          jointTolerances: tolerances,
          purpose: ExecutionPlanPurpose.Homing
        });
      robot.submit(RobotCommand.ExecutionPlan(plan));
    } catch (error:Exception) {
      trajectory.dispose();
      throw 'Homing group ${[for (target in targets) target.joint + ":" + target.position].join(",")} failed: $error; session=${snapshot.sessionState} active=${snapshot.trajectoryActive} queue=${snapshot.trajectoryQueueDepth} observed=${snapshot.positions.toArray()} held=${snapshot.setpointPositions.toArray()}';
    }
    trajectory.dispose();
  }
}
