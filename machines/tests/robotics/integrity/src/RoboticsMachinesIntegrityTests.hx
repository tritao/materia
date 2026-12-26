import CadKit;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.PartComponent;
import componentkit.ComponentRegistry;
import machinekit.assembly.BlueprintIntegrityBridge;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectFiles;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;

private typedef RoboticsMachineSpec = {
  final name:String;
  final dir:String;
  final assemblyFile:String;
  final partId:Null<String>;
  final partFile:Null<String>;
  final expectedDocuments:Int;
  final expectedOccurrences:Int;
  final expectedMates:Int;
  final expectedFixedMates:Int;
  final expectedKinematicJoints:Int;
}

/**
 * OCCT physical integrity gate for the 4 robotic arm machines:
 *   - Loads each machine (+ `.part.hxon` plates when present) from disk via `ProjectFiles` & `PartComponent`
 *   - Verifies `ComponentLockfile.verify` == Pinned on `materia.lock.hxon`
 *   - Compiles every occurrence via `BlueprintCompiler.compileWithRegistry`
 *   - Runs `BlueprintIntegrityBridge.check(...)` with `floorZ = 0.0` asserting `isOk() == true`
 *     (ZERO overlaps, ALL fixed mates touching and grounded!)
 *   - Verifies `CadKit.resourceCountsGetChecked()` handle delta == 0 (ZERO OCCT handle leaks!)
 */
class RoboticsMachinesIntegrityTests {
  static final MACHINES:Array<RoboticsMachineSpec> = [
    {
      name: "robot-arm",
      dir: "machines/robot-arm",
      assemblyFile: "robot-arm.assembly.hxon",
      partId: "machines.robot-arm.robot-pedestal",
      partFile: "parts/robot-pedestal.part.hxon",
      expectedDocuments: 2,
      expectedOccurrences: 3,
      expectedMates: 2,
      expectedFixedMates: 0,
      expectedKinematicJoints: 2
    },
    {
      name: "cobot-arm",
      dir: "machines/cobot-arm",
      assemblyFile: "cobot-arm.assembly.hxon",
      partId: null,
      partFile: null,
      expectedDocuments: 1,
      expectedOccurrences: 3,
      expectedMates: 2,
      expectedFixedMates: 0,
      expectedKinematicJoints: 2
    },
    {
      name: "overhead-arm",
      dir: "machines/overhead-arm",
      assemblyFile: "overhead-arm.assembly.hxon",
      partId: "machines.overhead-arm.overhead-mount-plate",
      partFile: "parts/overhead-mount-plate.part.hxon",
      expectedDocuments: 2,
      expectedOccurrences: 4,
      expectedMates: 3,
      expectedFixedMates: 1,
      expectedKinematicJoints: 2
    },
    {
      name: "track-arm",
      dir: "machines/track-arm",
      assemblyFile: "track-arm.assembly.hxon",
      partId: "machines.track-arm.track-riser-plate",
      partFile: "parts/track-riser-plate.part.hxon",
      expectedDocuments: 2,
      expectedOccurrences: 5,
      expectedMates: 4,
      expectedFixedMates: 1,
      expectedKinematicJoints: 3
    }
  ];

  static function main():Void {
    final root = findRepoRoot();
    final beforeCounts = CadKit.resourceCountsGetChecked();

    for (machine in MACHINES) {
      verifyMachine(root, machine);
    }

    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
    println("Robotic arm machines OCCT integrity gate PASSED (4/4 machines, 0 overlaps, 0 floating mates, 0 OCCT handle leaks)");
  }

  static function findRepoRoot():Path {
    var current = Files.workingDirectory();
    for (_ in 0...8) {
      if (Files.metadata(current.join("materia.workspace.toml")).isOk()) return current;
      final parent = current.parent();
      if (parent == null) break;
      current = parent;
    }
    throw new Exception("Could not locate Materia repository root containing materia.workspace.toml");
  }

  static function verifyMachine(root:Path, machine:RoboticsMachineSpec):Void {
    final machineDir = root.join(machine.dir);
    final projectPath = machineDir.join("materia.project.hxon");
    final projectFiles = ProjectFiles.open(projectPath).unwrap();
    Expect.equal(projectFiles.documents.length, machine.expectedDocuments);

    final assemblySource = Files.readText(machineDir.join(machine.assemblyFile)).unwrap();
    final lockPath = machineDir.join("materia.lock.hxon");

    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();
    final partId = machine.partId;
    final partFile = machine.partFile;
    if (partId != null && partFile != null) {
      final partSource = Files.readText(machineDir.join(partFile)).unwrap();
      final partDescriptor = PartComponent.describe(partId, partSource, "1.0.0").unwrap();
      registry.register(partDescriptor).unwrap();
    }

    final evaluated = ComponentAssembly.open(assemblySource, registry).unwrap();
    if (evaluated.hasErrors()) {
      final msgs = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw new Exception('${machine.name}: assembly errors: ' + msgs.join("; "));
    }
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, machine.expectedOccurrences);
    Expect.equal(evaluated.mates.length, machine.expectedMates);

    // Verify lockfile matches PartComponent hashes cleanly.
    final lockSource = Files.readText(lockPath).unwrap();
    final verification = ComponentLockfile.verify(evaluated, lockSource).unwrap();
    if (!verification.clean) {
      final msgs = [for (f in verification.findings) f.message];
      throw new Exception('${machine.name}: lockfile drift: ' + msgs.join("; "));
    }

    // Compile every occurrence via BlueprintCompiler.compileWithRegistry and verify solid volume.
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      Expect.that(bp != null);
      if (bp != null) {
        final compiled = BlueprintCompiler.compileWithRegistry(bp, registry).unwrap();
        defer compiled.close();
        Expect.that(compiled.part.volume() > 0.0);
      }
    }

    // Run BlueprintIntegrityBridge with floorZ = 0.0: zero overlaps, all fixed mates touching & grounded!
    final report = BlueprintIntegrityBridge.check(evaluated, registry, {floorZ: 0.0});
    if (!report.isOk()) {
      final msgs = [for (e in report.errors()) '${e.code} (${e.subject}): ${e.message}'];
      throw new Exception('${machine.name}: BlueprintIntegrityBridge failed:\n  ' + msgs.join("\n  "));
    }
    Expect.equal(report.occurrencesChecked, machine.expectedOccurrences);
    Expect.equal(report.overlaps.length, 0);
    Expect.equal(report.mateContacts.length, machine.expectedFixedMates);
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
      Expect.that(contact.distance <= 0.05);
    }

    if (machine.expectedKinematicJoints > 0) {
      final sweep = BlueprintIntegrityBridge.checkSweep(evaluated, registry, 5, {floorZ: 0.0}).unwrap();
      if (!sweep.isOk()) {
        final msgs = [for (e in sweep.errors()) '${e.code} (${e.subject}): ${e.message}'];
        throw new Exception('${machine.name}: BlueprintIntegrityBridge.checkSweep failed:\n  ' + msgs.join("\n  "));
      }
      Expect.equal(sweep.jointsSwept, machine.expectedKinematicJoints);
      Expect.equal(sweep.samplesChecked, machine.expectedKinematicJoints * 5);
      Expect.equal(sweep.collisionSamples.length, 0);
      println('  [OK] ${machine.name}: ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps, sweep ${sweep.samplesChecked}/${sweep.samplesChecked} clear');
    } else {
      println('  [OK] ${machine.name}: ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps');
    }
  }
}
