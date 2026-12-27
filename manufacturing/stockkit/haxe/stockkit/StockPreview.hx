package stockkit;

/**
  Keeps display meshes of a stock in chunks of tiles and rebuilds only the
  chunks whose tiles changed since the last `update`: contoured surfaces for
  a tri-dexel stock, else columns. A chunk also depends on the tiles just
  past its +x and +y edges, whose rays it reads. Headless: hand the meshes to
  a renderer.
 **/
class StockPreview {
  public final stock:Stock;
  /** Tiles per chunk side. */
  public final chunkTiles:Int;
  public final chunksX:Int;
  public final chunksY:Int;
  public private(set) var coloring:StockColoring;
  /** Current mesh of each chunk, row by row; null until the first update. */
  public final meshes:Array<Null<StockMesh>>;
  var seen:Array<Int64> = [];
  var colorsChanged = true;

  public function new(stock:Stock, coloring:StockColoring, chunkTiles:Int = 4) {
    if (chunkTiles < 1) throw "stock preview chunks need at least one tile";
    this.stock = stock;
    this.coloring = coloring;
    this.chunkTiles = chunkTiles;
    chunksX = ((stock.tilesX() + chunkTiles - 1) / chunkTiles).toInt();
    chunksY = ((stock.tilesY() + chunkTiles - 1) / chunkTiles).toInt();
    meshes = [for (_ in 0...chunksX * chunksY) null];
  }

  public function setColoring(coloring:StockColoring):Void {
    this.coloring = coloring;
    colorsChanged = true;
  }

  /** Rebuilds changed chunks and returns their indices (chunk (cx, cy) is cy * chunksX + cx). */
  public function update(?sourceRevisions:Array<Int64>):Array<Int> {
    var revisions = sourceRevisions ?? stock.tileRevisions();
    var tilesX = stock.tilesX(), tilesY = stock.tilesY();
    var changedTile = [for (k in 0...revisions.length) colorsChanged || seen.length != revisions.length
      || seen[k] != revisions[k]];
    var contoured = stock.lattice.triDexel;
    var rayColors = switch coloring {
      case ByDeviation(target,
        tolerance, onTarget, leftover, gouge) if (!contoured && (colorsChanged || changedTile.contains(true))):
        deviationColors(target, tolerance, onTarget, leftover, gouge);
      case _:
        null;
    };
    var palette = switch coloring {
      case BySource(color, _):
        [for (move in stock.history) color(move)];
      case _:
        null;
    };
    var rebuilt:Array<Int> = [];
    for (cy in 0...chunksY) {
      for (cx in 0...chunksX) {
        var x0 = cx * chunkTiles, y0 = cy * chunkTiles;
        var x1 = Math.min(tilesX, x0 + chunkTiles).toInt(), y1 = Math.min(tilesY, y0 + chunkTiles).toInt();
        var dirty = false;
        // The chunk's tiles plus one more column and row for its walls.
        for (ty in y0...Math.min(tilesY,
          y1 + 1).toInt()) {
          for (tx in x0...Math.min(tilesX, x1 + 1).toInt()) {
            if (changedTile[ty * tilesX + tx]) {
              dirty =
                true;
            }
          }
        }
        if (!dirty && meshes[cy * chunksX + cx] != null) continue;
        meshes[cy * chunksX + cx] = switch coloring {
          case _ if (contoured):
            stock.contour(x0, y0, x1 - x0, y1 - y0, coloring, palette);
          case BySource(_, original):
            stock.mesh(x0, y0, x1 - x0, y1 - y0, true, false, palette, original, rayColors);
          case ByDeviation(_, _, _, _, _):
            stock.mesh(x0, y0, x1 - x0, y1 - y0, false, false, null, 0, rayColors);
        };
        rebuilt.push(cy * chunksX + cx);
      }
    }
    seen = [for (revision in revisions) revision];
    colorsChanged = false;
    return rebuilt;
  }

  /**
    The move that made the surface under a picked triangle of chunk `chunk`,
    or null for untouched stock: the link from a click on the preview to the
    operation and source line (`move.opIndex`, `move.provenance`).
   **/
  public function pick(chunk:Int, triangle:Int):Null<CutMove> {
    var mesh = meshes[chunk];
    if (mesh == null) throw "stock preview chunk has no mesh yet";
    var source = mesh.sourceAt(triangle);
    return source == Stock.ORIGINAL ? null : stock.history[source];
  }

  function deviationColors(target:Stock, tolerance:Float, onTarget:Int, leftover:Int, gouge:Int):Array<Int> {
    var comparison = stock.compare(target);
    return [for (k in 0...comparison.gouge.length) comparison.largestGouge[k]
      > tolerance ? gouge : comparison.largestLeftover[k] > tolerance ? leftover : onTarget];
  }
}
