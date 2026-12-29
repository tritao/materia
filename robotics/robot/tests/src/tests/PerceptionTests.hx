package tests;

import materia.process.perception.SimulatedSurfaceScanner;
import materia.process.perception.SurfaceRegistration;
import materia.process.work.DeviationMap;
import materia.process.work.Polygon2;
import materia.process.work.WorkSurface;
import materia.robot.perception.PlaneFit;
import materia.robot.perception.SeededRandom;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.Int64;

/** M7 acceptance tests for materia.robot.perception + materia.robot.work: PlaneFit, SurfaceRegistration, DeviationMap. */
class PerceptionTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testRegistrationRecoversOffsetAndYaw();
    testRansacIgnoresOutliers();
    testOversizeCorrectionRejected();
    testDeviationMapReflectsBow();
    println('RobotKit perception tests passed ($assertions assertions)');
    return assertions;
  }

  static function testRegistrationRecoversOffsetAndYaw():Void {
    final design = buildWallSurface();
    final injectedOffset = 0.014;
    final injectedYaw = degToRad(0.3);
    final trueTransform = Transform3.from(Vec3(0.0, 0.0, injectedOffset),
      Quat.fromAxisAngle(Vec3(0.0, 1.0, 0.0), injectedYaw));

    // A modest bow (a much larger one is exercised in testDeviationMapReflectsBow)
    // keeps this test's 1mm/0.05deg recovery tolerance meaningful: the
    // scanner demeans the bow over every scanned point, but RANSAC's
    // consensus set can still drop the bow's most extreme corners, which
    // would otherwise re-bias the mean by more than 1mm.
    final cloud = SimulatedSurfaceScanner.scan(design, trueTransform, 0.002, 0.08, 0.0005, 42, Int64.ofInt(0));
    final result = SurfaceRegistration.register(design, cloud, 7, 500, 0.02);

    check(result.accepted, "Registration accepts a small, in-limit correction");
    check(approx(result.translationCorrection, injectedOffset, 0.001),
      'Registration recovers the injected offset within 1mm (got ${result.translationCorrection})');
    check(approx(result.rotationCorrectionRadians, injectedYaw, degToRad(0.05)),
      'Registration recovers the injected yaw within 0.05deg (got ${radToDeg(result.rotationCorrectionRadians)}deg)');
    check(result.registered != null, "An accepted registration returns a corrected work surface");
    final registered:WorkSurface = result.registered ?? throw Exception("Missing registered surface");
    check(registered.provenance.sourceKind == materia.process.work.SourceKind.Work,
      "The registered work surface's provenance is 'work'");
    check(registered.provenance.designElementId == design.provenance.designElementId,
      "The registered work surface retains the design element id");
  }

  static function testRansacIgnoresOutliers():Void {
    final rng = SeededRandom(99);
    final points:Array<Vec3> = [];
    final trueOffset = 0.02;
    for (i in 0...80) {
      final x = -1.0 + (i % 10) * (2.0 / 9.0);
      final y = -1.0 + (i / 10).toInt() * (2.0 / 4.0);
      final z = trueOffset + (rng.next() - 0.5) * 0.002;
      points.push(Vec3(x, y, z));
    }
    // 20 outliers among 100 total points == 20%.
    for (_ in 0...20) {
      points.push(Vec3((rng.next() - 0.5) * 2.0, (rng.next() - 0.5) * 2.0, (rng.next() - 0.5) * 4.0 + 2.0));
    }

    final estimate = PlaneFit.fitRansac(points, 5, 500, 0.01, Vec3(0.0, 0.0, 1.0));
    check(angleBetween(estimate.normal, Vec3(0.0, 0.0, 1.0)) < 0.02,
      "RANSAC recovers the inlier plane's normal despite 20% outliers");
    check(approx(estimate.offset, trueOffset, 0.003),
      'RANSAC recovers the inlier plane offset despite 20% outliers (got ${estimate.offset})');
    check(estimate.inlierCount >= 76, "RANSAC consensus set covers nearly all 80 inliers, not the 20 outliers");
  }

  static function testOversizeCorrectionRejected():Void {
    final design = buildWallSurface();
    final trueTransform = Transform3.from(Vec3(0.0, 0.0, 0.5), Quat.identity());
    final cloud = SimulatedSurfaceScanner.scan(design, trueTransform, 0.0, 0.1, 0.001, 11, Int64.ofInt(0));
    final result = SurfaceRegistration.register(design, cloud, 3);

    check(!result.accepted, "Registration rejects a correction that exceeds the configured translation limit");
    check(result.registered == null, "A rejected registration returns no corrected work surface");
    check(result.rejectionReason != null, "A rejected registration explains why");
  }

  static function testDeviationMapReflectsBow():Void {
    final design = buildWallSurface();
    final cloud = SimulatedSurfaceScanner.scan(design, Transform3.identity(), 0.008, 0.08, 0.0005, 21, Int64.ofInt(0));
    final map = DeviationMap(design, 0.2);
    map.addPoints(cloud.points);

    final bounds = design.boundary.bounds();
    final centerX = (bounds.minX + bounds.maxX) * 0.5;
    final centerY = (bounds.minY + bounds.maxY) * 0.5;
    final edgeX = bounds.minX + 0.1;
    final edgeY = centerY;

    check(map.hasSample(centerX, centerY), "Deviation map has a sample near the bow's center");
    check(map.deviationAt(centerX, centerY) > map.deviationAt(edgeX, edgeY),
      "Deviation map shows a larger deviation at the bow's center than near the boundary edge");
    check(map.maxAbsDeviation() > 0.002, "Deviation map's peak deviation reflects the injected bow amplitude");
  }

  // -- fixtures and helpers ---------------------------------------------

  static function buildWallSurface():WorkSurface {
    final boundary = Polygon2([Vec2(0.0,
      0.0), Vec2(2.0, 0.0), Vec2(2.0, 2.0), Vec2(0.0, 2.0)]);
    return WorkSurface("wall-face", "wall", Transform3.identity(), boundary);
  }

  static function degToRad(degrees:Float):Float return degrees * Math.PI / 180.0;
  static function radToDeg(radians:Float):Float return radians * 180.0 / Math.PI;

  static function angleBetween(a:Vec3, b:Vec3):Float {
    var cosAngle = a.normalized().dot(b.normalized());
    if (cosAngle > 1.0) cosAngle = 1.0;
    if (cosAngle < -1.0) cosAngle = -1.0;
    return Math.acos(cosAngle);
  }

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
