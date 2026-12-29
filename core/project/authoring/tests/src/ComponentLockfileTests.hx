import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.BlueprintLockfileController;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ComponentLockfile.LockfileSchemaInput;
import std.expression.Context;
import std.expression.Value;
import std.fs.Files;
import std.fs.TempDir;
import std.schema.Hxon;
import std.schema.Schema;
import std.test.Expect;

function lockServoDescriptor(version:String = "1.0.0", bodyLengthMm:Float = 120.0,
    maxPowerW:Float = 5000.0):ComponentDescriptor {
  return ComponentDescriptor({id: "acme.servo", label: "Servo Motor", version: version, sourceKind: Code}, [
    InputSpec("power", "quantity:power", Number(400.0, "power"), "W", ParameterHints([], 50.0, maxPowerW)),
    InputSpec("shaft", "quantity:length", Number(14.0, "length"), "mm", ParameterHints([], 6.0, 60.0))
  ], [], (inputs, _) -> {
    final power = switch inputs.get("power") {
      case Number(n, _): n;
      default: 400.0;
    };
    final shaft = switch inputs.get("shaft") {
      case Number(n, _): n;
      default: 14.0;
    };
    Ok(Blueprint("acme.servo", version, Blueprint.featuresBody([
      BlueprintFeature("body", "box", [
        "x" => Number(60.0, "length"),
        "y" => Number(60.0, "length"),
        "z" => Number(bodyLengthMm, "length")
      ]),
      BlueprintFeature("shaft", "cylinder", ["diameter" => Number(shaft, "length")])
    ]), [
      BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0, 0, bodyLengthMm)),
      BlueprintPort.topology("flange", "machinekit.flange", "body", Face, "front"),
      BlueprintPort.datum("power_in", "electrical.power", BlueprintPose.translate(0, 30, 0), [
        "service" => Text("electrical.power")
      ])
    ], [
      BlueprintFacet("machinekit.motor-rating", ["power" => Number(power, "power")])
    ], []));
  });
}

function lockLugDescriptor(version:String = "1.0.0", extraBoss:Bool = false):ComponentDescriptor {
  return ComponentDescriptor({id: "acme.lug", label: "Pivot Lug", version: version, sourceKind: HxonPart}, [
    InputSpec("width", "quantity:length", Number(40.0, "length"), "mm", ParameterHints([], 10.0, 200.0))
  ], [], (inputs, _) -> {
    final docSrc = extraBoss ? 'part "Lug" { boss = true }' : 'part "Lug" {}';
    Ok(Blueprint("acme.lug", version, Blueprint.hxonBody("lug-doc", docSrc, inputs), [
      BlueprintPort.datum("base", "cadkit.mount", BlueprintPose.identity()),
      BlueprintPort.topology("bore", "cadkit.axis", "hole_pin", Axis, "center")
    ], [], []));
  });
}

function lockBearingDescriptor(version:String = "1.0.0", assetSha256:String = "deadbeef01234567"):ComponentDescriptor {
  return ComponentDescriptor({id: "supplier.bearing", label: "608 Bearing", version: version, sourceKind: PinnedAsset},
    [
      InputSpec("lubrication", "String", Text("grease"), null, ParameterHints(["grease", "oil", "dry"]))
    ], [], (inputs, _) -> {
      final lube = switch inputs.get("lubrication") {
        case Text(s): s;
        default: "grease";
      };
      Ok(Blueprint("supplier.bearing", version, Blueprint.hxonBody("supplier.bearing",
        'part "608 Bearing" { import "Body" #a1 { asset = "assets/608.step" sha256 = "$assetSha256" format = "step" } }',
        Map()), [
          BlueprintPort.datum("inner", "machinekit.bore", BlueprintPose.identity()),
          BlueprintPort.datum("outer", "machinekit.housing", BlueprintPose.translate(0, 0, 7))
        ], [
          BlueprintFacet("supplier.spec", ["lubrication" => Text(lube)])
        ], [], [PinnedAssetRef("assets/608.step", assetSha256, "step")]));
    });
}

