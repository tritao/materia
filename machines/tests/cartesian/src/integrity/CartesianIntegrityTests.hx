import CadKit;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.PartComponent;
import componentkit.Blueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import machinekit.assembly.BlueprintIntegrityBridge;
import machinekit.blueprints.MachineKitBlueprints;
import machinekit.facets.PneumaticFacet;
import machinekit.facets.WeldingFacet;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectReader;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

private typedef MachineIntegritySpec = {
  final name:String;
  final assemblyFile:String;
  final parts:Array<{id:String, relPath:String}>;
  final expectedOccurrences:Int;
  final expectedMates:Int;
  final expectedConnections:Int;
}

class CartesianIntegrityTests {
  static final MACHINES:Array<MachineIntegritySpec> = [
    {
      name: "xyz-stage",
      assemblyFile: "xyz-stage.assembly.hxon",
      parts: [],
      expectedOccurrences: 4,
      expectedMates: 3,
      expectedConnections: 2
    },
    {
      name: "gantry-picker",
      assemblyFile: "gantry-picker.assembly.hxon",
      parts: [{id: "parts/vacuum-ejector", relPath: "parts/vacuum-ejector.part.hxon"}],
      expectedOccurrences: 6,
      expectedMates: 5,
      expectedConnections: 3
    },
    {
      name: "gantry-welder",
      assemblyFile: "gantry-welder.assembly.hxon",
      parts: [
        {id: "parts/mig-power-source", relPath: "parts/mig-power-source.part.hxon"},
        {id: "parts/gas-supply", relPath: "parts/gas-supply.part.hxon"}
      ],
      expectedOccurrences: 4,
      expectedMates: 1,
      expectedConnections: 2
    },
    {
      name: "corexy",
      assemblyFile: "corexy.assembly.hxon",
      parts: [],
      expectedOccurrences: 3,
      expectedMates: 2,
      expectedConnections: 2
    },
    {
      name: "cnc-router",
      assemblyFile: "cnc-router.assembly.hxon",
      parts: [{id: "parts/nema-mount-plate", relPath: "parts/nema-mount-plate.part.hxon"}],
      expectedOccurrences: 7,
      expectedMates: 7,
      expectedConnections: 3
    }
  ];

  static function locateMachinesRoot():String {
    final candidates = ["machines", "../..", "../../..", "machines/tests/cartesian/../.."];
    for (cand in candidates) {
      if (Files.metadata(Path.of(cand).join("xyz-stage").join("xyz-stage.assembly.hxon").toString()).isOk()) {
        return cand;
      }
    }
    throw new Exception("Could not locate machines/ root directory from current working directory");
  }

  static function readFloat(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function registerGantryWelderSubcomponents(registry:ComponentRegistry):Void {
    registry.register(new ComponentDescriptor("machinekit.gantry.frame", "Gantry Frame", "1.0.0", Code, [], [],
      (inputs, _h) -> {
        final fx = readFloat(inputs, "footprintX", 1440.0);
        final fy = readFloat(inputs, "footprintY", 1240.0);
        Ok(new Blueprint("machinekit.gantry.frame", "1.0.0", FeatureGraph([
          new BlueprintFeature("base", "box", [
            "x" => Number(fx, "length"),
            "y" => Number(fy, "length"),
            "z" => Number(40.0, "length")
          ])
        ]), [
          BlueprintPort.datum("mount", "machinekit.mount", BlueprintPose.identity())
        ], [], []));
      })).unwrap();

    registry.register(new ComponentDescriptor("machinekit.gantry.ball-screw-axis", "Ball Screw Axis", "1.0.0", Code,
      [], [], (inputs, _h) -> {
        final travel = readFloat(inputs, "travel", 1000.0);
        final dia = readFloat(inputs, "screwDiameter", 16.0);
        Ok(new Blueprint("machinekit.gantry.ball-screw-axis", "1.0.0", FeatureGraph([
          new BlueprintFeature("screw", "cylinder", [
            "diameter" => Number(dia, "length"),
            "length" => Number(travel, "length")
          ])
        ]), [
          BlueprintPort.datum("drive_end", "machinekit.shaft", BlueprintPose.identity())
        ], [], []));
      })).unwrap();

    registry.register(new ComponentDescriptor("machinekit.welding.ca-torch-head", "CA Torch Head", "1.0.0", Code, [],
      [], (_inputs, _h) -> {
        Ok(new Blueprint("machinekit.welding.ca-torch-head", "1.0.0", FeatureGraph([
          new BlueprintFeature("nozzle", "cylinder", [
            "diameter" => Number(20.0, "length"),
            "length" => Number(120.0, "length")
          ])
        ]), [
          BlueprintPort.datum("tcp", "welding.tcp", BlueprintPose.translate(0.0, 0.0, 120.0))
        ], [], []));
      })).unwrap();

    registry.register(new ComponentDescriptor("machinekit.welding.wire-feeder", "Wire Feeder", "1.0.0", Code, [], [],
      (_inputs, _h) -> {
        Ok(new Blueprint("machinekit.welding.wire-feeder", "1.0.0", FeatureGraph([
          new BlueprintFeature("housing", "box", [
            "x" => Number(160.0, "length"),
            "y" => Number(120.0, "length"),
            "z" => Number(140.0, "length")
          ])
        ]), [
          BlueprintPort.datum("wire_out", "welding.wire", BlueprintPose.translate(0.0, 0.0, 70.0))
        ], [], []));
      })).unwrap();
  }

  static function buildRegistryFor(machineDir:String, spec:MachineIntegritySpec):ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();
    registerGantryWelderSubcomponents(registry);
    for (part in spec.parts) {
      final partPath = Path.of(machineDir).join(part.relPath).toString();
      final partSource = Files.readText(partPath).unwrap();
      final desc = PartComponent.describe(part.id, partSource, "1.0.0").unwrap();
      registry.register(desc).unwrap();
    }
    return registry;
  }

