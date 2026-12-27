import materia.sheet.SheetInventory;
import materia.sheet.SheetPlanExporter;
import materia.sheet.SheetPlanValidation;
import materia.sheet.SheetProjectCodec;
import materia.project.SceneArtifact;
import pickingstation.PickingStation;
import pickingstation.PickingScenario;
import pickingstation.PickingScenario.PickingAction;
import materia.project.AtomicWrite;

/** Small local command-line interface around the versioned picking-station sheet project. */
class PickingStationWorkflow {
  static function main():Int {
    var args = std.process.Environment.arguments();
    try {
      if (args.length == 0) return usage();
      switch (args[0]) {
        case "init":
          init(required(args, 1));
        case "register":
          var inventory = SheetInventory.open(required(args, 1));
          var piece = inventory.registerSheet(required(args, 2),
            "birch-ply-18-2440x1220",
            null,
            null,
            null,
            null,
            args.length > 3 ? args[3] : null,
            args.length > 4 ? args[4] : null);
          println('Registered ${piece.id} (${piece.width} × ${piece.height} × ${piece.thickness} ${piece.lengthUnit})');
        case "allocate":
          var inventory = SheetInventory.open(required(args, 1));
          inventory.allocate(required(args, 2), required(args, 3));
          println('Allocated ${args[2]} to ${args[3]}');
        case "cancel":
          var inventory = SheetInventory.open(required(args, 1));
          inventory.cancelAllocation(required(args, 2), required(args, 3));
          println('Released ${args[2]}');
        case "preview":
          preview(required(args, 1), required(args, 2), required(args, 3), args.length > 4 ? args[4] : null);
        case "execute":
          if (args.length != 6
            || args[5] != "CONFIRM") {
            throw 'Usage: execute <project> <piece-id> <plan-id> <execution-id> CONFIRM';
          }
          var inventory = SheetInventory.open(args[1]);
          var execution = inventory.execute(args[3], args[2], args[4], true);
          println('Recorded ${execution.id}: consumed ${execution.consumedPieceId}, produced ${execution.blanks.length} blanks and ${execution.remnantPieceIds.length} remnants');
        case "status":
          status(required(args, 1));
        case "bom":
          bom();
        case "layout-check":
          layoutCheck();
        case "layout-artifact":
          layoutArtifact(required(args, 1));
        case "station-artifact":
          stationArtifact(required(args, 1));
        case "station-check":
          stationCheck();
        case "scenario-demo":
          scenarioDemo();
        case "cut-list":
          cutList();
        case "check":
          PickingStationChecks.run();
        case "ui-extension":
          var inputPath = required(args, 1);
          var text = switch std.fs.Files.readText(inputPath) {
            case Ok(t): t;
            case Err(e): throw 'Cannot read UI extension request "$inputPath": $e';
          };
          var request = cadkit.parametric.DocumentCodec.parseJsonObject(text);
          AtomicWrite.text(required(args, 2),
            materia.project.CanonicalJson.write(PickingStationUiExtension.render(request)));
        case "demo":
          demo(required(args, 1), required(args, 2));
        default:
          return usage();
      }
      return 0;
    } catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText("Picking-station sheet workflow: " + '$error' + "\n");
      return 1;
    }
  }

  static function init(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) throw 'Refusing to replace existing project "$path"';
    AtomicWrite.create(path, SheetProjectCodec.encode(PickingStationDesign.initialRecord()));
    println('Created ${std.fs.Files.canonical(path).unwrap().toString()}');
  }

  static function preview(path:String, pieceId:String, planId:String, exportPrefix:Null<String>):Void {
    var inventory = SheetInventory.open(path), validation = inventory.preview(planId, pieceId);
    printValidation(validation);
    if (!validation.valid) throw "Plan cannot be exported until validation passes";
    if (exportPrefix != null) {
      var targetPlan = inventory.plan(planId), stock = inventory.stockSpec(targetPlan.stockSpecId);
      var requirements = [for (reference in targetPlan.requirements) inventory.requirement(reference.id)];
      AtomicWrite.text(exportPrefix + ".csv",
        SheetPlanExporter.csv(targetPlan, stock, requirements, validation, inventory.piece(pieceId)));
      AtomicWrite.text(exportPrefix + ".svg",
        SheetPlanExporter.svg(targetPlan, stock, requirements, validation, inventory.piece(pieceId)));
      println('Exported ${exportPrefix}.csv and ${exportPrefix}.svg');
    }
  }

  static function printValidation(value:SheetPlanValidation):Void {
    println('Validation: ${value.valid ? "valid" : "invalid"}');
    println('Produced part area: ${round(value.partAreaMm2)} mm²');
    println('Retained remnant area: ${round(value.retainedAreaMm2)} mm²');
    println('Kerf loss: ${round(value.kerfLossAreaMm2)} mm²');
    println('Discarded material, including margins: ${round(value.discardedAreaMm2)} mm²');
    println('Area balance error: ${round(value.areaBalanceErrorMm2)} mm²');
    for (message in value.messages) println('  - $message');
  }

  static function status(path:String):Void {
    var inventory = SheetInventory.open(path);
    println('Stock pieces: ${inventory.record.stockPieces.length}');
    for (piece in inventory.record.stockPieces) {
      println('${piece.id} · ${piece.state} · ${piece.width} × ${piece.height} × ${piece.thickness} ${piece.lengthUnit}'
        + (piece.parentPieceId == null ? "" : ' · from ${piece.parentPieceId}'));
    }
    println('Executions: ${inventory.record.executions.length}');
    for (execution in inventory.record.executions)
      println('${execution.id} · ${execution.blanks.length} blanks · ${execution.remnantPieceIds.length} remnants');
  }

  static function bom():Void {
    println("Finished-part BOM (separate from consumed sheet stock):");
    for (line in PickingStationDesign.finishedBom().lines())
      println('${line.partNumber},${line.quantity},${line.material},${line.description}');
  }

  static function layoutCheck():Void {
    var preview = SceneArtifact.decode(PickingStationPreview.layout());
    if (preview.parts.length < 10) throw "Expected sheet preview solids, found " + preview.parts.length;
    println("CAD layout preview contains "
      + preview.parts.length + " stock, blank, remnant, and finished-panel solids");
  }

  static function stationCheck():Void {
    var station = new PickingStation();
    var preview = SceneArtifact.decode(PickingStationPreview.station());
    if (station.storagePositions().length != 6
      || preview.assemblyDefinition == null || preview.assemblyDefinition.occurrences.length
      != station.instances().length) {
      throw "Station assembly occurrence count does not match the layout";
    }
    println('Virtual station contains ${station.storagePositions().length} addressed positions and ${station.instances().length} selectable occurrences');
  }

  static function stationArtifact(path:String):Void {
    var artifact = PickingStationPreview.station();
    AtomicWrite.bytes(path, artifact);
    println('Wrote virtual station artifact ${std.fs.Files.canonical(path).unwrap().toString()} (${artifact.length} bytes)');
  }

  static function scenarioDemo():Void {
    var scenario = new PickingScenario();
    scenario.apply(StartOrder);
    while (scenario.currentLine() != null) {
      var line = scenario.currentLine();
      var source = line == null ? "" : line.sourcePositionId;
      scenario.apply(SelectBin(source));
      var result = scenario.apply(ConfirmPick);
      println(result.message);
      if (!result.accepted) throw "Sample order could not be completed";
    }
    println('Picked ${scenario.totalPickedQuantity()} units; ${scenario.state().completedLines} lines complete');
    scenario.apply(ResetFixture);
    println('Reset: ${scenario.stateSignature()}');
  }

  static function cutList():Void {
    var station = new PickingStation();
    println("Assembly,Profile,Member,Cut length (mm)");
    for (line in station.rack.frame.memberCuts()) println('Rack,HFS5-2020,${line.name},${line.length}');
    for (line in station.bench.memberCuts()) println('Bench,HFS5-2020,${line.name},${line.length}');
  }

  static function layoutArtifact(path:String):Void {
    var artifact = PickingStationPreview.layout();
    AtomicWrite.bytes(path, artifact);
    println("Wrote planning-preview artifact " + std.fs.Files.canonical(path).unwrap().toString() + " ("
      + artifact.length + " bytes)");
  }

  /** Runs and persists the acceptance sequence, including reopening and remnant reuse. */
  static function demo(path:String, exportDirectory:String):Void {
    init(path);
    var inventory = SheetInventory.open(path);
    inventory.registerSheet("sheet-001",
      "birch-ply-18-2440x1220", null, null, null, null, "batch-demo", "sheet-rack-A");
    inventory.allocate("sheet-001", "station-default-sheet-1");
    var firstValidation = inventory.preview("station-default-sheet-1", "sheet-001");
    printValidation(firstValidation);
    if (!firstValidation.valid) throw "Station example plan is invalid";
    std.fs.Files.createDirectory(exportDirectory).unwrap();
    var firstPlan = inventory.plan("station-default-sheet-1"), firstStock = inventory.stockSpec(firstPlan.stockSpecId);
    var firstRequirements = [for (reference in firstPlan.requirements) inventory.requirement(reference.id)];
    AtomicWrite.text(exportDirectory + "/station-cut-list.csv",
      SheetPlanExporter.csv(firstPlan, firstStock, firstRequirements, firstValidation, inventory.piece("sheet-001")));
    AtomicWrite.text(exportDirectory + "/station-layout.svg",
      SheetPlanExporter.svg(firstPlan, firstStock, firstRequirements, firstValidation, inventory.piece("sheet-001")));
    inventory.execute(firstPlan.id, "sheet-001", "station-cut-001", true);
    inventory = SheetInventory.open(path);
    println('Reopened project after ${inventory.record.executions.length} cutting execution');
    status(path);
    println('Planning exports saved below ${std.fs.Files.canonical(exportDirectory).unwrap().toString()}');
  }

  static function required(args:Array<String>, index:Int):String {
    if (args.length <= index || args[index] == null || args[index] == "") throw "Missing command argument";
    return args[index];
  }
  static function round(value:Float):String return '${value.roundTo(2)}';
  static function usage():Int {
    println("Commands:");
    println("  init <project.json>");
    println("  register <project.json> <piece-id> [batch] [location]");
    println("  allocate <project.json> <piece-id> <plan-id>");
    println("  preview <project.json> <piece-id> <plan-id> [export-prefix]");
    println("  execute <project.json> <piece-id> <plan-id> <execution-id> CONFIRM");
    println("  cancel <project.json> <piece-id> <plan-id>");
    println("  status <project.json> | bom | cut-list | station-check | scenario-demo | check");
    println("  layout-check | layout-artifact <file> | station-artifact <file>");
    println("  demo <new-project.json> <export-directory>");
    println("  ui-extension <request.json> <response.json> (project UI protocol)");
    return 0;
  }
}
