import CadKit;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.PartComponent;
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
  final expectedFixedMates:Int;
  final expectedKinematicJoints:Int;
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
      expectedFixedMates: 1,
      expectedKinematicJoints: 2,
      expectedConnections: 2
    },
    {
      name: "gantry-picker",
      assemblyFile: "gantry-picker.assembly.hxon",
      parts: [{id: "parts/vacuum-ejector", relPath: "parts/vacuum-ejector.part.hxon"}],
      expectedOccurrences: 6,
      expectedMates: 5,
      expectedFixedMates: 2,
      expectedKinematicJoints: 3,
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
      expectedFixedMates: 0,
      expectedKinematicJoints: 1,
      expectedConnections: 2
    },
    {
      name: "corexy",
      assemblyFile: "corexy.assembly.hxon",
      parts: [],
      expectedOccurrences: 3,
      expectedMates: 2,
      expectedFixedMates: 1,
      expectedKinematicJoints: 1,
      expectedConnections: 2
    },
    {
      name: "cnc-router",
      assemblyFile: "cnc-router.assembly.hxon",
      parts: [{id: "parts/nema-mount-plate", relPath: "parts/nema-mount-plate.part.hxon"}],
      expectedOccurrences: 7,
      expectedMates: 7,
      expectedFixedMates: 5,
      expectedKinematicJoints: 2,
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

  static function buildRegistryFor(machineDir:String, spec:MachineIntegritySpec):ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();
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
    Expect.equal(report.mateContacts.length, spec.expectedFixedMates);
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
    }

    if (spec.expectedKinematicJoints > 0) {
      final sweep = BlueprintIntegrityBridge.checkSweep(evaluated, registry, 5).unwrap();
      if (!sweep.isOk()) {
        final errors = [for (e in sweep.errors()) '${e.code}: ${e.message}'].join("\n  ");
        throw new Exception('${spec.name}: BlueprintIntegrityBridge.checkSweep failed:\n  $errors');
      }
      Expect.equal(sweep.jointsSwept, spec.expectedKinematicJoints);
      Expect.equal(sweep.samplesChecked, spec.expectedKinematicJoints * 5);
      Expect.equal(sweep.collisionSamples.length, 0);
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
