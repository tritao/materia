package materia.motion.robot;

import materia.motion.AxisTarget;
import materia.motion.Feed;
import materia.motion.MotionOptions;
import materia.motion.path.GeometricPath;
import materia.motion.path.PathPoint;
import materia.motion.planner.PathPlanningOptions;

/** Queued command payloads held behind a replacement stop. */
enum QueuedMotionRequest {
  Axes(targets:Array<AxisTarget>, options:Null<MotionOptions>);
  Linear(target:PathPoint, feed:Feed, options:Null<MotionOptions>);
  Path(path:GeometricPath, pathOptions:Null<PathPlanningOptions>, motionOptions:Null<MotionOptions>);
  Trajectory(segments:Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}>);
}
