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

private typedef WorkcellSpec = {
  final name:String;
  final dir:String;
  final assemblyFile:String;
  final expectedDocuments:Int;
  final expectedOccurrences:Int;
  final expectedFixedMates:Int;
  final expectedTotalMates:Int;
  final expectedKinematicJoints:Int;
  final subAssemblyOccurrence:Null<String>;
}

/**
 * OCCT physical integrity & kinematic swept-clearance gate for the final 4 robotic workcells:
 *   1. machines/robot-welder      (multi-level local .assembly.hxon sub-assembly + MIG torch + weld table + enclosure)
 *   2. machines/robot-screwdriver (slotted bench + Reach850 cobot + M4 vacuum screwdriver + vibratory bowl feeder)
 *   3. machines/picking-station   (3-shelf rack + bench + vacuum cobot + kinematic prismatic tote shuttle 0..250mm)
 *   4. machines/machine-tending   (cross-machine robot-arm sub-assembly + BT30 CNC mill + kinematic prismatic drawer 0..200mm)
 *
 * Verifies:
 *   - Real `PartComponent.describe` + `ComponentAssembly.asDescriptor` loading from disk
 *   - `ComponentLockfile.verify` == Pinned on all 4 `materia.lock.hxon` files
 *   - Recursive `BlueprintCompiler.compileWithRegistry` (including `SubAssembly` blueprints)
 *   - `BlueprintIntegrityBridge.check(..., {floorZ: 0.0})` == OK (0 overlaps, all fixed mates touching & grounded)
 *   - `BlueprintIntegrityBridge.checkSweep(..., 5, {floorZ: 0.0})` == OK on both kinematic workcells
 *   - `CadKit.resourceCountsGetChecked()` handle delta == 0 (ZERO OCCT handle leaks!)
 */
class WorkcellMachinesIntegrityTests {
  static final WORKCELLS:Array<WorkcellSpec> = [
    {
      name: "robot-welder",
      dir: "machines/robot-welder",
      assemblyFile: "robot-welder.assembly.hxon",
      expectedDocuments: 4,
      expectedOccurrences: 3,
      expectedFixedMates: 0,
      expectedTotalMates: 0,
      expectedKinematicJoints: 0,
      subAssemblyOccurrence: "robot_unit"
    },
    {
      name: "robot-screwdriver",
      dir: "machines/robot-screwdriver",
      assemblyFile: "robot-screwdriver.assembly.hxon",
      expectedDocuments: 2,
      expectedOccurrences: 4,
      expectedFixedMates: 3,
      expectedTotalMates: 3,
      expectedKinematicJoints: 0,
      subAssemblyOccurrence: null
    },
    {
      name: "picking-station",
      dir: "machines/picking-station",
      assemblyFile: "picking-station.assembly.hxon",
      expectedDocuments: 2,
      expectedOccurrences: 6,
      expectedFixedMates: 3,
      expectedTotalMates: 4,
      expectedKinematicJoints: 1,
      subAssemblyOccurrence: null
    },
    {
      name: "machine-tending",
      dir: "machines/machine-tending",
      assemblyFile: "machine-tending.assembly.hxon",
      expectedDocuments: 3,
      expectedOccurrences: 6,
      expectedFixedMates: 1,
      expectedTotalMates: 2,
      expectedKinematicJoints: 1,
      subAssemblyOccurrence: "robot_arm_unit"
    }
  ];

  static function main():Void {
    final root = findRepoRoot();
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final registry = buildRegistry(root);

    // Also verify the local welding-robot-unit sub-assembly itself passes full OCCT integrity checks!
    verifyWeldingSubAssembly(root, registry);

    for (workcell in WORKCELLS) {
      verifyWorkcell(root, registry, workcell);
    }

    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
    println("Robotic workcell machines OCCT integrity & sweep gate PASSED (4/4 workcells, 2/2 sub-assemblies, 2/2 kinematic sweeps, 0 overlaps, 0 OCCT handle leaks)");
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

  static function buildRegistry(root:Path):ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();

    final parts:Array<{id:String, relPath:String}> = [
      {id: "machines.robot-arm.robot-pedestal", relPath: "machines/robot-arm/parts/robot-pedestal.part.hxon"},
      {id: "machines.robot-welder.welder-pedestal", relPath: "machines/robot-welder/parts/welder-pedestal.part.hxon"},
      {id: "machines.robot-welder.mig-torch-eoat", relPath: "machines/robot-welder/parts/mig-torch-eoat.part.hxon"},
      {
        id: "machines.robot-screwdriver.screw-feeder-bowl",
        relPath: "machines/robot-screwdriver/parts/screw-feeder-bowl.part.hxon"
      },
      {id: "machines.picking-station.picking-tote", relPath: "machines/picking-station/parts/picking-tote.part.hxon"},
      {
        id: "machines.machine-tending.cnc-column-base",
        relPath: "machines/machine-tending/parts/cnc-column-base.part.hxon"
      },
      {
        id: "machines.machine-tending.tending-drawer-tray",
        relPath: "machines/machine-tending/parts/tending-drawer-tray.part.hxon"
      }
    ];
    for (p in parts) {
      final src = Files.readText(root.join(p.relPath)).unwrap();
      final desc = PartComponent.describe(p.id, src, "1.0.0").unwrap();
      registry.register(desc).unwrap();
    }

    final welderUnitSource = Files.readText(root.join("machines/robot-welder/parts/welding-robot-unit.assembly.hxon"))
      .unwrap();
    ComponentAssembly.registerSubAssembly(registry, "machines.robot-welder.welding-robot-unit", "1.0.0",
      welderUnitSource).unwrap();

    final robotArmSource = Files.readText(root.join("machines/robot-arm/robot-arm.assembly.hxon")).unwrap();
    ComponentAssembly.registerSubAssembly(registry, "machines.robot-arm", "1.0.0", robotArmSource).unwrap();

    return registry;
  }

