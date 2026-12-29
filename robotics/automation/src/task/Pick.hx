package materia.automation.task;

import materia.robot.material.Payload;

/** Retrieve a payload from one addressed rack slot. */
class Pick extends Task {

  public function new(id:String, public final rackId:String, public final slotId:String, public final payload:Payload) {
    super(id, TaskKind.Pick);
    if (rackId == null || rackId == ""
      || slotId == null || slotId == "" || payload == null) {
      throw "Pick requires a rack, slot, and payload";
    }
  }
}