function lockBaseRegistry():ComponentRegistry {
  final reg = ComponentRegistry();
  reg.register(lockServoDescriptor("1.0.0", 120.0)).unwrap();
  reg.register(lockLugDescriptor("1.0.0", false)).unwrap();
  reg.register(lockBearingDescriptor("1.0.0", "deadbeef01234567")).unwrap();
  return reg;
}

@:test function deterministicCaptureRoundTripParseAndVerify():Void {
  final reg = lockBaseRegistry();

  // Two assemblies with opposite declaration order must produce the exact same canonical lockfile.
  final sourceA =
    'assembly "Cell A" {
  use "bearing" { component = "supplier.bearing" version = "1.0.0" }
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "lug" { component = "acme.lug" version = "1.0.0" }

  component "Bearing" #c3 { of = "bearing" set "lubrication" { value = "oil" } }
  component "Drive" #c1 { of = "servo" set "power" { value = 750W } }
  component "Bracket" #c2 { of = "lug" set "width" { value = 55mm } }
}';

  final sourceB =
    'assembly "Cell A" {
  use "lug" { component = "acme.lug" version = "1.0.0" }
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "bearing" { component = "supplier.bearing" version = "1.0.0" }

  component "Drive" #c1 { of = "servo" set "power" { value = 750W } }
  component "Bracket" #c2 { of = "lug" set "width" { value = 55mm } }
  component "Bearing" #c3 { of = "bearing" set "lubrication" { value = "oil" } }
}';

  final evalA = ComponentAssembly.open(sourceA, reg).unwrap();
  final evalB = ComponentAssembly.open(sourceB, reg).unwrap();

  final lockA = ComponentLockfile.capture(evalA).unwrap();
  final lockB = ComponentLockfile.capture(evalB).unwrap();
  Expect.equal(lockA, lockB);

  final parsed = ComponentLockfile.parse(lockA).unwrap();
  Expect.equal(parsed.version, 1);
  Expect.equal(parsed.packages.length, 3);
  Expect.equal(parsed.occurrences.length, 3);
  // Sorted by componentId: acme.lug, acme.servo, supplier.bearing
  Expect.equal(parsed.packages[0].componentId, "acme.lug");
  Expect.equal(parsed.packages[1].componentId, "acme.servo");
  Expect.equal(parsed.packages[2].componentId, "supplier.bearing");
  Expect.equal(parsed.packages[2].assetSha256 ?? "", "deadbeef01234567");
  // Sorted by occurrence ID: c1, c2, c3
  Expect.equal(parsed.occurrences[0].id, "c1");
  Expect.equal(parsed.occurrences[1].id, "c2");
  Expect.equal(parsed.occurrences[2].id, "c3");

  final verification = ComponentLockfile.verify(evalA, lockA).unwrap();
  Expect.that(verification.clean);
  Expect.equal(verification.findings.length, 0);

  // Reject capturing an assembly with missing/unresolved occurrences or build errors.
  final partialReg = ComponentRegistry();
  partialReg.register(lockServoDescriptor("1.0.0")).unwrap();
  final partialEval = ComponentAssembly.open(sourceA, partialReg).unwrap();
  Expect.that(ComponentLockfile.capture(partialEval).isErr());

  final brokenSource =
    'assembly "Broken" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  component "Overpowered" #c1 { of = "servo" set "power" { value = 99999W } }
}';
  final brokenEval = ComponentAssembly.open(brokenSource, reg).unwrap();
  Expect.that(brokenEval.hasErrors());
  Expect.that(ComponentLockfile.capture(brokenEval).isErr());

  // Verify against partial assembly reports UnresolvedOccurrence for missing packages.
  final partialVerify = ComponentLockfile.verify(partialEval, lockA).unwrap();
  Expect.that(!partialVerify.clean);
  Expect.equal(partialVerify.findingsOf(UnresolvedOccurrence).length, 2);
}

