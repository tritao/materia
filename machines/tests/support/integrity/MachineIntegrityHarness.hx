package machines.testing.integrity;

import materia.cad.authoring.CadPartFormatProvider;
import CadKit;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.PartComponent;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.MachineKitBlueprints;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ProjectFiles;
import materia.project.authoring.ProjectReader;
import std.fs.Files;
import std.fs.Path;
import std.test.Expect;

typedef RepoFileSpec = {
  final id:String;
  final relPath:String;
}

typedef SubAssemblyIntegritySpec = {
  final name:String;
  final relPath:String;
  final expectedOccurrences:Int;
  final expectedFixedMates:Int;
  @:optional final floorZ:Float;
  @:optional final maxContactDistance:Float;
}

typedef MachineIntegritySpec = {
  final name:String;
  @:optional final dir:String;
  @:optional final assemblyFile:String;
  @:optional final parts:Array<RepoFileSpec>;
  @:optional final expectedDocuments:Int;
  @:optional final checkProjectName:Bool;
  final expectedOccurrences:Int;
  final expectedMates:Int;
  final expectedFixedMates:Int;
  final expectedKinematicJoints:Int;
  @:optional final expectedConnections:Int;
  @:optional final skipFloorCheck:Bool;
  @:optional final floorZ:Float;
  @:optional final maxContactDistance:Float;
  @:optional final sweepSamples:Int;
  @:optional final subAssemblyOccurrence:String;
  @:optional final logSummary:Bool;
  @:optional final onEvaluated:(EvaluatedAssembly) -> Void;
  @:optional final onCompiledOccurrence:(String, CompiledBlueprint) -> Void;
}

/** Shared Layer-2 OCCT physical integrity & kinematic sweep harness for `machines/` (ZERO `machinekit` dep). */
class MachineIntegrityHarness {
  public static function findRepoRoot():Path {
    var current = Files.workingDirectory();
    for (_ in 0...8) {
      if (Files.metadata(current.join("materia.workspace.toml")).isOk()) return current;
      final parent = current.parent();
      if (parent == null) break;
      current = parent;
    }
    throw Exception("Could not locate Materia repository root containing materia.workspace.toml");
  }

