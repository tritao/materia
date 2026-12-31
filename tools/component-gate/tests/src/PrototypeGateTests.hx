import materia.cad.authoring.CadPartFormatProvider;
import CadKit;
import materia.arch.WindowBlueprint;
import materia.cad.Shape;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.PartComponent;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentContract.ParameterSource;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.GantryWelderBlueprint;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.blueprints.XyzStageBlueprint;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.crypto.Uuid;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;

/**
 * ADR-006 Unified 4-Component Prototype Gate.
 *
 * Exercises all four prototype components (CAD Lug, Supplier STEP Bearing, Coded Servo,
 * Architectural Window) through ONE fixed HXON assembly grammar, ONE inspector, ONE insertion
 * and editing flow, ONE CadKit BlueprintCompiler, save/reopen, missing-package recovery, and
 * automatic blueprint-hash drift detection.
 */
class PrototypeGateTests {
  static function main():Void {
    runUnifiedFourComponentGate();
    runSubAssemblyCompilationGate();
    println("ADR-006 Prototype Gate PASSED (all 4 components + recursive SubAssembly compilation verified end-to-end)");
  }

  static function runUnifiedFourComponentGate():Void {
    final tmpDir = "/tmp/materia-adr006-gate-" + Uuid.v4();
    Files.createDirectory(tmpDir).unwrap();
    defer {
      if (Files.list(tmpDir) is Ok(entries)) {
        for (entry in entries) _ = Files.delete(Path.of(tmpDir).join(entry.name).toString());
      }
      _ = Files.delete(tmpDir);
    }

    // 1. Create a real STEP bearing file on disk and pin it by SHA-256
    final bearingStepPath = tmpDir + "/bearing-6204.step";
    final outerCyl = Shape.cylinder(23.5, 14.0);
    final innerCyl = Shape.cylinder(10.0, 14.0);
    final bearingSolid = outerCyl.cut(innerCyl);
    outerCyl.close();
    innerCyl.close();
    bearingSolid.exportStep(bearingStepPath);
    bearingSolid.close();
    final bearingBytes = Files.read(bearingStepPath).unwrap();
    final bearingSha = Sha256.digest(bearingBytes).toHex().toLowerCase();

    // 2. Self-describing .part.hxon for Prototype #1 (CAD Lug) — zero MachineKit, zero .project.hxon family block
    final lugSource =
      'part "Pivot Lug" #aa10 {
  param "length" #p1 { export = true value = 60mm min = 30 max = 140 }
  param "width" #p2 { export = true value = 36mm min = 20 max = 80 }
  param "thickness" #p3 { export = true value = 12mm min = 4 max = 40 }
  block "Body" #b1 {
    x = param.length.value
    y = param.width.value
    z = param.thickness.value
  }
  port "base" #pt1 { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  port "top_face" #pt2 { kind = "cadkit.mount" anchor = "face" feature = "b1" selector = "top" }
  facet "materialkit.material" #f1 { value = "aluminum-6061" }
}';

    // 3. Self-describing .part.hxon for Prototype #2 (Supplier STEP Bearing) — first-class import + datum ports + facet
    final bearingSource =
      'part "Bearing 6204" #aa20 {
  import "6204" #pa1 { asset = "bearing-6204.step" sha256 = "$bearingSha" format = "step" }
  port "inner_bore" #pt1 { kind = "machinekit.shaft" anchor = "datum" x = 0mm y = 0mm z = 7mm }
  port "front_face" #pt2 { kind = "machinekit.seat" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  facet "machinekit.purchasing" #f1 { value = "SKF-6204-2RS1" }
}';

    // 4. Register ALL FOUR real descriptors in ONE scoped ComponentRegistry
    final registry = ComponentRegistry(CadPartFormatProvider());
    final lugDesc = PartComponent.describe("project.lug", lugSource, "1.0.0").unwrap();
    final bearingDesc = PartComponent.describe("supplier.bearing6204", bearingSource, "1.0.0").unwrap();
    final servoDesc = ServoBlueprint.descriptor("1.0.0");
    final windowDesc = WindowBlueprint.descriptor();

    registry.register(lugDesc).unwrap();
    registry.register(bearingDesc).unwrap();
    registry.register(servoDesc).unwrap();
    registry.register(windowDesc).unwrap();

    // 5. Build ONE fixed-grammar HXON assembly placing ALL FOUR components through ONE insertion path
    var source = 'assembly "ADR-006 Gate" #a0 {\n  param "lug_reach" #pm1 { value = 72mm }\n}\n';
    source = ComponentAssembly.insertComponent(source, registry, "project.lug", "Mount Lug",
      InsertComponentOptions(id: "c1", alias: "lug", version: "1.0.0",
      inputs: ["length" => Number(72.0, "length")])).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, "supplier.bearing6204", "Support Bearing",
      InsertComponentOptions(id: "c2", alias: "bearing", version: "1.0.0", x: 100.0)).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, ServoBlueprint.ID, "Drive Servo",
      InsertComponentOptions(id: "c3", alias: "servo", version: "1.0.0", x: 200.0, inputs: [
        "series" => Text("60mm"),
        "power" => Number(400.0, "power")
      ])).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, WindowBlueprint.ID, "West Window",
      InsertComponentOptions(id: "c4", alias: "window", version: WindowBlueprint.VERSION, y: 500.0,
      inputs: ["width" => Number(1200.0, "length")], host: ["wallDepth" => Number(150.0, "length")])).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, WindowBlueprint.ID, "North Window",
      InsertComponentOptions(id: "c5", alias: "window", version: WindowBlueprint.VERSION, x: 2000.0, y: 500.0,
      inputs: ["width" => Number(1200.0, "length")], host: ["wallDepth" => Number(400.0, "length")])).unwrap().source;

    // 6. Open & evaluate all 5 occurrences through ONE unified ComponentAssembly.open()
    final evaluated = ComponentAssembly.open(source, registry).unwrap();
    Expect.equal(evaluated.resolved.length, 5);
    Expect.equal(evaluated.unresolved.length, 0);

    // 7. Verify ONE uniform inspector works across all 4 component kinds
    Expect.equal(ComponentAssembly.inspect(evaluated, "c1").unwrap().length, 3);
    Expect.equal(ComponentAssembly.inspect(evaluated, "c2").unwrap().length, 0);
    Expect.equal(ComponentAssembly.inspect(evaluated, "c3").unwrap().length, 5);
    Expect.equal(ComponentAssembly.inspect(evaluated, "c4").unwrap().length, 14);
    Expect.equal(ComponentAssembly.inspect(evaluated, "c5").unwrap().length, 14);

    final lugLenState = ComponentAssembly.inspectParam(evaluated, "c1", "length").unwrap();
    Expect.that(lugLenState.source.match(ParameterSource.Authored));
    Expect.that(lugLenState.canReset);

    // 8. Verify ONE CadKit BlueprintCompiler compiles ALL FOUR component kinds to real B-rep solids + 3D ports
    final store = AssetStore.fromDirectory(tmpDir, false);
    defer store.close();

    final lugBp = evaluated.blueprint("c1");
    Expect.that(lugBp != null);
    if (lugBp != null) {
      final compiled = BlueprintCompiler.compile(lugBp, store).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 72.0 * 36.0 * 12.0 * 0.99);
      Expect.that(compiled.port("base") != null);
      final topPort = compiled.port("top_face");
      Expect.that(topPort != null);
      if (topPort != null) Expect.that(Math.abs(topPort.frame.z - 12.0) < 0.1);
    }

    final bearingBp = evaluated.blueprint("c2");
    Expect.that(bearingBp != null);
    if (bearingBp != null) {
      final compiled = BlueprintCompiler.compile(bearingBp, store).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 10000.0);
      final bore = compiled.port("inner_bore");
      Expect.that(bore != null);
      if (bore != null) Expect.that(Math.abs(bore.frame.z - 7.0) < 0.1);
      Expect.that(bearingBp.facet("machinekit.purchasing") != null);
    }

    final servoBp = evaluated.blueprint("c3");
    Expect.that(servoBp != null);
    if (servoBp != null) {
      final compiled = BlueprintCompiler.compile(servoBp, store).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 100000.0);
      Expect.that(compiled.port("flange") != null);
      final shaft = compiled.port("shaft");
      Expect.that(shaft != null);
      if (shaft != null) Expect.that(Math.abs(shaft.frame.z - 30.0) < 0.1);
      Expect.that(servoBp.facet("machinekit.motor-rating") != null);
      Expect.that(servoBp.facet("machinekit.purchasing") != null);
    }

    // Window at 150 mm vs 400 mm walls: identical schedule facet, distinct Blueprint hashes & distinct B-rep solids
    final win150Bp = evaluated.blueprint("c4");
    final win400Bp = evaluated.blueprint("c5");
    Expect.that(win150Bp != null && win400Bp != null);
    if (win150Bp != null && win400Bp != null) {
      Expect.that(win150Bp.hash() != win400Bp.hash());
      final c150 = BlueprintCompiler.compile(win150Bp, store).unwrap();
      final c400 = BlueprintCompiler.compile(win400Bp, store).unwrap();
      defer c150.close();
      defer c400.close();
      Expect.that(c150.part.volume() > 0.0 && c400.part.volume() > 0.0);
      Expect.that(c400.part.volume() > c150.part.volume());
      Expect.that(c150.port("opening") != null && c150.port("exterior_face") != null);
      Expect.that(c400.port("opening") != null && c400.port("exterior_face") != null);
    }

    // 9. Dynamic catalog default adoption + snapshot undo/redo + disk save & reopen
    final beforeEditSource = source;
    final beforeServoHash = evaluated.occurrence("c3")?.hash ?? "";
    // Switch servo to "40mm" and reset power -> adopts dynamic 100 W default cleanly!
    var editedSource = ComponentAssembly.setInput(source, "c3", "series", Text("40mm")).unwrap();
    editedSource = ComponentAssembly.setInput(editedSource, "c3", "power", null).unwrap();
    final editedEval = ComponentAssembly.open(editedSource, registry).unwrap();
    final smallServo = editedEval.occurrence("c3");
    Expect.that(smallServo != null);
    if (smallServo != null) {
      Expect.that(smallServo.hash != null && smallServo.hash != beforeServoHash);
      final pwr = smallServo.resolvedInputs.get("power");
      Expect.that(pwr != null && pwr.match(Number(100.0, "power")));
    }

    // Save to disk and reopen cleanly
    final assemblyPath = tmpDir + "/gate.assembly.hxon";
    Files.write(assemblyPath, Bytes.ofString(editedSource)).unwrap();
    final reopenedSource = Files.read(assemblyPath).unwrap().toString();
    final reopenedEval = ComponentAssembly.open(reopenedSource, registry).unwrap();
    Expect.equal(reopenedEval.occurrence("c3")?.hash ?? "", smallServo?.hash ?? "x");

    // Undo restores exact prior snapshot & hash
    final undoneEval = ComponentAssembly.open(beforeEditSource, registry).unwrap();
    Expect.equal(undoneEval.occurrence("c3")?.hash ?? "", beforeServoHash);

    // 10. Missing-package resilience: open with empty registry -> preserves authored inputs, recovers when supplied
    final missingEval = ComponentAssembly.open(reopenedSource, ComponentRegistry(CadPartFormatProvider())).unwrap();
    Expect.equal(missingEval.resolved.length, 0);
    Expect.equal(missingEval.unresolved.length, 5);
    final editedWhileMissing = ComponentAssembly.setInput(reopenedSource, "c1", "width", Number(44.0, "length"))
      .unwrap();
    final recovered = ComponentAssembly.open(editedWhileMissing, registry).unwrap();
    Expect.equal(recovered.resolved.length, 5);
    Expect.equal(recovered.unresolved.length, 0);
    final recoveredW = recovered.occurrence("c1")?.resolvedInputs?.get("width");
    Expect.that(recoveredW != null && recoveredW.match(Number(44.0, "length")));

    // 11. Automatic generator drift detection via Blueprint.hash() with UNCHANGED version "1.0.0"
    final driftedRegistry = ComponentRegistry(CadPartFormatProvider());
    driftedRegistry.register(lugDesc).unwrap();
    driftedRegistry.register(bearingDesc).unwrap();
    driftedRegistry.register(ServoBlueprint.descriptor("1.0.0", 5.0)).unwrap(); // same version, +5 mm body
    driftedRegistry.register(windowDesc).unwrap();

    final driftedEval = ComponentAssembly.open(beforeEditSource, driftedRegistry).unwrap();
    Expect.that((driftedEval.occurrence("c3")?.hash ?? "") != beforeServoHash);
    Expect.equal(driftedEval.occurrence("c1")?.hash ?? "", evaluated.occurrence("c1")?.hash ?? "x");
    Expect.equal(driftedEval.occurrence("c2")?.hash ?? "", evaluated.occurrence("c2")?.hash ?? "x");
    Expect.equal(driftedEval.occurrence("c4")?.hash ?? "", evaluated.occurrence("c4")?.hash ?? "x");
  }

  static function readFloat(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function runSubAssemblyCompilationGate():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();

    // 1. Real XyzStageBlueprint (3 posed ServoBlueprint drives) compiled via BlueprintCompiler.compileWithRegistry
    final stageRegistry = ComponentRegistry(CadPartFormatProvider());
    stageRegistry.register(ServoBlueprint.descriptor("1.0.0")).unwrap();
    stageRegistry.register(XyzStageBlueprint.descriptor("1.0.0")).unwrap();

    final servoBp = ServoBlueprint.descriptor("1.0.0").build([
      "series" => Text("60mm"),
      "power" => Number(400.0, "power"),
      "shaft" => Number(14.0, "length"),
      "sealing" => Text("IP65"),
      "brake" => Boolean(false)
    ]).unwrap();
    var singleServoVol = 0.0;
    {
      final compiledServo = BlueprintCompiler.compile(servoBp).unwrap();
      defer compiledServo.close();
      singleServoVol = compiledServo.part.volume();
      Expect.that(singleServoVol > 100000.0);
    }

    final stageDesc = XyzStageBlueprint.descriptor("1.0.0");
    final stageBpDefault = stageDesc.build([
      "travelX" => Number(200.0, "length"),
      "travelY" => Number(150.0, "length"),
      "travelZ" => Number(100.0, "length"),
      "servoSeries" => Text("60mm"),
      "brake" => Boolean(false)
    ]).unwrap();

    var defaultXDriveShaftX = 0.0;
    var defaultXDriveShaftY = 0.0;
    var defaultXDriveShaftZ = 0.0;
    var defaultYDriveShaftX = 0.0;
    var defaultZDriveShaftX = 0.0;
    {
      final compiledStage = BlueprintCompiler.compileWithRegistry(stageBpDefault, stageRegistry).unwrap();
      defer compiledStage.close();

      Expect.that(compiledStage.children.exists("x_drive"));
      Expect.that(compiledStage.children.exists("y_drive"));
      Expect.that(compiledStage.children.exists("z_drive"));
      // Total compiled B-rep volume must equal 3x single servo volume!
      Expect.that(Math.abs(compiledStage.part.volume() - 3.0 * singleServoVol) < 1.0);

      // Parent ports and qualified child servo ports must all be resolved.
      Expect.that(compiledStage.port("base_mount") != null);
      Expect.that(compiledStage.port("tool_head") != null);
      Expect.that(compiledStage.port("power_in") != null);

      final xShaft = compiledStage.port("x_drive.shaft");
      final yShaft = compiledStage.port("y_drive.shaft");
      final zShaft = compiledStage.port("z_drive.shaft");
      Expect.that(xShaft != null && yShaft != null && zShaft != null);
      if (xShaft != null && yShaft != null && zShaft != null) {
        // 60mm servo shaftLength = 30mm; endMargin = 40 + 80/2 = 80mm -> footprintX = 360mm, footprintY = 310mm.
        // x_drive sits at x=360 pointing along -X -> shaft tip at x=330, zx=-1.
        Expect.that(Math.abs(xShaft.frame.x - 330.0) < 0.05);
        Expect.that(Math.abs(xShaft.pose.zx - (-1.0)) < 1e-4);
        Expect.that(Math.abs(yShaft.pose.zy - (-1.0)) < 1e-4);
        Expect.that(Math.abs(zShaft.pose.zz - (-1.0)) < 1e-4);
        defaultXDriveShaftX = xShaft.frame.x;
        defaultXDriveShaftY = xShaft.frame.y;
        defaultXDriveShaftZ = xShaft.frame.z;
        defaultYDriveShaftX = yShaft.frame.x;
        defaultZDriveShaftX = zShaft.frame.x;
      }
    }

    // Increase travelX by +100mm (200mm -> 300mm): verify child servo world port positions shift accurately!
    final stageBpWide = stageDesc.build([
      "travelX" => Number(300.0, "length"),
      "travelY" => Number(150.0, "length"),
      "travelZ" => Number(100.0, "length"),
      "servoSeries" => Text("60mm"),
      "brake" => Boolean(false)
    ]).unwrap();
    {
      final compiledWide = BlueprintCompiler.compileWithRegistry(stageBpWide, stageRegistry).unwrap();
      defer compiledWide.close();

      Expect.that(Math.abs(compiledWide.part.volume() - 3.0 * singleServoVol) < 1.0);
      final xShaftWide = compiledWide.port("x_drive.shaft");
      final yShaftWide = compiledWide.port("y_drive.shaft");
      final zShaftWide = compiledWide.port("z_drive.shaft");
      Expect.that(xShaftWide != null && yShaftWide != null && zShaftWide != null);
      if (xShaftWide != null && yShaftWide != null && zShaftWide != null) {
        Expect.that(Math.abs((xShaftWide.frame.x - defaultXDriveShaftX) - 100.0) < 0.05);
        Expect.that(Math.abs(xShaftWide.frame.y - defaultXDriveShaftY) < 0.05);
        Expect.that(Math.abs(xShaftWide.frame.z - defaultXDriveShaftZ) < 0.05);
        Expect.that(Math.abs((yShaftWide.frame.x - defaultYDriveShaftX) - 50.0) < 0.05);
        Expect.that(Math.abs((zShaftWide.frame.x - defaultZDriveShaftX) - 50.0) < 0.05);
      }
    }

    // 2. Real GantryWelderBlueprint compiled via BlueprintCompiler.compileWithRegistry
    final welderRegistry = ComponentRegistry(CadPartFormatProvider());
    welderRegistry.register(GantryWelderBlueprint.descriptor("1.0.0")).unwrap();
    welderRegistry.register(ComponentDescriptor({
      id: "machinekit.gantry.frame",
      label: "Gantry Frame",
      version: "1.0.0",
      sourceKind: Code
    }, [], [],
      (inputs, _h) -> {
        final fx = readFloat(inputs, "footprintX", 1440.0);
        final fy = readFloat(inputs, "footprintY", 1240.0);
        Ok(Blueprint("machinekit.gantry.frame", "1.0.0", Blueprint.featuresBody([
          BlueprintFeature("base", "box", [
            "x" => Number(fx, "length"),
            "y" => Number(fy, "length"),
            "z" => Number(40.0, "length")
          ])
        ]), [
          BlueprintPort.datum("mount", "machinekit.mount", BlueprintPose.identity())
        ], [], []));
      })).unwrap();
    welderRegistry.register(ComponentDescriptor({
      id: "machinekit.gantry.ball-screw-axis",
      label: "Ball Screw Axis",
      version: "1.0.0",
      sourceKind: Code
    }, [], [], (inputs, _h) -> {
      final travel = readFloat(inputs, "travel", 1000.0);
      final dia = readFloat(inputs, "screwDiameter", 16.0);
      Ok(Blueprint("machinekit.gantry.ball-screw-axis", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("screw", "cylinder", [
          "diameter" => Number(dia, "length"),
          "length" => Number(travel, "length")
        ])
      ]), [
        BlueprintPort.datum("drive_end", "machinekit.shaft", BlueprintPose.identity())
      ], [], []));
    })).unwrap();
    welderRegistry.register(ComponentDescriptor({
      id: "machinekit.welding.ca-torch-head",
      label: "CA Torch Head",
      version: "1.0.0",
      sourceKind: Code
    }, [], [], (_inputs, _h) -> {
      Ok(Blueprint("machinekit.welding.ca-torch-head", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("nozzle", "cylinder", [
          "diameter" => Number(20.0, "length"),
          "length" => Number(120.0, "length")
        ])
      ]), [
        BlueprintPort.datum("tcp", "welding.tcp", BlueprintPose.translate(0.0, 0.0, 120.0))
      ], [], []));
    })).unwrap();
    welderRegistry.register(ComponentDescriptor({
      id: "machinekit.welding.wire-feeder",
      label: "Wire Feeder",
      version: "1.0.0",
      sourceKind: Code
    },
      [], [], (_inputs, _h) -> {
        Ok(Blueprint("machinekit.welding.wire-feeder", "1.0.0", Blueprint.featuresBody([
          BlueprintFeature("housing", "box", [
            "x" => Number(160.0, "length"),
            "y" => Number(120.0, "length"),
            "z" => Number(140.0, "length")
          ])
        ]), [
          BlueprintPort.datum("wire_out", "welding.wire", BlueprintPose.translate(0.0, 0.0, 70.0))
        ], [], []));
      })).unwrap();

    final welderDesc = GantryWelderBlueprint.descriptor("1.0.0");
    final welderBpDefault = welderDesc.build(Map()).unwrap();
    var defaultTorchTcpX = 0.0;
    {
      final compiledWelder = BlueprintCompiler.compileWithRegistry(welderBpDefault, welderRegistry).unwrap();
      defer compiledWelder.close();

      Expect.that(compiledWelder.children.exists("gantry_frame"));
      Expect.that(compiledWelder.children.exists("x_bridge"));
      Expect.that(compiledWelder.children.exists("y_carriage"));
      Expect.that(compiledWelder.children.exists("z_torch_head"));
      Expect.that(compiledWelder.children.exists("wire_feeder"));

      var sumChildVol = 0.0;
      for (child in compiledWelder.children) sumChildVol += child.part.volume();
      Expect.that(compiledWelder.part.volume() > 0.0);
      Expect.that(Math.abs(compiledWelder.part.volume() - sumChildVol) < 1.0);

      Expect.that(compiledWelder.port("torch_tip") != null);
      Expect.that(compiledWelder.port("wire_feeder.wire_out") != null);
      final headTcp = compiledWelder.port("z_torch_head.tcp");
      Expect.that(headTcp != null);
      if (headTcp != null) {
        // torchTipPose has origin=(720, 740, 1100) and Z=(0, 0, -1) -> local (0,0,120) maps to (720, 740, 980).
        Expect.that(Math.abs(headTcp.frame.x - 720.0) < 0.05);
        Expect.that(Math.abs(headTcp.frame.z - 980.0) < 0.05);
        defaultTorchTcpX = headTcp.frame.x;
      }
    }

    // Resize spanX 1200mm -> 1800mm and switch wireFeed to external (4 children, +300mm X shift).
    final welderBpWide = welderDesc.build([
      "spanX" => Number(1800.0, "length"),
      "wireFeed" => Text("external")
    ]).unwrap();
    {
      final compiledWelderWide = BlueprintCompiler.compileWithRegistry(welderBpWide, welderRegistry).unwrap();
      defer compiledWelderWide.close();

      Expect.that(!compiledWelderWide.children.exists("wire_feeder"));
      Expect.that(compiledWelderWide.children.exists("z_torch_head"));
      final wideHeadTcp = compiledWelderWide.port("z_torch_head.tcp");
      Expect.that(wideHeadTcp != null);
      if (wideHeadTcp != null) {
        Expect.that(Math.abs((wideHeadTcp.frame.x - defaultTorchTcpX) - 300.0) < 0.05);
      }
    }

    // 3. Verify zero OCCT handle leaks!
    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }
}
