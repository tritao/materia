package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintPattern;
import componentkit.Blueprint.BlueprintPatternKind;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDescriptor.ComponentSourceKind;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import kinematicskit.AssemblyConstraintSolver;
import kinematicskit.AssemblyMateInference.InferredMateJoint;
import kinematicskit.solve.ConstraintDiagnosis.DiagnosisReport;
import projectkit.authoring.ComponentAssembly.AssemblyBomItem;
import projectkit.authoring.ComponentAssembly.AssemblyConnection;
import projectkit.authoring.ComponentAssembly.AssemblyCoupleInput;
import projectkit.authoring.ComponentAssembly.AssemblyCoupling;
import projectkit.authoring.ComponentAssembly.AssemblyCouplingTerm;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.AssemblyMateInput;
import projectkit.authoring.ComponentAssembly.AssemblyParam;
import projectkit.authoring.ComponentAssembly.AssemblyPatternInput;
import projectkit.authoring.ComponentAssembly.AssemblyPromotedPort;
import projectkit.authoring.ComponentAssembly.AssemblySchemaInput;
import projectkit.authoring.ComponentAssembly.AssemblyUse;
import projectkit.authoring.ComponentAssembly.AssemblyVariant;
import projectkit.authoring.ComponentAssembly.AuthoredAssignment;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentAssembly.UnresolvedOccurrence;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Value;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.Hxon;

private typedef SolvePassParams = {
  final authoredResolved:ReadonlyArray<ResolvedOccurrence>;
  final mates:ReadonlyArray<AssemblyMate>;
  final lengthUnit:String;
  final occOffsets:Map<String, Int>;
  final extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>;
  final patterns:ReadonlyArray<BlueprintPattern>;
  final diagnostics:Array<ComponentDiagnostic>;
}

private typedef SolvePassResult = {
  final resolved:Array<ResolvedOccurrence>;
  final resolvedById:Map<String, ResolvedOccurrence>;
  final restPoses:Map<String, BlueprintPose>;
  final rigidChildren:Map<String, Array<String>>;
  final constraintDiagnosis:Null<DiagnosisReport>;
  final freeDofs:Int;
  final movableOccurrences:Array<String>;
  final pendingTopologyMates:Array<String>;
  final inferredJoints:Array<InferredMateJoint>;
}

internal typedef BuiltConstraintMateMeta = {
  final ownerId:String;
  final offset:Int;
  final mateKey:String;
  final explicitValue:Bool;
  final isKinematic:Bool;
  final isGeometric:Bool;
}

internal typedef BuiltConstraintSystem = {
  final bodies:Array<ConstraintBody>;
  final mates:Array<ConstraintMate>;
  final metaBySolverId:Map<String, BuiltConstraintMateMeta>;
}

private struct SubAssemblyEvalContext {
  public final activeSubAssemblies:ReadonlyArray<String> = [];
  public final flexible:Bool = false;
  public final jointOverrides:Null<Map<String, Float>> = null;
}

private class SubAssemblyDescriptor extends ComponentDescriptor {
  final describeImpl:(Map<String, Value>, SubAssemblyEvalContext) -> InterfaceState;
  final buildImpl:(Map<String, Value>, SubAssemblyEvalContext) -> Result<Blueprint, String>;

  public function new(meta:ComponentMeta, inputs:Array<InputSpec>,
      escaping buildImpl:(Map<String, Value>, SubAssemblyEvalContext) -> Result<Blueprint, String>,
      escaping describeImpl:(Map<String, Value>, SubAssemblyEvalContext) -> InterfaceState) {
    super(meta, inputs, [],
      (resolved, _) -> buildImpl(resolved, SubAssemblyEvalContext()),
      (resolved, _) -> describeImpl(resolved, SubAssemblyEvalContext()));
    this.buildImpl = buildImpl;
    this.describeImpl = describeImpl;
  }

  public function describeWithContext(authored:Map<String, Value>,
      context:SubAssemblyEvalContext):InterfaceState {
    return describeImpl(mergeInputDefaults(authored), context);
  }

  public function buildWithContext(authored:Map<String, Value>,
      context:SubAssemblyEvalContext):Result<Blueprint, String> {
    final resolved = mergeInputDefaults(authored);
    for (spec in inputs) {
      if (spec.required && !resolved.exists(spec.name))
        return Err('Component $id missing required input "${spec.name}"');
    }
    return buildImpl(resolved, context);
  }

  function mergeInputDefaults(authored:Map<String, Value>):Map<String, Value> {
    final merged = Map<String, Value>();
    for (spec in inputs) {
      if (spec.defaultValue != null) merged.set(spec.name, spec.defaultValue);
    }
    for (key => value in authored) merged.set(key, value);
    return merged;
  }
}

/**
 * Pure-data assembly evaluation, sub-assembly compilation, forward kinematics,
 * port/mate/connection validation, and uniform parameter inspection.
 */
internal class ComponentAssemblyEval {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;

  internal static function open(source:String, registry:ComponentRegistry,
      ?activeSubAssemblies:ReadonlyArray<String>):Result<EvaluatedAssembly, String> {
    final subAssemblyStack:ReadonlyArray<String> = activeSubAssemblies ?? [];
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];
    for (child in root.children) {
      if (child.kind == "mate" && child.labels.length > 1)
        return Err('Wrong label count for mate: expected 0 or 1, found ${child.labels.length}');
    }
    final pathFn = ComponentAssemblyEdits.blockPaths();
    final ctx = ComponentAssembly.context();
    final bound = try Hxon.bindDocument<AssemblySchemaInput>(doc, ComponentAssembly.schema(), ctx, pathFn);
    final input = bound.value;

    final blocksByKind = Map<String, Array<Block>>();
    for (child in root.children) {
      var list = blocksByKind.get(child.kind);
      if (list == null) {
        list = [];
        blocksByKind.set(child.kind, list);
      }
      list.push(child);
    }

    final assemblyName = input.header.labels[0];
    final lengthUnit = input.length_unit;

    final diagnostics:Array<ComponentDiagnostic> = [];
    final uses:Array<AssemblyUse> = [];
    final usesByAlias = Map<String, AssemblyUse>();
    final useErrors = Map<String, ComponentDiagnostic>();
    final params:Array<AssemblyParam> = [];
    final paramNames = Map<String, Bool>();
    final variants:Array<AssemblyVariant> = [];
    final variantsById = Map<String, AssemblyVariant>();

