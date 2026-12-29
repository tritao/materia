package tests;

import materia.motion.event.EventValue;
import materia.process.motion.ToolpathPosePath;
import materia.process.work.CoverageMap;
import materia.process.work.Polygon2;
import materia.process.work.RasterToolpathGenerator;
import materia.process.work.WorkSurface;
import materia.robot.spatial.FrameTree3;
import materia.spatial.Transform3;
import materia.spatial.Vec2;

/** M5 acceptance tests for materia.robot.work: WorkSurface, RasterToolpathGenerator, CoverageMap. */
class WorkTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testPolygonScanlineAndContains();
    testWorkSurfaceFrameRegistration();
    testRasterCoversWallWithDoorExclusion();
    testRasterOffsetsRotatedAndConcaveExclusions();
    testCoverageFromSimulatedExecutionMatchesPlanned();
    println('RobotKit work tests passed ($assertions assertions)');
    return assertions;
  }

  static function testPolygonScanlineAndContains():Void {
    final rectangle = rect(0.0, 0.0, 2.0, 1.0);
    final intervals = rectangle.scanlineIntervals(0.5);
    check(intervals.length == 1, "Scanline through a rectangle yields one interval");
    check(approx(intervals[0][0], 0.0, 1e-9) && approx(intervals[0][1], 2.0, 1e-9),
      "Scanline interval matches the rectangle's horizontal extent");
    check(rectangle.contains(Vec2(1.0, 0.5)), "Point inside the rectangle is contained");
    check(!rectangle.contains(Vec2(3.0, 0.5)), "Point outside the rectangle is not contained");
    check(approx(rectangle.area(), 2.0, 1e-9), "Rectangle area matches width times height");
  }

  static function testWorkSurfaceFrameRegistration():Void {
    final surface = WorkSurface("wall-1", "wall-1/panel", Transform3.identity(), rect(0.0, 0.0, 3.0, 2.5));
    final tree = FrameTree3();
    tree.add(surface.frameEdge());
    final lookup = tree.lookup("wall-1/panel", surface.surfaceFrameId);
    check(approx(lookup.translation().norm(), 0.0, 1e-9),
      "Identity frame_T_surface registers cleanly into a FrameTree3");
    check(surface.provenance.designElementId == "wall-1",
      "Default provenance uses the surface id as the design element id");
  }

  static function testRasterCoversWallWithDoorExclusion():Void {
    final boundary = rect(0.0, 0.0, 3.0, 2.5);
    final door = rect(1.0, 0.0, 0.9, 2.1);
    final surface = WorkSurface("wall-2", "wall-2/panel", Transform3.identity(), boundary, [door]);

    final toolWidth = 0.1;
    final overlap = 0.4;
    final standoff = 0.05;
    final feedRate = 0.1;
    final leadInOut = 0.05;
    final toolpath = RasterToolpathGenerator.generate(surface, toolWidth, overlap, standoff, feedRate, leadInOut);
    check(toolpath.frameId == surface.surfaceFrameId,
      "Generated toolpath is expressed in the surface's own local frame");

    final coverage = CoverageMap(surface, 0.02);
    sweepProcessMoves(coverage, toolpath, toolWidth * 0.5, 0.01);

    check(coverage.coverageFraction() >= 0.99,
      'Raster covers at least 99% of the allowed wall area (got ${coverage.coverageFraction()})');
    check(coverage.exclusionCoverageFraction() <= 0.0001,
      'Raster covers none of the door exclusion (got ${coverage.exclusionCoverageFraction()})');
  }

  static function testCoverageFromSimulatedExecutionMatchesPlanned():Void {
    final boundary = rect(0.0, 0.0, 1.0, 0.6);
    final notch = rect(0.4, 0.0, 0.2, 0.2);
    final surface = WorkSurface("wall-3", "wall-3/panel", Transform3.identity(), boundary, [notch]);

    final toolWidth = 0.06;
    final overlap = 0.4;
    final standoff = 0.05;
    final feedRate = 0.2;
    final leadInOut = 0.03;
    final toolpath = RasterToolpathGenerator.generate(surface, toolWidth, overlap, standoff, feedRate, leadInOut);

    final planned = CoverageMap(surface, 0.01);
    sweepProcessMoves(planned, toolpath, toolWidth * 0.5, 0.005);

    final simulated = CoverageMap(surface, 0.01);
    final path = ToolpathPosePath.convert(toolpath, "surface.process");
    var eventIndex = 0;
    var processOn = false;
    final steps = Math.ceil(path.length() / 0.005);
    for (step in 0...steps) {
      final fromDistance = path.length() * step / steps;
      final toDistance = path.length() * (step + 1) / steps;
      while (eventIndex < path.events.length && path.events[eventIndex].distance <= fromDistance + 1e-9) {
        processOn = switch path.events[eventIndex].value {
          case EventValue.Digital(on):
            on;
          case _:
            false;
        };
        eventIndex++;
      }
      if (!processOn) continue;
      final fromPose = path.waypointAt(fromDistance).pose;
      final toPose = path.waypointAt(toDistance).pose;
      simulated.markSweep(Vec2(fromPose.x, fromPose.y), Vec2(toPose.x, toPose.y), toolWidth * 0.5, 0.005);
    }

    check(planned.coverageFraction() >= 0.99,
      'Planned coverage over the small surface is at least 99% (got ${planned.coverageFraction()})');
    check(Math.abs(simulated.coverageFraction() - planned.coverageFraction()) < 0.01,
      'Simulated-execution coverage (${simulated.coverageFraction()}) matches planned coverage (${planned.coverageFraction()})');
    check(planned.exclusionCoverageFraction() <= 0.0001, "Planned coverage avoids the exclusion");
    check(simulated.exclusionCoverageFraction() <= 0.0001, "Simulated execution also avoids the exclusion");
  }

  static function testRasterOffsetsRotatedAndConcaveExclusions():Void {
    final diamond = Polygon2([
      Vec2(1.5, 0.85),
      Vec2(2.15, 1.5),
      Vec2(1.5, 2.15),
      Vec2(0.85, 1.5)
    ]);
    final diamondSurface = WorkSurface("rotated-exclusion",
      "panel",
      Transform3.identity(),
      rect(0.0, 0.0, 3.0, 3.0),
      [diamond]);
    assertRasterAvoidsExclusion(diamondSurface, "Raster offsets a 45-degree exclusion without process-on contact");

    final concave = Polygon2([
      Vec2(0.8, 0.8),
      Vec2(2.2, 0.8),
      Vec2(2.2, 1.3),
      Vec2(1.3, 1.3),
      Vec2(1.3, 2.2),
      Vec2(0.8, 2.2)
    ]);
    final concaveSurface = WorkSurface("concave-exclusion",
      "panel",
      Transform3.identity(),
      rect(0.0, 0.0, 3.0, 3.0),
      [concave]);
    assertRasterAvoidsExclusion(concaveSurface, "Raster offsets an L-shaped exclusion without process-on contact");
  }

  static function assertRasterAvoidsExclusion(surface:WorkSurface, label:String):Void {
    final toolWidth = 0.2;
    final toolpath = RasterToolpathGenerator.generate(surface, toolWidth, 0.4, 0.05, 0.2, 0.03);
    final coverage = CoverageMap(surface, 0.025);
    sweepProcessMoves(coverage, toolpath, toolWidth * 0.5, 0.005);
    check(coverage.coverageFraction() >= 0.98,
      '$label while covering the allowed area (got ${coverage.coverageFraction()})');
    check(coverage.exclusionCoverageFraction() <= 0.0001, '$label (got ${coverage.exclusionCoverageFraction()})');
  }

  // -- helpers -----------------------------------------------------------

  static function sweepProcessMoves(coverage:CoverageMap,
      toolpath:materia.process.path.Toolpath,
      radius:Float,
      stepSize:Float):Void {
    for (i in 0...(toolpath.points.length - 1)) {
      if (toolpath.points[i].processOn) {
        final from = toolpath.points[i].work_T_tcp.translation();
        final to = toolpath.points[i + 1].work_T_tcp.translation();
        coverage.markSweep(Vec2(from.x, from.y), Vec2(to.x, to.y), radius, stepSize);
      }
    }
  }

  static function rect(x:Float, y:Float, width:Float, height:Float):Polygon2 return Polygon2([
    Vec2(x, y),
    Vec2(x + width, y),
    Vec2(x + width, y + height),
    Vec2(x, y + height)
  ]);

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