@:test function silentGeneratorDriftDetectionFlagsOnlyAffectedOccurrences():Void {
  final source =
    'assembly "Drive Line" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "lug" { component = "acme.lug" version = "1.0.0" }
  use "bearing" { component = "supplier.bearing" version = "1.0.0" }

  component "Drive A" #c1 { of = "servo" set "power" { value = 400W } }
  component "Drive B" #c2 { of = "servo" set "power" { value = 750W } }
  component "Bracket" #c3 { of = "lug" set "width" { value = 45mm } }
  component "Bearing" #c4 { of = "bearing" }
}';

  final originalReg = lockBaseRegistry();
  final originalEval = ComponentAssembly.open(source, originalReg).unwrap();
  final lockSource = ComponentLockfile.capture(originalEval).unwrap();
  Expect.that(ComponentLockfile.verify(originalEval, lockSource).unwrap().clean);

  // Silent generator drift: acme.servo stays version "1.0.0", but bodyLengthMm silently changes 120 -> 135!
  final driftedReg = ComponentRegistry();
  driftedReg.register(lockServoDescriptor("1.0.0", 135.0)).unwrap();
  driftedReg.register(lockLugDescriptor("1.0.0", false)).unwrap();
  driftedReg.register(lockBearingDescriptor("1.0.0", "deadbeef01234567")).unwrap();

  final driftedEval = ComponentAssembly.open(source, driftedReg).unwrap();
  final verification = ComponentLockfile.verify(driftedEval, lockSource).unwrap();
  Expect.that(!verification.clean);

  final driftFindings = verification.findingsOf(BlueprintDrift);
  Expect.equal(driftFindings.length, 2);
  Expect.equal(driftFindings[0].target, "c1");
  Expect.equal(driftFindings[1].target, "c2");
  Expect.that(driftFindings[0].expected != driftFindings[0].actual);
  Expect.that(driftFindings[1].expected != driftFindings[1].actual);

  // Unaffected occurrences (#c3 lug and #c4 bearing) have zero findings!
  Expect.equal(verification.findingsFor("c3").length, 0);
  Expect.equal(verification.findingsFor("c4").length, 0);
  Expect.equal(verification.findingsOf(VersionMismatch).length, 0);
  Expect.equal(verification.findingsOf(AssetHashMismatch).length, 0);
}

@:test function pinnedAssetTamperDetectionFlagsAssetHashMismatch():Void {
  final source =
    'assembly "Bearing Cell" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "bearing" { component = "supplier.bearing" version = "1.0.0" }

  component "Drive" #c1 { of = "servo" }
  component "Bearing" #c2 { of = "bearing" set "lubrication" { value = "grease" } }
}';

  final cleanReg = lockBaseRegistry();
  final cleanEval = ComponentAssembly.open(source, cleanReg).unwrap();
  final lockSource = ComponentLockfile.capture(cleanEval).unwrap();
  Expect.that(ComponentLockfile.verify(cleanEval, lockSource).unwrap().clean);

  // Tamper with PinnedAsset SHA-256 while keeping component version at "1.0.0".
  final tamperedReg = ComponentRegistry();
  tamperedReg.register(lockServoDescriptor("1.0.0", 120.0)).unwrap();
  tamperedReg.register(lockBearingDescriptor("1.0.0", "tampered99999999")).unwrap();

  final tamperedEval = ComponentAssembly.open(source, tamperedReg).unwrap();
  final verification = ComponentLockfile.verify(tamperedEval, lockSource).unwrap();
  Expect.that(!verification.clean);

  final assetFindings = verification.findingsOf(AssetHashMismatch);
  Expect.equal(assetFindings.length, 1);
  Expect.equal(assetFindings[0].target, "bearing");
  Expect.equal(assetFindings[0].componentId ?? "", "supplier.bearing");
  Expect.equal(assetFindings[0].expected ?? "", "deadbeef01234567");
  Expect.equal(assetFindings[0].actual ?? "", "tampered99999999");

  // Unaffected servo occurrence remains clean, and no redundant BlueprintDrift noise is emitted.
  Expect.equal(verification.findingsFor("c1").length, 0);
  Expect.equal(verification.findingsOf(BlueprintDrift).length, 0);
}

