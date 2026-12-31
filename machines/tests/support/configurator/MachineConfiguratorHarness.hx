package machines.testing.configurator;

import materia.cad.authoring.CadPartFormatProvider;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.MachineKitBlueprints;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.BomLine;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ProjectReader;
import materia.cad.authoring.PurePartComponent;
import std.expression.Value;
import std.test.Expect;

typedef EmbeddedSource = {
  final id:String;
  final source:String;
}

typedef InputEdit = {
  final target:String;
  final param:String;
  final value:Value;
}

typedef LiveEditCheck = {
  final edits:Array<InputEdit>;
  final changedOccurrences:Array<String>;
  @:optional final unchangedOccurrences:Array<String>;
  @:optional final equalHashPairs:Array<{a:String, b:String}>;
  @:optional final expectedBomQtys:Map<String, Float>;
  @:optional final expectDriftCount:Int;
  @:optional final expectAnyDrift:Bool;
  @:optional final checkHashLength:Bool;
  @:optional final onEvaluated:(EvaluatedAssembly) -> Void;
}

typedef PrismaticJointCheck = {
  final jointId:String;
  final occurrenceId:String;
  final axis:String;
  final restCoord:Float;
  final midValue:Float;
  final midCoord:Float;
  final midZ:Float;
  final maxValue:Float;
  final maxCoord:Float;
  final overLimitValue:Float;
}

typedef MachineConfiguratorSpec = {
  final name:String;
  final projectSource:String;
  final assemblySource:String;
  final lockSource:String;
  @:optional final parts:Array<EmbeddedSource>;
  @:optional final subAssemblies:Array<EmbeddedSource>;
  @:optional final expectedProjectName:String;
  final expectedOccurrences:Int;
  @:optional final expectedVariants:Int;
  @:optional final expectedMates:Int;
  final expectedConnections:Int;
  @:optional final expectedBomItems:Int;
  @:optional final expectedPortsCount:Int;
  @:optional final expectedPortNames:Array<String>;
  @:optional final expectedConnectionKinds:Array<String>;
  @:optional final minBomLines:Int;
  @:optional final expectedBom:Array<String>;
  @:optional final expectedBomQtys:Map<String, Float>;
  @:optional final prismaticJoint:PrismaticJointCheck;
  @:optional final liveEdits:Array<LiveEditCheck>;
  @:optional final onEvaluated:(EvaluatedAssembly) -> Void;
}

/** Shared pure-data (OCCT-free, Host + Wasm-GC) configurator verification harness for `machines/`. */
class MachineConfiguratorHarness {
  public static function edit(target:String, param:String, value:Value):InputEdit
    return {target: target, param: param, value: value};

  public static function singleHashEdit(target:String, param:String, value:Value):LiveEditCheck
    return {
      edits: [{target: target, param: param, value: value}],
      changedOccurrences: [target],
      checkHashLength: true,
      expectAnyDrift: true
    };

  public static function driftEdit(edits:Array<InputEdit>, changedOccurrences:Array<String>, ?driftCount:Int,
      ?onEvaluated:(EvaluatedAssembly) -> Void):LiveEditCheck
    return {
      edits: edits,
      changedOccurrences: changedOccurrences,
      expectDriftCount: driftCount ?? changedOccurrences.length,
      onEvaluated: onEvaluated
    };

