package materia.motion.robot;

import materia.motion.AxisTarget;
import materia.motion.Feed;
import materia.motion.MotionOptions;
import materia.motion.path.GeometricPath;
import materia.motion.path.PathPoint;
import materia.motion.planner.PathPlanningOptions;

/** Inputs to execute after a controlled stop, captured at command time. */
enum MotionRequest {
  Axes(targets:Array<AxisTarget>, options:Null<MotionOptions>);
  Linear(target:PathPoint, feed:Feed, options:Null<MotionOptions>);
  Path(path:GeometricPath, pathOptions:Null<PathPlanningOptions>, motionOptions:Null<MotionOptions>);
  Queued(command:QueuedMotionRequest);
  Jog(axisId:String, velocity:Float, durationSeconds:Float, acceleration:Float);
}