@:test function explicitUpgradeAndVerifiedRollbackAcrossTwoIsolatedProjects():Void {
  // Registry hosts acme.servo 1.0.0, 2.0.0 (valid upgrade), and 3.0.0 (rejects power > 600W!).
  final reg = lockBaseRegistry();
  reg.register(lockServoDescriptor("2.0.0", 145.0, 5000.0)).unwrap();
  reg.register(lockServoDescriptor("3.0.0", 160.0, 600.0)).unwrap();

  final projectASource =
    '// Project A header comment must survive upgrade and rollback
assembly "Project A" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "lug" { component = "acme.lug" version = "1.0.0" }

  param "basePower" { value = 400W }

  variant "Heavy" #v1 {
    of = "servo"
    set "power" { value = param.basePower.value * 2 }
  }

  component "Drive A" #a1 {
    of = "servo"
    variant = "v1"
    set "shaft" { value = 18mm }
  }

  component "Bracket A" #a2 {
    of = "lug"
    set "width" { value = component.id_a1.set.shaft.value * 3 }
  }

  mate "Flange" #m1 { from = "a1.flange" to = "a2.base" kind = "fixed" }
  connection "Power Bus" #conn1 { kind = "electrical.power" from = "a1.power_in" to = "a1.power_in" spec = "4mm2" }
  bomItem "Spare Seal" #bom1 { partNumber = "SEAL-18" quantity = 2 unit = "ea" category = "consumable" forOccurrence = "a1" }
}';

  final projectBSource =
    'assembly "Project B" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "bearing" { component = "supplier.bearing" version = "1.0.0" }

  component "Drive B" #b1 { of = "servo" set "power" { value = 400W } }
  component "Bearing B" #b2 { of = "bearing" }
}';

  // Capture initial 1.0.0 lockfiles for both isolated projects.
  final evalA1 = ComponentAssembly.open(projectASource, reg).unwrap();
  final evalB1 = ComponentAssembly.open(projectBSource, reg).unwrap();
  Expect.that(!evalA1.hasErrors() && !evalB1.hasErrors());

  final lockA1 = ComponentLockfile.capture(evalA1).unwrap();
  final lockB1 = ComponentLockfile.capture(evalB1).unwrap();
  Expect.that(ComponentLockfile.verify(evalA1, lockA1).unwrap().clean);
  Expect.that(ComponentLockfile.verify(evalB1, lockB1).unwrap().clean);

  // 1. Explicitly upgrade Project A's acme.servo to 2.0.0.
  final upgradeResult = ComponentLockfile.upgrade(projectASource, lockA1, reg, "acme.servo", "2.0.0").unwrap();
  Expect.equal(upgradeResult.previousVersion, "1.0.0");
  Expect.equal(upgradeResult.targetVersion, "2.0.0");
  Expect.equal(upgradeResult.changedOccurrences.length, 1);
  Expect.equal(upgradeResult.changedOccurrences[0], "a1");
  Expect.equal(upgradeResult.unchangedOccurrences.length, 1);
  Expect.equal(upgradeResult.unchangedOccurrences[0], "a2");

  // Verify lossless preservation of comments, formulas, overrides, mates, connections, and bomItems!
  Expect.that(upgradeResult.assemblySource.startsWith("// Project A header comment must survive upgrade and rollback"));
  Expect.that(upgradeResult.assemblySource.contains("param.basePower.value * 2"));
  Expect.that(upgradeResult.assemblySource.contains("component.id_a1.set.shaft.value * 3"));
  Expect.that(upgradeResult.assemblySource.contains('mate "Flange" #m1'));
  Expect.that(upgradeResult.assemblySource.contains('connection "Power Bus" #conn1'));
  Expect.that(upgradeResult.assemblySource.contains('bomItem "Spare Seal" #bom1'));

  // Upgraded Project A verifies cleanly against its new lockfile (and fails against its old lockfile).
  final evalA2 = ComponentAssembly.open(upgradeResult.assemblySource, reg).unwrap();
  Expect.that(!evalA2.hasErrors());
  Expect.equal(evalA2.occurrence("a1")?.version ?? "", "2.0.0");
  Expect.that(ComponentLockfile.verify(evalA2, upgradeResult.lockSource).unwrap().clean);
  final staleCheck = ComponentLockfile.verify(evalA2, lockA1).unwrap();
  Expect.that(!staleCheck.clean);
  Expect.that(staleCheck.findingsOf(VersionMismatch).length >= 1);

  // Project B stays completely isolated, pinned and verified at 1.0.0!
  final evalBCheck = ComponentAssembly.open(projectBSource, reg).unwrap();
  Expect.equal(evalBCheck.occurrence("b1")?.version ?? "", "1.0.0");
  Expect.that(ComponentLockfile.verify(evalBCheck, lockB1).unwrap().clean);

  // 2. Failed upgrade to 3.0.0 (rejects 800W > 600W maxPower) and to missing 4.0.0 return Err cleanly!
  final brokenUpgrade = ComponentLockfile.upgrade(upgradeResult.assemblySource, upgradeResult.lockSource, reg,
    "acme.servo", "3.0.0");
  Expect.that(brokenUpgrade.isErr());
  final missingUpgrade = ComponentLockfile.upgrade(upgradeResult.assemblySource, upgradeResult.lockSource, reg,
    "acme.servo", "4.0.0");
  Expect.that(missingUpgrade.isErr());

  // Prior Project A 2.0.0 assembly & lockfile remain untouched and clean.
  Expect.that(ComponentLockfile.verify(evalA2, upgradeResult.lockSource).unwrap().clean);

  // 3. Rollback Project A back to its prior 1.0.0 lockfile -> exact blueprint hash restoration!
  final rollbackResult = ComponentLockfile.rollback(upgradeResult.assemblySource, lockA1, reg, "acme.servo").unwrap();
  Expect.equal(rollbackResult.previousVersion, "2.0.0");
  Expect.equal(rollbackResult.targetVersion, "1.0.0");
  Expect.equal(rollbackResult.changedOccurrences.length, 1);
  Expect.equal(rollbackResult.changedOccurrences[0], "a1");
  Expect.equal(rollbackResult.unchangedOccurrences.length, 1);
  Expect.equal(rollbackResult.unchangedOccurrences[0], "a2");
  Expect.equal(rollbackResult.lockSource, lockA1);

  final evalARolledBack = ComponentAssembly.open(rollbackResult.assemblySource, reg).unwrap();
  Expect.that(!evalARolledBack.hasErrors());
  Expect.equal(evalARolledBack.hash("a1") ?? "", evalA1.hash("a1") ?? "");
  Expect.equal(evalARolledBack.hash("a2") ?? "", evalA1.hash("a2") ?? "");
  Expect.that(ComponentLockfile.verify(evalARolledBack, lockA1).unwrap().clean);

  // Rollback fails if the 1.0.0 generator silently drifted and can no longer reproduce lockA1's exact digests!
  final driftedReg = ComponentRegistry();
  driftedReg.register(lockServoDescriptor("1.0.0", 999.0)).unwrap();
  driftedReg.register(lockServoDescriptor("2.0.0", 145.0)).unwrap();
  driftedReg.register(lockLugDescriptor("1.0.0", false)).unwrap();
  Expect.that(ComponentLockfile.rollback(upgradeResult.assemblySource, lockA1, driftedReg, "acme.servo").isErr());
}

