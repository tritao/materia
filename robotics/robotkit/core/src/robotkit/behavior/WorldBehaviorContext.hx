package robotkit.behavior;

import robotkit.core.RobotCommand;
import robotkit.core.RobotEvent;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;

/** Read-only application input plus bounded command output for one robot. */
class WorldBehaviorContext {
  public final sensors:Array<SensorFrame>;
  public final events:Array<RobotEvent>;

  @:allow(robotkit.behavior.WorldBehaviorRunner) function new(public final snapshot:RobotSnapshot,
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
    commands.push(RobotCommand.JointTargets([robotkit.core.JointTarget.position(joint, target)], expiryNs));
  }
}