  public static function buildRegistry(baseDir:Path, ?parts:Array<RepoFileSpec>,
      ?subAssemblies:Array<RepoFileSpec>):ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    MachineKitBlueprints.registerAll(registry).unwrap();
    if (parts != null) {
      for (part in parts) {
        final src = Files.readText(baseDir.join(part.relPath)).unwrap();
        registry.register(PartComponent.describe(part.id, src, "1.0.0").unwrap()).unwrap();
      }
    }
    if (subAssemblies != null) {
      for (sub in subAssemblies) {
        final src = Files.readText(baseDir.join(sub.relPath)).unwrap();
        ComponentAssembly.registerSubAssembly(registry, sub.id, "1.0.0", src).unwrap();
      }
    }
    return registry;
  }

  public static function verifySubAssembly(root:Path, registry:ComponentRegistry,
      spec:SubAssemblyIntegritySpec):Void {
    final evaluated = ComponentAssembly.open(Files.readText(root.join(spec.relPath)).unwrap(), registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    final report = BlueprintIntegrity.check(evaluated, registry, {floorZ: spec.floorZ ?? 0.0});
    if (!report.isOk()) {
      final msgs = [for (e in report.errors()) '${e.code} (${e.subject}): ${e.message}'];
      throw Exception('${spec.name} sub-assembly failed:\n  ' + msgs.join("\n  "));
    }
    Expect.equal(report.occurrencesChecked, spec.expectedOccurrences);
    Expect.equal(report.overlaps.length, 0);
    Expect.equal(report.mateContacts.length, spec.expectedFixedMates);
    final maxDist = spec.maxContactDistance ?? 0.05;
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
      Expect.that(contact.distance <= maxDist);
    }
    println('  [OK] ${spec.name} (sub-assembly): ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps');
  }

  public static function verify(root:Path, spec:MachineIntegritySpec, ?sharedRegistry:ComponentRegistry):Void {
    final machineDir = root.join(spec.dir ?? 'machines/${spec.name}');
    final projectPath = machineDir.join("materia.project.hxon");
    final expectedDocs = spec.expectedDocuments;
    if (expectedDocs != null) Expect.equal(ProjectFiles.open(projectPath).unwrap().documents.length, expectedDocs);
    if (spec.checkProjectName == true) {
      final project = ProjectReader.parse("materia.project.hxon", Files.readText(projectPath).unwrap()).unwrap();
      Expect.that(project.name.trim() != "");
    }

    final registry = sharedRegistry ?? buildRegistry(machineDir, spec.parts);
    final assemblySource = Files.readText(machineDir.join(spec.assemblyFile ?? '${spec.name}.assembly.hxon')).unwrap();
    final evaluated = ComponentAssembly.open(assemblySource, registry).unwrap();
    if (evaluated.hasErrors()) {
      final msgs = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw Exception('${spec.name}: assembly errors: ' + msgs.join("; "));
    }
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, spec.expectedOccurrences);
    Expect.equal(evaluated.mates.length, spec.expectedMates);
    final expectedConnections = spec.expectedConnections;
    if (expectedConnections != null) Expect.equal(evaluated.connections.length, expectedConnections);
    final onEvaluated = spec.onEvaluated;
    if (onEvaluated != null) onEvaluated(evaluated);

    final lockCheck = ComponentLockfile.verify(evaluated, Files.readText(machineDir.join("materia.lock.hxon")).unwrap())
      .unwrap();
    if (!lockCheck.clean) {
      final findings = [for (f in lockCheck.findings) f.message].join("; ");
      throw Exception('${spec.name}: lockfile drift: $findings');
    }

    final subOcc = spec.subAssemblyOccurrence;
    final onCompiled = spec.onCompiledOccurrence;
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      Expect.that(bp != null);
      if (bp != null) {
        final compiled = BlueprintCompiler.compileWithRegistry(bp, registry).unwrap();
        defer compiled.close();
        Expect.that(compiled.part.volume() > 0.0);
        if (subOcc != null && occ.id == subOcc) {
          Expect.that(compiled.children.exists("pedestal"));
          Expect.that(compiled.children.exists("arm"));
        }
        if (onCompiled != null) onCompiled(occ.id, compiled);
      }
    }

    final options:Null<BlueprintIntegrityOptions> = spec.skipFloorCheck == true ? null : {floorZ: spec.floorZ ?? 0.0};
    final report = options != null
      ? BlueprintIntegrity.check(evaluated, registry, options)
      : BlueprintIntegrity.check(evaluated, registry);
    if (!report.isOk()) {
      final msgs = [for (e in report.errors()) '${e.code} (${e.subject}): ${e.message}'];
      throw Exception('${spec.name}: BlueprintIntegrity failed:\n  ' + msgs.join("\n  "));
    }
    Expect.equal(report.occurrencesChecked, spec.expectedOccurrences);
    Expect.equal(report.overlaps.length, 0);
    Expect.equal(report.mateContacts.length, spec.expectedFixedMates);
    final maxDist = spec.skipFloorCheck == true ? spec.maxContactDistance : (spec.maxContactDistance ?? 0.05);
    for (contact in report.mateContacts) {
      Expect.that(contact.touching);
      if (maxDist != null) Expect.that(contact.distance <= maxDist);
    }

    if (spec.expectedKinematicJoints > 0) {
      final samples = spec.sweepSamples ?? 5;
      final sweep = (options != null
        ? BlueprintIntegrity.checkSweep(evaluated, registry, samples, options)
        : BlueprintIntegrity.checkSweep(evaluated, registry, samples)).unwrap();
      if (!sweep.isOk()) {
        final msgs = [for (e in sweep.errors()) '${e.code} (${e.subject}): ${e.message}'];
        throw Exception('${spec.name}: BlueprintIntegrity.checkSweep failed:\n  ' + msgs.join("\n  "));
      }
      Expect.equal(sweep.jointsSwept, spec.expectedKinematicJoints);
      Expect.equal(sweep.samplesChecked, spec.expectedKinematicJoints * samples);
      Expect.equal(sweep.collisionSamples.length, 0);
      if (spec.logSummary == true) {
        println('  [OK] ${spec.name}: ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps, sweep ${sweep.samplesChecked}/${sweep.samplesChecked} clear');
      }
    } else if (spec.logSummary == true) {
      println('  [OK] ${spec.name}: ${report.occurrencesChecked} occurrences, ${report.mateContacts.length} touching fixed mates, 0 overlaps');
    }
  }

  public static function verifySuite(specs:Array<MachineIntegritySpec>, ?sharedParts:Array<RepoFileSpec>,
      ?sharedSubAssemblies:Array<RepoFileSpec>, ?standaloneSubAssemblies:Array<SubAssemblyIntegritySpec>):Void {
    final root = findRepoRoot();
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final sharedRegistry = (sharedParts != null || sharedSubAssemblies != null)
      ? buildRegistry(root, sharedParts, sharedSubAssemblies)
      : null;
    if (standaloneSubAssemblies != null) {
      final reg = sharedRegistry ?? buildRegistry(root);
      for (sub in standaloneSubAssemblies) verifySubAssembly(root, reg, sub);
    }
    for (spec in specs) verify(root, spec, sharedRegistry);
    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }
}
