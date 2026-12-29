package materia.stock;

/**
  Keeps display meshes of a stock in chunks of tiles and rebuilds only the
  chunks whose tiles changed since the last `update`: contoured surfaces for
  a tri-dexel stock, else columns. A chunk also depends on the tiles just
  past its +x and +y edges, whose rays it reads. Headless: hand the meshes to
  a renderer.
 **/
class StockPreview {
  /** Tiles per chunk side. */
  public final chunkTiles:Int;
  public final chunksX:Int;
  public final chunksY:Int;
  /** Current mesh of each chunk, row by row; null until the first update. */
  public final meshes:Array<Null<StockMesh>>;
  var seen:Array<Int64> = [];
  var colorsChanged = true;

  public function new(public final stock:Stock, public private(set) var coloring:StockColoring, chunkTiles:Int = 4) {
    if (chunkTiles < 1) throw "stock preview chunks need at least one tile";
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
    final revisions = sourceRevisions ?? stock.tileRevisions();
    final tilesX = stock.tilesX();
    final tilesY = stock.tilesY();
    final changedTile = [for (k in 0...revisions.length) colorsChanged || seen.length != revisions.length
      || seen[k] != revisions[k]];
    final contoured = stock.lattice.triDexel;
    final rayColors = switch coloring {
      case ByDeviation(target,
        tolerance, onTarget, leftover, gouge) if (!contoured && (colorsChanged || changedTile.contains(true))):
        deviationColors(target, tolerance, onTarget, leftover, gouge);
      case _:
        null;
    };
    final palette = switch coloring {
      case BySource(color, _):
        [for (move in stock.history) color(move)];
      case _:
        null;
    };
    final rebuilt:Array<Int> = [];
    for (cy in 0...chunksY) {
      for (cx in 0...chunksX) {
        final x0 = cx * chunkTiles;
        final y0 = cy * chunkTiles;
        final x1 = Math.min(tilesX, x0 + chunkTiles).toInt();
        final y1 = Math.min(tilesY, y0 + chunkTiles).toInt();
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
            stock.mesh(x0, y0, x1 - x0, y1 - y0, true, false, {
              palette: palette,
              original: original,
              rayColors: rayColors
            });
          case ByDeviation(_, _, _, _, _):
            stock.mesh(x0, y0, x1 - x0, y1 - y0, false, false, {original: 0, rayColors: rayColors});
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
    final mesh = meshes[chunk];
    if (mesh == null) throw "stock preview chunk has no mesh yet";
    final source = mesh.sourceAt(triangle);
    return source == Stock.ORIGINAL ? null : stock.history[source];
  }

  function deviationColors(target:Stock, tolerance:Float, onTarget:Int, leftover:Int, gouge:Int):Array<Int> {
    final comparison = stock.compare(target);
    return [for (k in 0...comparison.gouge.length) if (comparison.largestGouge[k]
      > tolerance) gouge else if (comparison.largestLeftover[k] > tolerance) leftover else onTarget];
  }
}