@:test function verifyDetectsUnpinnedPackagesAndMissingLockedOccurrences():Void {
  final reg = lockBaseRegistry();

  final source1 =
    'assembly "Base" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  component "Drive A" #c1 { of = "servo" }
  component "Drive B" #c2 { of = "servo" }
}';
  final eval1 = ComponentAssembly.open(source1, reg).unwrap();
  final lock1 = ComponentLockfile.capture(eval1).unwrap();

  // Remove #c2 and add an unpinned lug package + occurrence #c3.
  final source2 =
    'assembly "Modified" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  use "lug" { component = "acme.lug" version = "1.0.0" }
  component "Drive A" #c1 { of = "servo" }
  component "Bracket" #c3 { of = "lug" }
}';
  final eval2 = ComponentAssembly.open(source2, reg).unwrap();
  final v = ComponentLockfile.verify(eval2, lock1).unwrap();
  Expect.that(!v.clean);

  Expect.equal(v.findingsOf(UnpinnedPackage).length, 1);
  Expect.equal(v.findingsOf(UnpinnedPackage)[0].componentId ?? "", "acme.lug");
  Expect.equal(v.findingsOf(MissingLockedOccurrence).length, 1);
  Expect.equal(v.findingsOf(MissingLockedOccurrence)[0].target, "c2");
  Expect.equal(v.findingsFor("c1").length, 0);
}

