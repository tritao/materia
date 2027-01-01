package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPattern;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.kinematics.AssemblyMateInference.InferredMateJoint;
import materia.project.authoring.AssemblyMateSolver.BuiltConstraintSystem;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.AssemblyPromotedPort;
import materia.project.authoring.ComponentAssemblyInputs.AssemblySchemaInput;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import materia.project.authoring.SubAssemblyDescriptor.SubAssemblyEvalContext;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Value;
import std.schema.Hxon;

/**
 * Pure-data assembly evaluation, sub-assembly compilation, forward kinematics,
 * port/mate/connection validation, and uniform parameter inspection.
 */
internal class ComponentAssemblyEval {
  internal static function open(source:String, registry:ComponentRegistry,
      ?activeSubAssemblies:ReadonlyArray<String>):Result<EvaluatedAssembly, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];
    for (child in root.children) {
      if (child.kind == "mate" && child.labels.length > 1)
        return Err('Wrong label count for mate: expected 0 or 1, found ${child.labels.length}');
    }
    final pathFn = ComponentAssemblyEditHelpers.blockPaths();
    final ctx = ComponentAssembly.context();
    final bound = try Hxon.bindDocument<AssemblySchemaInput>(doc, ComponentAssembly.schema(), ctx, pathFn);

    final reader = AssemblyDocumentReader(root, bound, pathFn);
    final input = reader.input;
    final diagnostics = reader.diagnostics;
    final resolvedById = reader.resolvedById;
    final unresolvedById = reader.unresolvedById;

    // Pass 1: collect `use`, `param`, and `variant` declarations.
    reader.readUses(registry);
    reader.readParams();
    reader.readVariants();

    // Pass 2: evaluate every `component` occurrence.
    reader.readOccurrences(activeSubAssemblies ?? []);

    // Pass 3: evaluate `mate`, `couple`, `connection`, `bomItem`, and `pattern` blocks.
    final mates = AssemblyMateReader.readMates(input.mate, reader.blocks("mate"), resolvedById, unresolvedById,
      diagnostics);
    final couples = AssemblyCouplings.parseAndValidateCouples(input.couple, reader.blocks("couple"), mates,
      diagnostics);
    final evaluatedMates = AssemblyCouplings.evaluateCouples(mates, couples);
    AssemblyCouplings.checkKinematicMateLimits(evaluatedMates, diagnostics);
    reader.readConnections();
    reader.readBomItems();
    final patterns = AssemblyPatternExpander.parsePatterns(input.pattern, reader.blocks("pattern"), resolvedById,
      unresolvedById, diagnostics);

    // Pass 4: solve mates (O(N) fast path for open-tree fixed/kinematic assemblies; unified
    // numerical AssemblyConstraintSolver for geometric mates, multi-mate occurrences, or closed loops).
    final authoredPoses = Map<String, BlueprintPose>();
    for (occ in reader.resolved) authoredPoses.set(occ.id, occ.pose);

    final solvedPass = AssemblyMateSolver.solveAssemblyPass({
      authoredResolved: reader.resolved,
      mates: evaluatedMates,
      lengthUnit: input.length_unit,
      occOffsets: reader.occOffsets,
      extraPortFrames: null,
      patterns: patterns,
      diagnostics: diagnostics
    });

    final ports:Array<AssemblyPromotedPort> = [];
    final portBlocks = reader.blocks("port");
    for (i in 0...input.port.length) {
      final name = input.port[i].header.labels[0];
      final target = input.port[i].target;
      final offset = portBlocks[i].start;
      final promoted = AssemblyPortReferences.resolvePromotedPort(name, target, offset, solvedPass.resolvedById,
        unresolvedById, diagnostics, null);
      ports.push(AssemblyPromotedPort(name, target, promoted, offset));
    }

    return Ok(EvaluatedAssembly({
      name: input.header.labels[0],
      lengthUnit: input.length_unit,
      source: source,
      document: doc,
      uses: reader.uses,
      params: reader.params,
      variants: reader.variants,
      resolved: solvedPass.resolved,
      unresolved: reader.unresolved,
      mates: evaluatedMates,
      couples: couples,
      connections: reader.connections,
      bomItems: reader.bomItems,
      ports: ports,
      patterns: patterns,
      diagnostics: diagnostics,
      authoredPoses: authoredPoses,
      restPoses: solvedPass.restPoses,
      rigidChildren: solvedPass.rigidChildren,
      constraintDiagnosis: solvedPass.constraintDiagnosis,
      freeDofs: solvedPass.freeDofs,
      movableOccurrences: solvedPass.movableOccurrences,
      pendingTopologyMates: solvedPass.pendingTopologyMates,
      inferredJoints: solvedPass.inferredJoints
    }));
  }

  internal static function reSolveWithPortFrames(assembly:EvaluatedAssembly,
      extraPortFrames:Map<String, Map<String, BlueprintPose>>):Result<EvaluatedAssembly, String> {
    final mergedPorts = Map<String, Map<String, BlueprintPose>>();
    for (occId => portMap in assembly.resolvedPortFramesByOcc) {
      final copy = Map<String, BlueprintPose>();
      for (portName => pose in portMap) copy.set(portName, pose);
      mergedPorts.set(occId, copy);
    }
    for (occId => portMap in extraPortFrames) {
      var target = mergedPorts.get(occId);
      if (target == null) {
        target = Map<String, BlueprintPose>();
        mergedPorts.set(occId, target);
      }
      for (portName => pose in portMap) {
        if (!pose.isValid()) {
          return Err('Invalid resolved port pose for "$occId.$portName"');
        }
        target.set(portName, pose);
      }
    }

    final authoredResolved:Array<ResolvedOccurrence> = [];
    final occOffsets = Map<String, Int>();
    for (occ in assembly.resolved) {
      if (occ.isPatternInstance) continue;
      final authoredPose = assembly.authoredPosesById.get(occ.id) ?? occ.pose;
      authoredResolved.push(occ.withPose(authoredPose));
      final block = assembly.document.byId(occ.id);
      if (block != null) occOffsets.set(occ.id, block.start);
    }

    final nextDiagnostics:Array<ComponentDiagnostic> = [
      for (d in assembly.diagnostics)
        if (!isSolveStageDiagnostic(d.code)) d
    ];

    final solvedPass = AssemblyMateSolver.solveAssemblyPass({
      authoredResolved: authoredResolved,
      mates: assembly.mates,
      lengthUnit: assembly.lengthUnit,
      occOffsets: occOffsets,
      extraPortFrames: mergedPorts,
      patterns: assembly.patterns,
      diagnostics: nextDiagnostics
    });

    final portDiagnostics:Array<ComponentDiagnostic> = [];
    final nextPorts:Array<AssemblyPromotedPort> = [];
    for (p in assembly.ports) {
      final promoted = AssemblyPortReferences.resolvePromotedPort(p.name, p.target, p.offset, solvedPass.resolvedById,
        assembly.unresolvedById, portDiagnostics, mergedPorts);
      nextPorts.push(AssemblyPromotedPort(p.name, p.target, promoted, p.offset));
    }

    return Ok(EvaluatedAssembly({
      name: assembly.name,
      lengthUnit: assembly.lengthUnit,
      source: assembly.source,
      document: assembly.document,
      uses: [for (u in assembly.uses) u],
      params: [for (p in assembly.params) p],
      variants: [for (v in assembly.variants) v],
      resolved: solvedPass.resolved,
      unresolved: [for (u in assembly.unresolved) u],
      mates: [for (m in assembly.mates) m],
      couples: [for (c in assembly.couples) c],
      connections: [for (c in assembly.connections) c],
      bomItems: [for (b in assembly.bomItems) b],
      ports: nextPorts,
      patterns: [for (pat in assembly.patterns) pat],
      diagnostics: nextDiagnostics,
      authoredPoses: assembly.authoredPosesById,
      restPoses: solvedPass.restPoses,
      rigidChildren: solvedPass.rigidChildren,
      resolvedPortFrames: mergedPorts,
      constraintDiagnosis: solvedPass.constraintDiagnosis,
      freeDofs: solvedPass.freeDofs,
      movableOccurrences: solvedPass.movableOccurrences,
      pendingTopologyMates: solvedPass.pendingTopologyMates,
      inferredJoints: solvedPass.inferredJoints
    }));
  }

  static function isSolveStageDiagnostic(code:String):Bool {
    return code == "assembly.rigidMateCycle" || code == "assembly.overConstrainedMate"
      || code == "assembly.impliedMate" || code == "assembly.conflictingMate"
      || code == "assembly.unsatisfiedMate";
  }

  internal static function withJointValues(assembly:EvaluatedAssembly, overrides:Map<String, Float>,
      registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    _ = registry;
    final matchedOverride = Map<String, Bool>();
    for (key => val in overrides) {
      if (!Math.isFinite(val)) return Err('Joint override "$key" must be a finite number');
    }

    final overriddenMates:Array<AssemblyMate> = [];
    final nextDiagnostics:Array<ComponentDiagnostic> = [
      for (d in assembly.diagnostics)
        if (d.code != "assembly.mateValueOutOfRange" && d.code != "assembly.impliedMate"
        && d.code != "assembly.conflictingMate" && d.code != "assembly.unsatisfiedMate") d
    ];

    for (mate in assembly.mates) {
      final toOcc = AssemblyPortReferences.occurrenceIdFromPortRef(mate.to);
      var overridden:Null<Float> = null;
      var usedKey:Null<String> = null;
      if (mate.id != null && overrides.exists(mate.id)) {
        overridden = overrides.get(mate.id);
        usedKey = mate.id;
      } else if (toOcc != null && overrides.exists(toOcc)) {
        overridden = overrides.get(toOcc);
        usedKey = toOcc;
      } else if (mate.label.trim() != "" && overrides.exists(mate.label)) {
        overridden = overrides.get(mate.label);
        usedKey = mate.label;
      }

      if (usedKey != null && overridden != null) {
        if (!mate.isKinematic()) {
          return Err('Mate "$usedKey" is not kinematic (kind="${mate.kind}")');
        }
        matchedOverride.set(usedKey, true);
      }

      final updated = overridden != null ? mate.withValue(overridden) : mate;
      overriddenMates.push(updated);
    }

    for (key in overrides.keys()) {
      if (!matchedOverride.exists(key)) return Err('Unknown kinematic mate "$key"');
    }

    final nextMates = AssemblyCouplings.evaluateCouples(overriddenMates, assembly.couples);
    AssemblyCouplings.checkKinematicMateLimits(nextMates, nextDiagnostics);

    final extraPorts = assembly.resolvedPortFramesByOcc;
    final baseResolved = [for (occ in assembly.resolved) if (!occ.isPatternInstance) occ];
    var nextConstraintDiagnosis = assembly.constraintDiagnosis;
    var nextFreeDofs = assembly.freeDofs;
    var nextMovable:Array<String> = [for (id in assembly.movableOccurrences) id];
    var nextInferred:Array<InferredMateJoint> = [for (j in assembly.inferredJoints) j];
    final nextPoses = if (AssemblyMateSolver.needsGeneralSolver(baseResolved, nextMates, extraPorts)) {
      final generalResult = AssemblyMateSolver.solveGeneralMates(baseResolved, nextMates, assembly.lengthUnit,
        nextDiagnostics, extraPorts);
      nextConstraintDiagnosis = generalResult.diagnosis;
      nextFreeDofs = generalResult.freeDofs;
      nextMovable = generalResult.movableOccurrences;
      nextInferred = generalResult.inferredJoints;
      generalResult.poses;
    } else {
      AssemblyTreeMates.applyKinematicMates(baseResolved, nextMates, assembly.restPosesById, null,
        assembly.rigidChildrenById, extraPorts);
    };
    final shiftedBase:Array<ResolvedOccurrence> = [];
    for (occ in baseResolved) {
      final pose = nextPoses.get(occ.id) ?? occ.pose;
      shiftedBase.push(occ.withPose(pose));
    }
    final expanded = if (assembly.patterns.length > 0) {
      AssemblyPatternExpander.expandPatterns(shiftedBase, assembly.patterns, nextDiagnostics);
    } else {
      final byId = Map<String, ResolvedOccurrence>();
      for (occ in shiftedBase) byId.set(occ.id, occ);
      {resolved: shiftedBase, byId: byId};
    };
    final nextResolved = expanded.resolved;
    final nextResolvedById = expanded.byId;

    final portDiagnostics:Array<ComponentDiagnostic> = [];
    final nextPorts:Array<AssemblyPromotedPort> = [];
    for (p in assembly.ports) {
      final resolvedPort = AssemblyPortReferences.resolvePromotedPort(p.name, p.target, p.offset, nextResolvedById,
        assembly.unresolvedById, portDiagnostics, extraPorts);
      nextPorts.push(AssemblyPromotedPort(p.name, p.target, resolvedPort, p.offset));
    }

    return Ok(EvaluatedAssembly({
      name: assembly.name,
      lengthUnit: assembly.lengthUnit,
      source: assembly.source,
      document: assembly.document,
      uses: [for (u in assembly.uses) u],
      params: [for (p in assembly.params) p],
      variants: [for (v in assembly.variants) v],
      resolved: nextResolved,
      unresolved: [for (u in assembly.unresolved) u],
      mates: nextMates,
      couples: [for (c in assembly.couples) c],
      connections: [for (c in assembly.connections) c],
      bomItems: [for (b in assembly.bomItems) b],
      ports: nextPorts,
      patterns: [for (pat in assembly.patterns) pat],
      diagnostics: nextDiagnostics,
      authoredPoses: assembly.authoredPosesById,
      restPoses: assembly.restPosesById,
      rigidChildren: assembly.rigidChildrenById,
      resolvedPortFrames: extraPorts,
      constraintDiagnosis: nextConstraintDiagnosis,
      freeDofs: nextFreeDofs,
      movableOccurrences: nextMovable,
      pendingTopologyMates: [for (id in assembly.pendingTopologyMates) id],
      inferredJoints: nextInferred
    }));
  }

  internal static function asDescriptor(id:String, version:String, source:String, registry:ComponentRegistry,
      ?label:String):Result<ComponentDescriptor, String>
    return SubAssemblyDescriptor.fromSource(id, version, source, registry, label);

  internal static function registerSubAssembly(registry:ComponentRegistry, id:String, version:String, source:String,
      ?label:String):Result<ComponentDescriptor, String> {
    final descriptor = try SubAssemblyDescriptor.fromSource(id, version, source, registry, label);
    _ = try registry.register(descriptor);
    return Ok(descriptor);
  }

  internal static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>, ?rigidChildren:Map<String, Array<String>>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Map<String, BlueprintPose>
    return AssemblyTreeMates.applyKinematicMates(resolved, mates, restPoses, jointOverrides, rigidChildren,
      extraPortFrames);

  internal static function resolvePromotedPort(name:String, target:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Null<BlueprintPort>
    return AssemblyPortReferences.resolvePromotedPort(name, target, offset, resolvedById, unresolvedById, diagnostics,
      extraPortFrames);

  internal static function occurrenceIdFromPortRef(ref:String):Null<String>
    return AssemblyPortReferences.occurrenceIdFromPortRef(ref);

  internal static function splitPortRef(ref:String):Null<{occId:String, portName:String}>
    return AssemblyPortReferences.splitPortRef(ref);

  internal static function buildConstraintSystem(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>,
      useCurrentPoses:Bool):BuiltConstraintSystem
    return AssemblyMateSolver.buildConstraintSystem(resolved, mates, extraPortFrames, useCurrentPoses);

  internal static function mateCanonicalKey(mate:AssemblyMate):String
    return AssemblyCouplings.mateCanonicalKey(mate);

  internal static function withSubAssemblyJointValues(assembly:EvaluatedAssembly, occId:String,
      overrides:Map<String, Float>, registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    final target = assembly.occurrence(occId);
    if (target == null) return Err('Unknown component #$occId');
    if (target.sourceKind != ComponentSourceKind.Assembly) {
      return Err('Component #$occId ("${target.componentId}") is not a sub-assembly');
    }
    if (target.isPatternInstance) {
      return Err('Pattern instance #$occId cannot override sub-assembly joints independently');
    }
    final mergedOverrides = Map<String, Float>();
    for (k => v in target.jointOverrides) mergedOverrides.set(k, v);
    for (k => v in overrides) {
      if (!Math.isFinite(v)) return Err('Joint override "$k" must be a finite number');
      mergedOverrides.set(k, v);
    }
    final explicitInputs = Map<String, Value>();
    for (name => assignment in target.authoredInputs) explicitInputs.set(name, assignment.value);
    final descriptor = target.descriptor;
    final nextBp = try if (descriptor is SubAssemblyDescriptor) {
      descriptor.buildWithContext(explicitInputs, SubAssemblyEvalContext(flexible: true,
        jointOverrides: mergedOverrides));
    } else {
      descriptor.build(explicitInputs, target.resolvedHost);
    };
    final nextHash = nextBp.hash();
    _ = registry;

    final nextBase:Array<ResolvedOccurrence> = [];
    for (occ in assembly.resolved) {
      if (occ.isPatternInstance) continue;
      if (occ.id == occId) nextBase.push(occ.withJointOverrides(mergedOverrides, nextBp, nextHash));
      else nextBase.push(occ);
    }
    final diagScratch:Array<ComponentDiagnostic> = [];
    final expanded = if (assembly.patterns.length > 0) {
      AssemblyPatternExpander.expandPatterns(nextBase, assembly.patterns, diagScratch);
    } else {
      final byId = Map<String, ResolvedOccurrence>();
      for (occ in nextBase) byId.set(occ.id, occ);
      {resolved: nextBase, byId: byId};
    };
    return Ok(EvaluatedAssembly({
      name: assembly.name,
      lengthUnit: assembly.lengthUnit,
      source: assembly.source,
      document: assembly.document,
      uses: [for (u in assembly.uses) u],
      params: [for (p in assembly.params) p],
      variants: [for (v in assembly.variants) v],
      resolved: expanded.resolved,
      unresolved: [for (u in assembly.unresolved) u],
      mates: [for (m in assembly.mates) m],
      couples: [for (c in assembly.couples) c],
      connections: [for (c in assembly.connections) c],
      bomItems: [for (b in assembly.bomItems) b],
      ports: [for (p in assembly.ports) p],
      patterns: [for (pat in assembly.patterns) pat],
      diagnostics: [for (d in assembly.diagnostics) d],
      authoredPoses: assembly.authoredPosesById,
      restPoses: assembly.restPosesById,
      rigidChildren: assembly.rigidChildrenById,
      resolvedPortFrames: assembly.resolvedPortFramesByOcc,
      constraintDiagnosis: assembly.constraintDiagnosis,
      freeDofs: assembly.freeDofs,
      movableOccurrences: [for (id in assembly.movableOccurrences) id],
      pendingTopologyMates: [for (id in assembly.pendingTopologyMates) id],
      inferredJoints: [for (j in assembly.inferredJoints) j]
    }));
  }

  internal static function expandPatterns(baseResolved:ReadonlyArray<ResolvedOccurrence>,
      patterns:ReadonlyArray<BlueprintPattern>, diagnostics:Array<ComponentDiagnostic>):{
        resolved:Array<ResolvedOccurrence>,
        byId:Map<String, ResolvedOccurrence>
      } return AssemblyPatternExpander.expandPatterns(baseResolved, patterns, diagnostics);
}
