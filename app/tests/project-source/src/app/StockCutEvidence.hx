package app;

import app.GougeDepthEvidence.GougeMeasurement;
import materia.project.CanonicalJson;
import materia.toolpath.motion.CncProgramPlayer;
import materia.toolpath.motion.MachiningStock;
import std.json.JsonValue;

/** CAD-surface measurements and optional actual cutter histories for independent replay. */
@:access(materia.toolpath.motion.CncProgramPlayer)
@:access(materia.toolpath.motion.CncStockController)
class StockCutEvidence {
  public static function physicalDepth(cnc:CncProgramPlayer, cut:MachiningStock):GougeMeasurement {
    final target = cnc.job.target;
    if (target == null || cut.target == null) throw "Gouge depth needs the CAD target";
    final centre = @:privateAccess cut.center;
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
    final folder = std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE");
    if (folder == null) return;
    if (index < 0 || index >= cnc.completedStocks.length || index >= cnc.stocks.allStocks.length)
      throw "Finished-cut evidence lost its matching machining stock";
    final cut = cnc.stocks.allStocks[index];
    final captured = cut.stock.snapshot();
    defer captured.dispose();
    write(cnc,
      cut,
      cnc.completedStocks[index].occurrence,
      captured.history,
      [CanonicalJson.toJsonValue({phase: "finished", moves: captured.history.length, deviation: cut.deviation()})],
      folder + '/finished-cut-${index + 1}.json');
  }

  public static function write(cnc:CncProgramPlayer,
      cut:MachiningStock,
      occurrence:String,
      history:Array<materia.stock.CutMove>,
      phases:Array<JsonValue>,
      path:String):Void {
    final job = cnc.job;
    final sources = [for (source in job.stockSources) if (source.occurrence == occurrence) source];
    if (sources.length != 1 || job.target == null) throw "Cut evidence needs its own raw stock and CAD target";
    final raw = sources[0];
    final centre = raw.center;
    final target = job.target;
    final moves:Array<{tool:Int, kind:String, op:Int, from:Array<Float>, to:Array<Float>}> = [];
    for (move in history) {
      var from:Array<Float>;
      var to:Array<Float>;
      switch move.motion {
        case Path(Line(a, b)):
          from = [a.x, a.y, a.z];
          to = [b.x, b.y, b.z];
        default:
          throw "Measured cutter history contains an unsupported curved segment";
      }
      moves.push({tool: move.tool.number, kind: '${move.kind}', op: move.opIndex, from: from, to: to});
    }
    final lattice = cut.stock.lattice;
    std.fs.Files.writeText(path, std.json.Json.print(CanonicalJson.toJsonValue({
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
