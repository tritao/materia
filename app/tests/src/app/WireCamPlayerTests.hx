package app;

import FoamCutterJobs;
import app.blueprint.GeneratedAssemblyScene;
import app.project.MateriaProjectRunner;
import app.project.ProjectArtifactLoader;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import app.simulation.WireCutSessionProvider;
import app.simulation.WireCuttingStock.WireStock;
import robotkit.world.RobotWorld;
import std.Int64;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.process.Environment;
import std.time.Clock;
import stockkit.StockAxis;
import stockkit.StockComparison;

private typedef DeviationMapRecord = {
  var axis:String;
  var originU:Float;
  var originV:Float;
  var sampleSpacing:Float;
  var samplesU:Int;
  var samplesV:Int;
  var strideU:Int;
  var strideV:Int;
  var countU:Int;
  var countV:Int;
  var leftover:Array<Float>;
  var gouge:Array<Float>;
}

/**
 * End-to-end generated CAM playback, with explicit timing and tri-axis target
 * measurements. Axial ray errors are reported as such; they are not a normal
 * surface-distance or transient-corner accuracy certificate.
 */
class WireCamPlayerTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function star(_root:String):Void play("star", new ProjectArtifactLoader().load(FoamCutterJobs.star()));
  public static function wing(_root:String):Void play("wing", new ProjectArtifactLoader().load(FoamCutterJobs.wing()));

  /** The canonical project gate uses the same selectable entries as the app. */
  public static function project(root:String):Void {
    var manifest =
      Files.canonical(root + "/manufacturing/machinekit/examples/foam-cutter/materia.project.hxon").unwrap().toString();
    for (name in ["star", "wing"]) play(name, MateriaProjectRunner.loadProject(manifest, null, null, name));
  }

  /**
   * Maximum pooling retains the worst sampled axial error in every display
   * bin. It does not turn grazing ray lengths into normal surface distance.
   */
  static function deviationMap(comparison:StockComparison):DeviationMapRecord {
    var grid = comparison.grid;
    var stepU = Math.ceil(grid.countU / 128.0), stepV = Math.ceil(grid.countV / 128.0);
    var countU = Math.ceil(grid.countU / stepU), countV = Math.ceil(grid.countV / stepV);
    var leftover = [for (_ in 0...countU * countV) 0.0], gouge = leftover.copy();
    for (j in 0...grid.countV) {
      for (i in 0...grid.countU) {
        var sample = j * grid.countU + i, bin = Math.floor(j / stepV) * countU + Math.floor(i / stepU);
        leftover[bin] = Math.max(leftover[bin], comparison.largestLeftover[sample]);
        gouge[bin] = Math.max(gouge[bin], comparison.largestGouge[sample]);
      }
    }
    var maximumLeftover = 0.0, maximumGouge = 0.0;
    for (value in leftover) maximumLeftover = Math.max(maximumLeftover, value);
    for (value in gouge) maximumGouge = Math.max(maximumGouge, value);
    check(maximumLeftover == comparison.thickestLeftover() && maximumGouge == comparison.deepestGouge(),
      "target-deviation map preserves every axis's worst sampled errors");
    return {
      axis: '${grid.axis}',
      originU: grid.originU,
      originV: grid.originV,
      sampleSpacing: grid.spacing,
      samplesU: grid.countU,
      samplesV: grid.countV,
      strideU: stepU,
      strideV: stepV,
      countU: countU,
      countV: countV,
      leftover: leftover,
      gouge: gouge
    };
  }

  static function deviationMapJson(map:DeviationMapRecord):JsonValue {
    function floats(values:Array<Float>):JsonValue return JsonValue.List([for (v in values) JsonValue.Number(v)]);
    return JsonValue.Object(JsonObject.of([
      new JsonField("axis", JsonValue.Text(map.axis)),
      new JsonField("frame", JsonValue.Text("centred CAD/material")),
      new JsonField("units", JsonValue.Text("metres")),
      new JsonField("values", JsonValue.Text("maximum axial interval error per bin")),
      new JsonField("originU", JsonValue.Number(map.originU)),
      new JsonField("originV", JsonValue.Number(map.originV)),
      new JsonField("sampleSpacing", JsonValue.Number(map.sampleSpacing)),
      new JsonField("samplesU", JsonValue.Integer(Int64.ofInt(map.samplesU))),
      new JsonField("samplesV", JsonValue.Integer(Int64.ofInt(map.samplesV))),
      new JsonField("strideU", JsonValue.Integer(Int64.ofInt(map.strideU))),
      new JsonField("strideV", JsonValue.Integer(Int64.ofInt(map.strideV))),
      new JsonField("countU", JsonValue.Integer(Int64.ofInt(map.countU))),
      new JsonField("countV", JsonValue.Integer(Int64.ofInt(map.countV))),
      new JsonField("leftover", floats(map.leftover)),
      new JsonField("gouge", floats(map.gouge))
    ]));
  }

  /**
   * How well the finished part matches its CAD target. A wire that stops in the foam melts to its largest kerf, so
   * a stop at every facet of the wing removes over 130 cm3 of it, up to 1.9 mm deep. Volumes are measured along all
   * three axes. Depth is measured vertically: rays along the other two graze these shapes for centimetres.
   */
  static function checkFit(name:String, comparisons:Array<StockComparison>):Void {
    var limits = switch name {
      case "wing": {gougeCm3: 9.0, gougeMm: 0.5};
      case "star": {gougeCm3: 4.0, gougeMm: 0.1};
      case _: throw 'CAM part $name has no accuracy limits';
    };
    var vertical = 0;
    for (comparison in comparisons) {
      var axis = '${comparison.grid.axis}', gouge = comparison.gougeVolume() * 1e6;
      check(gouge <= limits.gougeCm3, '$name is gouged by $gouge cm3 along $axis, more than ${limits.gougeCm3}');
      var leftover = comparison.leftoverVolume() * 1e6;
      check(leftover <= 0.25, '$name keeps $leftover cm3 of foam outside its target along $axis');
      if (comparison.grid.axis != StockAxis.Z) continue;
      vertical++;
      var depth = comparison.deepestGouge() * 1000;
      check(depth <= limits.gougeMm, '$name is gouged $depth mm deep, more than ${limits.gougeMm}');
    }
    check(vertical == 1, name + " is compared with its target vertically");
  }

  static function play(name:String, generated:GeneratedAssemblyScene):Void {
    var document = new ProjectDocumentSession(false), simulation = new ApplicationSimulation(new RobotWorld());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      document.dispose();
    }
    document.openGeneratedProject(generated, null);
    check(simulation.rebuild(document.sensors, document.scene, document),
      name + " simulation rebuild: " + simulation.error);
    var player = WireCutSessionProvider.player(simulation), engine = @:privateAccess simulation.simulation;
    if (player == null || engine == null) throw "Generated CAM has no native wire player";
    var at = Math.NaN, wall = Math.NaN, submit = 0.0;
    for (tick in 0...300000) {
      var started = @:privateAccess player.started, before = engine.simulationTime(), begin = Clock.unixTime();
      simulation.step();
      if (!started && (@:privateAccess player.started)) {
        at = before;
        wall = begin;
        submit = Clock.unixTime() - begin;
      }
      if (player.failure != null) {
        var capture = Environment.variable("WIRE_STOCK_CAPTURE"), loaded = document.wireJob;
        if (capture != null && loaded != null) {
          @:privateAccess WireCutPlayerTests.captureStock(loaded, player,
            capture);
        }
        throw '$name CAM failed: ${player.failure}; sim=${engine.simulationTime()}, line=${player.currentLine}, plans=${player.certifiedPlanCount}, splits=${player.offcuts.splitCount}';
      }
      if (player.passes > 0) break;
      if (tick % 1000 == 0)
        println('CAM $name tick=$tick sim=${engine.simulationTime()} plans=${player.certifiedPlanCount} pieces=${player.cutting.stocks.length} batches=${player.cutting.nativeCutBatches}');
    }
    check(player.passes == 1, name + " CAM must complete one physical pass");
    var elapsed = engine.simulationTime() - at, seconds = Clock.unixTime() - wall;
    var fixed = player.plannedMotionSeconds + player.plannedDwellSeconds;
    var presentation = simulation.capturePresentationSnapshot();
    check(presentation.simulationTime >= 0, "CAM captures its final material bodies");
    check(player.cutting.stocks.length >= 2 && player.offcuts.splitCount > 0,
      name + " CAM physically releases material");
    check(player.offcuts.bodies().length == player.cutting.stocks.length, "all CAM material has a native body");
    var chosen:Null<WireStock> = null, best = 0.0;
    for (piece in player.cutting.stocks) {
      var reference = piece.target;
      if (reference == null) throw "CAM piece lost its reference target";
      var material = piece.stock, comparison = material.compare(reference, StockAxis.Z);
      var overlap = material.volume() - comparison.leftoverVolume();
      if (overlap > best) {
        best = overlap;
        chosen = piece;
      }
    }
    if (chosen == null) throw "CAM retains no sampled target material";
    var target = chosen.target;
    if (target == null) throw "CAM selected piece lost its target";
    var comparisons = chosen.stock.compareAll(target);
    var axesJson:Array<JsonValue> = [
      for (comparison in comparisons) JsonValue.Object(JsonObject.of([
        new JsonField("axis", JsonValue.Text('${comparison.grid.axis}')),
        new JsonField("leftoverM3", JsonValue.Number(comparison.leftoverVolume())),
        new JsonField("gougeM3", JsonValue.Number(comparison.gougeVolume())),
        new JsonField("maxAxialLeftover", JsonValue.Number(comparison.thickestLeftover())),
        new JsonField("maxAxialGouge", JsonValue.Number(comparison.deepestGouge()))
      ]))
    ];
    var summary = JsonValue.Object(JsonObject.of([
      new JsonField("part", JsonValue.Text(name)),
      new JsonField("simulatedSeconds", JsonValue.Number(elapsed)),
      new JsonField("fixedPlannedSeconds", JsonValue.Number(fixed)),
      new JsonField("wallSeconds", JsonValue.Number(seconds)),
      new JsonField("submissionSeconds", JsonValue.Number(submit)),
      new JsonField("speed", JsonValue.Number(elapsed / seconds)),
      new JsonField("slabs", JsonValue.Integer(Int64.ofInt(player.cutting.slabCount))),
      new JsonField("batches", JsonValue.Integer(Int64.ofInt(player.cutting.nativeCutBatches))),
      new JsonField("physicalPieces", JsonValue.Integer(Int64.ofInt(player.cutting.stocks.length))),
      new JsonField("removedM3", JsonValue.Number(player.cutting.removed)),
      new JsonField("targetOverlapM3", JsonValue.Number(best)),
      new JsonField("comparison", JsonValue.Text("sampled axial intervals, not a Hausdorff certificate")),
      new JsonField("axes", JsonValue.List(axesJson))
    ]));
    println('CAM $name report: ' + Json.print(summary));
    var reportPath = Environment.variable("WIRE_CAM_REPORT");
    if (reportPath != null) {
      var destination = reportPath.replace("{part}", name);
      var payload = JsonValue.Object(JsonObject.of([
        new JsonField("format", JsonValue.Text("materia.foam-cam-acceptance")),
        new JsonField("version", JsonValue.Integer(Int64.ofInt(1))),
        new JsonField("summary", summary),
        new JsonField("deviationMaps", JsonValue.List([
          for (comparison in comparisons) deviationMapJson(deviationMap(comparison))
        ]))
      ]));
      Files.writeText(destination, Json.print(payload) + "\n").unwrap();
    }
    checkFit(name, [for (comparison in comparisons) comparison]);
    check(Math.isFinite(elapsed) && fixed > 0 && Math.abs(elapsed - fixed) / fixed <= 0.01,
      '$name execution $elapsed differs from fixed plan $fixed by more than 1%');
    if (Environment.variable("WIRE_PERFORMANCE_GATE") == "1")
      check(elapsed / seconds > 10, name + " playback must exceed 10x including submission");
    check(simulation.reset(), name + " CAM resets its original stock and physical source bodies");
    check(player.cutting.stocks.length == 1 && player.cutting.removed == 0,
      "CAM reset removes all owned material pieces");
  }
}