@:test function parseValidationComponentIdPackageLabelsAndPinnedAssetUpgradeRollback():Void {
  // Reject unsupported version, non-literal expressions, duplicate package/occurrence, and invalid sourceKind.
  Expect.that(ComponentLockfile.parse('lockfile { version = 2 }').isErr());
  Expect.that(ComponentLockfile.parse('lockfile { version = 1 + 0 }').isErr());
  Expect.that(ComponentLockfile.parse('lockfile {
  version = 1
  package "servo" { component = "acme.servo" version = "1.0.0" sourceKind = "unknown" }
}')
    .isErr());
  Expect.that(ComponentLockfile.parse('lockfile {
  version = 1
  package "servo" { component = "acme.servo" version = "1.0.0" sourceKind = "code" }
  package "servo" { component = "acme.servo" version = "1.0.0" sourceKind = "code" }
}')
    .isErr());
  Expect.that(ComponentLockfile.parse('lockfile {
  version = 1
  occurrence "c1" { component = "acme.servo" version = "1.0.0" blueprintSha256 = "abc" }
  occurrence "c1" { component = "acme.servo" version = "1.0.0" blueprintSha256 = "def" }
}')
    .isErr());

  // Component-ID-labeled package blocks (alternative to alias labels) verify cleanly.
  final reg = lockBaseRegistry();
  reg.register(lockBearingDescriptor("2.0.0", "feedface87654321")).unwrap();
  final source =
    'assembly "Bearing Upgrade" {
  use "bearing" { component = "supplier.bearing" version = "1.0.0" sha256 = "deadbeef01234567" }
  component "Bearing" #b1 { of = "bearing" }
}';
  final eval1 = ComponentAssembly.open(source, reg).unwrap();
  final occHash = eval1.hash("b1") ?? "";
  final byComponentIdLock =
    'lockfile {
  version = 1
  package "supplier.bearing" {
    component = "supplier.bearing"
    version = "1.0.0"
    sourceKind = "pinnedAsset"
    assetSha256 = "deadbeef01234567"
  }
  occurrence "b1" {
    component = "supplier.bearing"
    version = "1.0.0"
    blueprintSha256 = "$occHash"
  }
}';
  Expect.that(ComponentLockfile.verify(eval1, byComponentIdLock).unwrap().clean);

  // Upgrade PinnedAsset to 2.0.0 syncs both `version` and `sha256` on the `use` block; rollback restores both!
  final lock1 = ComponentLockfile.capture(eval1).unwrap();
  final up = ComponentLockfile.upgrade(source, lock1, reg, "supplier.bearing", "2.0.0").unwrap();
  Expect.that(up.assemblySource.contains('version = "2.0.0"'));
  Expect.that(up.assemblySource.contains('sha256 = "feedface87654321"'));
  final eval2 = ComponentAssembly.open(up.assemblySource, reg).unwrap();
  Expect.that(ComponentLockfile.verify(eval2, up.lockSource).unwrap().clean);

  final back = ComponentLockfile.rollback(up.assemblySource, lock1, reg, "supplier.bearing").unwrap();
  Expect.that(back.assemblySource.contains('version = "1.0.0"'));
  Expect.that(back.assemblySource.contains('sha256 = "deadbeef01234567"'));
  Expect.equal(back.lockSource, lock1);
  Expect.that(ComponentLockfile.verify(ComponentAssembly.open(back.assemblySource, reg).unwrap(),
    lock1).unwrap().clean);

  // Unused locked `use` package that goes missing from registry is flagged as UnresolvedOccurrence.
  final unusedSource =
    'assembly "Unused Pin" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
}';
  final unusedLock = ComponentLockfile.capture(ComponentAssembly.open(unusedSource, reg).unwrap()).unwrap();
  final emptyReg = ComponentRegistry();
  final missingUnused = ComponentLockfile.verify(ComponentAssembly.open(unusedSource, emptyReg).unwrap(),
    unusedLock).unwrap();
  Expect.that(!missingUnused.clean);
  Expect.equal(missingUnused.findingsOf(UnresolvedOccurrence).length, 1);
}