    // Pass 1: collect `use`, `param`, and `variant` declarations.
    final useBlocks = blocksByKind.get("use") ?? [];
    for (i in 0...input.use.length) {
      final useInput = input.use[i];
      final block = useBlocks[i];
      final alias = useInput.header.labels[0];
      if (alias.trim() == "") {
        diagnostics.push(ComponentDiagnostic("assembly.invalidUse", "", "Empty use alias", Error, block.start));
        continue;
      }
      final compText = useInput.component;
      final pkgText = useInput.pkg;
      final versionText = useInput.version;
      final shaText = useInput.sha256;

      if (usesByAlias.exists(alias)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicateUse", alias,
          'Duplicate use alias "$alias"', Error, block.start));
        continue;
      }
      var componentId = "";
      var resolveDiag:Null<ComponentDiagnostic> = null;
      if ((compText == null || compText.trim() == "") && (pkgText == null || pkgText.trim() == "")) {
        resolveDiag = ComponentDiagnostic("assembly.useMissingComponent", alias,
          'use "$alias" must specify "component" or "package"', Error, block.start);
      } else if (compText != null && pkgText != null && compText != pkgText) {
        componentId = compText;
        resolveDiag = ComponentDiagnostic("assembly.useConflict", alias,
          'use "$alias" specifies conflicting component "$compText" and package "$pkgText"', Error, block.start);
      } else {
        componentId = (compText != null && compText.trim() != "") ? compText : (pkgText ?? "");
      }

      var descriptor:Null<ComponentDescriptor> = null;
      if (resolveDiag == null) {
        final pin = (versionText != null && versionText.trim() != "") ? versionText : null;
        switch registry.resolve(componentId, pin) {
          case Ok(found):
            descriptor = found;
          case Err(reason):
            resolveDiag = ComponentDiagnostic("assembly.missingPackage", alias, reason, Warning, block.start);
        }
      }
      if (resolveDiag != null) {
        diagnostics.push(resolveDiag);
        useErrors.set(alias, resolveDiag);
      }
      final useEntry = AssemblyUse(alias, componentId, versionText, shaText, descriptor, block.start);
      uses.push(useEntry);
      usesByAlias.set(alias, useEntry);
    }

    final paramBlocks = blocksByKind.get("param") ?? [];
    for (i in 0...input.param.length) {
      final paramInput = input.param[i];
      final block = paramBlocks[i];
      final name = paramInput.header.labels[0];
      if (paramNames.exists(name)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicateParam", name,
          'Duplicate param "$name"', Error, block.start));
        continue;
      }
      paramNames.set(name, true);
      final valField = block.field("value");
      final prefix = bound.key(block) ?? pathFn(block);
      final value:Null<Value> = valField == null ? null : switch bound.model.resolve(prefix + ".value") {
        case Ok(v): v;
        case Err(_): null;
      };
      final formula = valField != null && !ComponentAssemblyEdits.isLiteral(valField.expression);
      params.push(AssemblyParam(name, value, paramInput.export, formula, valField?.text(), block.start,
        paramInput.header.id));
    }

    final variantBlocks = blocksByKind.get("variant") ?? [];
    for (i in 0...input.variant.length) {
      final variantInput = input.variant[i];
      final block = variantBlocks[i];
      final id = variantInput.header.id ?? ("at_" + block.start);
      if (variantInput.header.id == null) {
        diagnostics.push(ComponentDiagnostic("assembly.missingId", id,
          'Variant "${variantInput.header.labels[0]}" is missing an #id', Error, block.start));
      }
      final sets = collectAssignments(block, "set", bound, id, diagnostics);
      final variant = AssemblyVariant(id, variantInput.header.labels[0], variantInput.of, sets, block.start);
      variants.push(variant);
      variantsById.set(id, variant);
    }

    // Pass 2: evaluate every `component` occurrence.
    final resolved:Array<ResolvedOccurrence> = [];
    final unresolved:Array<UnresolvedOccurrence> = [];
    final resolvedById = Map<String, ResolvedOccurrence>();
    final unresolvedById = Map<String, UnresolvedOccurrence>();
    final occOffsets = Map<String, Int>();
    final compBlocks = blocksByKind.get("component") ?? [];

    for (i in 0...input.component.length) {
      final comp = input.component[i];
      final block = compBlocks[i];
      final id = comp.header.id ?? ("at_" + block.start);
      occOffsets.set(id, block.start);
      if (comp.header.id == null) {
        diagnostics.push(ComponentDiagnostic("assembly.missingId", id,
          'Component "${comp.header.labels[0]}" is missing an #id', Error, block.start));
      }
      final label = comp.header.labels[0];
      final alias = comp.of;
      final rawVariant = comp.variant;
      final variantId = (rawVariant != null && rawVariant.trim() != "") ? rawVariant : null;
      final explicitPose = hasAuthoredPose(block);
      final pose = BlueprintPose.fromEulerDeg(comp.x.amount, comp.y.amount, comp.z.amount, comp.yaw.amount,
        comp.pitch.amount, comp.roll.amount);
      final authoredInputs = collectAssignments(block, "set", bound, id, diagnostics);
      final hostInputs = collectAssignments(block, "host", bound, id, diagnostics);

      final occDiagnostics:Array<ComponentDiagnostic> = [];

      // Validate variant reference if present.
      var linkedVariant:Null<AssemblyVariant> = null;
      if (variantId != null) {
        linkedVariant = variantsById.get(variantId);
        if (linkedVariant == null) {
          final d = ComponentDiagnostic("assembly.missingVariant", id,
            'Component #$id references missing variant "$variantId"', Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
        } else if (linkedVariant.alias != alias) {
          final d = ComponentDiagnostic("assembly.variantMismatch", id,
            'Component #$id ("$alias") cannot use variant #$variantId ("${linkedVariant.alias}")', Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
          linkedVariant = null;
        }
      }

      final useEntry = usesByAlias.get(alias);
      if (useEntry == null) {
        final diag = ComponentDiagnostic("assembly.unknownAlias", id,
          'Component #$id references undeclared use alias "$alias"', Error, block.start);
        diagnostics.push(diag);
        final u = UnresolvedOccurrence({
          id: id,
          label: label,
          alias: alias,
          componentId: null,
          version: null,
          variantId: variantId,
          pose: pose,
          authoredInputs: authoredInputs,
          hostInputs: hostInputs,
          diagnostic: diag
        });
        unresolved.push(u);
        unresolvedById.set(id, u);
        continue;
      }

      final rawDescriptor = useEntry.descriptor;
      if (rawDescriptor == null) {
        final cause = useErrors.get(alias);
        final diag = ComponentDiagnostic(cause?.code ?? "assembly.missingPackage", id,
          cause?.message ?? 'Missing component "${useEntry.componentId}"', cause?.severity ?? Warning, block.start);
        diagnostics.push(diag);
        final u = UnresolvedOccurrence({
          id: id,
          label: label,
          alias: alias,
          componentId: useEntry.componentId,
          version: useEntry.version,
          variantId: variantId,
          pose: pose,
          authoredInputs: authoredInputs,
          hostInputs: hostInputs,
          diagnostic: diag
        });
        unresolved.push(u);
        unresolvedById.set(id, u);
        continue;
      }
      final descriptor:ComponentDescriptor = rawDescriptor;

      // Check for unknown authored inputs on occurrence or variant.
      for (name => assignment in authoredInputs) {
        if (descriptor.input(name) == null) {
          final d = ComponentDiagnostic("assembly.unknownInput", id,
            'Unknown input "$name" for component "${descriptor.id}" on #$id', Warning, assignment.offset);
          occDiagnostics.push(d);
          diagnostics.push(d);
        }
      }

      // Unified ADR-006 precedence: occurrence `set` > variant `set` > dynamic describe() default > static default.
      final explicitInputs = Map<String, Value>();
      for (spec in descriptor.inputs) {
        final chosen:Null<Value> = authoredInputs.get(spec.name)?.value
          ?? linkedVariant?.authoredInputs?.get(spec.name)?.value;
        if (chosen != null) explicitInputs.set(spec.name, chosen);
      }

      final resolvedHost = Map<String, Value>();
      for (name => assignment in hostInputs) resolvedHost.set(name, assignment.value);

      final isFlexible = comp.flexible;
      final jointOverrides = parseJointOverrides(comp.joint_overrides, id, block.start, diagnostics);
      if (isFlexible && descriptor.sourceKind != ComponentSourceKind.Assembly) {
        final d = ComponentDiagnostic("assembly.flexibleNonAssembly", id,
          'Component #$id sets flexible = true but "${descriptor.id}" is not a sub-assembly', Warning, block.start);
        occDiagnostics.push(d);
        diagnostics.push(d);
      }

      final subContext = SubAssemblyEvalContext(activeSubAssemblies: subAssemblyStack,
        flexible: isFlexible,
        jointOverrides: isFlexible ? jointOverrides : null);
      final interfaceState = if (descriptor is SubAssemblyDescriptor) {
        descriptor.describeWithContext(explicitInputs, subContext);
      } else {
        descriptor.describe(explicitInputs, resolvedHost);
      };
      final resolvedInputs = Map<String, Value>();
      for (spec in descriptor.inputs) {
        final chosen:Null<Value> = explicitInputs.get(spec.name) ?? interfaceState.controls.get(spec.name)?.defaultValue
          ?? spec.defaultValue;
        if (chosen != null) resolvedInputs.set(spec.name, chosen);
      }
      for (finding in interfaceState.findings) {
        final attributed = ComponentDiagnostic(finding.code, finding.id == "" ? id : finding.id, finding.message,
          finding.severity, finding.offset ?? block.start);
        occDiagnostics.push(attributed);
        diagnostics.push(attributed);
      }

      var blueprint:Null<Blueprint> = null;
      var hash:Null<String> = null;
      final buildResult = if (descriptor is SubAssemblyDescriptor) {
        descriptor.buildWithContext(explicitInputs, subContext);
      } else {
        descriptor.build(explicitInputs, resolvedHost);
      };
      switch buildResult {
        case Ok(bp):
          blueprint = bp;
          hash = bp.hash();
          for (finding in bp.findings) {
            final attributed = ComponentDiagnostic(finding.code, finding.id == "" ? id : finding.id,
              finding.message, finding.severity, finding.offset ?? block.start);
            occDiagnostics.push(attributed);
            diagnostics.push(attributed);
          }
        case Err(reason):
          final code = reason.contains("Circular sub-assembly") ? "assembly.circularReference" : "assembly.buildFailed";
          final d = ComponentDiagnostic(code, id, reason, Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
      }

      final occ = ResolvedOccurrence({
        id: id,
        label: label,
        alias: alias,
        componentId: descriptor.id,
        version: descriptor.version,
        sourceKind: descriptor.sourceKind,
        variantId: variantId,
        pose: pose,
        descriptor: descriptor,
        authoredInputs: authoredInputs,
        resolvedInputs: resolvedInputs,
        hostInputs: hostInputs,
        resolvedHost: resolvedHost,
        interfaceState: interfaceState,
        blueprint: blueprint,
        hash: hash,
        diagnostics: occDiagnostics,
        hasExplicitPose: explicitPose,
        grounded: comp.grounded,
        flexible: isFlexible,
        jointOverrides: jointOverrides
      });
      resolved.push(occ);
      resolvedById.set(id, occ);
    }

    // Pass 3: evaluate `mate`, `connection`, `bomItem`, and collect promoted `port` specs.
    final mates:Array<AssemblyMate> = [];
    final connections:Array<AssemblyConnection> = [];
    final bomItems:Array<AssemblyBomItem> = [];
    final pendingPorts:Array<{name:String, target:String, offset:Int}> = [];

    final mateBlocks = blocksByKind.get("mate") ?? [];
    for (i in 0...input.mate.length) {
      final mate = input.mate[i];
      final block = mateBlocks[i];
      final mateLabel = mate.header.labels.length > 0 ? mate.header.labels[0] : "";
      final ownerId = mate.header.id ?? (if (mateLabel.trim() != "") mateLabel else mate.to);
      validatePortRef(mate.from, "mate", ownerId, block.start, resolvedById, unresolvedById, diagnostics);
      validatePortRef(mate.to, "mate", ownerId, block.start, resolvedById, unresolvedById, diagnostics);
      final parsedAxis = parseMateAxis(mate.axis, ownerId, block.start, diagnostics);
      final mateAlign = parseMateAlign(mate.align, ownerId, block.start, diagnostics);
      final mateRoll = resolveMateNumber(mate.roll, "roll", "angle", ownerId, block.start, diagnostics) ?? 0.0;
      final parsedOffset = parseMateOffset(mate, ownerId, block.start, diagnostics);
      final normKind = mate.kind.trim().toLowerCase();
      final expectedDim:Null<String> = switch normKind {
        case "prismatic", "distance", "planar": "length";
        case "revolute", "continuous", "angle": "angle";
        default: null;
      };
      final minVal = resolveMateNumber(mate.min, "min", expectedDim, ownerId, block.start, diagnostics);
      final maxVal = resolveMateNumber(mate.max, "max", expectedDim, ownerId, block.start, diagnostics);
      final rawVal = resolveMateNumber(mate.value, "value", expectedDim, ownerId, block.start, diagnostics);
      final rawHome = resolveMateNumber(mate.home, "home", expectedDim, ownerId, block.start, diagnostics);
      final distanceVal = resolveMateNumber(mate.distance, "distance", "length", ownerId, block.start, diagnostics);
      final angleVal = resolveMateNumber(mate.angle, "angle", "angle", ownerId, block.start, diagnostics);
      final value = rawVal ?? 0.0;
      final home = rawHome ?? 0.0;
      final explicitAlign = mate.align != null && mate.align.trim() != "";
      final explicitValue = rawVal != null;
      if (normKind == "distance" && distanceVal != null && distanceVal < -1e-9) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateValue", ownerId,
          'Mate "$ownerId" distance ($distanceVal) must be non-negative', Error, block.start));
      }

      if (minVal != null && maxVal != null && minVal > maxVal) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateLimits", ownerId,
          'Mate "$ownerId" has min ($minVal) > max ($maxVal)', Error, block.start));
      } else if (rawHome != null
        && ((minVal != null && home < minVal - 1e-9) || (maxVal != null && home > maxVal + 1e-9))) {
        final loStr = minVal != null ? '$minVal' : "-inf";
        final hiStr = maxVal != null ? '$maxVal' : "+inf";
        diagnostics.push(ComponentDiagnostic("assembly.mateHomeOutOfRange", ownerId,
          'Mate "$ownerId" home ($home) is outside limits [$loStr, $hiStr]', Warning, block.start));
      }
      mates.push(AssemblyMate(mate.header.id, mateLabel, mate.from, mate.to, mate.kind, block.start,
        parsedAxis.text, parsedAxis.x, parsedAxis.y, parsedAxis.z, minVal, maxVal, value, home, mateAlign, mateRoll,
        parsedOffset.x, parsedOffset.y, parsedOffset.z, distanceVal, angleVal, explicitAlign, explicitValue));
    }

    final coupleBlocks = blocksByKind.get("couple") ?? [];
    final couples = parseAndValidateCouples(input.couple, coupleBlocks, mates, diagnostics);
    final evaluatedMates = evaluateCouples(mates, couples);
    checkKinematicMateLimits(evaluatedMates, diagnostics);

    final connBlocks = blocksByKind.get("connection") ?? [];
    for (i in 0...input.connection.length) {
      final conn = input.connection[i];
      final block = connBlocks[i];
      final connLabel = conn.header.labels[0];
      final length = conn.length?.amount;
      final ownerId = conn.header.id ?? connLabel;
      if (conn.kind.trim() == "") {
        diagnostics.push(ComponentDiagnostic("assembly.invalidConnection", ownerId,
          'Connection "$connLabel" must specify a non-empty service kind', Error, block.start));
      }
      if (length != null && (!Math.isFinite(length) || length <= 0.0)) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidConnection", ownerId,
          'Connection "$connLabel" length must be positive', Error, block.start));
      }
      validateConnectionEndpoint(conn.from, conn.kind, ownerId, block.start, resolvedById, unresolvedById, diagnostics);
      validateConnectionEndpoint(conn.to, conn.kind, ownerId, block.start, resolvedById, unresolvedById, diagnostics);
      connections.push(AssemblyConnection(conn.header.id, connLabel, conn.kind, conn.from, conn.to, conn.spec,
        length, block.start));
    }

    final bomBlocks = blocksByKind.get("bomItem") ?? [];
    for (i in 0...input.bomItem.length) {
      final bom = input.bomItem[i];
      final block = bomBlocks[i];
      final desc = bom.header.labels[0];
      final rawForOcc = bom.forOccurrence;
      final forOccurrence = (rawForOcc != null && rawForOcc.trim() != "") ? rawForOcc.trim() : null;
      final ownerId = bom.header.id ?? desc;
      if (bom.partNumber.trim() == "") {
        diagnostics.push(ComponentDiagnostic("assembly.invalidBomItem", ownerId,
          'bomItem "$desc" must specify a non-empty partNumber', Error, block.start));
      }
      if (!Math.isFinite(bom.quantity) || bom.quantity <= 0.0) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidBomItem", ownerId,
          'bomItem "$desc" quantity must be positive', Error, block.start));
      }
      if (forOccurrence != null && !resolvedById.exists(forOccurrence) && !unresolvedById.exists(forOccurrence)) {
        diagnostics.push(ComponentDiagnostic("assembly.bomItemMissingOccurrence", ownerId,
          'bomItem "$desc" references unknown occurrence #$forOccurrence', Error, block.start));
      }
      bomItems.push(AssemblyBomItem(bom.header.id, desc, bom.partNumber, bom.quantity, bom.unit, bom.category,
        bom.manufacturer, forOccurrence, block.start));
    }

    final portBlocks = blocksByKind.get("port") ?? [];
    for (i in 0...input.port.length) {
      final port = input.port[i];
      final block = portBlocks[i];
      pendingPorts.push({name: port.header.labels[0], target: port.target, offset: block.start});
    }

    final patternBlocks = blocksByKind.get("pattern") ?? [];
    final patterns = parsePatterns(input.pattern, patternBlocks, resolvedById, unresolvedById, diagnostics);

    // Pass 4: solve mates (O(N) fast path for open-tree fixed/kinematic assemblies; unified
    // numerical AssemblyConstraintSolver for geometric mates, multi-mate occurrences, or closed loops).
    final authoredPoses = Map<String, BlueprintPose>();
    for (occ in resolved) authoredPoses.set(occ.id, occ.pose);

    final solvedPass = solveAssemblyPass({
      authoredResolved: resolved,
      mates: evaluatedMates,
      lengthUnit: lengthUnit,
      occOffsets: occOffsets,
      extraPortFrames: null,
      patterns: patterns,
      diagnostics: diagnostics
    });

    final ports:Array<AssemblyPromotedPort> = [];
    for (p in pendingPorts) {
      final promoted = resolvePromotedPort(p.name, p.target, p.offset, solvedPass.resolvedById, unresolvedById,
        diagnostics, null);
      ports.push(AssemblyPromotedPort(p.name, p.target, promoted, p.offset));
    }

    return Ok(EvaluatedAssembly({
      name: assemblyName,
      lengthUnit: lengthUnit,
      source: source,
      document: doc,
      uses: uses,
      params: params,
      variants: variants,
      resolved: solvedPass.resolved,
      unresolved: unresolved,
      mates: evaluatedMates,
      couples: couples,
      connections: connections,
      bomItems: bomItems,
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

    final solvedPass = solveAssemblyPass({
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
      final promoted = resolvePromotedPort(p.name, p.target, p.offset, solvedPass.resolvedById,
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

  static function solveAssemblyPass(params:SolvePassParams):SolvePassResult {
    final resolved = params.authoredResolved;
    final mates = params.mates;
    final extraPorts = params.extraPortFrames;
    final diagnostics = params.diagnostics;

    final resolvedById = Map<String, ResolvedOccurrence>();
    for (occ in resolved) resolvedById.set(occ.id, occ);

    final pendingTopologyMates = collectPendingTopologyMates(resolvedById, mates, extraPorts);
    final restPoses = Map<String, BlueprintPose>();
    var rigidChildren = Map<String, Array<String>>();
    var constraintDiagnosis:Null<DiagnosisReport> = null;
    var freeDofs = 0;
    var movableOccurrences:Array<String> = [];
    var inferredJoints:Array<InferredMateJoint> = [];
    var finalResolved:Array<ResolvedOccurrence> = [];

    if (needsGeneralSolver(resolved, mates, extraPorts)) {
      final generalResult = solveGeneralMates(resolved, mates, params.lengthUnit, diagnostics, extraPorts);
      constraintDiagnosis = generalResult.diagnosis;
      freeDofs = generalResult.freeDofs;
      movableOccurrences = generalResult.movableOccurrences;
      inferredJoints = generalResult.inferredJoints;
      for (occ in resolved) {
        final solvedPose = generalResult.poses.get(occ.id) ?? occ.pose;
        restPoses.set(occ.id, solvedPose);
        final updated = occ.withPose(solvedPose);
        finalResolved.push(updated);
        resolvedById.set(updated.id, updated);
      }
    } else {
      final rigidResult = solveRigidMates(resolved, mates, params.occOffsets, diagnostics, extraPorts);
      rigidChildren = rigidResult.rigidChildren;
      final rigidResolved:Array<ResolvedOccurrence> = [];
      for (occ in resolved) {
        final solvedPose = rigidResult.poses.get(occ.id) ?? occ.pose;
        restPoses.set(occ.id, solvedPose);
        final updated = occ.withPose(solvedPose);
        rigidResolved.push(updated);
        resolvedById.set(updated.id, updated);
      }

      var hasActiveKinematic = false;
      for (m in mates) {
        if (m.isKinematic() && m.value != 0.0) {
          hasActiveKinematic = true;
          break;
        }
      }

      finalResolved = if (!hasActiveKinematic) {
        rigidResolved;
      } else {
        final shiftedPoses = applyKinematicMates(rigidResolved, mates, restPoses, null, rigidResult.rigidChildren,
          extraPorts);
        final updatedList:Array<ResolvedOccurrence> = [];
        for (occ in rigidResolved) {
          final nextPose = shiftedPoses.get(occ.id) ?? occ.pose;
          final updatedOcc = occ.withPose(nextPose);
          updatedList.push(updatedOcc);
          resolvedById.set(updatedOcc.id, updatedOcc);
        }
        updatedList;
      };
    }

    final expanded = if (params.patterns.length > 0) {
      expandPatterns(finalResolved, params.patterns, diagnostics);
    } else {
      {resolved: finalResolved, byId: resolvedById};
    };

    return {
      resolved: expanded.resolved,
      resolvedById: expanded.byId,
      restPoses: restPoses,
      rigidChildren: rigidChildren,
      constraintDiagnosis: constraintDiagnosis,
      freeDofs: freeDofs,
      movableOccurrences: movableOccurrences,
      pendingTopologyMates: pendingTopologyMates,
      inferredJoints: inferredJoints
    };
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
      final toOcc = occurrenceIdFromPortRef(mate.to);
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

    final nextMates = evaluateCouples(overriddenMates, assembly.couples);
    checkKinematicMateLimits(nextMates, nextDiagnostics);

    final extraPorts = assembly.resolvedPortFramesByOcc;
    final baseResolved = [for (occ in assembly.resolved) if (!occ.isPatternInstance) occ];
    var nextConstraintDiagnosis = assembly.constraintDiagnosis;
    var nextFreeDofs = assembly.freeDofs;
    var nextMovable:Array<String> = [for (id in assembly.movableOccurrences) id];
    var nextInferred:Array<InferredMateJoint> = [for (j in assembly.inferredJoints) j];
    final nextPoses = if (needsGeneralSolver(baseResolved, nextMates, extraPorts)) {
      final generalResult = solveGeneralMates(baseResolved, nextMates, assembly.lengthUnit, nextDiagnostics,
        extraPorts);
      nextConstraintDiagnosis = generalResult.diagnosis;
      nextFreeDofs = generalResult.freeDofs;
      nextMovable = generalResult.movableOccurrences;
      nextInferred = generalResult.inferredJoints;
      generalResult.poses;
    } else {
      applyKinematicMates(baseResolved, nextMates, assembly.restPosesById, null, assembly.rigidChildrenById,
        extraPorts);
    };
    final shiftedBase:Array<ResolvedOccurrence> = [];
    for (occ in baseResolved) {
      final pose = nextPoses.get(occ.id) ?? occ.pose;
      shiftedBase.push(occ.withPose(pose));
    }
    final expanded = if (assembly.patterns.length > 0) {
      expandPatterns(shiftedBase, assembly.patterns, nextDiagnostics);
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
      final resolvedPort = resolvePromotedPort(p.name, p.target, p.offset, nextResolvedById,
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
      ?label:String):Result<ComponentDescriptor, String> {
    final trimmedId = id.trim();
    if (trimmedId == "") return Err("Sub-assembly component ID must not be empty");
    final trimmedVersion = version.trim();
    if (trimmedVersion == "") return Err('Sub-assembly "$trimmedId" version must not be empty');

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err('Sub-assembly "$trimmedId": expected one assembly root block');
    final root = doc.roots[0];
    final pathFn = ComponentAssemblyEdits.blockPaths();
    final bound = try Hxon.bindDocument<AssemblySchemaInput>(doc, ComponentAssembly.schema(),
      ComponentAssembly.context(), pathFn);

    final allParams:Array<{
      name:String,
      exported:Bool,
      value:Null<Value>,
      hasValueField:Bool
    }> = [];
    final seenNames = Map<String, Bool>();
    final paramBlocks = [for (child in root.children) if (child.kind == "param") child];
    for (i in 0...bound.value.param.length) {
      final param = bound.value.param[i];
      if (param.header.labels.length != 1) continue;
      final block = paramBlocks[i];
      final name = param.header.labels[0];
      if (seenNames.exists(name)) return Err('Sub-assembly "$trimmedId" declares duplicate param "$name"');
      seenNames.set(name, true);
      final prefix = bound.key(block) ?? pathFn(block);
      final valField = block.field("value");
      final val:Null<Value> = valField == null ? null : switch bound.model.resolve(prefix + ".value") {
        case Ok(v): v;
        case Err(_): null;
      };
      allParams.push({
        name: name,
        exported: param.export,
        value: val,
        hasValueField: valField != null
      });
    }

    final hasExplicitExport = allParams.exists(p -> p.exported);
    final exposed = hasExplicitExport ? [for (p in allParams) if (p.exported) p] : allParams;

    final inputSpecs:Array<InputSpec> = [];
    final dimensionsByParam = Map<String, String>();
    for (entry in exposed) {
      var inputType = "Any";
      var defaultValue:Null<Value> = null;
      var unit:Null<String> = null;
      if (entry.value != null) {
        switch entry.value {
          case Number(amount, dim) if (dim != ""):
            inputType = "quantity:" + dim;
            defaultValue = Number(amount, dim);
            unit = ComponentAssembly.canonicalUnit(dim);
            dimensionsByParam.set(entry.name, dim);
          case Number(amount, _):
            inputType = "Float";
            defaultValue = Number(amount, "");
          case Text(text):
            inputType = "String";
            defaultValue = Text(text);
          case Boolean(flag):
            inputType = "Bool";
            defaultValue = Boolean(flag);
          case Nil:
            inputType = "Any";
            defaultValue = null;
          case other:
            inputType = "Any";
            defaultValue = other;
        }
      }
      final required = !entry.hasValueField;
      inputSpecs.push(InputSpec(entry.name, inputType, defaultValue, unit, ParameterHints(), "", required));
    }

    final displayLabel = if (label != null && label.trim() != "") label.trim()
      else if (root.labels.length > 0 && root.labels[0].trim() != "") root.labels[0].trim() else trimmedId;
    final stackKey = trimmedId + "@" + trimmedVersion;

    function describeFn(inputs:Map<String, Value>, context:SubAssemblyEvalContext):InterfaceState {
      final controls = Map<String, FieldControl>();
      for (spec in inputSpecs) controls.set(spec.name, FieldControl(spec.hints, true, true, spec.defaultValue));

      final activeSubAssemblies = context.activeSubAssemblies;
      if (activeSubAssemblies.contains(stackKey)) {
        final cyclePath = activeSubAssemblies.concat([stackKey]).join(" -> ");
        return InterfaceState(controls, [
          ComponentDiagnostic("assembly.circularReference", trimmedId,
            'Circular sub-assembly reference detected: $cyclePath', Error)
        ]);
      }
      if (activeSubAssemblies.length >= MAX_SUBASSEMBLY_DEPTH) {
        return InterfaceState(controls, [
          ComponentDiagnostic("assembly.circularReference", trimmedId,
            'Circular sub-assembly depth limit ($MAX_SUBASSEMBLY_DEPTH) exceeded at $stackKey', Error)
        ]);
      }

      final nextStack = activeSubAssemblies.concat([stackKey]);

      final effectiveSource = switch ComponentAssemblyEdits.applyParamsWithDimensions(source, inputs,
        dimensionsByParam) {
          case Ok(s): s;
          case Err(reason):
            return InterfaceState(controls, [
              ComponentDiagnostic("assembly.invalidSubAssemblyParams", trimmedId, reason, Error)
            ]);
        };
      return switch open(effectiveSource, registry, nextStack) {
        case Ok(evaluated):
          InterfaceState(controls, [for (d in evaluated.diagnostics) d]);
        case Err(reason):
          InterfaceState(controls, [
            ComponentDiagnostic("assembly.subAssemblyEvalFailed", trimmedId, reason, Error)
          ]);
      };
    }

    function buildFn(inputs:Map<String, Value>, context:SubAssemblyEvalContext):Result<Blueprint, String> {
      final activeSubAssemblies = context.activeSubAssemblies;
      if (activeSubAssemblies.contains(stackKey)) {
        final cyclePath = activeSubAssemblies.concat([stackKey]).join(" -> ");
        return Err('Circular sub-assembly reference detected: $cyclePath');
      }
      if (activeSubAssemblies.length >= MAX_SUBASSEMBLY_DEPTH) {
        return Err('Circular sub-assembly depth limit ($MAX_SUBASSEMBLY_DEPTH) exceeded at $stackKey');
      }

      final nextStack = activeSubAssemblies.concat([stackKey]);

      final effectiveSource = try ComponentAssemblyEdits.applyParamsWithDimensions(source, inputs, dimensionsByParam);
      var evaluated = try open(effectiveSource, registry, nextStack);
      for (diag in evaluated.diagnostics) {
        if (diag.code == "assembly.circularReference" || diag.message.contains("Circular sub-assembly")) {
          return Err(diag.message);
        }
      }
      final rawOverrides = context.jointOverrides;
      if (rawOverrides != null) {
        final overrides = Map<String, Float>();
        var hasOverrides = false;
        for (k => v in rawOverrides) {
          if (Math.isFinite(v)) {
            overrides.set(k, v);
            hasOverrides = true;
          }
        }
        if (hasOverrides) {
          evaluated = try evaluated.withJointValues(overrides, registry);
        }
      }
      return Ok(evaluated.toBlueprint(trimmedId, trimmedVersion, null, context.flexible));
    }

    return Ok(SubAssemblyDescriptor({
      id: trimmedId,
      label: displayLabel,
      version: trimmedVersion,
      sourceKind: ComponentSourceKind.Assembly
    },
      inputSpecs, buildFn, describeFn));
  }

  internal static function registerSubAssembly(registry:ComponentRegistry, id:String, version:String, source:String,
      ?label:String):Result<ComponentDescriptor, String> {
    final descriptor = try asDescriptor(id, version, source, registry, label);
    _ = try registry.register(descriptor);
    return Ok(descriptor);
  }

  /**
   * Topological BFS rigid port-to-port mate solver for occurrences that omit an explicit pose.
   *
   * - Wave 1 seeds every occurrence with `hasExplicitPose == true` at its authored pose and solves
   *   connected un-posed occurrences via `child.pose = parent.pose * parent.portB * invert(child.portA)`.
   * - Wave 2 seeds remaining in-degree 0 roots at their default identity pose and propagates BFS.
   * - Wave 3 emits `assembly.rigidMateCycle` diagnostics for any ungrounded cycle without looping.
   * - Conflicting redundant fixed mates on an auto-solved occurrence emit `assembly.overConstrainedMate`.
   * - Explicit authored poses are never overwritten.
   */
  static function solveRigidMates(resolved:ReadonlyArray<ResolvedOccurrence>, mates:ReadonlyArray<AssemblyMate>,
      occOffsets:Map<String, Int>, diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):{
        poses:Map<String, BlueprintPose>,
        rigidChildren:Map<String, Array<String>>
      } {
    final poses = Map<String, BlueprintPose>();
    final rigidChildren = Map<String, Array<String>>();
    final occById = Map<String, ResolvedOccurrence>();
    for (occ in resolved) {
      occById.set(occ.id, occ);
      poses.set(occ.id, occ.pose);
    }

    final edges:Array<{
      mateIndex:Int,
      mate:AssemblyMate,
      fromOcc:String,
      toOcc:String,
      fromPose:BlueprintPose,
      toPose:BlueprintPose,
      alignPose:BlueprintPose,
      fixed:Bool
    }> = [];
    final adj = Map<String, Array<{
      mateIndex:Int,
      mate:AssemblyMate,
      fromOcc:String,
      toOcc:String,
      neighbor:String,
      myPort:BlueprintPose,
      neighborPort:BlueprintPose,
      alignPose:BlueprintPose,
      fixed:Bool,
      reversed:Bool
    }>>();

    function addAdj(owner:String, entry:{
      mateIndex:Int,
      mate:AssemblyMate,
      fromOcc:String,
      toOcc:String,
      neighbor:String,
      myPort:BlueprintPose,
      neighborPort:BlueprintPose,
      alignPose:BlueprintPose,
      fixed:Bool,
      reversed:Bool
    }):Void {
      var list = adj.get(owner);
      if (list == null) {
        list = [];
        adj.set(owner, list);
      }
      list.push(entry);
    }

    for (i in 0...mates.length) {
      final m = mates[i];
      final normKind = m.kind.trim().toLowerCase();
      final isFixed = normKind == "fixed";
      final isKin = m.isKinematic();
      if (!isFixed && !isKin) continue;
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fromOcc = occById.get(f.occId);
      final toOcc = occById.get(t.occId);
      if (fromOcc == null || toOcc == null) continue;
      final fromPortPose = resolvedLocalPortPose(fromOcc, f.portName, extraPortFrames);
      final toPortPose = resolvedLocalPortPose(toOcc, t.portName, extraPortFrames);
      if (fromPortPose == null || toPortPose == null) continue;
      final alignPose = mateAlignmentPose(m);

      edges.push({
        mateIndex: i,
        mate: m,
        fromOcc: f.occId,
        toOcc: t.occId,
        fromPose: fromPortPose,
        toPose: toPortPose,
        alignPose: alignPose,
        fixed: isFixed
      });
      addAdj(f.occId, {
        mateIndex: i,
        mate: m,
        fromOcc: f.occId,
        toOcc: t.occId,
        neighbor: t.occId,
        myPort: fromPortPose,
        neighborPort: toPortPose,
        alignPose: alignPose,
        fixed: isFixed,
        reversed: false
      });
      if (isFixed) {
        addAdj(t.occId, {
          mateIndex: i,
          mate: m,
          fromOcc: f.occId,
          toOcc: t.occId,
          neighbor: f.occId,
          myPort: toPortPose,
          neighborPort: fromPortPose,
          alignPose: alignPose.invert(),
          fixed: true,
          reversed: true
        });
      }
    }

    if (edges.length == 0) return {poses: poses, rigidChildren: rigidChildren};

    final solved = Map<String, Bool>();
    final solvedViaReverse = Map<String, Bool>();
    final usedMate = Map<Int, Bool>();

    function recordRigidChild(parentId:String, childId:String):Void {
      var list = rigidChildren.get(parentId);
      if (list == null) {
        list = [];
        rigidChildren.set(parentId, list);
      }
      if (!list.contains(childId)) list.push(childId);
    }

    function runBfs(seeds:Array<String>):Void {
      final expanded:Array<String> = [];
      final queue:Array<String> = [];
      for (id in seeds) {
        final occ = occById.get(id);
        if (occ == null || solved.exists(id)) continue;
        solved.set(id, true);
        poses.set(id, occ.pose);
        queue.push(id);
        expanded.push(id);
      }

      // Pass A: prioritize forward (from -> to) mates before reversed fixed mates so explicit-override
      // downstream children never override a parent -> child solve regardless of declaration order.
      var head = 0;
      while (head < queue.length) {
        final curId = queue[head++];
        final curPose = poses.get(curId);
        if (curPose == null) continue;
        final steps = adj.get(curId);
        if (steps == null) continue;
        for (step in steps) {
          if (step.reversed) continue;
          final nbId = step.neighbor;
          if (!solved.exists(nbId)) {
            final nbPose = curPose.compose(step.myPort).compose(step.alignPose).compose(step.neighborPort.invert());
            poses.set(nbId, nbPose);
            solved.set(nbId, true);
            usedMate.set(step.mateIndex, true);
            recordRigidChild(curId, nbId);
            queue.push(nbId);
            expanded.push(nbId);
          }
        }
      }

      // Pass B: solve any remaining connected occurrences via reversed fixed mates (and propagate forward).
      final revQueue = [for (id in expanded) id];
      var revHead = 0;
      while (revHead < revQueue.length) {
        final curId = revQueue[revHead++];
        final curPose = poses.get(curId);
        if (curPose == null) continue;
        final steps = adj.get(curId);
        if (steps == null) continue;
        for (step in steps) {
          final nbId = step.neighbor;
          if (!solved.exists(nbId)) {
            final nbPose = curPose.compose(step.myPort).compose(step.alignPose).compose(step.neighborPort.invert());
            poses.set(nbId, nbPose);
            solved.set(nbId, true);
            if (step.reversed) solvedViaReverse.set(nbId, true);
            usedMate.set(step.mateIndex, true);
            recordRigidChild(curId, nbId);
            revQueue.push(nbId);
          }
        }
      }
    }

    // Wave 1: seed occurrences that are grounded or explicitly author a pose (unless grounded == false).
    final explicitSeeds = [
      for (occ in resolved)
        if (occ.grounded == true || (occ.grounded == null && occ.hasExplicitPose)) occ.id
    ];
    runBfs(explicitSeeds);

    // Wave 2: seed remaining ungrounded roots (in-degree 0 in the unsolved mate subgraph) at identity.
    final inDeg = Map<String, Int>();
    for (edge in edges) {
      if (!solved.exists(edge.fromOcc) && !solved.exists(edge.toOcc)) {
        inDeg.set(edge.toOcc, (inDeg.get(edge.toOcc) ?? 0) + 1);
      }
    }
    final rootSeeds = [for (occ in resolved) if (!solved.exists(occ.id) && (inDeg.get(occ.id) ?? 0) == 0) occ.id];
    runBfs(rootSeeds);

    // Check unused fixed mates for genuine over-constraints on auto-solved occurrences.
    // A mate whose `to` occurrence explicitly authors its own pose is an intentional override
    // unless `from` was itself solved in reverse (two reversed mates competing to place `from`).
    for (edge in edges) {
      if (!edge.fixed || usedMate.exists(edge.mateIndex)) continue;
      if (!solved.exists(edge.fromOcc) || !solved.exists(edge.toOcc)) continue;
      final fromOcc = occById.get(edge.fromOcc);
      final toOcc = occById.get(edge.toOcc);
      if (fromOcc == null || toOcc == null) continue;
      final constrainsTarget = !toOcc.hasExplicitPose
        || (!fromOcc.hasExplicitPose && solvedViaReverse.exists(edge.fromOcc));
      if (!constrainsTarget) continue;
      final fromPose = poses.get(edge.fromOcc);
      final toPose = poses.get(edge.toOcc);
      if (fromPose == null || toPose == null) continue;
      final worldA = fromPose.compose(edge.fromPose).compose(edge.alignPose);
      final worldB = toPose.compose(edge.toPose);
      if (!worldA.closeTo(worldB)) {
        final ownerId = edge.mate.id ?? (if (edge.mate.label.trim() != "") edge.mate.label else edge.toOcc);
        diagnostics.push(ComponentDiagnostic("assembly.overConstrainedMate", ownerId,
          'Fixed mate "$ownerId" conflicts with already-solved rigid pose between #${edge.fromOcc} and #${edge.toOcc}',
          Warning, edge.mate.offset));
      }
    }

    // Wave 3: any occurrence still unsolved is blocked by an ungrounded rigid mate cycle.
    for (occ in resolved) {
      if (!solved.exists(occ.id)) {
        poses.set(occ.id, occ.pose);
        diagnostics.push(ComponentDiagnostic("assembly.rigidMateCycle", occ.id,
          'Occurrence #${occ.id} is part of an ungrounded rigid mate cycle and has no explicit pose', Error,
          occOffsets.get(occ.id)));
      }
    }

    return {poses: poses, rigidChildren: rigidChildren};
  }

  internal static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>, ?rigidChildren:Map<String, Array<String>>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Map<String, BlueprintPose> {
    final poses = Map<String, BlueprintPose>();
    final occById = Map<String, ResolvedOccurrence>();
    final occIndex = Map<String, Int>();
    for (i in 0...resolved.length) {
      final occ = resolved[i];
      occById.set(occ.id, occ);
      occIndex.set(occ.id, i);
      poses.set(occ.id, restPoses?.get(occ.id) ?? occ.pose);
    }

    function effectiveValue(mate:AssemblyMate, toOcc:String):Float {
      if (jointOverrides != null) {
        if (mate.id != null && jointOverrides.exists(mate.id)) return jointOverrides.get(mate.id) ?? mate.value;
        if (jointOverrides.exists(toOcc)) return jointOverrides.get(toOcc) ?? mate.value;
        if (mate.label.trim() != "" && jointOverrides.exists(mate.label))
          return jointOverrides.get(mate.label) ?? mate.value;
      }
      return mate.value;
    }

    // Build directed mate graph (fromOcc -> toOcc) for topological ordering and downstream propagation.
    final childrenByOcc = Map<String, Array<String>>();
    final inDegree = Map<String, Int>();
    for (occ in resolved) inDegree.set(occ.id, 0);

    final parsedMates:Array<{
      mate:AssemblyMate,
      index:Int,
      fromOcc:String,
      fromPort:String,
      toOcc:String,
      toPort:String
    }> = [];
    var hasActive = false;
    for (i in 0...mates.length) {
      final m = mates[i];
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      if (!occById.exists(f.occId) || !occById.exists(t.occId)) continue;
      parsedMates.push({
        mate: m,
        index: i,
        fromOcc: f.occId,
        fromPort: f.portName,
        toOcc: t.occId,
        toPort: t.portName
      });
      // If a fixed mate was solved in reverse (toOcc -> fromOcc) during rigid mate solving,
      // orient its downstream propagation edge along the solved parent -> child direction.
      final reversedFixed = !m.isKinematic() && rigidChildren != null
        && (rigidChildren.get(t.occId)?.contains(f.occId) == true);
      final edgeParent = reversedFixed ? t.occId : f.occId;
      final edgeChild = reversedFixed ? f.occId : t.occId;
      var list = childrenByOcc.get(edgeParent);
      if (list == null) {
        list = [];
        childrenByOcc.set(edgeParent, list);
      }
      if (!list.contains(edgeChild)) {
        list.push(edgeChild);
        inDegree.set(edgeChild, (inDegree.get(edgeChild) ?? 0) + 1);
      }
      if (m.isKinematic() && effectiveValue(m, t.occId) != 0.0) hasActive = true;
    }
    if (!hasActive) return poses;

    // Kahn's topological sort for deterministic parent-before-child evaluation.
    final topoRank = Map<String, Int>();
    final queue:Array<String> = [];
    for (occ in resolved) {
      if ((inDegree.get(occ.id) ?? 0) == 0) queue.push(occ.id);
    }
    var head = 0;
    var rank = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      topoRank.set(cur, rank++);
      final kids = childrenByOcc.get(cur);
      if (kids == null) continue;
      for (kid in kids) {
        final nextDeg = (inDegree.get(kid) ?? 0) - 1;
        inDegree.set(kid, nextDeg);
        if (nextDeg == 0) queue.push(kid);
      }
    }
    for (occ in resolved) {
      if (!topoRank.exists(occ.id)) topoRank.set(occ.id, rank++);
    }

    parsedMates.sort((a, b) -> {
      final ra = topoRank.get(a.fromOcc) ?? 0;
      final rb = topoRank.get(b.fromOcc) ?? 0;
      if (ra != rb) return ra < rb ? -1 : 1;
      return if (a.index < b.index) -1 else if (a.index > b.index) 1 else 0;
    });

    for (entry in parsedMates) {
      final mate = entry.mate;
      if (!mate.isKinematic()) continue;
      final q = effectiveValue(mate, entry.toOcc);
      if (!Math.isFinite(q) || q == 0.0) continue;

      final parentOcc = occById.get(entry.fromOcc);
      final childOcc = occById.get(entry.toOcc);
      final parentPose = poses.get(entry.fromOcc);
      final childPose = poses.get(entry.toOcc);
      if (parentOcc == null || childOcc == null || parentPose == null || childPose == null) continue;

      final jointFrame = resolveJointFrame(parentOcc, entry.fromPort, parentPose, childOcc, entry.toPort, childPose,
        extraPortFrames);
      final w = jointFrame.transformVector(mate.axisX, mate.axisY, mate.axisZ);
      final wLen = Math.sqrt(w.x * w.x + w.y * w.y + w.z * w.z);
      if (wLen <= 1e-9) continue;
      final ux = w.x / wLen;
      final uy = w.y / wLen;
      final uz = w.z / wLen;

      final normKind = mate.kind.trim().toLowerCase();
      final delta:BlueprintPose = if (normKind == "prismatic") {
        BlueprintPose.translate(ux * q, uy * q, uz * q);
      } else {
        BlueprintPose.rotationAroundAxisDeg(jointFrame.ox, jointFrame.oy, jointFrame.oz, ux, uy, uz, q);
      };

      // Propagate rigid transform to child and all downstream occurrences in its kinematic subtree.
      final subtree = collectDownstream(entry.toOcc, entry.fromOcc, childrenByOcc);
      for (id in subtree) {
        final existing = poses.get(id);
        if (existing != null) poses.set(id, delta.compose(existing));
      }
    }

    return poses;
  }

  static function collectAssignments(parent:Block, childKind:String, bound:Binding<AssemblySchemaInput>,
      ownerId:String, diagnostics:Array<ComponentDiagnostic>):Map<String, AuthoredAssignment> {
    final map = Map<String, AuthoredAssignment>();
    for (child in parent.children) {
      if (child.kind != childKind || child.labels.length != 1) continue;
      final name = child.labels[0];
      if (map.exists(name)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicate" + (childKind == "set" ? "Set" : "Host"), ownerId,
          'Duplicate $childKind "$name" on #$ownerId', Error, child.start));
        continue;
      }
      final valField = child.field("value");
      if (valField == null) continue;
      final prefix = bound.key(child) ?? bound.path(child);
      final value = switch bound.model.resolve(prefix + ".value") {
        case Ok(v): v;
        case Err(_): Value.Nil;
      };
      final formula = !ComponentAssemblyEdits.isLiteral(valField.expression);
      map.set(name, AuthoredAssignment(name, value, valField.text(), formula, child.start));
    }
    return map;
  }

  static function hasAuthoredPose(block:Block):Bool {
    return block.field("x") != null || block.field("y") != null || block.field("z") != null
      || block.field("yaw") != null || block.field("pitch") != null || block.field("roll") != null;
  }

  static function resolvedLocalPortPose(occ:ResolvedOccurrence, portName:String,
      extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>):Null<BlueprintPose> {
    final port = occ.blueprint?.port(portName);
    if (port != null) {
      if (port.anchor is DatumFrame(pose)) return pose;
    }
    return extraPortFrames?.get(occ.id)?.get(portName);
  }

  static function validatePortRef(ref:String, ownerKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(ComponentDiagnostic('assembly.invalid$ownerKind', ownerId,
        'Invalid port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve mates to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(ComponentDiagnostic("assembly.mateMissingOccurrence", ownerId,
        'Port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint != null && occ.blueprint.port(parsed.portName) == null) {
      diagnostics.push(ComponentDiagnostic("assembly.mateMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
    }
  }

  static function validateConnectionEndpoint(ref:String, connKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidConnection", ownerId,
        'Invalid connection port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve connections to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(ComponentDiagnostic("assembly.connectionMissingOccurrence", ownerId,
        'Connection port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint == null) return;
    final port = occ.blueprint.port(parsed.portName);
    if (port == null) {
      diagnostics.push(ComponentDiagnostic("assembly.connectionMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
      return;
    }
    if (connKind.trim() == "") return;
    final declaredDomain = portServiceDomain(port);
    if (declaredDomain != null) {
      if (!domainMatches(connKind, declaredDomain)) {
        diagnostics.push(ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
          'Connection kind "$connKind" is incompatible with port "$ref" service domain "$declaredDomain"', Error,
          offset));
      }
    } else if (port.kind.trim() != "" && !domainMatches(connKind, port.kind)) {
      diagnostics.push(ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
        'Connection kind "$connKind" is incompatible with port "$ref" kind "${port.kind}"', Error, offset));
    }
  }

  static function portServiceDomain(port:BlueprintPort):Null<String> {
    for (key in ["service", "domain", "serviceDomain", "connectionKind"]) {
      switch port.metadata.get(key) {
        case Text(s) if (s.trim() != ""):
          return s.trim();
        default:
      }
    }
    return null;
  }

  static function domainMatches(connKind:String, candidate:String):Bool {
    final a = connKind.trim().toLowerCase();
    final b = candidate.trim().toLowerCase();
    if (a == "" || b == "") return true;
    if (a == b) return true;
    if (b.endsWith("." + a) || a.endsWith("." + b)) return true;
    if (a.startsWith(b + ".") || b.startsWith(a + ".")) return true;
    final aSplit = a.splitOnce(".");
    if (aSplit != null && aSplit.before != "") {
      final aRoot = aSplit.before;
      if (b == aRoot || b.endsWith("." + aRoot)) return true;
    }
    return false;
  }

  internal static function resolvePromotedPort(name:String, target:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Null<BlueprintPort> {
    final parsed = splitPortRef(target);
    if (parsed == null) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPort", name,
        'Invalid promoted port target "$target" (expected "<occurrenceId>.<portName>")', Error, offset));
      return null;
    }
    if (unresolvedById.exists(parsed.occId)) return null;
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(ComponentDiagnostic("assembly.portMissingOccurrence", name,
        'Promoted port "$name" references unknown occurrence #${parsed.occId}', Error, offset));
      return null;
    }
    if (occ.blueprint == null) return null;
    final childPort = occ.blueprint.port(parsed.portName);
    if (childPort == null) {
      diagnostics.push(ComponentDiagnostic("assembly.portMissingTarget", name,
        'Promoted port "$name": occurrence #${parsed.occId} has no port "${parsed.portName}"', Error, offset));
      return null;
    }
    final anchor:PortAnchor = switch childPort.anchor {
      case DatumFrame(localPose): DatumFrame(occ.pose.compose(localPose));
      case TopologyAnchor(sel):
        final resolvedLocal = extraPortFrames?.get(occ.id)?.get(parsed.portName);
        resolvedLocal != null
          ? DatumFrame(occ.pose.compose(resolvedLocal))
          : TopologyAnchor(TopologySelector(occ.id, sel.kind, sel.selector));
    };
    final meta = Map<String, Value>();
    for (k => v in childPort.metadata) meta.set(k, v);
    meta.set("promotedFrom", Text(target));
    return BlueprintPort(name, childPort.kind, anchor, meta);
  }

  internal static function occurrenceIdFromPortRef(ref:String):Null<String> {
    final parsed = splitPortRef(ref);
    return parsed?.occId;
  }

  internal static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.splitOnce(".");
    if (pair == null || pair.before == "" || pair.after == "") return null;
    final occId = pair.before.trim();
    final portName = pair.after.trim();
    if (occId == "" || portName == "" || portName.contains(".")) return null;
    return {occId: occId, portName: portName};
  }

  static function jsonNumber(raw:JsonValue):Null<{amount:Float, dim:String}> {
    return switch raw {
      case Number(n): {amount: n, dim: ""};
      case Integer(n): {amount: n.toFloat(), dim: ""};
      case Object(entries):
        var count = 0;
        for (_ in entries) count++;
        if (count != 2) return null;
        final amountVal = raw.field("amount");
        final dimVal = raw.field("dimension");
        if (amountVal == null || dimVal == null) return null;
        final amount:Null<Float> = switch amountVal {
          case Number(n): n;
          case Integer(n): n.toFloat();
          default: null;
        };
        final dim:Null<String> = switch dimVal {
          case Text(d): d;
          default: null;
        };
        amount == null || dim == null ? null : {amount: amount, dim: dim};
      default: null;
    };
  }

  static function parseMateAlign(raw:Null<String>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):String {
    if (raw == null) return "coincident";
    final norm = raw.trim().toLowerCase();
    return switch norm {
      case "coincident": "coincident";
      case "face_to_face": "face_to_face";
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateAlign", ownerId,
          'Invalid mate align "$raw" (expected "coincident" or "face_to_face")', Error, offset));
        "coincident";
    };
  }

  static function parseMateOffset(mate:AssemblyMateInput, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):{
        x:Float,
        y:Float,
        z:Float
      } {
    var ox = 0.0;
    var oy = 0.0;
    var oz = 0.0;
    final raw = mate.offset;
    if (raw != null && !raw.match(JsonValue.Null)) {
      final scalar = jsonNumber(raw);
      if (scalar != null) {
        if (!Math.isFinite(scalar.amount)) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
            'Mate "$ownerId" offset must be finite', Error, offset));
        } else {
          if (scalar.dim != "" && scalar.dim != "length") {
            diagnostics.push(ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
              'Mate "$ownerId" field "offset" has incompatible unit dimension "${scalar.dim}" (expected "length")',
              Error, offset));
          }
          oz += scalar.amount;
        }
      } else {
        switch raw {
          case List(items) if (items.length == 3):
            final vals:Array<Float> = [];
            for (item in items) {
              final num = jsonNumber(item);
              if (num != null && Math.isFinite(num.amount)) {
                if (num.dim != "" && num.dim != "length") {
                  diagnostics.push(ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
                    'Mate "$ownerId" field "offset" component has incompatible unit dimension "${num.dim}" (expected "length")',
                    Error, offset));
                }
                vals.push(num.amount);
              }
            }
            if (vals.length != 3) {
              diagnostics.push(ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
                'Mate "$ownerId" offset 3-vector must contain 3 finite lengths', Error, offset));
            } else {
              ox += vals[0];
              oy += vals[1];
              oz += vals[2];
            }
          default:
            diagnostics.push(ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
              'Mate "$ownerId" offset must be a length (along +Z) or 3-vector [dx, dy, dz]', Error, offset));
        }
      }
    }
    final oxField = resolveMateNumber(mate.offsetX, "offsetX", "length", ownerId, offset, diagnostics);
    final oyField = resolveMateNumber(mate.offsetY, "offsetY", "length", ownerId, offset, diagnostics);
    final ozField = resolveMateNumber(mate.offsetZ, "offsetZ", "length", ownerId, offset, diagnostics);
    if (oxField != null) ox += oxField;
    if (oyField != null) oy += oyField;
    if (ozField != null) oz += ozField;
    return {x: ox, y: oy, z: oz};
  }

  static function mateAlignmentPose(mate:AssemblyMate):BlueprintPose {
    final flip = mate.align == "face_to_face";
    if (!flip && mate.roll == 0.0 && mate.offsetX == 0.0 && mate.offsetY == 0.0 && mate.offsetZ == 0.0) {
      return BlueprintPose.identity();
    }
    final rad = mate.roll * Math.PI / 180.0;
    final rawC = Math.cos(rad);
    final rawS = Math.sin(rad);
    final c = Math.abs(rawC) < 1e-15 ? 0.0 : rawC;
    final s = Math.abs(rawS) < 1e-15 ? 0.0 : rawS;
    if (flip) {
      return BlueprintPose(mate.offsetX, mate.offsetY, mate.offsetZ,
        c, s, 0.0,
        s, -c, 0.0,
        0.0, 0.0, -1.0);
    }
    return BlueprintPose(mate.offsetX, mate.offsetY, mate.offsetZ,
      c, s, 0.0,
      -s, c, 0.0,
      0.0, 0.0, 1.0);
  }

  static function parseMateAxis(raw:Null<JsonValue>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):{
        text:String,
        x:Float,
        y:Float,
        z:Float
      } {
    final fallback = {text: "z", x: 0.0, y: 0.0, z: 1.0};
    if (raw == null || raw.match(JsonValue.Null)) return fallback;
    return switch raw {
      case Text(text):
        final norm = text.trim().toLowerCase();
        switch norm {
          case "x", "+x": {text: "x", x: 1.0, y: 0.0, z: 0.0};
          case "-x": {text: "-x", x: -1.0, y: 0.0, z: 0.0};
          case "y", "+y": {text: "y", x: 0.0, y: 1.0, z: 0.0};
          case "-y": {text: "-y", x: 0.0, y: -1.0, z: 0.0};
          case "z", "+z": {text: "z", x: 0.0, y: 0.0, z: 1.0};
          case "-z": {text: "-z", x: 0.0, y: 0.0, z: -1.0};
          default:
            diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
              'Invalid mate axis "$text" (expected "x", "y", "z", "-x", "-y", "-z", or 3-vector)', Error, offset));
            fallback;
        }
      case List(items) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          final num = jsonNumber(item);
          if (num != null && Math.isFinite(num.amount)) nums.push(num.amount);
        }
        if (nums.length != 3) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must contain 3 finite numbers', Error, offset));
          return fallback;
        }
        final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
        if (len <= 1e-9) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must be non-zero', Error, offset));
          return fallback;
        }
        final ux = nums[0] / len;
        final uy = nums[1] / len;
        final uz = nums[2] / len;
        {
          text: '[${ComponentAssemblyEdits.formatNumber(ux)}, ${ComponentAssemblyEdits.formatNumber(uy)}, ${ComponentAssemblyEdits.formatNumber(uz)}]',
          x: ux,
          y: uy,
          z: uz
        };
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
          'Mate "$ownerId" axis must be an axis string ("x".."z") or 3-vector', Error, offset));
        fallback;
    };
  }

  static function resolveMateNumber(raw:Null<JsonValue>, key:String, expectedDim:Null<String>, ownerId:String,
      offset:Int, diagnostics:Array<ComponentDiagnostic>):Null<Float> {
    if (raw == null || raw.match(JsonValue.Null)) return null;
    final num = jsonNumber(raw);
    if (num == null) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidMateValue", ownerId,
        'Mate "$ownerId" field "$key" must be a number', Error, offset));
      return null;
    }
    if (!Math.isFinite(num.amount)) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidMateValue", ownerId,
        'Mate "$ownerId" field "$key" must be a finite number', Error, offset));
      return null;
    }
    if (num.dim != "" && expectedDim != null && num.dim != expectedDim) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
        'Mate "$ownerId" field "$key" has incompatible unit dimension "${num.dim}" (expected "$expectedDim")', Error,
        offset));
    }
    return num.amount;
  }

  static function resolveJointFrame(parentOcc:ResolvedOccurrence, fromPortName:String, parentPose:BlueprintPose,
      childOcc:ResolvedOccurrence, toPortName:String, childPose:BlueprintPose,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):BlueprintPose {
    final localFrom = resolvedLocalPortPose(parentOcc, fromPortName, extraPortFrames);
    if (localFrom != null) return parentPose.compose(localFrom);
    final localTo = resolvedLocalPortPose(childOcc, toPortName, extraPortFrames);
    if (localTo != null) return childPose.compose(localTo);
    return BlueprintPose(childPose.ox, childPose.oy, childPose.oz,
      parentPose.xx, parentPose.xy, parentPose.xz,
      parentPose.yx, parentPose.yy, parentPose.yz,
      parentPose.zx, parentPose.zy, parentPose.zz);
  }

  static function collectDownstream(startOcc:String, parentOcc:String,
      childrenByOcc:Map<String, Array<String>>):Array<String> {
    final visited = Map<String, Bool>();
    final out:Array<String> = [];
    visited.set(parentOcc, true);
    if (!visited.exists(startOcc)) {
      visited.set(startOcc, true);
      out.push(startOcc);
    }
    var head = 0;
    while (head < out.length) {
      final cur = out[head++];
      final kids = childrenByOcc.get(cur);
      if (kids == null) continue;
      for (kid in kids) {
        if (!visited.exists(kid)) {
          visited.set(kid, true);
          out.push(kid);
        }
      }
    }
    return out;
  }

  static function mateOwnerId(m:AssemblyMate):String {
    if (m.id != null) return m.id;
    if (m.label.trim() != "") return m.label;
    return m.to;
  }

  static function collectPendingTopologyMates(resolvedById:Map<String, ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Array<String> {
    final pending:Array<String> = [];
    for (m in mates) {
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null) continue;
      final fromPort = resolvedById.get(f.occId)?.blueprint?.port(f.portName);
      final toPort = resolvedById.get(t.occId)?.blueprint?.port(t.portName);
      final fromPending = fromPort != null && fromPort.anchor.match(TopologyAnchor(_))
        && extraPortFrames?.get(f.occId)?.get(f.portName) == null;
      final toPending = toPort != null && toPort.anchor.match(TopologyAnchor(_))
        && extraPortFrames?.get(t.occId)?.get(t.portName) == null;
      if (fromPending || toPending) {
        final ownerId = mateOwnerId(m);
        if (!pending.contains(ownerId)) pending.push(ownerId);
      }
    }
    return pending;
  }

  static function needsGeneralSolver(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Bool {
    if (mates.length == 0) return false;
    final occById = Map<String, ResolvedOccurrence>();
    final groundedNode = Map<String, Bool>();
    var hasExplicitGrounded = false;
    for (occ in resolved) {
      occById.set(occ.id, occ);
      if (occ.grounded != null) hasExplicitGrounded = true;
      if (occ.grounded == true) groundedNode.set(occ.id, true);
    }

    // Collect valid resolved-frame mates; any geometric mate immediately activates the numerical solver.
    final edges:Array<{u:String, v:String, kinematic:Bool}> = [];
    for (m in mates) {
      final kind = ConstraintMateKind.parse(m.kind);
      if (kind == null) continue;
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fromOcc = occById.get(f.occId);
      final toOcc = occById.get(t.occId);
      if (fromOcc == null || toOcc == null) continue;
      if (resolvedLocalPortPose(fromOcc, f.portName, extraPortFrames) == null
        || resolvedLocalPortPose(toOcc, t.portName, extraPortFrames) == null) {
        continue;
      }

      if (m.isGeometric()) return true;
      final u = groundedNode.exists(f.occId) ? "__WORLD__" : f.occId;
      final v = groundedNode.exists(t.occId) ? "__WORLD__" : t.occId;
      edges.push({u: u, v: v, kinematic: m.isKinematic()});
    }

    if (edges.length == 0) return false;

    // Contract all grounded occurrences into __WORLD__: an edge belongs to a closed loop (either a body cycle
    // or a dual-grounded bridge) iff removing it leaves its endpoints still connected (it is not a bridge).
    function isNonBridge(skipIndex:Int):Bool {
      final target = edges[skipIndex];
      if (target.u == target.v) return true;
      final visited = Map<String, Bool>();
      final queue = [target.u];
      visited.set(target.u, true);
      var head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        for (i in 0...edges.length) {
          if (i == skipIndex) continue;
          final e = edges[i];
          final nb:Null<String> = if (e.u == cur) e.v else if (e.v == cur) e.u else null;
          if (nb == null) continue;
          if (nb == target.v) return true;
          if (!visited.exists(nb)) {
            visited.set(nb, true);
            queue.push(nb);
          }
        }
      }
      return false;
    }

    for (i in 0...edges.length) {
      if ((edges[i].kinematic || hasExplicitGrounded) && isNonBridge(i)) return true;
    }
    return false;
  }

  internal static function buildConstraintSystem(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>,
      useCurrentPoses:Bool):BuiltConstraintSystem {
    final occById = Map<String, ResolvedOccurrence>();
    for (occ in resolved) occById.set(occ.id, occ);

    final seedPoses:Null<Map<String, BlueprintPose>> = if (useCurrentPoses) {
      null;
    } else {
      final seedDiag:Array<ComponentDiagnostic> = [];
      final seedOffsets = Map<String, Int>();
      solveRigidMates(resolved, mates, seedOffsets, seedDiag, extraPortFrames).poses;
    };

    // Determine grounding per occurrence: explicit `grounded` wins; otherwise explicit pose acts as grounded seed.
    final isGrounded = Map<String, Bool>();
    for (occ in resolved) {
      final g = if (occ.grounded == true) true
        else if (occ.grounded == false) false
        else occ.hasExplicitPose;
      isGrounded.set(occ.id, g);
    }

    // Collect valid resolved-port mates and assign unique solver IDs.
    final constraintMates:Array<ConstraintMate> = [];
    final metaBySolverId = Map<String, BuiltConstraintMateMeta>();
    final usedIds = Map<String, Bool>();
    final adj = Map<String, Array<String>>();
    final inDeg = Map<String, Int>();

    function pushAdj(u:String, v:String):Void {
      var list = adj.get(u);
      if (list == null) {
        list = [];
        adj.set(u, list);
      }
      if (!list.contains(v)) list.push(v);
    }

    for (i in 0...mates.length) {
      final m = mates[i];
      final kind = ConstraintMateKind.parse(m.kind);
      if (kind == null) continue;
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fromOcc = occById.get(f.occId);
      final toOcc = occById.get(t.occId);
      if (fromOcc == null || toOcc == null) continue;
      if (resolvedLocalPortPose(fromOcc, f.portName, extraPortFrames) == null
        || resolvedLocalPortPose(toOcc, t.portName, extraPortFrames) == null) {
        continue;
      }

      final ownerId = mateOwnerId(m);
      final solverId = usedIds.exists(ownerId) ? '${ownerId}#${i}' : ownerId;
      usedIds.set(solverId, true);
      metaBySolverId.set(solverId, {
        ownerId: ownerId,
        offset: m.offset,
        mateKey: mateCanonicalKey(m),
        explicitValue: m.explicitValue,
        isKinematic: m.isKinematic(),
        isGeometric: m.isGeometric()
      });

      pushAdj(f.occId, t.occId);
      pushAdj(t.occId, f.occId);
      inDeg.set(t.occId, (inDeg.get(t.occId) ?? 0) + 1);

      final alignForSolver:Null<String> = if (kind == ConstraintMateKind.Planar || kind == ConstraintMateKind.Coaxial
        || kind == ConstraintMateKind.Parallel) {
          m.explicitAlign ? m.align : null;
        } else {
        m.align;
      };

      constraintMates.push({
        id: solverId,
        fromBody: f.occId,
        fromPort: f.portName,
        toBody: t.occId,
        toPort: t.portName,
        kind: kind,
        align: alignForSolver,
        rollDeg: m.roll,
        offsetX: m.offsetX,
        offsetY: m.offsetY,
        offsetZ: m.offsetZ,
        distance: m.distance,
        angleDeg: m.angle,
        axis: Vec3(m.axisX, m.axisY, m.axisZ),
        min: m.min,
        max: m.max,
        value: m.value,
        driven: m.explicitValue
      });
    }

    // Fallback grounding for connected mated components where no occurrence is grounded and at least one
    // left `grounded` unspecified (matching `solveRigidMates` Wave 2).
    final visited = Map<String, Bool>();
    for (occ in resolved) {
      if (visited.exists(occ.id) || !adj.exists(occ.id)) continue;
      final comp:Array<String> = [];
      final queue = [occ.id];
      visited.set(occ.id, true);
      var head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        comp.push(cur);
        final neighbors = adj.get(cur);
        if (neighbors == null) continue;
        for (nb in neighbors) {
          if (!visited.exists(nb)) {
            visited.set(nb, true);
            queue.push(nb);
          }
        }
      }
      var hasGroundedInComp = false;
      for (id in comp) {
        if (isGrounded.get(id) == true) {
          hasGroundedInComp = true;
          break;
        }
      }
      if (!hasGroundedInComp) {
        var anchor:Null<String> = null;
        for (id in comp) {
          final cOcc = occById.get(id);
          if (cOcc != null && cOcc.grounded == null && (inDeg.get(id) ?? 0) == 0) {
            anchor = id;
            break;
          }
        }
        if (anchor == null) {
          for (id in comp) {
            final cOcc = occById.get(id);
            if (cOcc != null && cOcc.grounded == null) {
              anchor = id;
              break;
            }
          }
        }
        if (anchor != null) isGrounded.set(anchor, true);
      }
    }

    final bodies:Array<ConstraintBody> = [];
    for (occ in resolved) {
      if (occ.isPatternInstance) continue;
      final ports = Map<String, Transform3>();
      final extraOccPorts = extraPortFrames?.get(occ.id);
      if (extraOccPorts != null) {
        for (portName => localPose in extraOccPorts) {
          ports.set(portName, localPose.toTransform3());
        }
      }
      final bp = occ.blueprint;
      if (bp != null) {
        for (port in bp.ports) {
          if (port.anchor is DatumFrame(localPose)) {
            ports.set(port.name, localPose.toTransform3());
          }
        }
      }
      final seedPose = seedPoses?.get(occ.id) ?? occ.pose;
      bodies.push({
        id: occ.id,
        initialPose: seedPose.toTransform3(),
        grounded: isGrounded.get(occ.id) == true,
        ports: ports
      });
    }

    return {
      bodies: bodies,
      mates: constraintMates,
      metaBySolverId: metaBySolverId
    };
  }

  static function solveGeneralMates(resolved:ReadonlyArray<ResolvedOccurrence>, mates:ReadonlyArray<AssemblyMate>,
      lengthUnit:String, diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):{
        poses:Map<String, BlueprintPose>,
        diagnosis:Null<DiagnosisReport>,
        freeDofs:Int,
        movableOccurrences:Array<String>,
        inferredJoints:Array<InferredMateJoint>
      } {
    final built = buildConstraintSystem(resolved, mates, extraPortFrames, false);
    final metaBySolverId = built.metaBySolverId;
    final solveResult = AssemblyConstraintSolver.solve(built.bodies, built.mates, {lengthUnit: lengthUnit});
    final solvedPoses = Map<String, BlueprintPose>();
    for (occ in resolved) {
      final t = solveResult.poses.get(occ.id);
      solvedPoses.set(occ.id, t != null ? BlueprintPose.fromTransform3(t) : occ.pose);
    }

    for (solverId in solveResult.impliedMates) {
      final meta = metaBySolverId.get(solverId);
      final ownerId = meta?.ownerId ?? solverId;
      diagnostics.push(ComponentDiagnostic("assembly.impliedMate", ownerId,
        'Mate "$ownerId" is redundant (fully implied by other assembly mates)', Warning, meta?.offset));
    }

    if (!solveResult.converged) {
      final emittedConflict = Map<String, Bool>();
      for (solverId in solveResult.conflictingMates) {
        final meta = metaBySolverId.get(solverId);
        final ownerId = meta?.ownerId ?? solverId;
        emittedConflict.set(solverId, true);
        diagnostics.push(ComponentDiagnostic("assembly.conflictingMate", ownerId,
          'Mate "$ownerId" conflicts with other assembly mates and cannot be satisfied', Error, meta?.offset));
      }
      for (solverId in solveResult.unsatisfiedMates) {
        if (emittedConflict.exists(solverId)) continue;
        final meta = metaBySolverId.get(solverId);
        final ownerId = meta?.ownerId ?? solverId;
        diagnostics.push(ComponentDiagnostic("assembly.unsatisfiedMate", ownerId,
          'Mate "$ownerId" could not be satisfied within tolerance (${solveResult.status})', Error, meta?.offset));
      }
    }

    return {
      poses: solvedPoses,
      diagnosis: solveResult.diagnosis,
      freeDofs: solveResult.freeDofs,
      movableOccurrences: solveResult.movableBodies,
      inferredJoints: [for (j in solveResult.inferredJoints) j]
    };
  }

  static function normalizeJointRef(raw:String):String {
    final trimmed = raw.trim();
    return trimmed.startsWith("#") ? trimmed.removePrefix("#").trim() : trimmed;
  }

  internal static function mateCanonicalKey(mate:AssemblyMate):String {
    if (mate.id != null && mate.id.trim() != "") return mate.id.trim();
    final toOcc = occurrenceIdFromPortRef(mate.to);
    if (toOcc != null && toOcc != "") return toOcc;
    return mate.label.trim();
  }

  static function findMateByRef(rawRef:String, mates:ReadonlyArray<AssemblyMate>):Null<AssemblyMate> {
    final ref = normalizeJointRef(rawRef);
    if (ref == "") return null;
    for (m in mates) {
      if (m.id != null && m.id.trim() == ref) return m;
    }
    for (m in mates) {
      final toOcc = occurrenceIdFromPortRef(m.to);
      if (toOcc != null && toOcc == ref) return m;
    }
    for (m in mates) {
      if (m.label.trim() == ref) return m;
    }
    return null;
  }

  static function parseAndValidateCouples(inputs:Array<AssemblyCoupleInput>, blocks:Array<Block>,
      mates:ReadonlyArray<AssemblyMate>, diagnostics:Array<ComponentDiagnostic>):Array<AssemblyCoupling> {
    final couples:Array<AssemblyCoupling> = [];
    final drivenSeen = Map<String, Bool>();

    for (i in 0...inputs.length) {
      final input = inputs[i];
      final block = blocks[i];
      final label = input.header.labels[0];
      final ownerId = input.header.id ?? (if (label.trim() != "") label.trim() else normalizeJointRef(input.driven));

      final drivenMate = findMateByRef(input.driven, mates);
      var drivenKey = normalizeJointRef(input.driven);
      var drivenValid = true;
      if (drivenMate == null) {
        diagnostics.push(ComponentDiagnostic("assembly.unknownCoupledMate", ownerId,
          'Couple "$ownerId" references unknown driven mate "${input.driven}"', Error, block.start));
        drivenValid = false;
      } else if (!drivenMate.isKinematic()) {
        diagnostics.push(ComponentDiagnostic("assembly.nonKinematicCoupledMate", ownerId,
          'Couple "$ownerId" driven mate "${input.driven}" is not kinematic (kind="${drivenMate.kind}")', Error,
          block.start));
        drivenValid = false;
      } else {
        drivenKey = mateCanonicalKey(drivenMate);
      }

      final drivenDim:Null<String> = if (drivenMate != null && drivenMate.isKinematic()) {
        drivenMate.kind.trim().toLowerCase() == "prismatic" ? "length" : "angle";
      } else {
        null;
      };
      final offsetVal = resolveMateNumber(input.offset, "offset", drivenDim, ownerId, block.start, diagnostics) ?? 0.0;

      final rawTerms:Array<{joint:String, ratio:Float}> = [];
      final rawDriver = input.driver;
      if (rawDriver != null && rawDriver.trim() != "") {
        rawTerms.push({joint: rawDriver, ratio: input.ratio});
      }
      for (t in input.term) {
        rawTerms.push({joint: t.joint, ratio: t.ratio});
      }

      if (rawTerms.length == 0) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidCoupling", ownerId,
          'Couple "$ownerId" must specify a driver or at least one term', Error, block.start));
        continue;
      }

      final validTerms:Array<AssemblyCouplingTerm> = [];
      final seenDrivers = Map<String, Bool>();
      var termsValid = true;
      for (rt in rawTerms) {
        if (!Math.isFinite(rt.ratio) || rt.ratio == 0.0) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidCoupling", ownerId,
            'Couple "$ownerId" term ratio (${rt.ratio}) must be finite and non-zero', Error, block.start));
          termsValid = false;
          continue;
        }
        final driverMate = findMateByRef(rt.joint, mates);
        if (driverMate == null) {
          diagnostics.push(ComponentDiagnostic("assembly.unknownCoupledMate", ownerId,
            'Couple "$ownerId" references unknown driver mate "${rt.joint}"', Error, block.start));
          termsValid = false;
          continue;
        }
        if (!driverMate.isKinematic()) {
          diagnostics.push(ComponentDiagnostic("assembly.nonKinematicCoupledMate", ownerId,
            'Couple "$ownerId" driver mate "${rt.joint}" is not kinematic (kind="${driverMate.kind}")', Error,
            block.start));
          termsValid = false;
          continue;
        }
        final driverKey = mateCanonicalKey(driverMate);
        if (seenDrivers.exists(driverKey)) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidCoupling", ownerId,
            'Couple "$ownerId" references duplicate driver mate "$driverKey"', Error, block.start));
          termsValid = false;
          continue;
        }
        seenDrivers.set(driverKey, true);
        validTerms.push(AssemblyCouplingTerm(driverKey, rt.ratio));
      }

      if (!drivenValid || !termsValid) continue;

      if (drivenSeen.exists(drivenKey)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicateCoupledDriver", ownerId,
          'Kinematic mate "$drivenKey" is already driven by another couple block', Error, block.start));
        continue;
      }
      drivenSeen.set(drivenKey, true);
      couples.push(AssemblyCoupling(input.header.id, label, drivenKey, validTerms, offsetVal, block.start));
    }

    // Validate acyclicity across all couples via Kahn's topological sort.
    final sorted = topologicalCouples(couples);
    for (cyclic in sorted.cyclic) {
      final ownerId = cyclic.id ?? (if (cyclic.label.trim() != "") cyclic.label.trim() else cyclic.driven);
      diagnostics.push(ComponentDiagnostic("assembly.cyclicCoupling", ownerId,
        'Couple "$ownerId" forms a cyclic kinematic coupling involving "${cyclic.driven}"', Error,
        cyclic.sourceOffset));
    }
    return couples;
  }

  static function topologicalCouples(couples:ReadonlyArray<AssemblyCoupling>):{
    ordered:Array<AssemblyCoupling>,
    cyclic:Array<AssemblyCoupling>
  } {
    if (couples.length == 0) return {ordered: [], cyclic: []};
    final byDriven = Map<String, AssemblyCoupling>();
    final inDeg = Map<String, Int>();
    final dependents = Map<String, Array<String>>();
    for (c in couples) {
      byDriven.set(c.driven, c);
      inDeg.set(c.driven, 0);
    }
    for (c in couples) {
      for (t in c.terms) {
        if (byDriven.exists(t.joint)) {
          inDeg.set(c.driven, (inDeg.get(c.driven) ?? 0) + 1);
          var list = dependents.get(t.joint);
          if (list == null) {
            list = [];
            dependents.set(t.joint, list);
          }
          if (!list.contains(c.driven)) list.push(c.driven);
        }
      }
    }
    final queue:Array<String> = [];
    for (c in couples) {
      if ((inDeg.get(c.driven) ?? 0) == 0) queue.push(c.driven);
    }
    final ordered:Array<AssemblyCoupling> = [];
    final visited = Map<String, Bool>();
    var head = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      final couple = byDriven.get(cur);
      if (couple != null) {
        ordered.push(couple);
        visited.set(cur, true);
      }
      final deps = dependents.get(cur);
      if (deps == null) continue;
      for (dep in deps) {
        final next = (inDeg.get(dep) ?? 0) - 1;
        inDeg.set(dep, next);
        if (next == 0) queue.push(dep);
      }
    }
    final cyclic:Array<AssemblyCoupling> = [];
    for (c in couples) {
      if (!visited.exists(c.driven)) cyclic.push(c);
    }
    return {ordered: ordered, cyclic: cyclic};
  }

  static function evaluateCouples(mates:Array<AssemblyMate>,
      couples:ReadonlyArray<AssemblyCoupling>):Array<AssemblyMate> {
    if (couples.length == 0) return mates;
    final topo = topologicalCouples(couples);
    if (topo.ordered.length == 0) return mates;

    final valuesByKey = Map<String, Float>();
    for (m in mates) {
      if (m.isKinematic()) valuesByKey.set(mateCanonicalKey(m), m.value);
    }
    final drivenUpdated = Map<String, Float>();
    for (c in topo.ordered) {
      var q = c.offset;
      for (t in c.terms) {
        q += t.ratio * (valuesByKey.get(t.joint) ?? 0.0);
      }
      valuesByKey.set(c.driven, q);
      drivenUpdated.set(c.driven, q);
    }

    final out:Array<AssemblyMate> = [];
    for (m in mates) {
      if (m.isKinematic()) {
        final updatedVal = drivenUpdated.get(mateCanonicalKey(m));
        if (updatedVal != null) {
          out.push(m.withValue(updatedVal));
          continue;
        }
      }
      out.push(m);
    }
    return out;
  }

  static function checkKinematicMateLimits(mates:ReadonlyArray<AssemblyMate>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    for (m in mates) {
      if (!m.isKinematic()) continue;
      final minVal = m.min;
      final maxVal = m.max;
      if (minVal != null && maxVal != null && minVal > maxVal) continue;
      if ((minVal != null && m.value < minVal - 1e-9) || (maxVal != null && m.value > maxVal + 1e-9)) {
        final ownerId = mateOwnerId(m);
        final loStr = minVal != null ? '$minVal' : "-inf";
        final hiStr = maxVal != null ? '$maxVal' : "+inf";
        diagnostics.push(ComponentDiagnostic("assembly.mateValueOutOfRange", ownerId,
          'Mate "$ownerId" value (${m.value}) is outside limits [$loStr, $hiStr]', Error, m.offset));
      }
    }
  }

  static function parseJointOverrides(raw:Null<JsonValue>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):Map<String, Float> {
    final out = Map<String, Float>();
    if (raw == null || raw.match(JsonValue.Null)) return out;
    switch raw {
      case Object(entries):
        for (entry in entries) {
          final num = jsonNumber(entry.value);
          if (num == null || !Math.isFinite(num.amount)) {
            diagnostics.push(ComponentDiagnostic("assembly.invalidJointOverride", ownerId,
              'Component #$ownerId joint_overrides["${entry.name}"] must be a finite number or quantity', Error,
              offset));
            continue;
          }
          out.set(entry.name, num.amount);
        }
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidJointOverride", ownerId,
          'Component #$ownerId joint_overrides must be a record mapping joint id -> value', Error, offset));
    }
    return out;
  }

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
      expandPatterns(nextBase, assembly.patterns, diagScratch);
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

  static function parsePatterns(inputs:Array<AssemblyPatternInput>, blocks:Array<Block>,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Array<BlueprintPattern> {
    final out:Array<BlueprintPattern> = [];
    final seenIds = Map<String, Bool>();
    for (i in 0...inputs.length) {
      final input = inputs[i];
      final block = blocks[i];
      final label = input.header.labels[0];
      final patId = input.header.id ?? (if (label.trim() != "") label.trim() else 'pattern_$i');
      if (seenIds.exists(patId)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicatePattern", patId,
          'Duplicate pattern ID "$patId"', Error, block.start));
        continue;
      }
      seenIds.set(patId, true);

      final normKind = input.kind.trim().toLowerCase();
      final kind:BlueprintPatternKind = switch normKind {
        case "linear": Linear;
        case "circular": Circular;
        case "mirror": Mirror;
        default:
          diagnostics.push(ComponentDiagnostic("assembly.invalidPatternKind", patId,
            'Invalid pattern kind "${input.kind}" (expected "linear", "circular", or "mirror")', Error,
            block.start));
          continue;
      };

      final srcId = input.source.trim();
      if (srcId == "" || (!resolvedById.exists(srcId) && !unresolvedById.exists(srcId))) {
        diagnostics.push(ComponentDiagnostic("assembly.patternMissingSource", patId,
          'Pattern "$patId" references unknown source occurrence "$srcId"', Error, block.start));
        continue;
      }
      if (!resolvedById.exists(srcId)) continue;

      final count = input.count;
      final count2 = input.count2;
      if ((kind == Linear || kind == Circular) && count < 1) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternCount", patId,
          'Pattern "$patId" count must be >= 1', Error, block.start));
        continue;
      }
      if (kind == Linear && count2 < 1) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternCount", patId,
          'Pattern "$patId" count2 must be >= 1', Error, block.start));
        continue;
      }

      final spacing = resolvePatternNumber(input.spacing, "spacing", "length", patId, block.start, diagnostics) ?? 0.0;
      final axis = parsePatternVec3(input.axis, "axis", {x: 1.0, y: 0.0, z: 0.0}, true, patId, block.start,
        diagnostics);
      final spacing2 = resolvePatternNumber(input.spacing2, "spacing2", "length", patId, block.start, diagnostics)
        ?? 0.0;
      final axis2 = parsePatternVec3(input.axis2, "axis2", {x: 0.0, y: 1.0, z: 0.0}, true, patId, block.start,
        diagnostics);
      final center = parsePatternVec3(input.center, "center", {x: 0.0, y: 0.0, z: 0.0}, false, patId, block.start,
        diagnostics);
      final rawStep = resolvePatternNumber(input.angle_step, "angle_step", "angle", patId, block.start, diagnostics);
      final totalAngle = resolvePatternNumber(input.total_angle, "total_angle", "angle", patId, block.start,
        diagnostics) ?? 360.0;
      final planeOrigin = parsePatternVec3(input.plane_origin, "plane_origin", {x: 0.0, y: 0.0, z: 0.0}, false, patId,
        block.start, diagnostics);
      final planeNormal = parsePatternVec3(input.plane_normal, "plane_normal", {x: 1.0, y: 0.0, z: 0.0}, true, patId,
        block.start, diagnostics);
      final skip = parseSkipIndices(input.skip, patId, block.start, diagnostics);

      out.push(BlueprintPattern(patId, kind, srcId, label, count, spacing, axis.x, axis.y, axis.z, count2, spacing2,
        axis2.x, axis2.y, axis2.z, center.x, center.y, center.z, rawStep ?? 0.0, totalAngle, rawStep != null,
        input.rotate_instances, planeOrigin.x, planeOrigin.y, planeOrigin.z, planeNormal.x, planeNormal.y,
        planeNormal.z, skip));
    }
    return out;
  }

  static function resolvePatternNumber(raw:Null<JsonValue>, key:String, expectedDim:Null<String>, ownerId:String,
      offset:Int, diagnostics:Array<ComponentDiagnostic>):Null<Float> {
    if (raw == null || raw.match(JsonValue.Null)) return null;
    final num = jsonNumber(raw);
    if (num == null || !Math.isFinite(num.amount)) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPatternValue", ownerId,
        'Pattern "$ownerId" field "$key" must be a finite number', Error, offset));
      return null;
    }
    if (num.dim != "" && expectedDim != null && num.dim != expectedDim) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPatternUnits", ownerId,
        'Pattern "$ownerId" field "$key" has incompatible unit dimension "${num.dim}" (expected "$expectedDim")',
        Error, offset));
    }
    return num.amount;
  }

  static function parsePatternVec3(raw:Null<JsonValue>, key:String, fallback:{x:Float, y:Float, z:Float},
      normalize:Bool, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):{
        x:Float,
        y:Float,
        z:Float
      } {
    if (raw == null || raw.match(JsonValue.Null)) return fallback;
    final parsed = switch raw {
      case Text(text):
        switch text.trim().toLowerCase() {
          case "x", "+x": {x: 1.0, y: 0.0, z: 0.0};
          case "-x": {x: -1.0, y: 0.0, z: 0.0};
          case "y", "+y": {x: 0.0, y: 1.0, z: 0.0};
          case "-y": {x: 0.0, y: -1.0, z: 0.0};
          case "z", "+z": {x: 0.0, y: 0.0, z: 1.0};
          case "-z": {x: 0.0, y: 0.0, z: -1.0};
          default:
            diagnostics.push(ComponentDiagnostic("assembly.invalidPatternAxis", ownerId,
              'Pattern "$ownerId" field "$key" invalid axis "$text"', Error, offset));
            return fallback;
        }
      case List(items) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          final n = jsonNumber(item);
          if (n != null && Math.isFinite(n.amount)) nums.push(n.amount);
        }
        if (nums.length != 3) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidPatternValue", ownerId,
            'Pattern "$ownerId" field "$key" must contain 3 finite numbers', Error, offset));
          return fallback;
        }
        {x: nums[0], y: nums[1], z: nums[2]};
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternValue", ownerId,
          'Pattern "$ownerId" field "$key" must be a 3-vector', Error, offset));
        return fallback;
    };
    if (!normalize) return parsed;
    final len = Math.sqrt(parsed.x * parsed.x + parsed.y * parsed.y + parsed.z * parsed.z);
    if (len <= 1e-12) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPatternAxis", ownerId,
        'Pattern "$ownerId" field "$key" must be non-zero', Error, offset));
      return fallback;
    }
    return {x: parsed.x / len, y: parsed.y / len, z: parsed.z / len};
  }

  static function parseSkipIndices(raw:Null<JsonValue>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):Array<Int> {
    final out:Array<Int> = [];
    if (raw == null || raw.match(JsonValue.Null)) return out;
    switch raw {
      case List(items):
        for (item in items) {
          final num = jsonNumber(item);
          if (num == null || !Math.isFinite(num.amount)) {
            diagnostics.push(ComponentDiagnostic("assembly.invalidPatternSkip", ownerId,
              'Pattern "$ownerId" skip entries must be integer indices', Error, offset));
            continue;
          }
          final idx = Math.round(num.amount);
          if (idx >= 0 && !out.contains(idx)) out.push(idx);
        }
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternSkip", ownerId,
          'Pattern "$ownerId" skip must be a list of integer indices', Error, offset));
    }
    return out;
  }

  internal static function expandPatterns(baseResolved:ReadonlyArray<ResolvedOccurrence>,
      patterns:ReadonlyArray<BlueprintPattern>, diagnostics:Array<ComponentDiagnostic>):{
        resolved:Array<ResolvedOccurrence>,
        byId:Map<String, ResolvedOccurrence>
      } {
    final out:Array<ResolvedOccurrence> = [for (occ in baseResolved) occ];
    final byId = Map<String, ResolvedOccurrence>();
    for (occ in out) byId.set(occ.id, occ);

    function allocInstanceId(preferred:String, fallback:String):String {
      if (!byId.exists(preferred)) return preferred;
      if (!byId.exists(fallback)) return fallback;
      var k = 2;
      while (byId.exists('${fallback}_$k')) k++;
      return '${fallback}_$k';
    }

    for (pat in patterns) {
      final srcOcc = byId.get(pat.source);
      if (srcOcc == null) continue;
      final skipSet = Map<Int, Bool>();
      for (idx in pat.skip) skipSet.set(idx, true);
      final baseLabel = pat.label.trim() != "" ? pat.label.trim() : srcOcc.label;

      switch pat.kind {
        case Linear:
          final n1 = pat.count;
          final n2 = pat.count2 > 0 ? pat.count2 : 1;
          for (j in 0...n2) {
            for (i in 0...n1) {
              final flatIdx = j * n1 + i;
              if (flatIdx == 0) continue;
              if (skipSet.exists(flatIdx)) continue;
              final dx = pat.axisX * pat.spacing * i + pat.axis2X * pat.spacing2 * j;
              final dy = pat.axisY * pat.spacing * i + pat.axis2Y * pat.spacing2 * j;
              final dz = pat.axisZ * pat.spacing * i + pat.axis2Z * pat.spacing2 * j;
              final shifted = BlueprintPose.translate(dx, dy, dz).compose(srcOcc.pose);
              final instId = allocInstanceId('${pat.source}#$flatIdx', '${pat.id}#$flatIdx');
              final derived = srcOcc.withDerivedPattern(instId, '$baseLabel #$flatIdx', shifted, pat.id, pat.source);
              out.push(derived);
              byId.set(instId, derived);
            }
          }
        case Circular:
          final n = pat.count;
          final stepDeg = if (pat.hasAngleStep) {
            pat.angleStepDeg;
          } else if (Math.abs(Math.abs(pat.totalAngleDeg) - 360.0) < 1e-6) {
            pat.totalAngleDeg / n;
          } else if (n > 1) {
            pat.totalAngleDeg / (n - 1);
          } else {
            0.0;
          };
          for (i in 1...n) {
            if (skipSet.exists(i)) continue;
            final angle = stepDeg * i;
            final rot = BlueprintPose.rotationAroundAxisDeg(pat.centerX, pat.centerY, pat.centerZ, pat.axisX,
              pat.axisY, pat.axisZ, angle);
            final instPose = if (pat.rotateInstances) {
              rot.compose(srcOcc.pose);
            } else {
              final rp = rot.transformPoint(srcOcc.pose.ox, srcOcc.pose.oy, srcOcc.pose.oz);
              final sp = srcOcc.pose;
              BlueprintPose(rp.x, rp.y, rp.z, sp.xx, sp.xy, sp.xz, sp.yx, sp.yy, sp.yz, sp.zx, sp.zy, sp.zz);
            };
            final instId = allocInstanceId('${pat.source}#$i', '${pat.id}#$i');
            final derived = srcOcc.withDerivedPattern(instId, '$baseLabel #$i', instPose, pat.id, pat.source);
            out.push(derived);
            byId.set(instId, derived);
          }
        case Mirror:
          if (skipSet.exists(1)) continue;
          final nx = pat.planeNormalX;
          final ny = pat.planeNormalY;
          final nz = pat.planeNormalZ;
          final ox = pat.planeOriginX;
          final oy = pat.planeOriginY;
          final oz = pat.planeOriginZ;
          final sp = srcOcc.pose;
          final d = (sp.ox - ox) * nx + (sp.oy - oy) * ny + (sp.oz - oz) * nz;
          final rx = sp.ox - 2.0 * d * nx;
          final ry = sp.oy - 2.0 * d * ny;
          final rz = sp.oz - 2.0 * d * nz;
          function reflectVec(vx:Float, vy:Float, vz:Float):{x:Float, y:Float, z:Float} {
            final dot = vx * nx + vy * ny + vz * nz;
            return {x: vx - 2.0 * dot * nx, y: vy - 2.0 * dot * ny, z: vz - 2.0 * dot * nz};
          }
          final bx = reflectVec(sp.xx, sp.xy, sp.xz);
          final by = reflectVec(sp.yx, sp.yy, sp.yz);
          final bz = reflectVec(sp.zx, sp.zy, sp.zz);
          final mirroredPose = BlueprintPose(rx, ry, rz, bx.x, bx.y, bx.z, by.x, by.y, by.z, bz.x, bz.y, bz.z);
          final instId = allocInstanceId('${pat.source}#mirror', '${pat.id}#mirror');
          final derived = srcOcc.withDerivedPattern(instId, '$baseLabel Mirror', mirroredPose, pat.id, pat.source);
          out.push(derived);
          byId.set(instId, derived);
      }
    }
    _ = diagnostics;
    return {resolved: out, byId: byId};
  }
}
