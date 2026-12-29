package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.spatial.Pose2;

/**
 * What a planar LiDAR's scans say about free space. A scan sees past a disk when every ray that would
 * cross it returned beyond it (or nothing within range), so an obstacle remembered there can be forgotten.
 */
class LidarFreeSpace {

  public static function fromSensor(sensor:RobotRuntimeSensorBlueprint, minRangeMeters:Float = 0.05):LidarFreeSpace {
    if (sensor == null || sensor.kind != "lidar") throw "LiDAR free space requires a compiled LiDAR sensor";
    return LidarFreeSpace(sensor.maxRange, minRangeMeters, sensor.startAngleRadians, sensor.fieldOfViewRadians);
  }

  public function new(public final maxRangeMeters:Float,
      public final minRangeMeters:Float = 0.05,
      public final startAngleRadians:Float = 0.0,
      public final fieldOfViewRadians:Float = Math.PI * 2.0) {
    if (!Math.isFinite(maxRangeMeters) || maxRangeMeters <= 0.0 || !Math.isFinite(minRangeMeters)
      || minRangeMeters < 0.0 || !Math.isFinite(startAngleRadians) || !Math.isFinite(fieldOfViewRadians)
      || fieldOfViewRadians <= 0.0) {
      throw "LiDAR free space requires a finite scan layout";
    }
  }

  /** The free space one scan shows, its sensor standing at `referenceFromSensor`. */
  public function viewing(frame:SensorFrame, referenceFromSensor:Pose2):FreeSpaceView return LidarScanView(this,
    frame.values.toArray(),
    referenceFromSensor);
}

private class LidarScanView implements FreeSpaceView {

  public function new(final layout:LidarFreeSpace, final ranges:Array<Float>, final sensor:Pose2) {}

  public function freeAt(x:Float, y:Float, radiusMeters:Float):Bool {
    final rays = ranges.length;
    if (rays == 0) return false;
    final local = Pose2(x, y).relativeTo(sensor);
    final distance = Math.sqrt(local.x * local.x + local.y * local.y);
    // A place the sensor sits in, or reaches only partly, says nothing.
    if (distance <= radiusMeters || distance + radiusMeters > layout.maxRangeMeters) return false;
    final bearing = Math.atan2(local.y, local.x);
    final spread = Math.asin(Math.min(1.0, radiusMeters / distance));
    final step = LidarObstaclePerception.bearing(1, rays, 0.0, layout.fieldOfViewRadians);
    var first = Math.ceil(Pose2.wrapAngle(bearing - spread - layout.startAngleRadians) / step - 1e-9);
    final count = Math.max(1.0, Math.floor(2.0 * spread / step + 1e-9) + 1.0).toInt();
    final full = Math.abs(layout.fieldOfViewRadians - Math.PI * 2.0) <= 1e-6;
    if (first < 0 && full) first += rays;
    var checked = 0;
    for (offset in 0...count) {
      var index = first + offset;
      if (full) index = index % rays;
      else if (index < 0 || index >= rays) return false;
      final theta = LidarObstaclePerception.bearing(index,
        rays, layout.startAngleRadians, layout.fieldOfViewRadians) - bearing;
      final across = distance * Math.sin(theta);
      if (Math.abs(across) >= radiusMeters) continue;
      final exit = distance * Math.cos(theta) + Math.sqrt(radiusMeters * radiusMeters - across * across);
      final range = ranges[index];
      if (!Math.isFinite(range) || range <= layout.minRangeMeters) return false;
      if (range < layout.maxRangeMeters && range <= exit) return false;
      checked++;
    }
    // No ray crossed the disk: it fell between two, and nothing is known of it.
    return checked > 0;
  }
}
