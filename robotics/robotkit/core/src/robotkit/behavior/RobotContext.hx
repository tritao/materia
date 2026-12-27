package robotkit.behavior;

import robotkit.core.RobotEvent;
import robotkit.runtime.RobotSnapshot;
import std.Int64;

/** Read-only snapshot plus bounded intent output exposed to a behavior. */
class RobotContext {
  public static inline final DEFAULT_INTENT_LIFETIME_NS:Int = 50_000_000;

  public final events:Array<RobotEvent>;

  @:allow(robotkit.behavior.RobotBehaviorRunner) function new(public final snapshot:RobotSnapshot,
      final intents:IntentBuffer,
      events:Array<RobotEvent>) {
    this.events = events.copy();
  }

  public function jointTarget(joint:Int, mode:Int, target:Float, ?expiryNs:Int64):Void {
    final expiry = expiryNs == null // Expiry is evaluated by the receiver's clock. Source time may be a
      // simulator/device epoch and must not be mixed with receive time.
      ?Int64.add(snapshot.receivedTimestampNs, Int64.ofInt(DEFAULT_INTENT_LIFETIME_NS)):expiryNs;
    intents.publish(JointTargetIntent(joint, mode, target, expiry));
  }
}
