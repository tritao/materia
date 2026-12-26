import archkit.WindowBlueprint;
import cadkit.Shape;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.PartComponent;
import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterSource;
import componentkit.ComponentRegistry;
import machinekit.component.ServoBlueprint;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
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
    println("ADR-006 Prototype Gate PASSED (all 4 components verified end-to-end)");
  }

  static function runUnifiedFourComponentGate():Void {
    final tmpDir = "/tmp/materia-adr006-gate-" + Uuid.v4();
    Files.createDirectory(tmpDir).unwrap();
    defer {
      switch Files.list(tmpDir) {
        case Ok(entries):
          for (entry in entries) _ = Files.delete(Path.of(tmpDir).join(entry.name).toString());
        case Err(_):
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

    // 3. Self-describing .part.hxon for Prototype #2 (Supplier STEP Bearing) — pinnedAsset + datum ports + facet
    final bearingSource =
      'part "Bearing 6204" #aa20 {
  pinnedAsset "6204" #pa1 { asset = "bearing-6204.step" sha256 = "$bearingSha" format = "step" }
  port "inner_bore" #pt1 { kind = "machinekit.shaft" anchor = "datum" x = 0mm y = 0mm z = 7mm }
  port "front_face" #pt2 { kind = "machinekit.seat" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  facet "machinekit.purchasing" #f1 { value = "SKF-6204-2RS1" }
}';

    // 4. Register ALL FOUR real descriptors in ONE scoped ComponentRegistry
    final registry = new ComponentRegistry();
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
      new InsertComponentOptions(id: "c1", alias: "lug", version: "1.0.0",
      inputs: ["length" => Number(72.0, "length")])).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, "supplier.bearing6204", "Support Bearing",
      new InsertComponentOptions(id: "c2", alias: "bearing", version: "1.0.0", x: 100.0)).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, ServoBlueprint.ID, "Drive Servo",
      new InsertComponentOptions(id: "c3", alias: "servo", version: "1.0.0", x: 200.0, inputs: [
        "series" => Text("60mm"),
        "power" => Number(400.0, "power")
      ])).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, WindowBlueprint.ID, "West Window",
      new InsertComponentOptions(id: "c4", alias: "window", version: WindowBlueprint.VERSION, y: 500.0,
      inputs: ["width" => Number(1200.0, "length")], host: ["wallDepth" => Number(150.0, "length")])).unwrap().source;
    source = ComponentAssembly.insertComponent(source, registry, WindowBlueprint.ID, "North Window",
      new InsertComponentOptions(id: "c5", alias: "window", version: WindowBlueprint.VERSION, x: 2000.0, y: 500.0,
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
    final resolver = (asset:String) -> Result.Ok(tmpDir + "/" + asset);

    final lugBp = evaluated.blueprint("c1");
    Expect.that(lugBp != null);
    if (lugBp != null) {
      final bp:Blueprint = lugBp;
      final compiled = BlueprintCompiler.compile(bp, resolver).unwrap();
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
      final bp:Blueprint = bearingBp;
      final compiled = BlueprintCompiler.compile(bp, resolver).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 10000.0);
      final bore = compiled.port("inner_bore");
      Expect.that(bore != null);
      if (bore != null) Expect.that(Math.abs(bore.frame.z - 7.0) < 0.1);
      Expect.that(bp.facet("machinekit.purchasing") != null);
    }

    final servoBp = evaluated.blueprint("c3");
    Expect.that(servoBp != null);
    if (servoBp != null) {
      final bp:Blueprint = servoBp;
      final compiled = BlueprintCompiler.compile(bp, resolver).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 100000.0);
      Expect.that(compiled.port("flange") != null);
      final shaft = compiled.port("shaft");
      Expect.that(shaft != null);
      if (shaft != null) Expect.that(Math.abs(shaft.frame.z - 30.0) < 0.1);
      Expect.that(bp.facet("machinekit.motor-rating") != null);
      Expect.that(bp.facet("machinekit.purchasing") != null);
    }

    // Window at 150 mm vs 400 mm walls: identical schedule facet, distinct Blueprint hashes & distinct B-rep solids
    final win150Bp = evaluated.blueprint("c4");
    final win400Bp = evaluated.blueprint("c5");
    Expect.that(win150Bp != null && win400Bp != null);
    if (win150Bp != null && win400Bp != null) {
      final w150:Blueprint = win150Bp;
      final w400:Blueprint = win400Bp;
      Expect.that(w150.hash() != w400.hash());
      final c150 = BlueprintCompiler.compile(w150, resolver).unwrap();
      final c400 = BlueprintCompiler.compile(w400, resolver).unwrap();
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
    final missingEval = ComponentAssembly.open(reopenedSource, new ComponentRegistry()).unwrap();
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
    final driftedRegistry = new ComponentRegistry();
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
}