@:test function lockfileSchemaHasZeroDriftFromStructs():Void {
  final derived = ComponentLockfile.schema();
  final exported = Schema.exportHxon(derived);
  final checkedIn = Embed.text("../../lockfile.schema.hxon");
  Expect.equal(exported, checkedIn);
  final reparsed = Schema.parse(checkedIn).unwrap();
  Expect.equal(reparsed.root, "lockfile");
  Expect.equal(derived.kinds().join(","), reparsed.kinds().join(","));
  for (kind in derived.kinds()) {
    final a = derived.rule(kind);
    final b = reparsed.rule(kind);
    Expect.that(a != null && b != null, kind);
    if (a == null || b == null) continue;
    Expect.equal(a.labels, b.labels);
    Expect.equal(a.children.join(","), b.children.join(","));
    for (name => field in a.fields) {
      final other = b.fields.get(name);
      Expect.that(other != null, '$kind.$name');
      if (other == null) continue;
      Expect.equal(field.type, other.type);
      Expect.equal(field.required, other.required);
      Expect.equal(field.values?.join(",") ?? "", other.values?.join(",") ?? "");
      Expect.equal(field.description ?? "", other.description ?? "");
    }
  }
}

@:test function lockfileUpgradeAndRollbackPreserveIdFieldFormulas():Void {
  final reg = lockBaseRegistry();
  reg.register(lockServoDescriptor("2.0.0", 135.0)).unwrap();

  final source =
    'assembly "IdRef Lock Cell" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  param "base_power" #p_base_power { value = 400W export = true }
  param "shaft_dia" #p_shaft { value = 16mm export = true }

  component "Main Servo" #c1 {
    of = "servo"
    set "power" { value = #p_base_power.value * 2 }
    set "shaft" { value = #p_shaft.value }
  }
}';

  final eval1 = ComponentAssembly.open(source, reg).unwrap();
  final lock1 = ComponentLockfile.capture(eval1).unwrap();
  Expect.that(ComponentLockfile.verify(eval1, lock1).unwrap().clean);

  // Equivalent literal assembly must produce the exact same occurrence blueprintSha256.
  final literalSource =
    'assembly "IdRef Lock Cell" {
  use "servo" { component = "acme.servo" version = "1.0.0" }
  component "Main Servo" #c1 {
    of = "servo"
    set "power" { value = 800W }
    set "shaft" { value = 16mm }
  }
}';
  final evalLiteral = ComponentAssembly.open(literalSource, reg).unwrap();
  Expect.equal(eval1.hash("c1"), evalLiteral.hash("c1"));

  // Explicit upgrade and rollback preserve `#id.field` formulas verbatim.
  final up = ComponentLockfile.upgrade(source, lock1, reg, "acme.servo", "2.0.0").unwrap();
  Expect.that(up.assemblySource.contains("#p_base_power.value * 2"));
  Expect.that(up.assemblySource.contains("#p_shaft.value"));
  Expect.that(ComponentLockfile.verify(ComponentAssembly.open(up.assemblySource, reg).unwrap(),
    up.lockSource).unwrap().clean);

  final back = ComponentLockfile.rollback(up.assemblySource, lock1, reg, "acme.servo").unwrap();
  Expect.that(back.assemblySource.contains("#p_base_power.value * 2"));
  Expect.that(back.assemblySource.contains("#p_shaft.value"));
  Expect.equal(back.lockSource, lock1);
}