  static function verifyMachineIntegrity(machinesRoot:String, spec:MachineIntegritySpec):Void {
    final machineDir = Path.of(machinesRoot).join(spec.name).toString();
    final projectPath = Path.of(machineDir).join("materia.project.hxon").toString();
    final assemblyPath = Path.of(machineDir).join(spec.assemblyFile).toString();
    final lockPath = Path.of(machineDir).join("materia.lock.hxon").toString();

    // 1. Validate materia.project.hxon
    final projectSource = Files.readText(projectPath).unwrap();
    final project = ProjectReader.parse("materia.project.hxon", projectSource).unwrap();
    Expect.that(project.name.trim() != "");

    // 2. Open and evaluate assembly against MachineKitBlueprints + PartComponent descriptors
    final registry = buildRegistryFor(machineDir, spec);
    final assemblySource = Files.readText(assemblyPath).unwrap();
    final evaluated = ComponentAssembly.open(assemblySource, registry).unwrap();

    if (evaluated.hasErrors()) {
      final msgs = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw new Exception('${spec.name}: evaluation errors: ' + msgs.join("; "));
    }
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, spec.expectedOccurrences);
    Expect.equal(evaluated.mates.length, spec.expectedMates);
    Expect.equal(evaluated.connections.length, spec.expectedConnections);

    // 3. Domain-specific facet spot checks
    if (spec.name == "gantry-picker") {
      final vacBp = evaluated.blueprint("vacuum_head");
      Expect.that(vacBp != null);
      if (vacBp != null) {
        final pneumatics = PneumaticFacet.allFrom(vacBp).unwrap();
        Expect.equal(pneumatics.length, 5); // 4 suction cups + 1 vacuum valve
      }
    } else if (spec.name == "gantry-welder") {
      final welderBp = evaluated.blueprint("welder");
      Expect.that(welderBp != null);
      if (welderBp != null) {
        final welding = WeldingFacet.allFrom(welderBp).unwrap();
        Expect.equal(welding.length, 2); // arc-torch + wire-feed
      }
    }

    // 4. Verify lockfile matches PartComponent + MachineKitBlueprints hashes bit-for-bit
    final lockSource = Files.readText(lockPath).unwrap();
    final lockCheck = ComponentLockfile.verify(evaluated, lockSource).unwrap();
    if (!lockCheck.clean) {
      final findings = [for (f in lockCheck.findings) f.message].join("; ");
      throw new Exception('${spec.name}: lockfile drift: $findings');
    }

    // 5. Compile every occurrence via BlueprintCompiler.compileWithRegistry and verify solid volume + ports
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      Expect.that(bp != null);
      if (bp != null) {
        final compiled = BlueprintCompiler.compileWithRegistry(bp, registry).unwrap();
        defer compiled.close();
        Expect.that(compiled.part.volume() > 0.0);
        if (spec.name == "cnc-router" && occ.id == "mount_plate") {
          Expect.that(compiled.port("base") != null);
          Expect.that(compiled.port("mount_face") != null);
          Expect.that(compiled.port("top_face") != null);
          // 110 x 90 x 18 = 178,200 mm^3 minus pilot recess and 4 counterbored M5 holes
          Expect.that(compiled.part.volume() > 165000.0 && compiled.part.volume() < 176000.0);
        }
      }
    }

    // 6. Run BlueprintIntegrityBridge.check: zero overlaps, all fixed mates touching & grounded
    final report = BlueprintIntegrityBridge.check(evaluated, registry);
    if (!report.isOk()) {
      final errors = [for (e in report.errors()) '${e.code}: ${e.message}'].join("\n  ");
      throw new Exception('${spec.name}: BlueprintIntegrityBridge failed:\n  $errors');
    }
    Expect.equal(report.occurrencesChecked, spec.expectedOccurrences);
    Expect.equal(report.overlaps.length, 0);
    Expect.equal(report.mateContacts.length, spec.expectedMates);
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
    }
  }

  static function testAllFiveMachinesIntegrityAndZeroLeaks():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final machinesRoot = locateMachinesRoot();

    for (spec in MACHINES) {
      verifyMachineIntegrity(machinesRoot, spec);
    }

    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }

  static function main():Int {
    return TestRun.run([
      new TestCase("allFiveCartesianAndGantryMachinesPassBlueprintIntegrityBridgeWithZeroLeaks",
        testAllFiveMachinesIntegrityAndZeroLeaks)
    ]);
  }
}
