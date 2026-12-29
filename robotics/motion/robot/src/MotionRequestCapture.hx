package materia.motion.robot;

import materia.motion.AxisTarget;
import materia.motion.Feed;
import materia.motion.MotionOptions;
import materia.motion.path.GeometricPath;
import materia.motion.path.PathPoint;
import materia.motion.planner.PathPlanningOptions;
import materia.motion.trajectory.Trajectory;

/** Copies caller-owned command inputs before a stop can defer execution. */
class MotionRequestCapture {
  public static function axes(targets:Array<AxisTarget>,
      options:Null<MotionOptions>):MotionRequest return MotionRequest.Axes(copyTargets(targets),
    copyOptions(options));

  public static function linear(target:PathPoint,
      feed:Feed, options:Null<MotionOptions>):MotionRequest return MotionRequest.Linear(copyPoint(target),
    copyFeed(feed),
    copyOptions(options));

  public static function path(path:GeometricPath,
      pathOptions:Null<PathPlanningOptions>,
      motionOptions:Null<MotionOptions>):MotionRequest return MotionRequest.Path(copyPath(path),
    copyPathOptions(pathOptions),
    copyOptions(motionOptions));

  public static function jog(axisId:String,
      velocity:Float, durationSeconds:Float, acceleration:Float):MotionRequest return MotionRequest.Jog(axisId,
    velocity,
    durationSeconds,
    acceleration);

  public static function queuedAxes(targets:Array<AxisTarget>,
      options:Null<MotionOptions>):MotionRequest return MotionRequest.Queued(QueuedMotionRequest.Axes(copyTargets(targets),
    copyOptions(options)));

  public static function queuedLinear(target:PathPoint,
      feed:Feed,
      options:Null<MotionOptions>):MotionRequest return MotionRequest.Queued(QueuedMotionRequest.Linear(copyPoint(target),
    copyFeed(feed),
    copyOptions(options)));

  public static function queuedPath(path:GeometricPath,
      pathOptions:Null<PathPlanningOptions>,
      motionOptions:Null<MotionOptions>):MotionRequest return MotionRequest.Queued(QueuedMotionRequest.Path(copyPath(path),
    copyPathOptions(pathOptions),
    copyOptions(motionOptions)));

  public static function queuedTrajectory(value:Trajectory):MotionRequest return MotionRequest.Queued(QueuedMotionRequest.Trajectory(value.segments()));

  static function copyTargets(targets:Array<AxisTarget>):Array<AxisTarget> {
    if (targets == null) throw "Axis motion targets are required";
    return [for (target in targets) {
      if (target == null) throw "Axis motion target cannot be null";
      AxisTarget(target.axis, target.position);
    }];
  }

  static function copyPoint(point:PathPoint):PathPoint {
    if (point == null) throw "Linear motion target is required";
    return PathPoint(point.x, point.y, point.z);
  }

  static function copyFeed(feed:Feed):Feed {
    if (feed == null) throw "Motion feed is required";
    return Feed(feed.value);
  }

  static function copyOptions(options:Null<MotionOptions>):Null<MotionOptions> return options == null
    ? null : MotionOptions(options.maxVelocity,
    options.maxAcceleration,
    options.maxJerk);

  static function copyPathOptions(options:Null<PathPlanningOptions>):Null<PathPlanningOptions> return options
    == null ? null : PathPlanningOptions(options.exactStop,
    options.blendTolerance,
    options.maxBlendTurnAngleRadians);

  static function copyPath(path:GeometricPath):GeometricPath {
    if (path == null) throw "Geometric path is required";
    return GeometricPath(path.primitives);
  }
}
