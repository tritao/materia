package materia.robot.recording;

import materia.robot.core.RobotCommand;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.world.RobotWorldEvent;
import materia.robot.world.WorldSnapshot;

/** One typed entry in a deterministic RobotKit recording. */
enum RobotRecordingEvent {
  Command(value:RobotCommand);
  RobotSnapshot(value:RobotSnapshot);
  Sensor(robotId:RobotId, value:SensorFrame);
  Fault(value:RobotFault);
  World(value:WorldSnapshot);
  WorldEvent(value:RobotWorldEvent);
  ProcessEvent(value:FiredProcessEvent);
  Channel(robotId:RobotId, channelName:String, payload:Any);
}
