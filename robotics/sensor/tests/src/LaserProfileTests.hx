import materia.sensor.laser.DepthLaserProfiler;
import materia.sensor.laser.LaserCalibration;
import materia.sensor.laser.LaserDeliveryQueue;
import materia.sensor.laser.LaserProfile;
import materia.sensor.laser.LaserProfile.LaserPoint;
import std.bytes.Bytes;

class LaserProfileTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function main():Int {
    final c = LaserCalibration(64, 32, 0.6, 0.01, 1, {
      normal: LaserPoint(0, 0, 1),
      offsetMeters: 0,
      axis: LaserPoint(0, -1, 0),
      maxSurfaceStepMeters: 0.01
    });
    final profiler = DepthLaserProfiler(c);
    final depth = Bytes.alloc(c.width * c.height * 4);
    function normalized(x:Float):Float return 0.5
      * (1 + (c.farMeters + c.nearMeters - 2 * c.farMeters * c.nearMeters / x) / (c.farMeters - c.nearMeters));
    for (index in 0...c.width * c.height) depth.setFloat(index * 4, normalized(0.2));
    final profile = profiler.observe(depth, "camera", 7, 1.0, 1.02, "simulation");
    check(profile.points.length == c.width, "Sheet must cross each measured column once");
    check(profile.sequence == 7 && profile.captureTime == 1 && profile.deliveryTime == 1.02,
      "Observation preserves capture and delivery stamps");
    var previous = Math.NEGATIVE_INFINITY;
    for (point in profile.points) {
      check(Math.abs(point.x - 0.2) < 1e-7 && Math.abs(point.z) < 1e-10,
        "Metric unprojection and sheet intersection differ");
      final along = LaserCalibration.dot(point, c.axis);
      check(along > previous, "Profile is ordered across the calibrated sheet");
      previous = along;
    }
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        depth.setFloat((row * c.width + column) * 4,
          normalized(column < c.width / 2 ? 0.2 : 0.5));
      }
    }
    final discontinuity = profiler.observe(depth, "camera", 8, 2, 2.02, "simulation");
    check(discontinuity.points.length == c.width, "Both visible surfaces retain their sheet samples");
    for (point in discontinuity.points) {
      check(Math.abs(point.x - 0.2) < 1e-6 || Math.abs(point.x - 0.5) < 1e-6,
        "Occlusion gap creates no invented intermediate surface");
    }
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        depth.setFloat((row * c.width + column) * 4,
          normalized(row < c.height / 2 ? 0.2 : 0.204));
      }
    }
    final smallGap = profiler.observe(depth, "camera", 9, 3, 3.02, "simulation");
    check(smallGap.points.length >= c.width, "A sheet at a small depth boundary retains measured surface support");
    for (point in smallGap.points) {
      check(Math.abs(point.x - 0.2) < 1e-6 || Math.abs(point.x - 0.204) < 1e-6,
        "A depth gap smaller than the step limit cannot invent an intermediate face");
    }
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        depth.setFloat((row * c.width + column) * 4,
          row < c.height / 2 ? normalized(0.2) : 1);
      }
    }
    final silhouette = profiler.observe(depth, "camera", 10, 4, 4.02, "simulation");
    check(silhouette.points.length == c.width,
      "A silhouette retains its one-sided measured surface at the sheet boundary");
    for (point in silhouette.points) {
      check(Math.abs(point.x - 0.2) < 1e-6,
        "Silhouette reconstruction stays on its measured face");
    }
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        depth.setFloat((row * c.width + column) * 4,
          normalized(row == (c.height / 2).toInt() - 1 ? 0.2 : 0.204));
      }
    }
    final thin = profiler.observe(depth, "camera", 11, 5, 5.02, "simulation");
    check(thin.points.length > 0, "A thin depth island retains the independently supported background stripe");
    for (point in thin.points) {
      check(Math.abs(point.x - 0.204) < 1e-6,
        "An unsupported one-pixel island cannot manufacture a tilted surface patch");
    }
    for (row in 0...c.height) {
      for (column in 0...c.width) {
        final offset = (row + 0.5) / c.height - 0.5;
        depth.setFloat((row * c.width + column) * 4, normalized(0.2 + 0.01 * offset * offset));
      }
    }
    final curved = profiler.observe(depth, "camera", 12, 6, 6.02, "simulation");
    check(curved.points.length == c.width, "Smoothly changing surface tangents retain a measured stripe");
    for (point in curved.points) {
      check(Math.abs(point.x - 0.2) < 0.000005,
        "Supported curved patches retain bounded sub-pixel reconstruction error");
    }
    for (index in 0...c.width * c.height) depth.setFloat(index * 4, normalized(0.2));
    final grazing = LaserCalibration(c.width, c.height, c.fovY, c.nearMeters, c.farMeters, {
      normal: LaserPoint(Math.cos(0.01), 0, Math.sin(0.01)),
      offsetMeters: 0.2 * Math.cos(0.01),
      axis: c.axis,
      maxSurfaceStepMeters: c.maxSurfaceStepMeters
    });
    check(DepthLaserProfiler(grazing).observe(depth, "camera", 11, 5, 5.02, "simulation").points.length == 0,
      "Nearly coplanar illumination cannot produce a reliable laser stripe");
    for (index in 0...c.width * c.height) depth.setFloat(index * 4, 1);
    check(profiler.observe(depth, "camera", 9, 3, 3.02, "simulation").points.length == 0,
      "Background is a missing observation");
    depth.setFloat(0, Math.NaN);
    depth.setFloat(4, -1);
    check(profiler.observe(depth, "camera", 10, 4, 4.02, "simulation").points.length == 0,
      "Invalid pixels do not become measured points");
    var rejected = false;
    try profiler.observe(Bytes.alloc(4), "camera", 11, 5, 5.02, "simulation") catch (_:Exception) rejected = true;
    check(rejected, "Mismatched depth dimensions must fail");
    rejected = false;
    try LaserProfile("camera", 12, 6, 5, "simulation", []) catch (_:Exception) rejected = true;
    check(rejected, "Delivery cannot precede capture");
    rejected = false;
    try LaserCalibration(64, 32, 0.6, 0.01, 1, {
      normal: LaserPoint(0, 0, 1),
      offsetMeters: 0,
      axis: LaserPoint(0, 0, 1),
      maxSurfaceStepMeters: 0.01
    }) catch (_:Exception) rejected = true;
    check(rejected, "Sheet axis must lie in the calibrated plane");
    final queue = LaserDeliveryQueue<LaserPoint>("simulation", 2);
    final pose1 = LaserPoint(0.1, 0, 0);
    final pose2 = LaserPoint(0.2, 0, 0);
    queue.enqueue(LaserProfile("camera", 1, 1, 1.04, "simulation", []), pose1);
    queue.enqueue(LaserProfile("camera", 2, 1.02, 1.03, "simulation", []), pose2);
    check(queue.deliver(1.025).length == 0, "Capture is not observable before its delivery deadline");
    var ready = queue.deliver(1.03);
    check(ready.length == 1 && ready[0].profile.sequence == 2 && ready[0].context.x == 0.2,
      "Delivery jitter preserves the earlier-delivered observation's capture pose");
    ready = queue.deliver(1.04);
    check(ready.length == 1 && ready[0].profile.sequence == 1 && ready[0].context.x == 0.1,
      "Delayed observation retains the original capture context");
    check(queue.length == 0 && queue.deliver(1.05).length == 0, "Delivered samples cannot replay");
    rejected = false;
    try queue.enqueue(LaserProfile("camera", 2, 1.02, 1.06, "simulation", []),
      pose2) catch (_:Exception) rejected = true;
    check(rejected, "Replayed captures cannot reenter the queue");
    queue.enqueue(LaserProfile("camera", 3, 1.06, 1.2, "simulation", []), pose1);
    queue.enqueue(LaserProfile("camera", 4, 1.08, 1.2, "simulation", []), pose2);
    rejected = false;
    try queue.enqueue(LaserProfile("camera", 5, 1.1, 1.2, "simulation", []),
      pose1) catch (_:Exception) rejected = true;
    check(rejected, "A blocked consumer fails bounded overflow instead of losing observations silently");
    queue.clear();
    check(queue.length == 0, "Leaving a run clears queued observations");
    rejected = false;
    try queue.enqueue(LaserProfile("camera", 4, 1.08, 1.2, "simulation", []),
      pose2) catch (_:Exception) rejected = true;
    check(rejected, "Clearing a queue cannot replay an old capture");
    rejected = false;
    try queue.deliver(1.04) catch (_:Exception) rejected = true;
    check(rejected, "Delivery cannot move the source clock backwards");
    rejected = false;
    try queue.enqueue(LaserProfile("camera", 5, 1.1, 1.2, "host", []), pose1) catch (_:Exception) rejected = true;
    check(rejected, "Queue cannot mix capture clocks");
    println('Laser profiles and delivery: $checks checks passed');
    return 0;
  }
}
