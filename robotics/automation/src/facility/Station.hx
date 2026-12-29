package materia.automation.facility;

import materia.spatial.Pose2;

/**
 * A named operational location in a zone. A station's pose is where a person stands to work at it; the
 * optional surface is the top they work over, placed relative to that pose.
 */
class Station {
  public final pose:Pose2;
  /** The work top at this station, or null when the facility does not describe one. */
  public final surface:Null<Surface>;

  public function new(public final id:String, public final name:String, public final zoneId:String,
      public final frameId:String, pose:Pose2, ?surface:Surface) {
    if (id == null || id == "" || name == null || name == "" || zoneId == null || zoneId == ""
      || frameId == null || frameId == "" || pose == null) {
      throw "Station requires an ID, zone, frame, and pose";
    }
    this.pose = Pose2(pose.x, pose.y, pose.yaw);
    this.surface = surface;
  }
}
