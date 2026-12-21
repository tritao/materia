package humankit.job;

import humankit.HumanTargetBox;

interface HumanJobTargets {
  public function box(objectId:String):Null<HumanTargetBox>;

  /** Static boxes a walking body must not pass through (platforms, racks, tables); parts and the floor need not be listed. */
  public function obstacles():Array<HumanTargetBox>;
}
