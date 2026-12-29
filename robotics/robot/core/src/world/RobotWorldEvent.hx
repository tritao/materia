package materia.robot.world;

import materia.robot.core.RobotId;

/** Adapter notifications applied by RobotWorld on its owner event-loop turn. */
enum RobotWorldEvent {
  RobotAttached(id:RobotId);
  RobotDetached(id:RobotId);
  RobotChanged(id:RobotId);
}
