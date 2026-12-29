package materia.stock;

typedef StockLatticeSpec = {
  originX:Float,
  originY:Float,
  originZ:Float,
  spacing:Float,
  countX:Int,
  countY:Int,
  countZ:Int,
  ?triDexel:Bool
}

/**
  A lattice of nodes (originX + i * spacing, originY + j * spacing, originZ +
  k * spacing) and a grid of rays through them along each of its axes:
  Z rays through (x_i, y_j), X rays through (y_j, z_k) and Y rays through
  (x_i, z_k). The Z grid is always present; `triDexel` adds X and Y, which
  every cut then updates too. Units are metres.
 **/
class StockLattice {
  public final originX:Float;
  public final originY:Float;
  public final originZ:Float;
  public final spacing:Float;
  public final countX:Int;
  public final countY:Int;
  public final countZ:Int;
  public final triDexel:Bool;

  public function new(spec:StockLatticeSpec) {
    originX = spec.originX;
    originY = spec.originY;
    originZ = spec.originZ;
    spacing = spec.spacing;
    countX = spec.countX;
    countY = spec.countY;
    countZ = spec.countZ;
    triDexel = spec.triDexel ?? true;
    if (!(spacing > 0.0) || !Math.isFinite(spacing)) throw "stock lattice spacing must be positive and finite";
    if (countX < 1 || countY < 1 || countZ < 1) throw "stock lattice needs at least one node each way";
    if (!Math.isFinite(originX)
      || !Math.isFinite(originY) || !Math.isFinite(originZ)) {
      throw "stock lattice origin must be finite";
    }
  }

  /**
    Nodes at the centres of `spacing` cells covering the box with one cell
    to spare on every side, so no ray lies in a face of the box and the
    stock's outside is always sampled.
   **/
  public static function covering(minX:Float,
      minY:Float,
      minZ:Float,
      maxX:Float,
      maxY:Float,
      maxZ:Float,
      spacing:Float):StockLattice return coveringWith({
        minX: minX,
        minY: minY,
        minZ: minZ,
        maxX: maxX,
        maxY: maxY,
        maxZ: maxZ
      }, spacing, true);

  /** Single-grid (Z-only) covering lattice for sheet-scale cutting where X/Y grids are omitted. */
  public static function coveringZ(minX:Float,
      minY:Float,
      minZ:Float,
      maxX:Float,
      maxY:Float,
      maxZ:Float,
      spacing:Float):StockLattice return coveringWith({
        minX: minX,
        minY: minY,
        minZ: minZ,
        maxX: maxX,
        maxY: maxY,
        maxZ: maxZ
      }, spacing, false);

  static function coveringWith(bounds:{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  },
      spacing:Float,
      triDexel:Bool):StockLattice {
    final minX = bounds.minX;
    final minY = bounds.minY;
    final minZ = bounds.minZ;
    final maxX = bounds.maxX;
    final maxY = bounds.maxY;
    final maxZ = bounds.maxZ;
    if (!(maxX >= minX) || !(maxY >= minY) || !(maxZ >= minZ)) throw "stock lattice bounds are inverted";
    function cells(min:Float, max:Float):Int return Math.max(1.0, Math.ceil((max - min) / spacing - 1e-9)).toInt() + 2;
    return StockLattice({
      originX: minX - spacing / 2,
      originY: minY - spacing / 2,
      originZ: minZ - spacing / 2,
      spacing: spacing,
      countX: cells(minX, maxX),
      countY: cells(minY, maxY),
      countZ: cells(minZ, maxZ),
      triDexel: triDexel
    });
  }

  public function has(axis:StockAxis):Bool return triDexel || axis == Z;

  /** The rays along `axis`. */
  public function grid(axis:StockAxis):StockGrid {
    if (!has(axis)) throw 'stock lattice has no $axis grid';
    return switch axis {
      case X:
        StockGrid(X, originY, originZ, spacing, countY, countZ);
      case Y:
        StockGrid(Y, originX, originZ, spacing, countX, countZ);
      case Z:
        StockGrid(Z, originX, originY, spacing, countX, countY);
    };
  }

  public function x(i:Int):Float return originX + spacing * i;

  public function y(j:Int):Float return originY + spacing * j;

  public function z(k:Int):Float return originZ + spacing * k;
}
