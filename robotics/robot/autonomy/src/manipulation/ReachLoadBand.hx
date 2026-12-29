package materia.robot.manipulation;

/** A load rating valid through the specified flange distance from the base. */
class ReachLoadBand {

  public function new(public final maxReachMeters:Float, public final limits:RobotPayloadLimit) {
    if (!Math.isFinite(maxReachMeters)
      || maxReachMeters <= 0 || limits == null) {
      throw "Reach load band requires positive reach and payload limits";
    }
  }
}
