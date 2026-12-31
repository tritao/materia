package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.process.foam.WireCutSessionProvider;
import materia.machine.process.foam.WireCuttingStock.WireStock;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.testing.FoamCutterJobsFixture;
import materia.machine.ui.ProcessJobCapabilities.WireCutJobCapability;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.stock.StockAxis;
import materia.stock.StockComparison;
import std.Int64;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.process.Environment;
import std.time.Clock;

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

  public static function star(_root:String):Void play("star",
    MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(FoamCutterJobsFixture.star()));
  public static function wing(_root:String):Void play("wing",
    MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(FoamCutterJobsFixture.wing()));

  /** The canonical project gate runs both selectable CAM entries in-process. */
  public static function project(_root:String):Void {
    play("star",
      MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(FoamCutterJobsFixture.star()));
    play("wing",
      MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(FoamCutterJobsFixture.wing()));
  }

  /**
   * Maximum pooling retains the worst sampled axial error in every display
   * bin. It does not turn grazing ray lengths into normal surface distance.
   */
  static function deviationMap(comparison:StockComparison):DeviationMapRecord {
    final grid = comparison.grid;
    final stepU = Math.ceil(grid.countU / 128.0);
    final stepV = Math.ceil(grid.countV / 128.0);
    final countU = Math.ceil(grid.countU / stepU);
    final countV = Math.ceil(grid.countV / stepV);
    final leftover = [for (_ in 0...countU * countV) 0.0];
    final gouge = leftover.copy();
    for (j in 0...grid.countV) {
      for (i in 0...grid.countU) {
        final sample = j * grid.countU + i;
        final bin = Math.floor(j / stepV) * countU + Math.floor(i / stepU);
        leftover[bin] = Math.max(leftover[bin], comparison.largestLeftover[sample]);
        gouge[bin] = Math.max(gouge[bin], comparison.largestGouge[sample]);
      }
    }
    var maximumLeftover = 0.0;
    var maximumGouge = 0.0;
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
      JsonField("axis", JsonValue.Text(map.axis)),
      JsonField("frame", JsonValue.Text("centred CAD/material")),
      JsonField("units", JsonValue.Text("metres")),
      JsonField("values", JsonValue.Text("maximum axial interval error per bin")),
      JsonField("originU", JsonValue.Number(map.originU)),
      JsonField("originV", JsonValue.Number(map.originV)),
      JsonField("sampleSpacing", JsonValue.Number(map.sampleSpacing)),
      JsonField("samplesU", JsonValue.Integer(Int64.ofInt(map.samplesU))),
      JsonField("samplesV", JsonValue.Integer(Int64.ofInt(map.samplesV))),
      JsonField("strideU", JsonValue.Integer(Int64.ofInt(map.strideU))),
      JsonField("strideV", JsonValue.Integer(Int64.ofInt(map.strideV))),
      JsonField("countU", JsonValue.Integer(Int64.ofInt(map.countU))),
      JsonField("countV", JsonValue.Integer(Int64.ofInt(map.countV))),
      JsonField("leftover", floats(map.leftover)),
      JsonField("gouge", floats(map.gouge))
    ]));
  }

  /**
   * How well the finished part matches its CAD target. A wire that stops in the foam melts to its largest kerf, so
   * a stop at every facet of the wing removes over 130 cm3 of it, up to 1.9 mm deep. Volumes are measured along all
   * three axes. Depth is measured vertically: rays along the other two graze these shapes for centimetres.
   */
  static function checkFit(name:String, comparisons:Array<StockComparison>):Void {
    final limits = switch name {
      case "wing": {gougeCm3: 9.0, gougeMm: 0.5};
      case "star": {gougeCm3: 4.0, gougeMm: 0.1};
      case _: throw 'CAM part $name has no accuracy limits';
    };
    var vertical = 0;
    for (comparison in comparisons) {
      final axis = '${comparison.grid.axis}';
      final gouge = comparison.gougeVolume() * 1e6;
      check(gouge <= limits.gougeCm3, '$name is gouged by $gouge cm3 along $axis, more than ${limits.gougeCm3}');
      final leftover = comparison.leftoverVolume() * 1e6;
      check(leftover <= 0.25, '$name keeps $leftover cm3 of foam outside its target along $axis');
      if (comparison.grid.axis != StockAxis.Z) continue;
      vertical++;
      final depth = comparison.deepestGouge() * 1000;
      check(depth <= limits.gougeMm, '$name is gouged $depth mm deep, more than ${limits.gougeMm}');
    }
    check(vertical == 1, name + " is compared with its target vertically");
  }

  static function play(name:String, generated:MachineScene):Void {
    final document = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      document.dispose();
    }
    document.openGeneratedProject(generated, null);
    check(simulation.rebuild(SensorConfiguration.of(document), document.scene,
      Present.of(document.extensions.get(SimulationHostServices.PROJECT))),
      name + " simulation rebuild: " + simulation.error);
    final player = WireCutSessionProvider.player(simulation);
    final engine = @:privateAccess simulation.simulation;
    if (player == null || engine == null) throw "Generated CAM has no native wire player";
    var at = Math.NaN;
    var wall = Math.NaN;
    var submit = 0.0;
    for (tick in 0...300000) {
      final started = @:privateAccess player.started;
      final before = engine.simulationTime();
      final begin = Clock.unixTime();
      simulation.step();
      if (!started && (@:privateAccess player.started)) {
        at = before;
        wall = begin;
        submit = Clock.unixTime() - begin;
      }
      if (player.failure != null) {
        final capture = Environment.variable("WIRE_STOCK_CAPTURE");
        final loaded = WireCutJobCapability.of(EditorMachineDocument.of(document));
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
    final elapsed = engine.simulationTime() - at;
    final seconds = Clock.unixTime() - wall;
    final fixed = player.plannedMotionSeconds + player.plannedDwellSeconds;
    final presentation = simulation.capturePresentationSnapshot();
    check(presentation.simulationTime >= 0, "CAM captures its final material bodies");
    check(player.cutting.stocks.length >= 2 && player.offcuts.splitCount > 0,
      name + " CAM physically releases material");
    check(player.offcuts.bodies().length == player.cutting.stocks.length, "all CAM material has a native body");
    var chosen:Null<WireStock> = null;
    var best = 0.0;
    for (piece in player.cutting.stocks) {
      final reference = piece.target;
      if (reference == null) throw "CAM piece lost its reference target";
      final material = piece.stock;
      final comparison = material.compare(reference, StockAxis.Z);
      final overlap = material.volume() - comparison.leftoverVolume();
      if (overlap > best) {
        best = overlap;
        chosen = piece;
      }
    }
    if (chosen == null) throw "CAM retains no sampled target material";
    final target = chosen.target;
    if (target == null) throw "CAM selected piece lost its target";
    final comparisons = chosen.stock.compareAll(target);
    final axesJson:Array<JsonValue> = [
      for (comparison in comparisons) JsonValue.Object(JsonObject.of([
        JsonField("axis", JsonValue.Text('${comparison.grid.axis}')),
        JsonField("leftoverM3", JsonValue.Number(comparison.leftoverVolume())),
        JsonField("gougeM3", JsonValue.Number(comparison.gougeVolume())),
        JsonField("maxAxialLeftover", JsonValue.Number(comparison.thickestLeftover())),
        JsonField("maxAxialGouge", JsonValue.Number(comparison.deepestGouge()))
      ]))
    ];
    final summary = JsonValue.Object(JsonObject.of([
      JsonField("part", JsonValue.Text(name)),
      JsonField("simulatedSeconds", JsonValue.Number(elapsed)),
      JsonField("fixedPlannedSeconds", JsonValue.Number(fixed)),
      JsonField("wallSeconds", JsonValue.Number(seconds)),
      JsonField("submissionSeconds", JsonValue.Number(submit)),
      JsonField("speed", JsonValue.Number(elapsed / seconds)),
      JsonField("slabs", JsonValue.Integer(Int64.ofInt(player.cutting.slabCount))),
      JsonField("batches", JsonValue.Integer(Int64.ofInt(player.cutting.nativeCutBatches))),
      JsonField("physicalPieces", JsonValue.Integer(Int64.ofInt(player.cutting.stocks.length))),
      JsonField("removedM3", JsonValue.Number(player.cutting.removed)),
      JsonField("targetOverlapM3", JsonValue.Number(best)),
      JsonField("comparison", JsonValue.Text("sampled axial intervals, not a Hausdorff certificate")),
      JsonField("axes", JsonValue.List(axesJson))
    ]));
    println('CAM $name report: ' + Json.print(summary));
    final reportPath = Environment.variable("WIRE_CAM_REPORT");
    if (reportPath != null) {
      final destination = reportPath.replace("{part}", name);
      final payload = JsonValue.Object(JsonObject.of([
        JsonField("format", JsonValue.Text("materia.foam-cam-acceptance")),
        JsonField("version", JsonValue.Integer(Int64.ofInt(1))),
        JsonField("summary", summary),
        JsonField("deviationMaps", JsonValue.List([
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
