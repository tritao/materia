package materia.robot.perception;

import materia.spatial.Pose2;

/** Semantic meaning and geometry assigned to one detector marker ID. */
class FiducialTargetConfig {
  public final approachOffset:Null<Pose2>;

  /**
   * `targetKind` is `pallet` or `dock`. Dimensions are required for pallets;
   * docks require an approach pose expressed in the detected marker frame.
   */
  public function new(public final markerId:Int,
      public final targetKind:String,
      public final lengthMeters:Float = 0.0,
      public final widthMeters:Float = 0.0,
      public final heightMeters:Float = 0.0,
      ?approachOffset:Pose2) {
    if (markerId < 0 || (targetKind != "pallet"
      && targetKind != "dock")) {
      throw "Fiducial target requires a non-negative marker ID and pallet or dock kind";
    }
    if (targetKind == "pallet" && (!Math.isFinite(lengthMeters)
      || lengthMeters <= 0.0 || !Math.isFinite(widthMeters) || widthMeters <= 0.0 || !Math.isFinite(heightMeters)
      || heightMeters <= 0.0)) {
      throw "Fiducial pallet targets require positive finite dimensions";
    }
    if (targetKind == "dock" && approachOffset == null) throw "Fiducial dock targets require an approach offset";
    this.approachOffset = approachOffset == null ? null : Pose2(approachOffset.x,
      approachOffset.y,
      approachOffset.yaw);
  }
}
