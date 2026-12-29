package materia.robot.recording;

import materia.robot.core.RobotCommand;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;

/** Minimal recording interface accepted by the Robot recording adapter. */
interface RobotRecordingSink {
  function recordCommand(command:RobotCommand, ?robotId:RobotId):Void;
  function recordSensor(robotId:RobotId, frame:materia.robot.core.SensorFrame):Void;
  function recordSnapshot(snapshot:RobotSnapshot):Void;
  function recordFault(fault:RobotFault):Void;
  function recordRobotEvent(robotId:RobotId, event:RobotEvent):Void;
}
