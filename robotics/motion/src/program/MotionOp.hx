package materia.motion.program;

import materia.motion.MotionOptions;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PosePath;
import materia.spatial.Transform3;

/** Controller-independent requested motion and program barriers. */
enum MotionOp {
  MoveJ(target:MoveTarget, limits:MotionOptions, blend:Blend);
  MoveL(pose:Transform3, frameId:String, feed:Float, blend:Blend, ?freedom:OrientationPolicy);
  MoveC(via:Transform3, end:Transform3, frameId:String, feed:Float, blend:Blend, ?freedom:OrientationPolicy);
  FollowPath(path:PosePath, frameId:String, timing:Float, events:Array<PathEvent>);
  Dwell(seconds:Float);
  SetOutput(channel:String, value:EventValue);
  /** A null timeout waits indefinitely. */
  WaitInput(channel:String, predicate:InputPredicate, timeoutSeconds:Null<Float>);
}
