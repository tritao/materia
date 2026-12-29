package fixtures;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockAxis;
import materia.stock.StockInterval;
import materia.stock.StockLattice;
import materia.stock.StockMesh;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import oracle.ExactOracle;
import oracle.SampledReference;

/** Axis-aligned stock bounds in metres for core comparison tests. */
typedef ComparisonBox = {
  minX:Float,
  minY:Float,
  minZ:Float,
  maxX:Float,
  maxY:Float,
  maxZ:Float
}

/**
  Compares StockKit core stock with the references on every ray of the core's
  grid: exactly with the OCCT oracle, and by set containment with the sampled
  reference for moves the oracle refuses (ramps, helices).
 **/
class CoreComparison {
  /** Agreement with the oracle's ray depths, in metres. */
  public static inline final DEPTH_TOLERANCE = 1e-9;
  /** Rays across the box's x extent; offsets keep them off the box's round coordinates. */
  static inline final RAYS_ACROSS = 9;
  /** Cells across the box's x extent when contouring it. */
  static inline final CELLS_ACROSS = 60;
  /**
    Contoured volume against the oracle's, as a fraction of the volume
    removed: dual contouring cuts chords across curved surfaces. The worst
    case is a V-bit following an arc or S-curve (0.7%, a small groove of
    curved cone); straight slots and flat-mill corners stay under 0.06%.
   **/
  static inline final CONTOUR_TOLERANCE = 0.01;

  public static var raysCompared = 0;

  /**
    Cuts `moves` from a tri-dexel core box stock and compares every ray of
    every grid with the oracle's stock.
   **/
  public static function againstOracle(oracle:Part,
      moves:Array<CutMove>,
      stockBox:ComparisonBox,
      label:String):Void {
    final stock = cutBox(moves,
      stockBox.minX,
      stockBox.minY,
      stockBox.minZ,
      stockBox.maxX,
      stockBox.maxY,
      stockBox.maxZ);
    {
      defer stock.dispose();
      final min = [stockBox.minX, stockBox.minY, stockBox.minZ];
      final max = [stockBox.maxX, stockBox.maxY, stockBox.maxZ];
      eachRay(stock, (axis,
        u, v, actual) -> {
          final along = index(axis), before = min[along] - 0.01, length = max[along] - min[along] + 0.02;
          final start = point(axis, before, u, v), direction = point(axis, 1, 0, 0);
          final expected = [for (span in ExactOracle.rayIntervals(oracle,
            Vector(start[0], start[1], start[2]),
            Vector(direction[0], direction[1], direction[2]),
            length)) {
              lo: before + span.enter, hi: before + span.exit
            }];
          final where = '$label: core $axis ray at ($u, $v)';
          Assert.check(actual.length == expected.length, '$where is ${describe(actual)}, oracle ${describe(expected)}');
          for (k in 0...expected.length) {
            Assert.near(actual[k].lo, expected[k].lo, '$where start $k', DEPTH_TOLERANCE);
            Assert.near(actual[k].hi, expected[k].hi, '$where end $k', DEPTH_TOLERANCE);
          }
          raysCompared++;
        });
    }
    contourAgainstOracle(oracle, moves, stockBox, label);
  }

  /**
    Contours the core stock on a finer lattice with a cell of margin all
    round, and compares the volume the mesh encloses with the oracle's.
   **/
  static function contourAgainstOracle(oracle:Part,
      moves:Array<CutMove>,
      stockBox:ComparisonBox,
      label:String):Void {
    final spacing = Math.min((stockBox.maxX - stockBox.minX) / CELLS_ACROSS, (stockBox.maxZ - stockBox.minZ) / 12);
    final lattice = StockLattice.covering(stockBox.minX,
      stockBox.minY,
      stockBox.minZ,
      stockBox.maxX,
      stockBox.maxY,
      stockBox.maxZ,
      spacing);
    final stock = Stock.box(lattice,
      stockBox.minX,
      stockBox.minY,
      stockBox.minZ,
      stockBox.maxX,
      stockBox.maxY,
      stockBox.maxZ);
    try {
      stock.cut(moves);
      final mesh = stock.contour(0, 0, stock.tilesX(), stock.tilesY());
      stock.dispose();
      final box = (stockBox.maxX - stockBox.minX) * (stockBox.maxY - stockBox.minY) * (stockBox.maxZ - stockBox.minZ);
      final expected = oracle.volume();
      Assert.near(enclosed(mesh), expected, '$label: contoured volume', CONTOUR_TOLERANCE * (box - expected));
    } catch (error:Exception) {
      stock.dispose();
      throw error;
    }
  }

  /** The volume a closed mesh encloses, by the divergence theorem. */
  public static function enclosed(mesh:StockMesh):Float {
    var total = 0.0;
    inline function coordinate(vertex:Int, axis:Int):Float return mesh.positions.getFloat(12 * vertex + 4 * axis);
    for (t in 0...mesh.triangleCount) {
      final a = mesh.indices.getInt32(12 * t);
      final b = mesh.indices.getInt32(12 * t + 4);
      final c = mesh.indices.getInt32(12 * t + 8);
      total += (coordinate(a,
        0) * (coordinate(b, 1) * coordinate(c, 2) - coordinate(b, 2) * coordinate(c, 1)) - coordinate(a,
        1) * (coordinate(b,
        0) * coordinate(c,
        2) - coordinate(b,
        2) * coordinate(c,
        0)) + coordinate(a,
        2) * (coordinate(b,
        0) * coordinate(c,
        1) - coordinate(b,
        1) * coordinate(c,
        0))) / 6;
    }
    return total;
  }

