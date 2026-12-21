package machinekit.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Transform3;

/** Frame conversions for end effector (EOAT) integration with RobotKit. */
class EndEffectorFrames {
  /** Coordinates in a +Y connector basis expressed in a +Z robot basis. */
  public static function pointYToZ(x:Float,
      y:Float, z:Float):{x:Float, y:Float, z:Float} return {x: x, y: -z, z: y};

  /** Change both connector-relative bases from MachineKit +Y to RobotKit +Z. */
  public static function approachYToZ(frame:AssemblyFrame):AssemblyFrame {
    var half = Math.sqrt(0.5);
    var toRobot:AssemblyFrame = {x: 0, y: 0, z: 0, qx: half, qy: 0, qz: 0, qw: half};
    return AssemblyFrames.compose(AssemblyFrames.compose(toRobot, frame), AssemblyFrames.inverse(toRobot));
  }

  /** Convert a millimetre frame to a metre rigid transform. */
  public static function toMetres(frame:AssemblyFrame):Transform3 return new Transform3(frame.x * 0.001,
    frame.y * 0.001,
    frame.z * 0.001,
    frame.qx,
    frame.qy,
    frame.qz,
    frame.qw);

  public static function toRobotFrame(frame:ConnectorFrame):Transform3 return toMetres(approachYToZ(frame.raw()));
}