@:test function lockfileStructBindAndEdgeValidation():Void {
  // Empty lockfile with no packages or occurrences binds cleanly.
  final empty = ComponentLockfile.parse("lockfile {\n  version = 1\n}\n").unwrap();
  Expect.equal(empty.version, 1);
  Expect.equal(empty.packages.length, 0);
  Expect.equal(empty.occurrences.length, 0);

  // Reject whitespace-only required strings and empty assetSha256.
  Expect.that(ComponentLockfile.parse('lockfile {
  version = 1
  package "servo" { component = "  " version = "1.0.0" sourceKind = "code" }
}')
    .isErr());
  Expect.that(ComponentLockfile.parse('lockfile {
  version = 1
  package "bearing" { component = "supplier.bearing" version = "1.0.0" sourceKind = "pinnedAsset" assetSha256 = "  " }
}')
    .isErr());

  // Direct Hxon.bind<LockfileSchemaInput> decodes renamed `package` blocks and `occurrence` blocks.
  final sample =
    'lockfile {
  version = 1
  package "bearing" {
    component = "supplier.bearing"
    version = "1.0.0"
    sourceKind = "pinnedAsset"
    assetSha256 = "deadbeef"
  }
  occurrence "b1" {
    component = "supplier.bearing"
    version = "1.0.0"
    blueprintSha256 = "cafebabe"
  }
}';
  final bound = Hxon.bind<LockfileSchemaInput>(sample, ComponentLockfile.schema(), Context(),
    b -> b.kind == "lockfile" ? "lockfile" : '${b.kind}.${b.start}').unwrap();
  Expect.equal(bound.value.version, 1);
  Expect.equal(bound.value.packages.length, 1);
  Expect.equal(bound.value.packages[0].header.labels[0], "bearing");
  Expect.equal(bound.value.packages[0].component, "supplier.bearing");
  Expect.equal(bound.value.packages[0].assetSha256 ?? "", "deadbeef");
  Expect.equal(bound.value.occurrence.length, 1);
  Expect.equal(bound.value.occurrence[0].header.labels[0], "b1");
  Expect.equal(bound.value.occurrence[0].blueprintSha256, "cafebabe");
}

@:test function siblingLockfileDiscoveryAndVerificationHandlesNamedAndCanonicalFiles():Void {
  final dir = TempDir.create().unwrap();
  defer dir.dispose();

  final reg = lockBaseRegistry();
  final source =
    'assembly "Named Lock" {
  use "bearing" { component = "supplier.bearing" version = "1.0.0" sha256 = "deadbeef01234567" }
  component "Bearing" #b1 { of = "bearing" }
}';
  final asmPath = '${dir.path}/cell.assembly.hxon';
  Files.writeText(asmPath, source).unwrap();
  final evaluated = ComponentAssembly.open(source, reg).unwrap();
  final lockSource = ComponentLockfile.capture(evaluated).unwrap();

  // 1. Missing lockfile
  final missing = BlueprintLockfileController.verifySiblingLockfile(asmPath, evaluated, false);
  Expect.equal(missing.status, "missing");
  Expect.that(missing.ok);

  // 2. Named sibling lockfile (`cell.lock.hxon`) is discovered and verified
  final namedPath = '${dir.path}/cell.lock.hxon';
  Files.writeText(namedPath, lockSource).unwrap();
  final pinnedNamed = BlueprintLockfileController.verifySiblingLockfile(asmPath, evaluated, false);
  Expect.equal(pinnedNamed.status, "pinned");
  Expect.equal(pinnedNamed.path ?? "", namedPath);
  Expect.that(pinnedNamed.ok);

  // 3. Param override skips drift verification while still syntax-checking lockfile
  final overridden = BlueprintLockfileController.verifySiblingLockfile(asmPath, evaluated, true);
  Expect.equal(overridden.status, "skipped_param_override");
  Expect.that(overridden.ok);

  // 4. Canonical `materia.lock.hxon` takes precedence over named sibling lockfile
  final canonicalPath = '${dir.path}/materia.lock.hxon';
  Files.writeText(canonicalPath, "not { valid lockfile").unwrap();
  final corrupted = BlueprintLockfileController.verifySiblingLockfile(asmPath, evaluated, false);
  Expect.equal(corrupted.status, "corrupted");
  Expect.equal(corrupted.path ?? "", canonicalPath);
  Expect.that(!corrupted.ok);
}

/** A part of two bodies around an imported solid; `lid` alone is what the component builds. */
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

@:test function bodyReferencesSurviveLockingUpgradeAndRollback():Void {
  function registry(sha:String):ComponentRegistry {
    final reg = ComponentRegistry();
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
