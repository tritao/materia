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

private typedef MachineSpec = {
  final name:String;
  final dir:String;
  final assemblyFile:String;
  final partId:String;
  final partFile:String;
  final expectedOccurrences:Int;
  final expectedMates:Int;
  final expectedFixedMates:Int;
  final expectedKinematicJoints:Int;
}

/**
 * OCCT physical integrity gate for the 3 heavy industrial machines:
 *   - Loads each machine + `.part.hxon` from disk via `ProjectFiles` & `PartComponent`
 *   - Verifies `ComponentLockfile.verify` == Pinned on `materia.lock.hxon`
 *   - Compiles every occurrence via `BlueprintCompiler.compileWithRegistry`
 *   - Runs `BlueprintIntegrityBridge.check(...)` with `floorZ = 0.0` asserting `isOk() == true`
 *     (ZERO overlaps, ALL fixed mates touching and grounded!)
 *   - Verifies `CadKit.resourceCountsGetChecked()` handle delta == 0 (ZERO OCCT handle leaks!)
 */
class IndustrialMachinesIntegrityTests {
  static final MACHINES:Array<MachineSpec> = [
    {
      name: "bench-mill",
      dir: "machines/bench-mill",
      assemblyFile: "bench-mill.assembly.hxon",
      partId: "machines.bench-mill.mineral-cast-base",
      partFile: "parts/mineral-cast-base.part.hxon",
      expectedOccurrences: 6,
      expectedMates: 4,
      expectedFixedMates: 2,
      expectedKinematicJoints: 2
    },
    {
      name: "press-brake",
      dir: "machines/press-brake",
      assemblyFile: "press-brake.assembly.hxon",
      partId: "machines.press-brake.backgauge-finger",
      partFile: "parts/backgauge-finger.part.hxon",
      expectedOccurrences: 5,
      expectedMates: 3,
      expectedFixedMates: 1,
      expectedKinematicJoints: 2
    },
    {
      name: "cabinet-assembly",
      dir: "machines/cabinet-assembly",
      assemblyFile: "cabinet-assembly.assembly.hxon",
      partId: "machines.cabinet-assembly.din-backpanel",
      partFile: "parts/din-backpanel.part.hxon",
      expectedOccurrences: 6,
      expectedMates: 4,
      expectedFixedMates: 4,
      expectedKinematicJoints: 0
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
    println("Heavy industrial machines OCCT integrity gate PASSED (3/3 machines, 0 overlaps, 0 floating mates, 0 OCCT handle leaks)");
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

  static function verifyMachine(root:Path, machine:MachineSpec):Void {
    final machineDir = root.join(machine.dir);
    final projectPath = machineDir.join("materia.project.hxon");
    final projectFiles = ProjectFiles.open(projectPath).unwrap();
    Expect.equal(projectFiles.documents.length, 2);

    final partSource = Files.readText(machineDir.join(machine.partFile)).unwrap();
    final assemblySource = Files.readText(machineDir.join(machine.assemblyFile)).unwrap();
    final lockPath = machineDir.join("materia.lock.hxon");

    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();
    final partDescriptor = PartComponent.describe(machine.partId, partSource, "1.0.0").unwrap();
    registry.register(partDescriptor).unwrap();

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
