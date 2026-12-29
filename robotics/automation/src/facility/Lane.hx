package materia.automation.facility;

import materia.robot.navigation.Path;

/** Directed travel corridor connecting two facility stations. */
class Lane {
  public final centerline:Path;

  public function new(public final id:String,
      public final fromStationId:String,
      public final toStationId:String,
      centerline:Path,
      public final widthMeters:Float,
      public final maximumSpeedMetersPerSecond:Float,
      public final bidirectional:Bool = true) {
    if (id == null || id == "" || fromStationId == null || fromStationId == "" || toStationId == null
      || toStationId == "" || fromStationId == toStationId || centerline == null || !Math.isFinite(widthMeters)
      || widthMeters <= 0.0 || !Math.isFinite(maximumSpeedMetersPerSecond) || maximumSpeedMetersPerSecond
      <= 0.0) {
      throw "Lane requires endpoints, a centerline, and positive width and speed";
    }
    this.centerline = Path(centerline.poses(), centerline.frameId);
  }
}
