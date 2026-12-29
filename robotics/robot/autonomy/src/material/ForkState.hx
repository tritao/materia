package materia.robot.material;

import materia.robot.core.RobotId;

/** Source and receipt timestamps and clocks for a ForkState observation. */
typedef ForkStamp = {
  sourceTimestampNs:Int64,
  receivedTimestampNs:Int64,
  sourceClockId:String,
  receivedClockId:String
}

/** Immutable fork observation derived from one RobotSnapshot. */
class ForkState {
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;

  public function new(public final robotId:RobotId,
      public final lift:ForkAxisState,
      public final tilt:Null<ForkAxisState>,
      public final spread:Null<ForkAxisState>,
      stamp:ForkStamp) {
    final sourceClockId = stamp.sourceClockId;
    final receivedClockId = stamp.receivedClockId;
    if (robotId == null || lift == null || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "") {
      throw "Fork state requires robot, lift, and clock identities";
    }
    this.sourceTimestampNs = stamp.sourceTimestampNs;
    this.receivedTimestampNs = stamp.receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
  }
}
