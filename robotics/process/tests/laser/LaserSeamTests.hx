import materia.process.perception.LaserSeamEstimator;
import materia.process.perception.LaserSeamEstimator.LaserSeamLimits;
import materia.process.perception.LaserSeamTracker;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.sensor.laser.LaserCalibration;
import materia.sensor.laser.LaserProfile;
import materia.sensor.laser.LaserProfile.LaserPoint;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class LaserSeamTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function cloud(dx:Float, dy:Float, noise:Float = 0, angle:Float = 0, count:Int = 64):LaserProfile {
    final points:Array<LaserPoint> = [];
    for (index in 0...count) {
      final y = -0.05 + 0.1 * (index + 0.5) / count;
      final x = Math.abs(y);
      points.push(LaserPoint(0.2 + dx + x * Math.cos(angle) - y * Math.sin(angle) + noise * Math.sin(index * 3.7),
        dy + x * Math.sin(angle) + y * Math.cos(angle), 0));
    }
    return LaserProfile("camera", 1, 1, 1.02, "simulation", points);
  }

  public static function main():Void {
    final calibration = LaserCalibration(64, 64, 0.6, 0.01, 1, {
      normal: LaserPoint(0, 0, 1),
      offsetMeters: 0,
      axis: LaserPoint(0, -1, 0),
      maxSurfaceStepMeters: 0.01
    });
    final estimator = LaserSeamEstimator();
    final identity = Transform3.identity();
    final nominal = Vec3(0.2, 0, 0);
    final tangent = Vec3(0, 0, 1);
    final a = Vec3(1, -1, 0).normalized();
    final b = Vec3(1, 1, 0).normalized();
    for (dx in [-0.002, 0.0, 0.002]) {
      for (dy in [-0.001, 0.0, 0.001]) {
        for (angle in [-0.04, 0.0, 0.04]) {
          final observed = estimator.estimate(cloud(dx, dy, 0, angle), calibration, identity, nominal, tangent, a, b);
          check(observed.correction.sub(Vec3(dx, dy, 0)).norm() < 1e-9,
            "Measured intersection must recover displacement and face rotation");
        }
      }
    }
    final noisy = estimator.estimate(cloud(0.002, 0.001, 0.00002), calibration, identity, nominal, tangent, a, b);
    check(noisy.correction.sub(Vec3(0.002, 0.001, 0)).norm() < 0.00005,
      "Bounded profile noise preserves measured correction");
    final cluttered = cloud(0.002, 0.001, 0.00002).points.copy();
    for (index in 0...24) cluttered.push(LaserPoint(0.28, -0.08 - index * 0.001, 0));
    final clutter = LaserProfile("camera", 1, 1, 1.02, "simulation", cluttered);
    check(estimator.estimate(clutter, calibration, identity, nominal, tangent, a, b).correction
      .sub(Vec3(0.002, 0.001, 0))
      .norm() < 0.00005, "Surrounding geometry must not invalidate two independently measured face traces");
    final competing = [
      for (point in cloud(-0.002, -0.003, 0, 0, 256).points)
        if (Math.abs(point.y + 0.003) < 0.0025) point
    ];
    for (point in cloud(0.002, 0.003, 0, 0, 256).points) {
      if (Math.abs(point.y - 0.003) < 0.0025) competing.push(point);
    }
    var ambiguous = false;
    try estimator.estimate(LaserProfile("camera", 1, 1, 1.02, "simulation", competing), calibration, identity,
      nominal, tangent, a, b) catch (error:Exception) ambiguous = '$error'.contains("Ambiguous");
    check(ambiguous, "Two supported measured intersections must remain ambiguous in surrounding geometry");
    final missing = [for (point in cluttered) if (point.y > 0 || point.x > 0.27) point];
    var missingRejected = false;
    try estimator.estimate(LaserProfile("camera", 1, 1, 1.02, "simulation", missing), calibration, identity,
      nominal, tangent, a, b) catch (_:Exception) missingRejected = true;
    check(missingRejected, "Clutter cannot replace a missing measured fillet face");
    final capture = Transform3.from(Vec3(0.5, -0.3, 0.1), Quat.fromRollPitchYaw(0.2, -0.1, 0.5));
    final transformed = estimator.estimate(cloud(0.002, 0.001), calibration, capture,
      capture.transformPointVec(nominal),
      capture.transformVectorVec(tangent), capture.transformVectorVec(a), capture.transformVectorVec(b));
    check(transformed.correction.sub(capture.transformVectorVec(Vec3(0.002, 0.001, 0))).norm() < 1e-9,
      "Captured camera pose must transform the measured displacement into the work frame");
    final along = estimator.estimate(cloud(0.002, 0.001), calibration, identity, nominal.add(tangent.scale(0.01)),
      tangent, a, b);
    check(Math.abs(along.correction.z) < 1e-12, "Tracking cannot change along-seam progress");
    var failures = 0;
    for (profile in [LaserProfile("camera", 2, 2, 2.02, "simulation", []), cloud(0.02, 0), cloud(0, 0, 0.003)]) {
      var rejected = false;
      try estimator.estimate(profile, calibration, identity, nominal, tangent, a,
        b) catch (_:Exception) rejected = true;
      check(rejected, "Missing, excessive correction or excessive noise must fail correspondence");
      failures++;
    }
    check(failures == 3, "Missing, excessive correction or excessive noise must all fail correspondence");
    final flat:Array<LaserPoint> = [];
    for (index in 0...64) flat.push(LaserPoint(0.2, -0.05 + index * 0.1 / 64, 0));
    var rejected = false;
    try estimator.estimate(LaserProfile("camera", 3, 3, 3.02, "simulation", flat), calibration, identity, nominal,
      tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "A single measured face is not a seam");
    rejected = false;
    try estimator.estimate(cloud(0, 0), calibration, identity, nominal, Vec3(1, 0, 0), a,
      b) catch (_:Exception) rejected = true;
    check(rejected, "A longitudinal laser sheet cannot constrain transverse seam motion");
    final strict = LaserSeamEstimator(LaserSeamLimits(6, 0.00015, 0.12, 0.005, 1e-9));
    rejected = false;
    try strict.estimate(cloud(0.002, 0.001, 0.00002, 0, 512), calibration, identity, nominal, tangent, a,
      b) catch (error:Exception) rejected = '$error'.contains("Ambiguous");
    check(rejected, "Distinct accepted intersections must fail the configured ambiguity bound");
    rejected = false;
    try estimator.estimate(cloud(0, 0), calibration, identity, nominal, tangent, a,
      a) catch (_:Exception) rejected = true;
    check(rejected, "Parallel CAD faces cannot define a measured seam");
    final obscured = [for (point in cloud(0, 0).points) if (Math.abs(point.y) > 0.015) point];
    rejected = false;
    try estimator.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation", obscured), calibration, identity,
      nominal, tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "A hidden joint cannot be inferred by unbounded extrapolation of distant face traces");
    final deposited = [for (point in cloud(0, 0, 0.00002, 0, 256).points) if (Math.abs(point.y) > 0.003) point];
    final depositedProfile = LaserProfile("camera", 4, 4, 4.02, "simulation", deposited);
    rejected = false;
    try estimator.estimate(depositedProfile, calibration, identity, nominal, tangent, a,
      b) catch (_:Exception) rejected = true;
    check(rejected, "The ordinary proximity limit still rejects a hidden root");
    final fillet = LaserSeamEstimator(LaserSeamLimits.forFillet(0.005));
    check(fillet.estimate(depositedProfile, calibration, identity, nominal, tangent, a, b).correction.norm() < 0.0001,
      "Requested fillet footprint permits measured original faces beyond its deposited toes");
    final pool = [
      for (point in cloud(0, 0, 0.00002, 0, 256).points)
        if (Math.abs(point.y) > 0.0045 && Math.abs(point.y) < 0.012) point
    ];
    final poolProfile = LaserProfile("camera", 4, 4, 4.02, "simulation", pool);
    check(fillet.estimate(poolProfile, calibration, identity, nominal, tangent, a, b).correction.norm() < 0.0001,
      "Bounded stationary pools retain accurate roots from both original faces");
    rejected = false;
    try LaserSeamEstimator(LaserSeamLimits.forFillet(0.005, 1)).estimate(poolProfile, calibration, identity,
      nominal, tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "The declared pool area ratio bounds the hidden-root footprint");
    rejected = false;
    try LaserSeamLimits.forFillet(0.005, Math.POSITIVE_INFINITY) catch (_:Exception) rejected = true;
    check(rejected, "Pool occlusion limits cannot be unbounded");
    final edged = [
      for (point in cloud(0, 0, 0, 0, 512).points)
        if (Math.abs(point.y) > 0.004 && Math.abs(point.y) < 0.006) point
    ];
    for (y in [-0.0038, 0.0038]) edged.push(LaserPoint(0.2 + Math.abs(y) + 0.00006, y, 0));
    check(fillet.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation", edged), calibration, identity, nominal,
      tangent, a, b).correction.norm() < 0.0001,
      "A bead-edge return must not erase sufficient accurate original-face support");
    final interleaved = cloud(0.002, 0.001, 0.00002).points.copy();
    final diagonal = Math.sqrt(0.5);
    for (index in 0...96) {
      final offsetAlong = -0.04 + 0.08 * index / 95;
      interleaved.push(LaserPoint(0.2 + diagonal * (0.02 + offsetAlong), diagonal * (-0.02 + offsetAlong), 0));
    }
    for (turn in [0.0, 0.4, Math.PI / 4, 1.1, Math.PI / 2]) {
      final ordering = LaserCalibration(64, 64, 0.6, 0.01, 1, {
        normal: LaserPoint(0, 0, 1),
        offsetMeters: 0,
        axis: LaserPoint(-Math.sin(turn), -Math.cos(turn), 0),
        maxSurfaceStepMeters: 0.01
      });
      check(fillet.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation", interleaved), ordering, identity,
        nominal, tangent, a, b).correction.sub(Vec3(0.002, 0.001, 0)).norm() < 0.00005,
        "Spatial face support survives interleaved parallel clutter and changes of ordering axis");
    }
    final disconnected:Array<LaserPoint> = [];
    for (index in 0...80) {
      disconnected.push(LaserPoint(0.2, 0.0045 + index * 0.00015, 0));
      disconnected.push(LaserPoint(0.2065 + index * 0.0001, 0, 0));
    }
    // A bead return and five distant face returns must not manufacture a
    // six-sample face across an unobserved 40 mm gap.
    disconnected.push(LaserPoint(0.201188, 0.002894, 0));
    for (y in [-0.04095, -0.04120, -0.04151, -0.04176, -0.04233]) disconnected.push(LaserPoint(0.2, y, 0));
    check(fillet.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation", disconnected), calibration, identity,
      nominal, tangent, Vec3(1, 0, 0), Vec3(0, 1, 0)).correction.norm() < 0.0001,
      "Disconnected bead and surrounding-face returns cannot manufacture continuous face support");
    rejected = false;
    try fillet.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation",
      [for (point in deposited) if (point.y > 0) point]), calibration, identity, nominal, tangent, a,
      b) catch (_:Exception) rejected = true;
    check(rejected, "A deposited fillet never supplies a missing original face");
    rejected = false;
    try fillet.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation", obscured), calibration, identity, nominal,
      tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "Recipe-sized occlusion does not admit distant unrelated face traces");
    final tightRoot = LaserSeamEstimator(LaserSeamLimits(6, 0.00015, 0.12, 0.005, 0.0005, 0.00515, 1e-9));
    rejected = false;
    try tightRoot.estimate(depositedProfile, calibration, identity, nominal, tangent, a,
      b) catch (_:Exception) rejected = true;
    check(rejected, "Hidden-root correspondence obeys its configured intersection uncertainty gate");
    final shortNoisy = [
      for (point in cloud(0, 0, 0.00005, 0, 2048).points)
        if (Math.abs(point.y) > 0.003 && Math.abs(point.y) < 0.004) point
    ];
    rejected = false;
    try fillet.estimate(LaserProfile("camera", 4, 4, 4.02, "simulation", shortNoisy), calibration, identity,
      nominal, tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "Short noisy face support cannot certify a hidden root within 0.1 mm");
    final tracker = LaserSeamTracker("camera", "work", "simulation", 0.1);
    rejected = false;
    try tracker.measure(1.02, nominal, tangent, a,
      b) catch (error:Exception) rejected = '$error'.contains("Missing");
    check(rejected, "Tracking cannot substitute nominal geometry for missing measurements");
    final first = LaserProfileCapture(cloud(0.002, 0.001), calibration, identity, "work", 1, "simulation");
    check(tracker.receive(first, 1.02), "Delivered synchronized capture is accepted");
    check(tracker.measure(1.04, nominal, tangent, a, b).correction.sub(Vec3(0.002, 0.001, 0)).norm() < 1e-9,
      "Fresh delayed capture preserves its measured correction");
    check(!tracker.receive(first, 1.04), "Repeated sequence cannot refresh an observation");
    rejected = false;
    try LaserProfileCapture(first.profile, calibration, identity, "work", 1.02,
      "simulation") catch (_:Exception) rejected = true;
    check(rejected, "A delivery-time pose cannot replace the capture-time pose");
    rejected = false;
    try LaserProfileCapture(first.profile, calibration, identity, "work", 1,
      "host") catch (_:Exception) rejected = true;
    check(rejected, "Pose and profile clocks must agree");
    rejected = false;
    try tracker.measure(1.101, nominal, tangent, a,
      b) catch (error:Exception) rejected = '$error'.contains("Stale");
    check(rejected, "Repeated polling cannot extend capture freshness");
    final secondProfile = LaserProfile("camera", 2, 1.08, 1.12, "simulation", cloud(0.002, 0.001).points);
    final second = LaserProfileCapture(secondProfile, calibration,
      Transform3.from(Vec3(0.001, 0, 0), Quat.identity()), "work", 1.08, "simulation");
    check(tracker.receive(second, 1.12), "Fresh queued profile retains its original pose");
    check(tracker.measure(1.12, nominal, tangent, a, b).correction.sub(Vec3(0.003, 0.001, 0)).norm() < 1e-9,
      "Delayed delivery uses captured pose rather than the current camera pose");
    tracker.reset();
    check(!tracker.receive(second, 1.13), "A new run cannot replay the last observation");
    rejected = false;
    try tracker.measure(1.13, nominal, tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "A new run requires a new observed section");
    rejected = false;
    try tracker.measure(1.12, nominal, tangent, a, b) catch (_:Exception) rejected = true;
    check(rejected, "Backwards source-clock updates must fail");
    final wrong = LaserProfileCapture(LaserProfile("other", 3, 1.13, 1.14, "simulation", cloud(0, 0).points),
      calibration, identity, "work", 1.13, "simulation");
    rejected = false;
    try tracker.receive(wrong, 1.14) catch (_:Exception) rejected = true;
    check(rejected, "Observations from another sensor cannot enter the tracking stream");
    final future = LaserProfileCapture(LaserProfile("camera", 3, 1.15, 1.17, "simulation", cloud(0, 0).points),
      calibration, identity, "work", 1.15, "simulation");
    rejected = false;
    try tracker.receive(future, 1.16) catch (_:Exception) rejected = true;
    check(rejected, "Undelivered future observations cannot guide the arm");
    println('Laser seam estimation and capture clocks: $checks checks passed');
  }
}
