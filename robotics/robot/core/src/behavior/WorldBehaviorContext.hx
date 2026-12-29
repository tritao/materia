package materia.robot.behavior;

import materia.robot.core.RobotCommand;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;

/** Read-only application input plus bounded command output for one robot. */
class WorldBehaviorContext {
  public final sensors:Array<SensorFrame>;
  public final events:Array<RobotEvent>;

  internal function new(public final snapshot:RobotSnapshot,
      events:Array<RobotEvent>,
      final commands:Array<RobotCommand>,
      sensorFrames:Array<SensorFrame>) {
    this.sensors = sensorFrames.copy();
    this.events = events.copy();
  }

  public function jointPosition(joint:Int, target:Float, ?expiryNs:Int64):Void {
    // A world behavior cannot assume that source and endpoint clocks share an
    // epoch. A concrete adapter assigns its local default deadline; callers
    // may still provide an explicit endpoint-clock deadline.
    commands.push(RobotCommand.JointTargets([materia.robot.core.JointTarget.position(joint, target)], expiryNs));
  }
}