  public static function buildRegistry(?parts:Array<EmbeddedSource>,
      ?subAssemblies:Array<EmbeddedSource>):ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    MachineKitBlueprints.registerAll(registry).unwrap();
    if (parts != null) {
      for (part in parts) {
        registry.register(PurePartComponent.describe(part.id, part.source, "1.0.0").unwrap()).unwrap();
      }
    }
    if (subAssemblies != null) {
      for (sub in subAssemblies) {
        ComponentAssembly.registerSubAssembly(registry, sub.id, "1.0.0", sub.source).unwrap();
      }
    }
    return registry;
  }

  public static function findBomLine(lines:Array<BomLine>, partNumber:String):Null<BomLine> {
    for (line in lines) {
      if (line.partNumber == partNumber) return line;
    }
    return null;
  }

  public static function verifyBomQtys(bom:Array<BomLine>, expected:Map<String, Float>):Void {
    for (partNumber => qty in expected) {
      final line = findBomLine(bom, partNumber);
      Expect.that(line != null);
      if (line != null) Expect.equal(line.quantity, qty);
    }
  }

  public static function verifyProject(spec:MachineConfiguratorSpec):Void {
    final project = ProjectReader.parse('machines/${spec.name}/materia.project.hxon', spec.projectSource).unwrap();
    final expectedName = spec.expectedProjectName;
    if (expectedName != null) Expect.equal(project.name, expectedName) else Expect.that(project.name.trim() != "");
  }

  public static function verify(spec:MachineConfiguratorSpec, ?sharedRegistry:ComponentRegistry):EvaluatedAssembly {
    verifyProject(spec);
    final registry = sharedRegistry ?? buildRegistry(spec.parts, spec.subAssemblies);
    final evaluated = ComponentAssembly.open(spec.assemblySource, registry).unwrap();
    if (evaluated.hasErrors()) {
      final msgs = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw Exception('${spec.name}: evaluation errors: ' + msgs.join("; "));
    }
    Expect.equal(evaluated.unresolved.length, 0);
    Expect.equal(evaluated.resolved.length, spec.expectedOccurrences);
    final expectedVariants = spec.expectedVariants;
    if (expectedVariants != null) Expect.equal(evaluated.variants.length, expectedVariants);
    final expectedMates = spec.expectedMates;
    if (expectedMates != null) Expect.equal(evaluated.mates.length, expectedMates);
    Expect.equal(evaluated.connections.length, spec.expectedConnections);
    final expectedBomItems = spec.expectedBomItems;
    if (expectedBomItems != null) Expect.equal(evaluated.bomItems.length, expectedBomItems);
    final expectedPortsCount = spec.expectedPortsCount;
    if (expectedPortsCount != null) Expect.equal(evaluated.ports.length, expectedPortsCount);

    final expectedPortNames = spec.expectedPortNames;
    if (expectedPortNames != null) {
      final portNames = [for (p in evaluated.ports) p.name];
      for (expectedPort in expectedPortNames) Expect.that(portNames.contains(expectedPort));
    }

    final lockVerify = ComponentLockfile.verify(evaluated, spec.lockSource).unwrap();
    if (!lockVerify.clean) {
      final findings = [for (f in lockVerify.findings) f.message].join("; ");
      throw Exception('${spec.name}: lockfile verification failed: $findings');
    }
    Expect.equal(lockVerify.findings.length, 0);

    final minBomLines = spec.minBomLines;
    final expectedBom = spec.expectedBom;
    final expectedBomQtys = spec.expectedBomQtys;
    if (minBomLines != null || expectedBom != null || expectedBomQtys != null) {
      final bom = evaluated.billOfMaterials();
      if (minBomLines != null) Expect.that(bom.length >= minBomLines);
      if (expectedBom != null) {
        for (pn in expectedBom) Expect.that(findBomLine(bom, pn) != null);
      }
      if (expectedBomQtys != null) verifyBomQtys(bom, expectedBomQtys);
    }

    final expectedConnKinds = spec.expectedConnectionKinds;
    if (expectedConnKinds != null) {
      final connKinds = [for (c in evaluated.connections) c.kind];
      for (kind in expectedConnKinds) Expect.that(connKinds.contains(kind));
    }

    final joint = spec.prismaticJoint;
    if (joint != null) verifyPrismaticJoint(evaluated, registry, joint);
    final onEvaluated = spec.onEvaluated;
    if (onEvaluated != null) onEvaluated(evaluated);
    final liveEdits = spec.liveEdits;
    if (liveEdits != null) {
      for (editCheck in liveEdits) verifyLiveEdit(spec, evaluated, registry, editCheck);
    }
    return evaluated;
  }

  public static function verifyAll(specs:Array<MachineConfiguratorSpec>, ?sharedRegistry:ComponentRegistry):Void {
    for (spec in specs) verify(spec, sharedRegistry);
  }

  static function checkJointPose(ev:EvaluatedAssembly, check:PrismaticJointCheck, expectedCoord:Float,
      ?expectedZ:Float):Void {
    final occ = ev.occurrence(check.occurrenceId);
    Expect.that(occ != null);
    if (occ != null) {
      final coord = check.axis == "x" ? occ.pose.ox : occ.pose.oy;
      Expect.that(Math.abs(coord - expectedCoord) < 1e-6);
      if (expectedZ != null) Expect.that(Math.abs(occ.pose.oz - expectedZ) < 1e-6);
    }
  }

  static function verifyPrismaticJoint(evaluated:EvaluatedAssembly, registry:ComponentRegistry,
      check:PrismaticJointCheck):Void {
    checkJointPose(evaluated, check, check.restCoord);
    final midEval = evaluated.withJointValues([check.jointId => check.midValue], registry).unwrap();
    Expect.that(!midEval.hasErrors());
    checkJointPose(midEval, check, check.midCoord, check.midZ);
    final maxEval = evaluated.withJointValues([check.jointId => check.maxValue], registry).unwrap();
    Expect.that(!maxEval.hasErrors());
    checkJointPose(maxEval, check, check.maxCoord);
    Expect.that(evaluated.withJointValues([check.jointId => check.overLimitValue], registry).unwrap().hasErrors());
  }

  static function verifyLiveEdit(spec:MachineConfiguratorSpec, evaluated:EvaluatedAssembly,
      registry:ComponentRegistry, check:LiveEditCheck):Void {
    final beforeHashes = Map<String, String>();
    for (occId in check.changedOccurrences) {
      final h = evaluated.hash(occId) ?? "";
      if (check.checkHashLength == true) Expect.equal(h.codePointCount(), 64);
      beforeHashes.set(occId, h);
    }
    var editedSource = spec.assemblySource;
    for (edit in check.edits) {
      editedSource = ComponentAssembly.setInput(editedSource, edit.target, edit.param, edit.value).unwrap();
    }
    final editedEval = ComponentAssembly.open(editedSource, registry).unwrap();
    Expect.that(!editedEval.hasErrors());
    Expect.equal(editedEval.resolved.length, spec.expectedOccurrences);

    for (occId in check.changedOccurrences) {
      final afterHash = editedEval.hash(occId) ?? "";
      if (check.checkHashLength == true) Expect.equal(afterHash.codePointCount(), 64);
      Expect.that(afterHash != (beforeHashes.get(occId) ?? ""));
    }
    final unchanged = check.unchangedOccurrences;
    if (unchanged != null) {
      for (occId in unchanged) Expect.equal(editedEval.hash(occId) ?? "", evaluated.hash(occId) ?? "");
    }
    final pairs = check.equalHashPairs;
    if (pairs != null) {
      for (pair in pairs) Expect.equal(editedEval.hash(pair.a) ?? "", editedEval.hash(pair.b) ?? "");
    }
    final expectedBomQtys = check.expectedBomQtys;
    if (expectedBomQtys != null) verifyBomQtys(editedEval.billOfMaterials(), expectedBomQtys);
    final onEvaluated = check.onEvaluated;
    if (onEvaluated != null) onEvaluated(editedEval);
    final driftCount = check.expectDriftCount;
    if (driftCount != null || check.expectAnyDrift == true) {
      final drift = ComponentLockfile.verify(editedEval, spec.lockSource).unwrap();
      Expect.that(!drift.clean);
      if (driftCount != null) Expect.equal(drift.findingsOf(BlueprintDrift).length, driftCount)
      else Expect.that(drift.findingsOf(BlueprintDrift).length >= 1);
    }
  }
}
