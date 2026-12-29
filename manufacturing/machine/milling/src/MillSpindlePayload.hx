package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;

/** Shared construction for installed spindle packages: members are placed at their installed pose and mated to a
 * parent at that pose, so the solved assembly reproduces the layout exactly.
 */
class MillSpindlePayload extends MachineAssembly {
  function requirePose(positions:Map<String, AssemblyFrame>, parent:String):AssemblyFrame {
    final pose = positions.get(parent);
    if (pose == null) throw 'Missing solved pose for "$parent"';
    return pose;
  }

  /** A member turning about its local Z on `parent`. */
  function rotating(id:String, part:MachineComponent, pose:AssemblyFrame, parent:String, joint:String,
      maximumSpeed:Float):Void {
    addComponent(id, part, pose);
    final positions = solvedPoses();
    final frame = F.translation(pose.x, pose.y, pose.z);
    addMemberConnector(parent, 'to-$id', F.compose(F.inverse(requirePose(positions, parent)), frame));
    addMemberConnector(id, "seat", F.compose(F.inverse(pose), frame));
    addMateOnAxis(joint, "continuous", parent, 'to-$id', id, "seat", {
      axis: AssemblyVector(0, 0, 1),
      value: 0,
      limits: {lower: null, upper: null, velocity: maximumSpeed, effort: null}
    });
  }

  function fixed(id:String, part:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    addComponent(id, part, pose);
    final positions = solvedPoses();
    addMemberConnector(parent, 'to-$id', F.compose(F.inverse(requirePose(positions, parent)), pose));
    addMemberConnector(id, "seat", F.identity());
    addMate('attach-$id', "fixed", parent, 'to-$id', id, "seat");
  }

  /** A member that slides `stroke` down the spindle axis from its installed pose (drawbar release). */
  function moving(id:String, part:MachineComponent, pose:AssemblyFrame, parent:String, stroke:Float):Void {
    addComponent(id, part, pose);
    final positions = solvedPoses();
    addMemberConnector(parent, 'to-$id', F.compose(F.inverse(requirePose(positions, parent)), pose));
    addMemberConnector(id, "seat", F.identity());
    addMateOnAxis('$id-release', "prismatic", parent, 'to-$id', id, "seat", {
      axis: AssemblyVector(0, 0, -1),
      value: 0,
      limits: {lower: 0, upper: stroke, velocity: null, effort: null}
    });
  }
}
