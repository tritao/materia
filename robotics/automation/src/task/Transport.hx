package materia.automation.task;

import materia.robot.material.Payload;

/** Move a known payload from one facility station to another. */
class Transport extends Task {

  public function new(id:String, public final pickupStationId:String, public final destinationStationId:String,
      public final payload:Payload) {
    super(id, TaskKind.Transport);
    if (pickupStationId == null || pickupStationId == ""
      || destinationStationId == null || destinationStationId == "" || pickupStationId == destinationStationId
      || payload == null) {
      throw "Transport requires distinct stations and a payload";
    }
  }
}
