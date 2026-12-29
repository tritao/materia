package tests;

import materia.process.work.BucketSweep;
import materia.process.work.EarthworkRegion;
import materia.process.work.HeightMap;
import materia.process.work.Polygon2;
import materia.spatial.Vec2;

/** M11 acceptance tests for materia.robot.work: HeightMap, EarthworkRegion, BucketSweep. */
class TerrainTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testBilinearSampleMatchesPlane();
    testVolumeOfKnownTrench();
    testBucketSweepRemovesExpectedVolume();
    testBucketSweepClampsToDesignAndFootprint();
    testCellsAtGradeReported();
    println('RobotKit terrain tests passed ($assertions assertions)');
    return assertions;
  }

  static function testBilinearSampleMatchesPlane():Void {
    final cellSize = 0.25;
    final columns = 9;
    final rows = 7;
    final elevation:Array<Float> = [];
    for (row in 0...rows) {
      for (col in 0...columns) {
        final x = col * cellSize;
        final y = row * cellSize;
        elevation.push(0.3 * x - 0.2 * y + 1.0);
      }
    }
    final map = HeightMap("ground", 0.0, 0.0, cellSize, columns, rows, elevation);
    final samples = [[0.4, 0.6], [1.9, 0.1], [0.05, 1.4], [1.99, 1.49]];
    for (sample in samples) {
      final expected = 0.3 * sample[0] - 0.2 * sample[1] + 1.0;
      final actual = map.bilinearSample(sample[0], sample[1]);
      check(approx(actual, expected, 1e-9), 'Bilinear sample at (${sample[0]}, ${sample[1]}) matches the planar field');
    }
  }

  static function testVolumeOfKnownTrench():Void {
    // A trench spans the full Y-extent of the grid, so there is no partial-cell
    // effect in Y; picking its X-boundaries exactly on grid columns makes the
    // grid's trapezoidal cell average exactly reproduce the geometric volume
    // of a trench whose true edges sit at the half-cell mark outside the last
    // full-depth column on each side (see ARCHITECTURE.md's M11 section) --
    // no discretization tolerance is needed.
    final cellSize = 0.1;
    final columns = 61;
    final rows = 31; // 6m x 3m extent
    final existing = HeightMap("ground", 0.0, 0.0, cellSize, columns, rows);
    final design = HeightMap("ground", 0.0, 0.0, cellSize, columns, rows);
    final depth = 0.4;
    final c0 = 20;
    final c1 = 39; // trench occupies columns [20, 39]
    for (row in 0...rows) {
      for (col in c0...(c1 + 1)) design.setElevation(col, row, -depth);
    }

    final volume = HeightMap.volumeBetween(existing, design);
    final expectedLength = (c1 - c0 + 1) * cellSize;
    final expectedWidth = (rows - 1) * cellSize;
    final expectedVolume = expectedLength * expectedWidth * depth;
    check(approx(volume.cut, expectedVolume, 1e-6),
      'Trench cut volume matches the known geometric volume ($expectedVolume m^3)');
    check(approx(volume.fill, 0.0, 1e-9), "A pure cut trench reports zero fill volume");
    check(approx(volume.net(), expectedVolume, 1e-6), "Net volume equals cut minus (zero) fill");
  }

  static function testBucketSweepRemovesExpectedVolume():Void {
    final cellSize = 0.01;
    final columns = 601;
    final rows = 401; // 6m x 4m extent
    final map = HeightMap("ground", 0.0, 0.0, cellSize, columns, rows);
    final from = Vec2(1.0, 2.0);
    final to = Vec2(4.0, 2.0);
    final halfWidth = 0.4;
    final depth = 0.3;
    final before = map.copy();
    final result = BucketSweep.apply(map, from, to, halfWidth, -depth);

    check(result.verticesLowered > 0, "Bucket sweep lowers at least one vertex");
    check(result.removedVolume > 0.0, "Bucket sweep reports positive removed volume");

    final length = to.x - from.x;
    final capsuleArea = length * (2.0 * halfWidth) + Math.PI * halfWidth * halfWidth;
    final expectedVolume = capsuleArea * depth;
    final relativeError = Math.abs(result.removedVolume - expectedVolume) / expectedVolume;
    check(relativeError < 0.02,
      'Bucket sweep removed volume (${result.removedVolume}) matches the swept capsule volume (${expectedVolume}) within 2%');

    check(approx(result.removedVolume, HeightMap.volumeBetween(before, map).cut, 1e-9),
      "Bucket sweep volume equals the integrated height-map cut volume");

    // Sweeping again with the same edge height removes nothing further.
    final second = BucketSweep.apply(map, from, to, halfWidth, -depth);
    check(second.removedVolume == 0.0, "A repeated sweep at the same edge height removes no further material");
    check(second.verticesLowered == 0, "A repeated sweep at the same edge height lowers no further vertices");

    // Cells far from the sweep are untouched.
    check(map.elevationAt(0, 0) == 0.0, "A vertex far outside the swept capsule is untouched");
  }

  static function testBucketSweepClampsToDesignAndFootprint():Void {
    final cellSize = 0.1;
    final columns = 61;
    final rows = 31;
    final map = HeightMap("ground", -1.0, -1.5, cellSize, columns, rows);
    final design = map.copy();
    final footprint = Polygon2([
      Vec2(0.0, -0.4),
      Vec2(3.0, -0.4),
      Vec2(3.0, 0.4),
      Vec2(0.0, 0.4)
    ]);
    for (row in 0...design.rows) {
      for (col in 0...design.columns) {
        final point = Vec2(design.worldX(col), design.worldY(row));
        if (footprint.containsOrWithin(point, 1e-9)) design.setElevation(col, row, -0.3);
      }
    }

    final result = BucketSweep.apply(map, Vec2(0.0, 0.0), Vec2(3.0, 0.0), 0.4, -0.8, {
      design: design,
      footprint: footprint,
      footprintTolerance: cellSize * 0.5
    });
    check(result.verticesLowered > 0, "Clamped bucket sweep lowers vertices inside its design footprint");
    for (row in 0...map.rows) {
      for (col in 0...map.columns) {
        final point = Vec2(map.worldX(col), map.worldY(row));
        final actual = map.elevationAt(col, row);
        check(actual >= design.elevationAt(col, row) - 1e-9,
          "Bucket sweep never lowers a height-map vertex below the design surface");
        if (!footprint.containsOrWithin(point, cellSize * 0.5)) {
          check(actual == 0.0,
            "Bucket sweep leaves vertices outside the tolerated footprint untouched");
        }
      }
    }
  }

  static function testCellsAtGradeReported():Void {
    final cellSize = 0.2;
    final columns = 10;
    final rows = 10;
    final design = HeightMap("ground", 0.0, 0.0, cellSize, columns, rows);
    final existingElevation:Array<Float> = [];
    for (row in 0...rows) {
      for (col in 0...columns) existingElevation.push(((col + row) % 2 == 0) ? 0.001 : 0.05);
    }
    final existing = HeightMap("ground", 0.0, 0.0, cellSize, columns, rows, existingElevation);
    final region = EarthworkRegion("pad", existing, design, [], 0.005);

    check(approx(region.gradeFraction(), 0.5, 1e-9), "Half the vertices are within grade tolerance");
    check(region.isAtGrade(0, 0), "An in-tolerance vertex is reported at grade");
    check(!region.isAtGrade(1, 0), "An out-of-tolerance vertex is not reported at grade");

    final worst = region.worstVertex();
    check(worst != null, "worstVertex reports a vertex still needing work");
    if (worst == null) throw "assertion failed: worstVertex unexpectedly null";
    check(approx(Math.abs(worst.delta), 0.05, 1e-9), "worstVertex reports the largest outstanding delta");

    // Excluding the one out-of-tolerance vertex's cell makes the whole region read as at grade.
    final wx = existing.worldX(1);
    final wy = existing.worldY(0);
    final pad = cellSize * 0.5;
    final exclusion = Polygon2([
      Vec2(wx - pad, wy - pad),
      Vec2(wx + pad, wy - pad),
      Vec2(wx + pad, wy + pad),
      Vec2(wx - pad, wy + pad)
    ]);
    final excludedRegion = EarthworkRegion("pad-excluded", existing, design, [exclusion], 0.005);
    check(excludedRegion.isAtGrade(1, 0),
      "A vertex inside an exclusion polygon is reported at grade regardless of its delta");
  }

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