  /**
    Cuts `moves` from a tri-dexel core box stock and checks every ray of
    every grid against the sampled reference's bounds on the remaining
    material.
   **/
  public static function againstSampled(moves:Array<CutMove>,
      stockBox:ComparisonBox,
      samples:Int,
      label:String):Void {
    final stock = cutBox(moves,
      stockBox.minX,
      stockBox.minY,
      stockBox.minZ,
      stockBox.maxX,
      stockBox.maxY,
      stockBox.maxZ);
    defer stock.dispose();
    final reference = SampledReference.fromCutMoves(moves);
    final min = [stockBox.minX, stockBox.minY, stockBox.minZ];
    final max = [stockBox.maxX, stockBox.maxY, stockBox.maxZ];
    eachRay(stock, (axis, u, v, actual) -> {
      final along = index(axis);
      final bounds = SampledReference.remainingAlong(referenceAxis(axis),
        [{lo: min[along], hi: max[along]}],
        reference,
        u,
        v,
        samples);
      Assert.check(SampledReference.contains(bounds.inner, actual, bounds.outer, 1e-12),
        '$label: core $axis ray at ($u, $v) is ${describe(actual)}, outside the sampled bounds '
        + '${describe(bounds.inner)} .. ${describe(bounds.outer)}');
      raysCompared++;
    });
  }

  /** Calls `visit` with every ray of every grid of `stock`: its axis, (u, v) and intervals. */
  static function eachRay(stock:Stock, visit:(axis:StockAxis, u:Float, v:Float, actual:Array<Span>) -> Void):Void {
    for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
      final grid = stock.lattice.grid(axis);
      final rays = stock.rays(0, 0, grid.countU, grid.countV, axis);
      for (j in 0...grid.countV) {
        for (i in 0...grid.countU) {
          visit(axis,
            grid.u(i),
            grid.v(j),
            spans(rays[j * grid.countU + i]));
        }
      }
    }
  }

  static function index(axis:StockAxis):Int return switch axis {
    case X:
      0;
    case Y:
      1;
    case Z:
      2;
  };

  static function referenceAxis(axis:StockAxis):ReferenceAxis return switch axis {
    case X:
      ReferenceAxis.X;
    case Y:
      ReferenceAxis.Y;
    case Z:
      ReferenceAxis.Z;
  };

  /** The world point with `along` on `axis` and (u, v) on the other two axes, in order. */
  static function point(axis:StockAxis, along:Float, u:Float, v:Float):Array<Float> return switch axis {
    case X:
      [along, u, v];
    case Y:
      [u, along, v];
    case Z:
      [u, v, along];
  };

  /**
    One move's swept material along a lattice of X and Y rays, from the core
    and from the sampled reference, which must bound it.
   **/
  public static function sweepAgainstSampled(profile:CutterProfile,
      geometry:PathGeometry,
      stockBox:ComparisonBox,
      samples:Int,
      label:String):Void {
    final tool = Tool.shaped(1, 0.0, profile);
    final across = 11;
    final up = 9;
    for (axis in [StockAxis.X, StockAxis.Y]) {
      final lo = axis == StockAxis.X ? stockBox.minY : stockBox.minX;
      final hi = axis == StockAxis.X ? stockBox.maxY : stockBox.maxX;
      for (a in 0...across) {
        for (b in 0...up) {
          // Off round coordinates, like a cell-centred lattice.
          final u = lo + (a + 0.37) * (hi - lo) / across;
          final v = stockBox.minZ + (b + 0.41) * (stockBox.maxZ - stockBox.minZ) / up;
          final actual = spans(Stock.sweep(tool, geometry, axis, u, v));
          final reference = axis == StockAxis.X ? ReferenceAxis.X : ReferenceAxis.Y;
          final bounds = SampledReference.sweepAlong(reference, profile, geometry, u, v, samples);
          Assert.check(SampledReference.contains(bounds.inner, actual, bounds.outer, 1e-12),
            '$label: core $axis ray at ($u, $v) sweeps ${describe(actual)}, outside the sampled '
            + 'bounds ${describe(bounds.inner)} .. ${describe(bounds.outer)}');
          raysCompared++;
        }
      }
    }
  }

  /**
    A tri-dexel core box stock cut by `moves`, on a lattice of `RAYS_ACROSS`
    rays across x (at least four across z), offset off the box's round
    coordinates.
   **/
  public static function cutBox(moves:Array<CutMove>,
      minX:Float,
      minY:Float,
      minZ:Float,
      maxX:Float,
      maxY:Float,
      maxZ:Float):Stock {
    final spacing = Math.min((maxX - minX) / RAYS_ACROSS, (maxZ - minZ) / 4);
    final originX = minX + 0.37 * spacing;
    final originY = minY + 0.41 * spacing;
    final originZ = minZ + 0.43 * spacing;
    final lattice = StockLattice({
      originX: originX,
      originY: originY,
      originZ: originZ,
      spacing: spacing,
      countX: Math.floor((maxX - originX) / spacing) + 1,
      countY: Math.floor((maxY - originY) / spacing) + 1,
      countZ: Math.floor((maxZ - originZ) / spacing) + 1
    });
    final stock = Stock.box(lattice, minX, minY, minZ, maxX, maxY, maxZ);
    try {
      stock.cut(moves);
    } catch (error:Exception) {
      stock.dispose();
      throw error;
    }
    return stock;
  }

  static function spans(intervals:Array<StockInterval>):Array<Span> return [for (v in intervals) {
    lo: v.lo, hi: v.hi
  }];

  static function describe(spans:Array<Span>):String return "[" + [for (s in spans) '${s.lo}..${s.hi}'].join(", ")
    + "]";
}
