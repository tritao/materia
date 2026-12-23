package app;

import app.GougeDepthEvidence.GougeMeasurement;
import materia.project.CanonicalJson;
import std.json.JsonValue;
import toolpathkit.motion.CncProgramPlayer;
import toolpathkit.motion.MachiningStock;

/** CAD-surface measurements and optional actual cutter histories for independent replay. */
@:access(toolpathkit.motion.CncProgramPlayer)
@:access(toolpathkit.motion.CncStockController)
class StockCutEvidence {
  public static function physicalDepth(cnc:CncProgramPlayer, cut:MachiningStock):GougeMeasurement {
    var target = cnc.job.target;
    if (target == null || cut.target == null) throw "Gouge depth needs the CAD target";
    var centre = @:privateAccess cut.center;
    return GougeDepthEvidence.measure(cut.stock,
      cut.target,
      [for (i in 0...target.positions.length) target.positions[i] - centre[i % 3]],
      target.indices);
  }

  public static function finishedDepth(cnc:CncProgramPlayer, index:Int):GougeMeasurement {
    if (index < 0 || index >= cnc.completedStocks.length || index >= cnc.stocks.allStocks.length)
      throw "Finished-cut depth lost its matching machining stock";
    return physicalDepth(cnc, cnc.stocks.allStocks[index]);
  }

  public static function finished(cnc:CncProgramPlayer, index:Int):Void {
    var folder = std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE");
    if (folder == null) return;
    if (index < 0 || index >= cnc.completedStocks.length || index >= cnc.stocks.allStocks.length)
      throw "Finished-cut evidence lost its matching machining stock";
    var cut = cnc.stocks.allStocks[index], captured = cut.stock.snapshot();
    try {
      write(cnc,
        cut,
        cnc.completedStocks[index].occurrence,
        captured.history,
        [CanonicalJson.toJsonValue({phase: "finished", moves: captured.history.length, deviation: cut.deviation()})],
        folder + '/finished-cut-${index + 1}.json');
    } catch (error:Exception) {
      captured.dispose();
      throw error;
    }
    captured.dispose();
  }

  public static function write(cnc:CncProgramPlayer,
      cut:MachiningStock,
      occurrence:String,
      history:Array<stockkit.CutMove>,
      phases:Array<JsonValue>,
      path:String):Void {
    var job = cnc.job;
    var sources = [for (source in job.stockSources) if (source.occurrence == occurrence) source];
    if (sources.length != 1 || job.target == null) throw "Cut evidence needs its own raw stock and CAD target";
    var raw = sources[0], centre = raw.center, target = job.target;
    var moves:Array<{tool:Int, kind:String, op:Int, from:Array<Float>, to:Array<Float>}> = [];
    for (move in history) {
      var from:Array<Float>, to:Array<Float>;
      switch move.motion {
        case Path(Line(a, b)):
          from = [a.x, a.y, a.z];
          to = [b.x, b.y, b.z];
        default:
          throw "Measured cutter history contains an unsupported curved segment";
      }
      moves.push({tool: move.tool.number, kind: '${move.kind}', op: move.opIndex, from: from, to: to});
    }
    var lattice = cut.stock.lattice;
    std.fs.Files.writeText(path, std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
      occurrence: occurrence,
      phases: phases,
      moves: moves,
      lattice: {
        x: lattice.originX,
        y: lattice.originY,
        z: lattice.originZ,
        spacing: lattice.spacing,
        nx: lattice.countX,
        ny: lattice.countY,
        nz: lattice.countZ,
        triDexel: lattice.triDexel
      },
      tools: [for (tool in job.tools) {number: tool.number, length: tool.length, profile: tool.profile().encode()}],
      raw: {
        positions: [for (i in 0...raw.mesh.positions.length) raw.mesh.positions[i] - centre[i % 3]],
        indices: raw.mesh.indices
      },
      target: {
        positions: [for (i in 0...target.positions.length) target.positions[i] - centre[i % 3]],
        indices: target.indices
      }
    }))).unwrap();
  }
}
