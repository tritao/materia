package materia.process.motion;

import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.path.PoseWaypoint;
import materia.process.path.Toolpath;
import materia.spatial.Transform3;

/** Converts RobotKit authoring points into a framed MotionKit process path. */
class ToolpathPosePath {
  public static function convert(toolpath:Toolpath, channel:String, rotationWeight:Float = 0.1):PosePath {
    if (toolpath == null || toolpath.points.length < 2) throw "Toolpath conversion needs at least two points";
    final primitives:Array<PosePrimitive> = [];
    final events:Array<PathEvent> = [];
    var distance = 0.0;
    var wasOn = false;
    for (i in 0...(toolpath.points.length - 1)) {
      final current = toolpath.points[i];
      final next = toolpath.points[i + 1];
      if (current.processOn != wasOn) {
        events.push(PathEvent(distance, channel, EventValue.Digital(current.processOn)));
        wasOn = current.processOn;
      }
      final start = waypoint(current.work_T_tcp, current.positionTolerance, current.orientationTolerance);
      final end = waypoint(next.work_T_tcp, next.positionTolerance, next.orientationTolerance);
      if (PoseMath.distance(start.pose, end.pose) <= 1e-12 && PoseMath.angle(start.pose, end.pose) <= 1e-12) continue;
      final segment = PoseLine(start, end, OrientationPolicy.Interpolated, rotationWeight, next.feedRate);
      primitives.push(segment);
      distance += segment.length();
    }
    if (primitives.length == 0) throw "Toolpath conversion needs a nonzero path";
    if (wasOn) events.push(PathEvent(distance, channel, EventValue.Digital(false)));
    return PosePath(toolpath.frameId, primitives, events);
  }

  static function waypoint(transform:Transform3, positionTolerance:Float, orientationTolerance:Float):PoseWaypoint {
    return PoseWaypoint(transform, positionTolerance, orientationTolerance);
  }
}
