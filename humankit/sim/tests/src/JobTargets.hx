import humankit.HumanTargetBox;
import humankit.job.HumanJobTargets;

class JobTargets implements HumanJobTargets {
  public final boxes:Map<String, HumanTargetBox> = new Map();
  /** Boxes the worker must walk round. */
  public final blocking:Array<HumanTargetBox> = [];
  public function new() {}
  public function obstacles():Array<HumanTargetBox> return blocking;
  public function box(objectId:String):Null<HumanTargetBox> return boxes.get(objectId);
}
