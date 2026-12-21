package motionkit.robot;

import motionkit.AxisTarget;
import motionkit.MotionOptions;
import motionkit.axis.MotionAxis;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.robot.HomingDriver.HomingObservation;
import robotkit.core.Robot;
import robotkit.core.RobotCommand;
import robotkit.core.StopMode;
import robotkit.execution.ExecutionPlanPurpose;
import robotkit.runtime.RobotRuntime;
import std.Int64;

/** Execute seek/backoff/approach as bounded homing plans and native controlled stops. */
class RuntimeHomingDriver implements HomingDriver {
  static var nextTag:Int64 = Int64.ofInt(200000000);
  final robot:Robot;
  final runtime:RobotRuntime;
  final observer:RuntimeHomingObserver;
  final planner:AxisPlanner;
  final axes:Map<Int, HomingAxis> = new Map();
  final mappings:Map<Int, MotionAxis> = new Map();
  final afterLatch:Void->Void;
  final deviceStop:Null<Void->Bool>;

  /** afterLatch resets the caller-owned encoder and stepper-slip monitors. */
  public function new(robot:Robot,
      runtime:RobotRuntime,
      homes:Array<HomingAxis>,
      motionAxes:Array<MotionAxis>,
      afterLatch:Void->Void,
      ?deviceStop:Void->Bool,
      ?derived:CouplingProjection) {
    if (robot == null || runtime == null || homes == null || homes.length == 0
      || motionAxes == null || afterLatch == null) throw "Homing driver requires runtime, axes and latch monitor reset";
    this.robot = robot;
    this.runtime = runtime;
    this.afterLatch = afterLatch;
    this.deviceStop = deviceStop;
    var expanded:Array<MotionAxis> = [];
    var names = robot.description().joints;
    if (homes[0] == null) throw "Homing driver has a null home axis";
    var timestep = homes[0].timestep;
    for (home in homes) {
      if (home == null || axes.exists(home.joint)
        || home.timestep != timestep) throw "Homing driver requires distinct axes on one owner timestep";
      axes.set(home.joint, home);
    }
    for (axis in motionAxes) {
      if (axis == null) throw "Homing driver has a null motion axis";
      var home = axes.get(axis.jointIndices[0]);
      if (home != null && (axis.id != home.id
        || axis.jointScale(0) != 1.0)) throw "Homing requires the independent joint in SI coordinates";
      if (home != null) mappings.set(home.joint, axis);
      expanded.push(new MotionAxis(new MotionAxisBlueprint(axis.id,
        axis.jointIds,
        home == null ? axis.lowerLimit : home.lowerTravel - axis.jointOffset(0),
        home == null ? axis.upperLimit : home.upperTravel - axis.jointOffset(0),
        axis.maxVelocity,
        axis.maxAcceleration,
        axis.homePosition,
        [for (i in 0...axis.jointIndices.length) axis.jointScale(i)],
        [for (i in 0...axis.jointIndices.length) axis.jointOffset(i)]),
        names));
    }
    for (home in homes) {
      var matched = false;
      for (axis in expanded) if (axis.jointIndices[0] == home.joint) matched = true;
      if (!matched) throw "Homing driver has no physical motion mapping";
    }
    planner = new AxisPlanner(expanded, timestep, derived);
    // Runtime positions are already logical; captured edges stay endpoint coordinates.
    observer = new RuntimeHomingObserver(robot, homes, (joint, position) -> position, (joint, edge) -> edge);
  }

  public function observe(joint:Int):HomingObservation return observer.observe(joint);

  public function velocity(joint:Int, velocity:Float, acceleration:Float):Void {
    var axis = requireAxis(joint);
    if (!Math.isFinite(velocity) || velocity == 0.0) throw "Homing seek needs nonzero finite velocity";
    move(axis, velocity < 0.0 ? axis.lowerTravel : axis.upperTravel, Math.abs(velocity), acceleration);
  }

  public function stop(joint:Int, acceleration:Float):Void {
    requireAxis(joint);
    var stopDevice = deviceStop;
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
    var axis = axes.get(joint);
    if (axis == null) throw "Unknown homing drive joint";
    return axis;
  }

  function move(axis:HomingAxis, position:Float, velocity:Float, acceleration:Float):Void {
    if (!Math.isFinite(position) || !Math.isFinite(velocity) || velocity <= 0 || !Math.isFinite(acceleration)
      || acceleration <= 0) throw "Homing plan requires a finite target and positive motion limits";
    var snapshot = robot.snapshot();
    // Homing polls once per owner period. Keep acceleration ramps observable
    // for two periods, including the slow latch pass, rather than producing
    // sub-period segments that a serial device cannot qualify or stream.
    var mapping = mappings.get(axis.joint);
    if (mapping == null) throw "Homing drive lost its logical motion mapping";
    var boundedVelocity = Math.min(velocity, mapping.maxVelocity);
    var boundedAcceleration = Math.min(mapping.maxAcceleration,
      Math.min(acceleration, axis.dynamics.planAcceleration(boundedVelocity)));
    var boundedJerk = Math.min(axis.dynamics.planJerk(boundedVelocity), boundedAcceleration / axis.dynamics.timestep);
    // Native plans anchor on held commanded coordinates, including measured following error.
    var trajectory = planner.plan(snapshot.setpointPositions.toArray(),
      {
        targets: [new AxisTarget(axis.id, position - mapping.jointOffset(0))],
        options: new MotionOptions(boundedVelocity, boundedAcceleration, boundedJerk)
      }).trajectory;
    try {
      var stream = new TrajectoryStream(robot);
      var segments = trajectory.segments();
      stream.begin(segments, trajectory.durationSeconds());
      var native = runtime.snapshot();
      var tag = nextTag;
      nextTag = Int64.add(nextTag, Int64.ofInt(1));
      var tolerances = [for (_ in snapshot.positions.toArray()) 1e-6];
      var plan = stream.motionSubmission(trajectory,
        0,
        segments.length,
        tag,
        Int64.ofInt(0),
        native.modelRevision,
        native.calibrationRevision,
        false,
        tolerances,
        ExecutionPlanPurpose.Homing);
      robot.submit(RobotCommand.ExecutionPlan(plan));
    } catch (error:Dynamic) {
      trajectory.dispose();
      throw 'Homing move ${axis.id} to $position failed: $error; session=${snapshot.sessionState} active=${snapshot.trajectoryActive} queue=${snapshot.trajectoryQueueDepth} observed=${snapshot.positions.toArray()} held=${snapshot.setpointPositions.toArray()}';
    }
    trajectory.dispose();
  }
}
