package materia.robot.perception;

import materia.spatial.Vec3;
import std.Int64;

/**
 * An immutable set of 3D points expressed in one named frame, with the same
 * source/receive clock provenance as `SensorFrame` (ARCHITECTURE.md "Time
 * and command provenance"): `sourceTimestampNs` is the sensor/simulator
 * clock at acquisition, `receivedTimestampNs` is the local monotonic clock
 * when it was accepted (zero/unknown until stamped).
 */
class PointCloud {
  public final points:Array<Vec3>;
  public final receivedTimestampNs:Int64;

  public function new(public final frameId:String,
      points:Array<Vec3>,
      public final sourceTimestampNs:Int64,
      ?receivedTimestampNs:Int64,
      public final sourceClockId:String = "unspecified",
      public final receivedClockId:String = "robotkit.monotonic") {
    if (frameId == null || frameId == "") throw "PointCloud requires a non-empty frame id";
    if (points == null) throw "PointCloud requires a points array";
    this.points = points.copy();
    this.receivedTimestampNs = receivedTimestampNs ?? Int64.ofInt(0);
  }

  public function size():Int return points.length;
}