  static function verifyWeldingSubAssembly(root:Path, registry:ComponentRegistry):Void {
    final src = Files.readText(root.join("machines/robot-welder/parts/welding-robot-unit.assembly.hxon")).unwrap();
    final evaluated = ComponentAssembly.open(src, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    final report = BlueprintIntegrityBridge.check(evaluated, registry, {floorZ: 0.0});
    if (!report.isOk()) {
      final msgs = [for (e in report.errors()) '${e.code} (${e.subject}): ${e.message}'];
      throw new Exception('welding-robot-unit sub-assembly failed:\n  ' + msgs.join("\n  "));
    }
    Expect.equal(report.occurrencesChecked, 3);
    Expect.equal(report.overlaps.length, 0);
    Expect.equal(report.mateContacts.length, 2);
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
      Expect.that(contact.distance <= 0.05);
    }
    println('  [OK] welding-robot-unit (sub-assembly): 3 occurrences, 2 touching fixed mates, 0 overlaps');
  }

  static function verifyWorkcell(root:Path, registry:ComponentRegistry, workcell:WorkcellSpec):Void {
    final dir = root.join(workcell.dir);
    final projectFiles = ProjectFiles.open(dir.join("materia.project.hxon")).unwrap();
    Expect.equal(projectFiles.documents.length, workcell.expectedDocuments);

    final assemblySource = Files.readText(dir.join(workcell.assemblyFile)).unwrap();
    final lockSource = Files.readText(dir.join("materia.lock.hxon")).unwrap();

    final evaluated = ComponentAssembly.open(assemblySource, registry).unwrap();
    if (evaluated.hasErrors()) {
      final msgs = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw new Exception('${workcell.name}: assembly errors: ' + msgs.join("; "));
    }
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, workcell.expectedOccurrences);
    Expect.equal(evaluated.mates.length, workcell.expectedTotalMates);

    // Verify lockfile matches real PartComponent + ComponentAssembly.asDescriptor hashes cleanly.
    final verification = ComponentLockfile.verify(evaluated, lockSource).unwrap();
    if (!verification.clean) {
      final msgs = [for (f in verification.findings) f.message];
      throw new Exception('${workcell.name}: lockfile drift: ' + msgs.join("; "));
    }

    // Compile every occurrence (including nested SubAssembly blueprints) via compileWithRegistry.
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      Expect.that(bp != null);
      if (bp != null) {
        final compiled = BlueprintCompiler.compileWithRegistry(bp, registry).unwrap();
        defer compiled.close();
        Expect.that(compiled.part.volume() > 0.0);
        if (workcell.subAssemblyOccurrence != null && occ.id == workcell.subAssemblyOccurrence) {
          Expect.that(compiled.children.exists("pedestal"));
          Expect.that(compiled.children.exists("arm"));
        }
      }
    }

    // Run BlueprintIntegrityBridge.check with floorZ = 0.0: 0 overlaps, all fixed mates touching & grounded!
    final report = BlueprintIntegrityBridge.check(evaluated, registry, {floorZ: 0.0});
    if (!report.isOk()) {
      final msgs = [for (e in report.errors()) '${e.code} (${e.subject}): ${e.message}'];
      throw new Exception('${workcell.name}: BlueprintIntegrityBridge.check failed:\n  ' + msgs.join("\n  "));
    }
    Expect.equal(report.occurrencesChecked, workcell.expectedOccurrences);
    Expect.equal(report.overlaps.length, 0);
    Expect.equal(report.mateContacts.length, workcell.expectedFixedMates);
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
      Expect.that(contact.distance <= 0.05);
    }

    // Run BlueprintIntegrityBridge.checkSweep on kinematic workcells!
    if (workcell.expectedKinematicJoints > 0) {
      final sweep = BlueprintIntegrityBridge.checkSweep(evaluated, registry, 5, {floorZ: 0.0}).unwrap();
      if (!sweep.isOk()) {
        final msgs = [for (e in sweep.errors()) '${e.code} (${e.subject}): ${e.message}'];
        throw new Exception('${workcell.name}: BlueprintIntegrityBridge.checkSweep failed:\n  ' + msgs.join("\n  "));
      }
      Expect.equal(sweep.jointsSwept, workcell.expectedKinematicJoints);
      Expect.equal(sweep.samplesChecked, workcell.expectedKinematicJoints * 5);
      Expect.equal(sweep.collisionSamples.length, 0);
      println('  [OK] ${workcell.name}: ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps, sweep ${sweep.samplesChecked}/${sweep.samplesChecked} clear');
    } else {
      println('  [OK] ${workcell.name}: ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps');
    }
  }
}
