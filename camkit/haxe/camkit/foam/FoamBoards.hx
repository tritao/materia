package camkit.foam;

import spatialkit.Vec3;
import toolpathkit.path.RuledGeometry.StationPoints;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Setup;
import toolpathkit.setup.WireSet;

/** One shared horizontal pass makes one finished board beneath each wire.
    Comb pitch equals finished thickness plus kerf. The first wire includes
    only half a kerf above the bottom board; material above the last is waste. */
class FoamBoards {
  public final program:ToolpathProgram;
  public final thickness:Float;
  public final heights:Array<Float>;

  public function new(setup:Setup, initial:StationPoints, settings:FoamCutSettings, thickness:Float) {
    var stock = setup.stock;
    var frame = setup.wireFrame;
    if (stock == null || frame == null || !Math.isFinite(thickness) || thickness <= 0
      || Math.abs(frame.direction.z) > 1e-10) {
      throw "Board slicing needs stock, a horizontal wire and positive finished thickness";
    }
    var wireFrame = frame;
    var wires = setup.wireSet == null ? WireSet.single() : setup.wireSet;
    var offsets = wires.offsets;
    var kerf = settings.parallelKerf();
    var base = stock.bottom + thickness + kerf / 2;
    heights = [];
    for (i in 0...offsets.length) {
      var offset = wireFrame.vector(offsets[i]);
      if (Math.abs(offset.x) > settings.tolerance || Math.abs(offset.y) > settings.tolerance
        || Math.abs(offset.z - i * (thickness + kerf)) > settings.tolerance) {
        throw "Installed wire pitch differs from finished board thickness plus kerf";
      }
      heights.push(base + offset.z);
    }
    if (heights[heights.length - 1] + kerf / 2 > stock.top + settings.tolerance) {
      throw "Installed board stack exceeds stock height";
    }
    var h = new Vec3(wireFrame.direction.y, -wireFrame.direction.x, 0);
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (x in [stock.minX, stock.maxX]) {
      for (y in [stock.minY, stock.maxY]) {
        var value = x * h.x + y * h.y;
        low = Math.min(low, value);
        high = Math.max(high, value);
      }
    }
    function point(horizontal:Float, station:Float):Vec3 {
      var along = horizontal - wireFrame.origin.x * h.x - wireFrame.origin.y * h.y;
      return wireFrame.local(new Vec3(wireFrame.origin.x + h.x * along + wireFrame.direction.x * station,
        wireFrame.origin.y + h.y * along + wireFrame.direction.y * station,
        base));
    }
    var start:StationPoints = {
      a: point(low - settings.clearance, wireFrame.stationA),
      b: point(low - settings.clearance, wireFrame.stationB)
    };
    var end:StationPoints = {
      a: point(high + settings.clearance, wireFrame.stationA),
      b: point(high + settings.clearance, wireFrame.stationB)
    };
    this.thickness = thickness;
    program = new FoamJob(setup, initial, settings).slice(start, end, "boards").finish();
  }
}
