package materia.robot.manipulation;

import materia.robot.model.Frame;
import materia.robot.model.FrameId;
import materia.robot.model.JointId;
import materia.robot.model.LinkId;
import materia.robot.model.RobotModel;

/** External joints come from the include owning the nearest physical tool flange. */
class ExternalAxes {
  public static function derive(robot:RobotModel, root:LinkId, tool:FrameId):Array<JointId> {
    var target:Null<Frame> = null;
    for (frame in robot.frames) {
      if (frame.id == tool) target = frame;
    }
    if (target == null) throw 'Cannot derive external axes: missing tool frame "$tool"';
    final path = KinematicGroup.walk(robot, root, target.link.id);
    var link = target.link.id;
    var owner:Null<String> = null;
    var index = path.length;
    while (true) {
      for (frame in robot.frames) {
        if (frame.link.id == link && frame.flangeIncludePath != null) {
          if (owner != null && owner != frame.flangeIncludePath) throw 'Ambiguous flange ownership on link "$link"';
          owner = frame.flangeIncludePath;
        }
      }
      if (owner != null || index == 0) break;
      index--;
      link = path[index].parent.id;
    }
    if (owner == null) return [];
    final result:Array<JointId> = [];
    for (joint in path) {
      final scope = joint.includePath;
      if (scope == null) throw 'Assembly joint "${joint.id}" has no include ownership';
      if (owner != "" && scope != owner && !scope.startsWith(owner + "/")) result.push(joint.id);
    }
    return result;
  }
}
