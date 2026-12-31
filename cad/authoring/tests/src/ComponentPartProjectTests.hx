import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.BlueprintLockfileController;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ComponentProjectDiscovery;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.test.Expect;

function lockLidDescriptor(version:String, assetSha256:String):ComponentDescriptor {
  return ComponentDescriptor({id: "enclosure", label: "Enclosure", version: version, sourceKind: HxonPart}, [], [],
    (_, _) -> Ok(Blueprint("enclosure", version, Blueprint.hxonBody("enclosure",
    'part "Enclosure" {
  body "lid" #lid { }
  body "base" #base { }
  import "Lid" #a1 { asset = "assets/lid.step" sha256 = "$assetSha256" format = "step" body = "lid" }
  block "Base" #b1 { x = 10mm y = 10mm z = 10mm body = "base" }
}',
    Map()), [], [], [], [PinnedAssetRef("assets/lid.step", assetSha256, "step")])));
}

function succeeded<T, E>(result:Result<T, E>):T return switch result {
  case Ok(found): found;
  case Err(reason): throw '$reason';
};

@:test function projectContextRegistersSubAssemblyDependingOnSiblingProject():Void {
  scoped var root = TempDir.create("project-context-sibling").unwrap();

  final projectsDir = Path.of(root.path).join("projects").toString();
  final siblingDir = Path.of(projectsDir).join("robot-arm").toString();
  final siblingPartsDir = Path.of(siblingDir).join("parts").toString();
  final consumerDir = Path.of(projectsDir).join("pick-cell").toString();
  final consumerSubDir = Path.of(consumerDir).join("sub").toString();
  Files.createDirectory(projectsDir).unwrap();
  Files.createDirectory(siblingDir).unwrap();
  Files.createDirectory(siblingPartsDir).unwrap();
  Files.createDirectory(consumerDir).unwrap();
  Files.createDirectory(consumerSubDir).unwrap();

  final partSource =
    'part "Arm Base" #ab01 {
  block "Body" #k1 { x = 100mm y = 100mm z = 20mm }
  port "mount" #pt1 {
    kind = "cadkit.frame"
    anchor = "datum"
    x = 0mm
    y = 0mm
    z = 0mm
  }
}';
  final siblingAsm =
    'assembly "Robot Arm" #arm {
  length_unit = "mm"
  use "base_part" { component = "parts/arm_base" version = "1.0.0" }
  component "Base" #b1 { of = "base_part" x = 0mm y = 0mm z = 0mm }
  port "mount" { target = "b1.mount" }
}';
  final localSubAsm =
    'assembly "Arm Station" #station {
  length_unit = "mm"
  use "arm" { component = "projects.robot-arm" version = "1.0.0" }
  component "Robot" #r1 { of = "arm" x = 0mm y = 0mm z = 0mm }
  port "mount" { target = "r1.mount" }
}';
  final consumerAsm =
    'assembly "Pick Cell" #cell {
  length_unit = "mm"
  use "station" { component = "project.pick-cell.station" version = "1.0.0" }
  component "Station" #st1 { of = "station" x = 0mm y = 0mm z = 0mm }
}';

  final consumerPath = Path.of(consumerDir).join("pick-cell.assembly.hxon").toString();
  Files.writeText(Path.of(siblingPartsDir).join("arm_base.part.hxon").toString(), partSource).unwrap();
  Files.writeText(Path.of(siblingDir).join("robot-arm.assembly.hxon").toString(), siblingAsm).unwrap();
  Files.writeText(Path.of(consumerSubDir).join("station.assembly.hxon").toString(), localSubAsm).unwrap();
  Files.writeText(consumerPath, consumerAsm).unwrap();

  final registry = ComponentRegistry(CadPartFormatProvider());
  ComponentProjectDiscovery.registerProjectContext(registry, consumerDir, consumerAsm, consumerPath).unwrap();
  Expect.that(registry.has("projects.robot-arm"), "sibling machine registered transitively from local sub-assembly");
  Expect.that(registry.has("project.pick-cell.station"), "local sub-assembly resolved after sibling registration");

  final evaluated = ComponentAssembly.open(consumerAsm, registry).unwrap();
  Expect.that(!evaluated.hasErrors() && evaluated.unresolved.length == 0 && evaluated.resolved.length == 1,
    "consumer assembly evaluates cleanly with 0 unresolved occurrences");
}

@:test function bodyReferencesSurviveLockingUpgradeAndRollback():Void {
  function registry(sha:String):ComponentRegistry {
    final reg = ComponentRegistry(CadPartFormatProvider());
    for (version in ["1.0.0", "2.0.0"]) Expect.that(reg.register(lockLidDescriptor(version, sha)).isOk());
    return reg;
  }
  final reference = "enclosure.part.hxon#lid";
  final sha = "deadbeef01234567";
  final source =
    'assembly "Case" {
  use "lid" { component = "$reference" version = "1.0.0" sha256 = "$sha" }
  component "Lid" #l1 { of = "lid" }
}';
  final reg = registry(sha);
  final evaluated = succeeded(ComponentAssembly.open(source, reg));
  final lock = succeeded(ComponentLockfile.capture(evaluated));
  final pinned = succeeded(ComponentLockfile.parse(lock));
  Expect.equal(pinned.packages[0].componentId, reference);
  Expect.equal(pinned.packages[0].assetSha256 ?? "", sha);
  Expect.equal(pinned.occurrences[0].componentId, evaluated.resolved[0].componentId);
  Expect.that(succeeded(ComponentLockfile.verify(evaluated, lock)).clean);

  final upgraded = succeeded(ComponentLockfile.upgrade(source, lock, reg, reference, "2.0.0"));
  Expect.that(upgraded.assemblySource.contains('component = "$reference" version = "2.0.0"'));
  Expect.equal(succeeded(ComponentLockfile.parse(upgraded.lockSource)).packages[0].componentId, reference);
  final latest = succeeded(BlueprintLockfileController.singleComponentUpgrade(source, lock, reg, reference));
  Expect.equal(latest.assemblySource, upgraded.assemblySource);
  final restored = succeeded(ComponentLockfile.rollback(upgraded.assemblySource, lock, reg, reference));
  Expect.equal(restored.assemblySource, source);
  Expect.equal(restored.lockSource, lock);

  // A changed file is one finding. Forgetting which body was locked would report drift of the blueprint as well.
  final loose = source.replace(' sha256 = "$sha"', "");
  final looseLock = succeeded(ComponentLockfile.capture(succeeded(ComponentAssembly.open(loose, reg))));
  final tampered = succeeded(ComponentAssembly.open(loose, registry("0123456789abcdef")));
  final findings = succeeded(ComponentLockfile.verify(tampered, looseLock)).findings;
  Expect.equal(findings.length, 1);
  Expect.that(findings[0].kind == AssetHashMismatch);
}
