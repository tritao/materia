package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.spatial.LengthUnit;
import materia.spatial.Transform3;

/** Frame conversions for end effector (EOAT) integration with RobotKit. */
class EndEffectorFrames {
  /** Coordinates in a +Y connector basis expressed in a +Z robot basis. */
  public static function pointYToZ(x:Float,
      y:Float, z:Float):{x:Float, y:Float, z:Float} return {x: x, y: -z, z: y};

  /** Change both connector-relative bases from MachineKit +Y to RobotKit +Z. */
  public static function approachYToZ(frame:AssemblyFrame):AssemblyFrame {
    final half = Math.sqrt(0.5);
    final toRobot:AssemblyFrame = AssemblyFrame(0, 0, 0, half, 0, 0, half);
    return AssemblyFrames.compose(AssemblyFrames.compose(toRobot, frame), AssemblyFrames.inverse(toRobot));
  }

  public static function toRobotFrame(frame:ConnectorFrame):Transform3 return AssemblyFrames.toTransform(approachYToZ(frame.raw()),
    LengthUnit.METRES_PER_MM);
}
