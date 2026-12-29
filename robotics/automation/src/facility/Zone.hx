package materia.automation.facility;

import materia.robot.mobile.Footprint;

/** Named planar work area with a boundary expressed in a facility frame. */
class Zone {
  public final boundary:Footprint;

  public function new(public final id:String, public final name:String, public final frameId:String,
      boundary:Footprint) {
    if (id == null || id == "" || name == null || name == ""
      || frameId == null || frameId == "" || boundary == null) {
      throw "Zone requires an ID, frame, and boundary";
    }
    this.boundary = Footprint(boundary.vertices());
  }
}
