package robotkit.material;

import robotkit.core.RobotId;

/** Immutable fork observation derived from one RobotSnapshot. */
class ForkState {

  public function new(public final robotId:RobotId,
      public final lift:ForkAxisState,
      public final tilt:Null<ForkAxisState>,
      public final spread:Null<ForkAxisState>,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String) {
    if (robotId == null || lift == null || sourceClockId == null || sourceClockId == "" || receivedClockId == null
      || receivedClockId == "") {
      throw "Fork state requires robot, lift, and clock identities";
    }
  }
}
