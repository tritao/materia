import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockColoring;
import materia.stock.StockLattice;
import materia.stock.StockPreview;
import materia.stock.StockPreviewUpdate;
import materia.stock.StockPreviewWorker;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

class SheetPreviewChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function same(update:StockPreviewUpdate, preview:StockPreview):Bool {
    for (i in 0...update.chunks.length) {
      final a = update.meshes[i];
      final b = preview.meshes[update.chunks[i]];
      if (b == null || a.positions.compare(b.positions) != 0
        || a.normals.compare(b.normals) != 0 || a.indices.compare(b.indices) != 0
        || a.colors.compare(b.colors) != 0 || a.triangleSources.compare(b.triangleSources) != 0) {
        return false;
      }
    }
    return true;
  }
  public static function run():Void {
    assertions = 0;
    final lattice = StockLattice.covering(0, 0, 0, 0.08, 0.096, 0.018, 0.0005);
    final stock = Stock.box(lattice, 0, 0, 0, 0.08, 0.096, 0.018);
    check(stock.bytes() < 200000, "uniform tiles are active in the loaded native core");
    final coloring:StockColoring = BySource(_ -> 0xFFFF00FF, 0x777777FF);
    final preview = StockPreview(stock, coloring, 2);
    final worker = StockPreviewWorker(stock, coloring, 2);
    preview.update();
    check(worker.refresh(), "initial worker refresh");
    worker.wait();
    var updates = worker.take();
    check(updates.length == 1 && updates[0].chunks.length == preview.chunksX * preview.chunksY
      && same(updates[0], preview),
      "worker matches all synchronous contour streams");
    final tool = Tool(3, 0.06, 0.006, null, 0.04, 0.06);
    final saved = stock.snapshot();
    stock.cut([CutMove(tool,
      Path(Line(Vec3(0.01, 0.01, 0.002), Vec3(0.025, 0.01, 0.002))),
      Cut,
      0,
      Provenance(1, 1, 1))]);
    var changed = preview.update();
    check(changed.length > 0 && changed.length < preview.chunksX * preview.chunksY,
      "local cut rebuilds only nearby tiles");
    check(worker.refresh(), "changed worker refresh");
    worker.wait();
    updates = worker.take();
    check(updates.length == 1 && updates[0].chunks.length < preview.chunksX * preview.chunksY
      && ![for (chunk in changed) updates[0].chunks.contains(chunk)].contains(false) && same(updates[0],
      preview),
      "snapshot worker preserves changed-chunk geometry and provenance");
    stock.restore(saved);
    changed = preview.update();
    check(worker.refresh(), "restored worker refresh");
    worker.wait();
    updates = worker.take();
    check(updates.length == 1 && updates[0].chunks.join(",") == changed.join(",") && same(updates[0], preview),
      "restoring compact tiles invalidates worker contours");
    worker.dispose();
    saved.dispose();
    stock.dispose();
    println('Sheet preview checks passed ($assertions assertions)');
  }
}
