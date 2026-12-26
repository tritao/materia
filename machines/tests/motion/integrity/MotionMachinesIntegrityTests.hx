import CadKit;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.PartComponent;
import componentkit.ComponentRegistry;
import machinekit.assembly.BlueprintIntegrityBridge;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentLockfile;
import std.fs.Files;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

function readRepoFile(relativePath:String):String {
  final candidates = [relativePath, "../../../" + relativePath];
  for (path in candidates) {
    if (Files.read(path) is Ok(bytes)) return bytes.toString();
  }
  throw new Exception('Unable to locate "$relativePath" from current working directory');
}

function buildIntegrityRegistry():ComponentRegistry {
  final reg = new ComponentRegistry();
  MachineKitBlueprints.registerAll(reg).unwrap();
  final bedSrc = readRepoFile("machines/printer/parts/print-bed.part.hxon");
  final deckSrc = readRepoFile("machines/mobile-base/parts/sensor-deck.part.hxon");
  final plateSrc = readRepoFile("machines/sheet-router/parts/spindle-carriage-plate.part.hxon");
  reg.register(PartComponent.describe("project.printer.print-bed", bedSrc, "1.0.0").unwrap()).unwrap();
  reg.register(PartComponent.describe("project.mobile-base.sensor-deck", deckSrc, "1.0.0").unwrap()).unwrap();
  reg.register(PartComponent.describe("project.sheet-router.spindle-carriage-plate", plateSrc, "1.0.0").unwrap())
    .unwrap();
  return reg;
}

function verifyMachineIntegrity(name:String, assemblyPath:String, lockPath:String, expectedOccurrences:Int,
    expectedMates:Int, expectedFixedMates:Int, expectedKinematicJoints:Int, registry:ComponentRegistry):Void {
  final asmSource = readRepoFile(assemblyPath);
  final lockSource = readRepoFile(lockPath);

  final evaluated = ComponentAssembly.open(asmSource, registry).unwrap();
  Expect.that(!evaluated.hasErrors());
  Expect.equal(evaluated.unresolved.length, 0);
  Expect.equal(evaluated.resolved.length, expectedOccurrences);
  Expect.equal(evaluated.mates.length, expectedMates);

  // Verify lockfile matches identically under real CadKit PartComponent as well as pure-data Wasm-GC loader.
  final lockCheck = ComponentLockfile.verify(evaluated, lockSource).unwrap();
  if (!lockCheck.clean) {
    final msgs = [for (f in lockCheck.findings) f.message].join("; ");
    throw new Exception('[$name] Lockfile verification failed: $msgs');
  }

  // Compile every occurrence explicitly via BlueprintCompiler.compileWithRegistry and verify solid volume > 0.
  for (occ in evaluated.resolved) {
    final bp = occ.blueprint;
    Expect.that(bp != null);
    if (bp != null) {
      final compiled = BlueprintCompiler.compileWithRegistry(bp, registry).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 0.0);
    }
  }

  // Run full OCCT BlueprintIntegrityBridge check with floorZ = 0.0 (zero overlaps, all fixed mates touching & grounded).
  final report = BlueprintIntegrityBridge.check(evaluated, registry, {floorZ: 0.0});
  if (!report.isOk()) {
    final errLines = [for (e in report.errors()) '${e.code} (${e.subject}): ${e.message}'].join("\n  ");
    throw new Exception('[$name] BlueprintIntegrityBridge failed:\n  $errLines');
  }
  Expect.equal(report.occurrencesChecked, expectedOccurrences);
  Expect.equal(report.overlaps.length, 0);
  Expect.equal(report.mateContacts.length, expectedFixedMates);
  for (contact in report.mateContacts) {
    Expect.that(contact.touching);
    Expect.that(contact.distance <= 0.05);
  }

  if (expectedKinematicJoints > 0) {
    final sweep = BlueprintIntegrityBridge.checkSweep(evaluated, registry, 5, {floorZ: 0.0}).unwrap();
    if (!sweep.isOk()) {
      final errLines = [for (e in sweep.errors()) '${e.code} (${e.subject}): ${e.message}'].join("\n  ");
      throw new Exception('[$name] BlueprintIntegrityBridge.checkSweep failed:\n  $errLines');
    }
    Expect.equal(sweep.jointsSwept, expectedKinematicJoints);
    Expect.equal(sweep.samplesChecked, expectedKinematicJoints * 5);
    Expect.equal(sweep.collisionSamples.length, 0);
  }
}

@:test function allFourMotionMachinesPassOcctIntegrityWithZeroHandleLeaks():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final registry = buildIntegrityRegistry();

  verifyMachineIntegrity("foam-cutter", "machines/foam-cutter/foam-cutter.assembly.hxon",
    "machines/foam-cutter/materia.lock.hxon", 6, 6, 6, 0, registry);
  verifyMachineIntegrity("printer", "machines/printer/printer.assembly.hxon",
    "machines/printer/materia.lock.hxon", 5, 4, 3, 1, registry);
  verifyMachineIntegrity("mobile-base", "machines/mobile-base/mobile-base.assembly.hxon",
    "machines/mobile-base/materia.lock.hxon", 3, 2, 1, 1, registry);
  verifyMachineIntegrity("sheet-router", "machines/sheet-router/sheet-router.assembly.hxon",
    "machines/sheet-router/materia.lock.hxon", 7, 7, 5, 2, registry);

  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

function main():Int {
  return TestRun.run([
    new TestCase("allFourMotionMachinesPassOcctIntegrityWithZeroHandleLeaks",
      allFourMotionMachinesPassOcctIntegrityWithZeroHandleLeaks)
  ]);
}
