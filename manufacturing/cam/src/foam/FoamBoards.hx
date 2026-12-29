package materia.cam.foam;

import materia.spatial.Vec3;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireSet;

/** One shared horizontal pass makes one finished board beneath each wire.
    Comb pitch equals finished thickness plus kerf. The first wire includes
    only half a kerf above the bottom board; material above the last is waste. */
class FoamBoards {
  public final program:ToolpathProgram;
  public final heights:Array<Float>;

  public function new(setup:Setup, initial:StationPoints, settings:FoamCutSettings, public final thickness:Float) {
    final stock = setup.stock;
    final frame = setup.wireFrame;
    if (stock == null || frame == null || !Math.isFinite(thickness) || thickness <= 0
      || Math.abs(frame.direction.z) > 1e-10) {
      throw "Board slicing needs stock, a horizontal wire and positive finished thickness";
    }
    final wireFrame = frame;
    final wires = setup.wireSet ?? WireSet.single();
    final offsets = wires.offsets;
    final kerf = settings.parallelKerf();
    final base = stock.bottom + thickness + kerf / 2;
    heights = [];
    for (i in 0...offsets.length) {
      final offset = wireFrame.vector(offsets[i]);
      if (Math.abs(offset.x) > settings.tolerance || Math.abs(offset.y) > settings.tolerance
        || Math.abs(offset.z - i * (thickness + kerf)) > settings.tolerance) {
        throw "Installed wire pitch differs from finished board thickness plus kerf";
      }
      heights.push(base + offset.z);
    }
    if (heights[heights.length - 1] + kerf / 2 > stock.top + settings.tolerance) {
      throw "Installed board stack exceeds stock height";
    }
    final h = Vec3(wireFrame.direction.y, -wireFrame.direction.x, 0);
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (x in [stock.minX, stock.maxX]) {
      for (y in [stock.minY, stock.maxY]) {
        final value = x * h.x + y * h.y;
        low = Math.min(low, value);
        high = Math.max(high, value);
      }
    }
    function point(horizontal:Float, station:Float):Vec3 {
      final along = horizontal - wireFrame.origin.x * h.x - wireFrame.origin.y * h.y;
      return wireFrame.local(Vec3(wireFrame.origin.x + h.x * along + wireFrame.direction.x * station,
        wireFrame.origin.y + h.y * along + wireFrame.direction.y * station,
        base));
    }
    final start:StationPoints = {
      a: point(low - settings.clearance, wireFrame.stationA),
      b: point(low - settings.clearance, wireFrame.stationB)
    };
    final end:StationPoints = {
      a: point(high + settings.clearance, wireFrame.stationA),
      b: point(high + settings.clearance, wireFrame.stationB)
    };
    program = FoamJob(setup, initial, settings).slice(start, end, "boards").finish();
  }
}
