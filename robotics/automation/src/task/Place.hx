package materia.automation.task;

import materia.robot.material.Payload;

/** Place a payload into one addressed rack slot. */
class Place extends Task {

  public function new(id:String, public final rackId:String, public final slotId:String, public final payload:Payload) {
    super(id, TaskKind.Place);
    if (rackId == null || rackId == ""
      || slotId == null || slotId == "" || payload == null) {
      throw "Place requires a rack, slot, and payload";
    }
  }
}
