package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly.AssemblyBomItem;
import projectkit.authoring.ComponentAssembly.AssemblyConnection;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.AssemblyParam;
import projectkit.authoring.ComponentAssembly.AssemblyPromotedPort;
import projectkit.authoring.ComponentAssembly.AssemblyUse;
import projectkit.authoring.ComponentAssembly.AssemblyVariant;
import projectkit.authoring.ComponentAssembly.AuthoredAssignment;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentAssembly.UnresolvedOccurrence;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Value;

/**
 * Pure-data assembly evaluation, sub-assembly compilation, forward kinematics,
 * port/mate/connection validation, and uniform parameter inspection.
 */
internal class ComponentAssemblyEval {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;
  @:processWide("recursion stack for sub-assembly cycle detection during single-threaded evaluation, popped via defer before returning")
  static final activeSubAssemblies:Array<String> = [];

  internal static function open(source:String, registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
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
    final model = try ComponentAssembly.schema().validate(doc, ctx, pathFn);

    final assemblyName = root.labels[0];
    final lengthUnit = switch try model.resolve(pathFn(root) + ".length_unit") {
      case Text(u): u;
      default: "mm";
    };

    final diagnostics:Array<ComponentDiagnostic> = [];
    final uses:Array<AssemblyUse> = [];
    final usesByAlias = new Map<String, AssemblyUse>();
    final useErrors = new Map<String, ComponentDiagnostic>();
    final params:Array<AssemblyParam> = [];
    final paramNames = new Map<String, Bool>();
    final variants:Array<AssemblyVariant> = [];
    final variantsById = new Map<String, AssemblyVariant>();

    // Pass 1: collect `use`, `param`, and `variant` declarations.
    for (block in root.children) {
      final prefix = pathFn(block);
      switch block.kind {
        case "use":
          final alias = block.labels[0];
          if (alias.trim() == "") {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidUse", "", "Empty use alias", Error, block.start));
            continue;
          }
          final compText = resolveOptionalString(model, block, prefix, "component");
          final pkgText = resolveOptionalString(model, block, prefix, "package");
          final versionText = resolveOptionalString(model, block, prefix, "version");
          final shaText = resolveOptionalString(model, block, prefix, "sha256");

          if (usesByAlias.exists(alias)) {
            diagnostics.push(new ComponentDiagnostic("assembly.duplicateUse", alias,
              'Duplicate use alias "$alias"', Error, block.start));
            continue;
          }
          var componentId = "";
          var resolveDiag:Null<ComponentDiagnostic> = null;
          if ((compText == null || compText.trim() == "") && (pkgText == null || pkgText.trim() == "")) {
            resolveDiag = new ComponentDiagnostic("assembly.useMissingComponent", alias,
              'use "$alias" must specify "component" or "package"', Error, block.start);
          } else if (compText != null && pkgText != null && compText != pkgText) {
            componentId = compText;
            resolveDiag = new ComponentDiagnostic("assembly.useConflict", alias,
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
                resolveDiag = new ComponentDiagnostic("assembly.missingPackage", alias, reason, Warning, block.start);
            }
          }
          if (resolveDiag != null) {
            diagnostics.push(resolveDiag);
            useErrors.set(alias, resolveDiag);
          }
          final useEntry = new AssemblyUse(alias, componentId, versionText, shaText, descriptor, block.start);
          uses.push(useEntry);
          usesByAlias.set(alias, useEntry);

        case "param":
          final name = block.labels[0];
          if (paramNames.exists(name)) {
            diagnostics.push(new ComponentDiagnostic("assembly.duplicateParam", name,
              'Duplicate param "$name"', Error, block.start));
            continue;
          }
          paramNames.set(name, true);
          final valField = block.field("value");
          final value:Null<Value> = valField == null ? null : switch model.resolve(prefix + ".value") {
            case Ok(v): v;
            case Err(_): null;
          };
          final exported = switch model.resolve(prefix + ".export") {
            case Ok(Boolean(b)): b;
            default: false;
          };
          final formula = valField != null && !ComponentAssemblyEdits.isLiteral(valField.expression);
          params.push(new AssemblyParam(name, value, exported, formula, valField?.text(), block.start));

        case "variant":
          final id = block.id ?? ("at_" + block.start);
          if (block.id == null) {
            diagnostics.push(new ComponentDiagnostic("assembly.missingId", id,
              'Variant "${block.labels[0]}" is missing an #id', Error, block.start));
          }
          final alias = resolveOptionalString(model, block, prefix, "of") ?? "";
          final sets = collectAssignments(block, "set", pathFn, model, id, diagnostics);
          final variant = new AssemblyVariant(id, block.labels[0], alias, sets, block.start);
          variants.push(variant);
          variantsById.set(id, variant);

        default:
      }
    }

    // Pass 2: evaluate every `component` occurrence.
    final resolved:Array<ResolvedOccurrence> = [];
    final unresolved:Array<UnresolvedOccurrence> = [];
    final resolvedById = new Map<String, ResolvedOccurrence>();
    final unresolvedById = new Map<String, UnresolvedOccurrence>();
    final occOffsets = new Map<String, Int>();

    for (block in root.children) {
      if (block.kind != "component") continue;
      final prefix = pathFn(block);
      final id = block.id ?? ("at_" + block.start);
      occOffsets.set(id, block.start);
      if (block.id == null) {
        diagnostics.push(new ComponentDiagnostic("assembly.missingId", id,
          'Component "${block.labels[0]}" is missing an #id', Error, block.start));
      }
      final label = block.labels[0];
      final alias = resolveOptionalString(model, block, prefix, "of") ?? "";
      final rawVariant = resolveOptionalString(model, block, prefix, "variant");
      final variantId = (rawVariant != null && rawVariant.trim() != "") ? rawVariant : null;
      final explicitPose = hasAuthoredPose(block);
      final pose = evaluatePose(model, prefix);
      final authoredInputs = collectAssignments(block, "set", pathFn, model, id, diagnostics);
      final hostInputs = collectAssignments(block, "host", pathFn, model, id, diagnostics);

      final occDiagnostics:Array<ComponentDiagnostic> = [];

      // Validate variant reference if present.
      var linkedVariant:Null<AssemblyVariant> = null;
      if (variantId != null) {
        linkedVariant = variantsById.get(variantId);
        if (linkedVariant == null) {
          final d = new ComponentDiagnostic("assembly.missingVariant", id,
            'Component #$id references missing variant "$variantId"', Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
        } else if (linkedVariant.alias != alias) {
          final d = new ComponentDiagnostic("assembly.variantMismatch", id,
            'Component #$id ("$alias") cannot use variant #$variantId ("${linkedVariant.alias}")', Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
          linkedVariant = null;
        }
      }

      final useEntry = usesByAlias.get(alias);
      if (useEntry == null) {
        final diag = new ComponentDiagnostic("assembly.unknownAlias", id,
          'Component #$id references undeclared use alias "$alias"', Error, block.start);
        diagnostics.push(diag);
        final u = new UnresolvedOccurrence(id, label, alias, null, null, variantId, pose, authoredInputs, hostInputs,
          diag);
        unresolved.push(u);
        unresolvedById.set(id, u);
        continue;
      }

      final descriptor = useEntry.descriptor;
      if (descriptor == null) {
        final cause = useErrors.get(alias);
        final diag = new ComponentDiagnostic(cause?.code ?? "assembly.missingPackage", id,
          cause?.message ?? 'Missing component "${useEntry.componentId}"', cause?.severity ?? Warning, block.start);
        diagnostics.push(diag);
        final u = new UnresolvedOccurrence(id, label, alias, useEntry.componentId, useEntry.version, variantId, pose,
          authoredInputs, hostInputs, diag);
        unresolved.push(u);
        unresolvedById.set(id, u);
        continue;
      }

      // Check for unknown authored inputs on occurrence or variant.
      for (name => assignment in authoredInputs) {
        if (descriptor.input(name) == null) {
          final d = new ComponentDiagnostic("assembly.unknownInput", id,
            'Unknown input "$name" for component "${descriptor.id}" on #$id', Warning, assignment.offset);
          occDiagnostics.push(d);
          diagnostics.push(d);
        }
      }

      // Unified ADR-006 precedence: occurrence `set` > variant `set` > dynamic describe() default > static default.
      final explicitInputs = new Map<String, Value>();
      for (spec in descriptor.inputs) {
        final chosen:Null<Value> = authoredInputs.get(spec.name)?.value
          ?? linkedVariant?.authoredInputs?.get(spec.name)?.value;
        if (chosen != null) explicitInputs.set(spec.name, chosen);
      }

      final resolvedHost = new Map<String, Value>();
      for (name => assignment in hostInputs) resolvedHost.set(name, assignment.value);

      final interfaceState = descriptor.describe(explicitInputs, resolvedHost);
      final resolvedInputs = new Map<String, Value>();
      for (spec in descriptor.inputs) {
        final chosen:Null<Value> = explicitInputs.get(spec.name) ?? interfaceState.controls.get(spec.name)?.defaultValue
          ?? spec.defaultValue;
        if (chosen != null) resolvedInputs.set(spec.name, chosen);
      }
      for (finding in interfaceState.findings) {
        final attributed = new ComponentDiagnostic(finding.code, finding.id == "" ? id : finding.id, finding.message,
          finding.severity, finding.offset ?? block.start);
        occDiagnostics.push(attributed);
        diagnostics.push(attributed);
      }

      var blueprint:Null<Blueprint> = null;
      var hash:Null<String> = null;
      switch descriptor.build(explicitInputs, resolvedHost) {
        case Ok(bp):
          blueprint = bp;
          hash = bp.hash();
          for (finding in bp.findings) {
            final attributed = new ComponentDiagnostic(finding.code, finding.id == "" ? id : finding.id,
              finding.message, finding.severity, finding.offset ?? block.start);
            occDiagnostics.push(attributed);
            diagnostics.push(attributed);
          }
        case Err(reason):
          final code = reason.contains("Circular sub-assembly") ? "assembly.circularReference" : "assembly.buildFailed";
          final d = new ComponentDiagnostic(code, id, reason, Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
      }

      final occ = new ResolvedOccurrence(id, label, alias, descriptor.id, descriptor.version, descriptor.sourceKind,
        variantId, pose, descriptor, authoredInputs, resolvedInputs, hostInputs, resolvedHost, interfaceState,
        blueprint, hash, occDiagnostics, explicitPose);
      resolved.push(occ);
      resolvedById.set(id, occ);
    }

    // Pass 3: evaluate `mate`, `connection`, `bomItem`, and collect promoted `port` specs.
    final mates:Array<AssemblyMate> = [];
    final connections:Array<AssemblyConnection> = [];
    final bomItems:Array<AssemblyBomItem> = [];
    final pendingPorts:Array<{name:String, target:String, offset:Int}> = [];

    for (block in root.children) {
      final prefix = pathFn(block);
      switch block.kind {
        case "mate":
          final from = resolveOptionalString(model, block, prefix, "from") ?? "";
          final to = resolveOptionalString(model, block, prefix, "to") ?? "";
          final kind = resolveOptionalString(model, block, prefix, "kind") ?? "fixed";
          final mateLabel = block.labels.length > 0 ? block.labels[0] : "";
          final ownerId = block.id ?? (mateLabel.trim() != "" ? mateLabel : to);
          validatePortRef(from, "mate", ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          validatePortRef(to, "mate", ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          final parsedAxis = parseMateAxis(model, block, prefix, ownerId, diagnostics);
          final mateAlign = parseMateAlign(model, block, prefix, ownerId, diagnostics);
          final mateRoll = resolveMateNumber(model, block, prefix, "roll", "angle", ownerId, diagnostics) ?? 0.0;
          final parsedOffset = parseMateOffset(model, block, prefix, ownerId, diagnostics);
          final normKind = kind.trim().toLowerCase();
          final expectedDim:Null<String> = switch normKind {
            case "prismatic": "length";
            case "revolute", "continuous": "angle";
            default: null;
          };
          final minVal = resolveMateNumber(model, block, prefix, "min", expectedDim, ownerId, diagnostics);
          final maxVal = resolveMateNumber(model, block, prefix, "max", expectedDim, ownerId, diagnostics);
          final rawVal = resolveMateNumber(model, block, prefix, "value", expectedDim, ownerId, diagnostics);
          final rawHome = resolveMateNumber(model, block, prefix, "home", expectedDim, ownerId, diagnostics);
          final value = rawVal ?? 0.0;
          final home = rawHome ?? 0.0;

          if (minVal != null && maxVal != null && minVal > maxVal) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateLimits", ownerId,
              'Mate "$ownerId" has min ($minVal) > max ($maxVal)', Error, block.start));
          } else {
            if ((minVal != null && value < minVal - 1e-9) || (maxVal != null && value > maxVal + 1e-9)) {
              final loStr = minVal != null ? '$minVal' : "-inf";
              final hiStr = maxVal != null ? '$maxVal' : "+inf";
              diagnostics.push(new ComponentDiagnostic("assembly.mateValueOutOfRange", ownerId,
                'Mate "$ownerId" value ($value) is outside limits [$loStr, $hiStr]', Error, block.start));
            }
            if (rawHome != null
              && ((minVal != null && home < minVal - 1e-9) || (maxVal != null && home > maxVal + 1e-9))) {
              final loStr = minVal != null ? '$minVal' : "-inf";
              final hiStr = maxVal != null ? '$maxVal' : "+inf";
              diagnostics.push(new ComponentDiagnostic("assembly.mateHomeOutOfRange", ownerId,
                'Mate "$ownerId" home ($home) is outside limits [$loStr, $hiStr]', Warning, block.start));
            }
          }
          mates.push(new AssemblyMate(block.id, mateLabel, from, to, kind, block.start, parsedAxis.text,
            parsedAxis.x, parsedAxis.y, parsedAxis.z, minVal, maxVal, value, home, mateAlign, mateRoll,
            parsedOffset.x, parsedOffset.y, parsedOffset.z));

        case "connection":
          final connLabel = block.labels[0];
          final kind = resolveOptionalString(model, block, prefix, "kind") ?? "";
          final from = resolveOptionalString(model, block, prefix, "from") ?? "";
          final to = resolveOptionalString(model, block, prefix, "to") ?? "";
          final spec = resolveOptionalString(model, block, prefix, "spec");
          final length = resolveOptionalFloat(model, block, prefix, "length");
          final ownerId = block.id ?? connLabel;
          if (kind.trim() == "") {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidConnection", ownerId,
              'Connection "$connLabel" must specify a non-empty service kind', Error, block.start));
          }
          if (length != null && (!Math.isFinite(length) || length <= 0.0)) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidConnection", ownerId,
              'Connection "$connLabel" length must be positive', Error, block.start));
          }
          validateConnectionEndpoint(from, kind, ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          validateConnectionEndpoint(to, kind, ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          connections.push(new AssemblyConnection(block.id, connLabel, kind, from, to, spec, length, block.start));

        case "bomItem":
          final desc = block.labels[0];
          final partNumber = resolveOptionalString(model, block, prefix, "partNumber") ?? "";
          final quantity = resolveFloatWithDefault(model, prefix + ".quantity", 1.0);
          final unit = resolveOptionalString(model, block, prefix, "unit") ?? "ea";
          final category = resolveOptionalString(model, block, prefix, "category") ?? "consumable";
          final manufacturer = resolveOptionalString(model, block, prefix, "manufacturer");
          final rawForOcc = resolveOptionalString(model, block, prefix, "forOccurrence");
          final forOccurrence = (rawForOcc != null && rawForOcc.trim() != "") ? rawForOcc.trim() : null;
          final ownerId = block.id ?? desc;
          if (partNumber.trim() == "") {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidBomItem", ownerId,
              'bomItem "$desc" must specify a non-empty partNumber', Error, block.start));
          }
          if (!Math.isFinite(quantity) || quantity <= 0.0) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidBomItem", ownerId,
              'bomItem "$desc" quantity must be positive', Error, block.start));
          }
          if (forOccurrence != null && !resolvedById.exists(forOccurrence) && !unresolvedById.exists(forOccurrence)) {
            diagnostics.push(new ComponentDiagnostic("assembly.bomItemMissingOccurrence", ownerId,
              'bomItem "$desc" references unknown occurrence #$forOccurrence', Error, block.start));
          }
          bomItems.push(new AssemblyBomItem(block.id, desc, partNumber, quantity, unit, category, manufacturer,
            forOccurrence, block.start));

        case "port":
          final name = block.labels[0];
          final target = resolveOptionalString(model, block, prefix, "target") ?? "";
          pendingPorts.push({name: name, target: target, offset: block.start});

        default:
      }
    }

    // Pass 4: solve rigid port-to-port mates for occurrences that omit an explicit pose,
    // record solved rest poses, apply non-zero kinematic mates, then resolve promoted ports.
    final rigidResult = solveRigidMates(resolved, mates, occOffsets, diagnostics);
    final rigidResolved:Array<ResolvedOccurrence> = [];
    final restPoses = new Map<String, BlueprintPose>();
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

    final finalResolved:Array<ResolvedOccurrence> = if (!hasActiveKinematic) {
      rigidResolved;
    } else {
      final shiftedPoses = applyKinematicMates(rigidResolved, mates, restPoses, null, rigidResult.rigidChildren);
      final updatedList:Array<ResolvedOccurrence> = [];
      for (occ in rigidResolved) {
        final nextPose = shiftedPoses.get(occ.id) ?? occ.pose;
        final updatedOcc = occ.withPose(nextPose);
        updatedList.push(updatedOcc);
        resolvedById.set(updatedOcc.id, updatedOcc);
      }
      updatedList;
    };

    final ports:Array<AssemblyPromotedPort> = [];
    for (p in pendingPorts) {
      final promoted = resolvePromotedPort(p.name, p.target, p.offset, resolvedById, unresolvedById, diagnostics);
      ports.push(new AssemblyPromotedPort(p.name, p.target, promoted, p.offset));
    }

    return Ok(new EvaluatedAssembly(assemblyName, lengthUnit, source, doc, uses, params, variants, finalResolved,
      unresolved, mates, connections, bomItems, ports, diagnostics, restPoses, rigidResult.rigidChildren));
  }

  internal static function withJointValues(assembly:EvaluatedAssembly, overrides:Map<String, Float>,
      registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    _ = registry;
    final matchedOverride = new Map<String, Bool>();
    for (key => val in overrides) {
      if (!Math.isFinite(val)) return Err('Joint override "$key" must be a finite number');
    }

    final nextMates:Array<AssemblyMate> = [];
    final nextDiagnostics:Array<ComponentDiagnostic> = [
      for (d in assembly.diagnostics) if (d.code != "assembly.mateValueOutOfRange") d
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
      if (updated.isKinematic()) {
        final ownerId = updated.id ?? (updated.label.trim() != "" ? updated.label : updated.to);
        if ((updated.min != null && updated.value < updated.min - 1e-9)
          || (updated.max != null && updated.value > updated.max + 1e-9)) {
          final loStr = updated.min != null ? '${updated.min}' : "-inf";
          final hiStr = updated.max != null ? '${updated.max}' : "+inf";
          nextDiagnostics.push(new ComponentDiagnostic("assembly.mateValueOutOfRange", ownerId,
            'Mate "$ownerId" value (${updated.value}) is outside limits [$loStr, $hiStr]', Error, updated.offset));
        }
      }
      nextMates.push(updated);
    }

    for (key in overrides.keys()) {
      if (!matchedOverride.exists(key)) return Err('Unknown kinematic mate "$key"');
    }

    final nextPoses = applyKinematicMates(assembly.resolved, nextMates, assembly.restPosesById, null,
      assembly.rigidChildrenById);
    final nextResolved:Array<ResolvedOccurrence> = [];
    final nextResolvedById = new Map<String, ResolvedOccurrence>();
    for (occ in assembly.resolved) {
      final pose = nextPoses.get(occ.id) ?? occ.pose;
      final shifted = occ.withPose(pose);
      nextResolved.push(shifted);
      nextResolvedById.set(shifted.id, shifted);
    }

    final portDiagnostics:Array<ComponentDiagnostic> = [];
    final nextPorts:Array<AssemblyPromotedPort> = [];
    for (p in assembly.ports) {
      final resolvedPort = resolvePromotedPort(p.name, p.target, p.offset, nextResolvedById,
        assembly.unresolvedById, portDiagnostics);
      nextPorts.push(new AssemblyPromotedPort(p.name, p.target, resolvedPort, p.offset));
    }

    return Ok(new EvaluatedAssembly(assembly.name, assembly.lengthUnit, assembly.source, assembly.document,
      [for (u in assembly.uses) u], [for (p in assembly.params) p], [for (v in assembly.variants) v], nextResolved,
      [for (u in assembly.unresolved) u], nextMates, [for (c in assembly.connections) c],
      [for (b in assembly.bomItems) b], nextPorts, nextDiagnostics, assembly.restPosesById,
      assembly.rigidChildrenById));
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
    final model = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), pathFn);

    final allParams:Array<{
      name:String,
      exported:Bool,
      value:Null<Value>,
      hasValueField:Bool
    }> = [];
    final seenNames = new Map<String, Bool>();
    for (block in root.children) {
      if (block.kind != "param" || block.labels.length != 1) continue;
      final name = block.labels[0];
      if (seenNames.exists(name)) return Err('Sub-assembly "$trimmedId" declares duplicate param "$name"');
      seenNames.set(name, true);
      final prefix = pathFn(block);
      final valField = block.field("value");
      final val:Null<Value> = valField == null ? null : switch model.resolve(prefix + ".value") {
        case Ok(v): v;
        case Err(_): null;
      };
      final exported = switch model.resolve(prefix + ".export") {
        case Ok(Boolean(b)): b;
        default: false;
      };
      allParams.push({
        name: name,
        exported: exported,
        value: val,
        hasValueField: valField != null
      });
    }

    final hasExplicitExport = allParams.exists(p -> p.exported);
    final exposed = hasExplicitExport ? [for (p in allParams) if (p.exported) p] : allParams;

    final inputSpecs:Array<InputSpec> = [];
    final dimensionsByParam = new Map<String, String>();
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
      inputSpecs.push(new InputSpec(entry.name, inputType, defaultValue, unit, new ParameterHints(), "", required));
    }

    final displayLabel = (label != null && label.trim() != "")
      ? label.trim()
      : (root.labels.length > 0 && root.labels[0].trim() != "" ? root.labels[0].trim() : trimmedId);
    final stackKey = trimmedId + "@" + trimmedVersion;

    function describeFn(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
      final controls = new Map<String, FieldControl>();
      for (spec in inputSpecs) controls.set(spec.name, new FieldControl(spec.hints, true, true, spec.defaultValue));

      if (activeSubAssemblies.contains(stackKey)) {
        final cyclePath = activeSubAssemblies.concat([stackKey]).join(" -> ");
        return new InterfaceState(controls, [
          new ComponentDiagnostic("assembly.circularReference", trimmedId,
            'Circular sub-assembly reference detected: $cyclePath', Error)
        ]);
      }
      if (activeSubAssemblies.length >= MAX_SUBASSEMBLY_DEPTH) {
        return new InterfaceState(controls, [
          new ComponentDiagnostic("assembly.circularReference", trimmedId,
            'Circular sub-assembly depth limit ($MAX_SUBASSEMBLY_DEPTH) exceeded at $stackKey', Error)
        ]);
      }

      activeSubAssemblies.push(stackKey);
      defer activeSubAssemblies.pop();

      final effectiveSource = switch ComponentAssemblyEdits.applyParamsWithDimensions(source, inputs,
        dimensionsByParam) {
          case Ok(s): s;
          case Err(reason):
            return new InterfaceState(controls, [
              new ComponentDiagnostic("assembly.invalidSubAssemblyParams", trimmedId, reason, Error)
            ]);
        };
      return switch open(effectiveSource, registry) {
        case Ok(evaluated):
          new InterfaceState(controls, [for (d in evaluated.diagnostics) d]);
        case Err(reason):
          new InterfaceState(controls, [
            new ComponentDiagnostic("assembly.subAssemblyEvalFailed", trimmedId, reason, Error)
          ]);
      };
    }

    function buildFn(inputs:Map<String, Value>, _host:Map<String, Value>):Result<Blueprint, String> {
      if (activeSubAssemblies.contains(stackKey)) {
        final cyclePath = activeSubAssemblies.concat([stackKey]).join(" -> ");
        return Err('Circular sub-assembly reference detected: $cyclePath');
      }
      if (activeSubAssemblies.length >= MAX_SUBASSEMBLY_DEPTH) {
        return Err('Circular sub-assembly depth limit ($MAX_SUBASSEMBLY_DEPTH) exceeded at $stackKey');
      }

      activeSubAssemblies.push(stackKey);
      defer activeSubAssemblies.pop();

      final effectiveSource = try ComponentAssemblyEdits.applyParamsWithDimensions(source, inputs, dimensionsByParam);
      final evaluated = try open(effectiveSource, registry);
      for (diag in evaluated.diagnostics) {
        if (diag.code == "assembly.circularReference" || diag.message.contains("Circular sub-assembly")) {
          return Err(diag.message);
        }
      }
      return Ok(evaluated.toBlueprint(trimmedId, trimmedVersion));
    }

    return Ok(new ComponentDescriptor(trimmedId, displayLabel, trimmedVersion, ComponentSourceKind.Assembly,
      inputSpecs, [], buildFn, describeFn));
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
      occOffsets:Map<String, Int>, diagnostics:Array<ComponentDiagnostic>):{
        poses:Map<String, BlueprintPose>,
        rigidChildren:Map<String, Array<String>>
      } {
    final poses = new Map<String, BlueprintPose>();
    final rigidChildren = new Map<String, Array<String>>();
    final occById = new Map<String, ResolvedOccurrence>();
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
    final adj = new Map<String, Array<{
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
      final fromPortPose = datumPortPose(fromOcc, f.portName);
      final toPortPose = datumPortPose(toOcc, t.portName);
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
          alignPose: invertPose(alignPose),
          fixed: true,
          reversed: true
        });
      }
    }

    if (edges.length == 0) return {poses: poses, rigidChildren: rigidChildren};

    final solved = new Map<String, Bool>();
    final solvedViaReverse = new Map<String, Bool>();
    final usedMate = new Map<Int, Bool>();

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
            final nbPose = composePose(composePose(composePose(curPose, step.myPort), step.alignPose),
              invertPose(step.neighborPort));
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
            final nbPose = composePose(composePose(composePose(curPose, step.myPort), step.alignPose),
              invertPose(step.neighborPort));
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

    // Wave 1: seed occurrences that explicitly author a pose.
    final explicitSeeds = [for (occ in resolved) if (occ.hasExplicitPose) occ.id];
    runBfs(explicitSeeds);

    // Wave 2: seed remaining ungrounded roots (in-degree 0 in the unsolved mate subgraph) at identity.
    final inDeg = new Map<String, Int>();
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
      final worldA = composePose(composePose(fromPose, edge.fromPose), edge.alignPose);
      final worldB = composePose(toPose, edge.toPose);
      if (!posesClose(worldA, worldB)) {
        final ownerId = edge.mate.id ?? (edge.mate.label.trim() != "" ? edge.mate.label : edge.toOcc);
        diagnostics.push(new ComponentDiagnostic("assembly.overConstrainedMate", ownerId,
          'Fixed mate "$ownerId" conflicts with already-solved rigid pose between #${edge.fromOcc} and #${edge.toOcc}',
          Warning, edge.mate.offset));
      }
    }

    // Wave 3: any occurrence still unsolved is blocked by an ungrounded rigid mate cycle.
    for (occ in resolved) {
      if (!solved.exists(occ.id)) {
        poses.set(occ.id, occ.pose);
        diagnostics.push(new ComponentDiagnostic("assembly.rigidMateCycle", occ.id,
          'Occurrence #${occ.id} is part of an ungrounded rigid mate cycle and has no explicit pose', Error,
          occOffsets.get(occ.id)));
      }
    }

    return {poses: poses, rigidChildren: rigidChildren};
  }

  internal static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>, ?rigidChildren:Map<String, Array<String>>):Map<String, BlueprintPose> {
    final poses = new Map<String, BlueprintPose>();
    final occById = new Map<String, ResolvedOccurrence>();
    final occIndex = new Map<String, Int>();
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
    final childrenByOcc = new Map<String, Array<String>>();
    final inDegree = new Map<String, Int>();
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
    final topoRank = new Map<String, Int>();
    final queue:Array<String> = [];
    for (occ in resolved) if ((inDegree.get(occ.id) ?? 0) == 0) queue.push(occ.id);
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
    for (occ in resolved) if (!topoRank.exists(occ.id)) topoRank.set(occ.id, rank++);

    parsedMates.sort((a, b) -> {
      final ra = topoRank.get(a.fromOcc) ?? 0;
      final rb = topoRank.get(b.fromOcc) ?? 0;
      if (ra != rb) return ra < rb ? -1 : 1;
      return a.index < b.index ? -1 : (a.index > b.index ? 1 : 0);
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

      final jointFrame = resolveJointFrame(parentOcc, entry.fromPort, parentPose, childOcc, entry.toPort, childPose);
      final wx = jointFrame.xx * mate.axisX + jointFrame.yx * mate.axisY + jointFrame.zx * mate.axisZ;
      final wy = jointFrame.xy * mate.axisX + jointFrame.yy * mate.axisY + jointFrame.zy * mate.axisZ;
      final wz = jointFrame.xz * mate.axisX + jointFrame.yz * mate.axisY + jointFrame.zz * mate.axisZ;
      final wLen = Math.sqrt(wx * wx + wy * wy + wz * wz);
      if (wLen <= 1e-9) continue;
      final ux = wx / wLen;
      final uy = wy / wLen;
      final uz = wz / wLen;

      final normKind = mate.kind.trim().toLowerCase();
      final delta:BlueprintPose = if (normKind == "prismatic") {
        BlueprintPose.translate(ux * q, uy * q, uz * q);
      } else {
        rotationAroundAxis(jointFrame.ox, jointFrame.oy, jointFrame.oz, ux, uy, uz, q);
      };

      // Propagate rigid transform to child and all downstream occurrences in its kinematic subtree.
      final subtree = collectDownstream(entry.toOcc, entry.fromOcc, childrenByOcc);
      for (id in subtree) {
        final existing = poses.get(id);
        if (existing != null) poses.set(id, composePose(delta, existing));
      }
    }

    return poses;
  }

  static function collectAssignments(parent:Block, childKind:String, pathFn:Block->String, model:Evaluator,
      ownerId:String, diagnostics:Array<ComponentDiagnostic>):Map<String, AuthoredAssignment> {
    final map = new Map<String, AuthoredAssignment>();
    for (child in parent.children) {
      if (child.kind != childKind || child.labels.length != 1) continue;
      final name = child.labels[0];
      if (map.exists(name)) {
        diagnostics.push(new ComponentDiagnostic("assembly.duplicate" + (childKind == "set" ? "Set" : "Host"), ownerId,
          'Duplicate $childKind "$name" on #$ownerId', Error, child.start));
        continue;
      }
      final valField = child.field("value");
      if (valField == null) continue;
      final value = switch model.resolve(pathFn(child) + ".value") {
        case Ok(v): v;
        case Err(_): Value.Nil;
      };
      final formula = !ComponentAssemblyEdits.isLiteral(valField.expression);
      map.set(name, new AuthoredAssignment(name, value, valField.text(), formula, child.start));
    }
    return map;
  }

  static function hasAuthoredPose(block:Block):Bool {
    return block.field("x") != null || block.field("y") != null || block.field("z") != null
      || block.field("yaw") != null || block.field("pitch") != null || block.field("roll") != null;
  }

  static function datumPortPose(occ:ResolvedOccurrence, portName:String):Null<BlueprintPose> {
    final port = occ.blueprint?.port(portName);
    if (port == null) return null;
    return switch port.anchor {
      case DatumFrame(pose): pose;
      case TopologyAnchor(_): null;
    };
  }

  static function evaluatePose(model:Evaluator, prefix:String):BlueprintPose {
    final x = resolveFloat(model, prefix + ".x");
    final y = resolveFloat(model, prefix + ".y");
    final z = resolveFloat(model, prefix + ".z");
    final yaw = resolveFloat(model, prefix + ".yaw");
    final pitch = resolveFloat(model, prefix + ".pitch");
    final roll = resolveFloat(model, prefix + ".roll");
    if (yaw == 0.0 && pitch == 0.0 && roll == 0.0) return BlueprintPose.translate(x, y, z);
    final degToRad = Math.PI / 180.0;
    final cy = Math.cos(yaw * degToRad), sy = Math.sin(yaw * degToRad);
    final cp = Math.cos(pitch * degToRad), sp = Math.sin(pitch * degToRad);
    final cr = Math.cos(roll * degToRad), sr = Math.sin(roll * degToRad);
    return new BlueprintPose(x, y, z,
      cy * cp, sy * cp, -sp,
      cy * sp * sr - sy * cr, sy * sp * sr + cy * cr, cp * sr,
      cy * sp * cr + sy * sr, sy * sp * cr - cy * sr, cp * cr);
  }

  static function validatePortRef(ref:String, ownerKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(new ComponentDiagnostic('assembly.invalid$ownerKind', ownerId,
        'Invalid port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve mates to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.mateMissingOccurrence", ownerId,
        'Port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint != null && occ.blueprint.port(parsed.portName) == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.mateMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
    }
  }

  static function validateConnectionEndpoint(ref:String, connKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.invalidConnection", ownerId,
        'Invalid connection port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve connections to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.connectionMissingOccurrence", ownerId,
        'Connection port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint == null) return;
    final port = occ.blueprint.port(parsed.portName);
    if (port == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.connectionMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
      return;
    }
    if (connKind.trim() == "") return;
    final declaredDomain = portServiceDomain(port);
    if (declaredDomain != null) {
      if (!domainMatches(connKind, declaredDomain)) {
        diagnostics.push(new ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
          'Connection kind "$connKind" is incompatible with port "$ref" service domain "$declaredDomain"', Error,
          offset));
      }
    } else if (port.kind.trim() != "" && !domainMatches(connKind, port.kind)) {
      diagnostics.push(new ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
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
      diagnostics:Array<ComponentDiagnostic>):Null<BlueprintPort> {
    final parsed = splitPortRef(target);
    if (parsed == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.invalidPort", name,
        'Invalid promoted port target "$target" (expected "<occurrenceId>.<portName>")', Error, offset));
      return null;
    }
    if (unresolvedById.exists(parsed.occId)) return null;
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.portMissingOccurrence", name,
        'Promoted port "$name" references unknown occurrence #${parsed.occId}', Error, offset));
      return null;
    }
    if (occ.blueprint == null) return null;
    final childPort = occ.blueprint.port(parsed.portName);
    if (childPort == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.portMissingTarget", name,
        'Promoted port "$name": occurrence #${parsed.occId} has no port "${parsed.portName}"', Error, offset));
      return null;
    }
    final anchor:PortAnchor = switch childPort.anchor {
      case DatumFrame(localPose): DatumFrame(composePose(occ.pose, localPose));
      case TopologyAnchor(sel):
        TopologyAnchor(new TopologySelector(occ.id, sel.kind, sel.selector));
    };
    final meta = new Map<String, Value>();
    for (k => v in childPort.metadata) meta.set(k, v);
    meta.set("promotedFrom", Text(target));
    return new BlueprintPort(name, childPort.kind, anchor, meta);
  }

  internal static function occurrenceIdFromPortRef(ref:String):Null<String> {
    final parsed = splitPortRef(ref);
    return parsed == null ? null : parsed.occId;
  }

  internal static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.splitOnce(".");
    if (pair == null || pair.before == "" || pair.after == "") return null;
    final occId = pair.before.trim();
    final portName = pair.after.trim();
    if (occId == "" || portName == "" || portName.contains(".")) return null;
    return {occId: occId, portName: portName};
  }

  static function parseMateAlign(model:Evaluator, block:Block, prefix:String, ownerId:String,
      diagnostics:Array<ComponentDiagnostic>):String {
    if (block.field("align") == null && !model.hasBinding(prefix + ".align")) return "coincident";
    return switch model.resolve(prefix + ".align") {
      case Ok(Text(raw)):
        final norm = raw.trim().toLowerCase();
        switch norm {
          case "coincident": "coincident";
          case "face_to_face": "face_to_face";
          default:
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAlign", ownerId,
              'Invalid mate align "$raw" (expected "coincident" or "face_to_face")', Error, block.start));
            "coincident";
        }
      case Ok(Nil):
        "coincident";
      default:
        diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAlign", ownerId,
          'Mate "$ownerId" align must be "coincident" or "face_to_face"', Error, block.start));
        "coincident";
    };
  }

  static function parseMateOffset(model:Evaluator, block:Block, prefix:String, ownerId:String,
      diagnostics:Array<ComponentDiagnostic>):{
        x:Float,
        y:Float,
        z:Float
      } {
    var ox = 0.0;
    var oy = 0.0;
    var oz = 0.0;
    if (block.field("offset") != null || model.hasBinding(prefix + ".offset")) {
      switch model.resolve(prefix + ".offset") {
        case Ok(Number(n, dim)):
          if (!Math.isFinite(n)) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
              'Mate "$ownerId" offset must be finite', Error, block.start));
          } else {
            if (dim != "" && dim != "length") {
              diagnostics.push(new ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
                'Mate "$ownerId" field "offset" has incompatible unit dimension "$dim" (expected "length")', Error,
                block.start));
            }
            oz += n;
          }
        case Ok(List(items)) if (items.length == 3):
          final vals:Array<Float> = [];
          for (item in items) {
            switch item {
              case Number(n, dim) if (Math.isFinite(n)):
                if (dim != "" && dim != "length") {
                  diagnostics.push(new ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
                    'Mate "$ownerId" field "offset" component has incompatible unit dimension "$dim" (expected "length")',
                    Error, block.start));
                }
                vals.push(n);
              default:
            }
          }
          if (vals.length != 3) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
              'Mate "$ownerId" offset 3-vector must contain 3 finite lengths', Error, block.start));
          } else {
            ox += vals[0];
            oy += vals[1];
            oz += vals[2];
          }
        case Ok(Nil):
        default:
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateOffset", ownerId,
            'Mate "$ownerId" offset must be a length (along +Z) or 3-vector [dx, dy, dz]', Error, block.start));
      }
    }
    final oxField = resolveMateNumber(model, block, prefix, "offsetX", "length", ownerId, diagnostics);
    final oyField = resolveMateNumber(model, block, prefix, "offsetY", "length", ownerId, diagnostics);
    final ozField = resolveMateNumber(model, block, prefix, "offsetZ", "length", ownerId, diagnostics);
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
      return new BlueprintPose(mate.offsetX, mate.offsetY, mate.offsetZ,
        c, s, 0.0,
        s, -c, 0.0,
        0.0, 0.0, -1.0);
    }
    return new BlueprintPose(mate.offsetX, mate.offsetY, mate.offsetZ,
      c, s, 0.0,
      -s, c, 0.0,
      0.0, 0.0, 1.0);
  }

  static function parseMateAxis(model:Evaluator, block:Block, prefix:String, ownerId:String,
      diagnostics:Array<ComponentDiagnostic>):{
        text:String,
        x:Float,
        y:Float,
        z:Float
      } {
    final fallback = {text: "z", x: 0.0, y: 0.0, z: 1.0};
    if (block.field("axis") == null && !model.hasBinding(prefix + ".axis")) return fallback;
    return switch model.resolve(prefix + ".axis") {
      case Ok(Text(raw)):
        final norm = raw.trim().toLowerCase();
        switch norm {
          case "x", "+x": {text: "x", x: 1.0, y: 0.0, z: 0.0};
          case "-x": {text: "-x", x: -1.0, y: 0.0, z: 0.0};
          case "y", "+y": {text: "y", x: 0.0, y: 1.0, z: 0.0};
          case "-y": {text: "-y", x: 0.0, y: -1.0, z: 0.0};
          case "z", "+z": {text: "z", x: 0.0, y: 0.0, z: 1.0};
          case "-z": {text: "-z", x: 0.0, y: 0.0, z: -1.0};
          default:
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
              'Invalid mate axis "$raw" (expected "x", "y", "z", "-x", "-y", "-z", or 3-vector)', Error, block.start));
            fallback;
        }
      case Ok(List(items)) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          switch item {
            case Number(n, _) if (Math.isFinite(n)): nums.push(n);
            default:
          }
        }
        if (nums.length != 3) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must contain 3 finite numbers', Error, block.start));
          return fallback;
        }
        final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
        if (len <= 1e-9) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must be non-zero', Error, block.start));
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
        diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
          'Mate "$ownerId" axis must be an axis string ("x".."z") or 3-vector', Error, block.start));
        fallback;
    };
  }

  static function resolveMateNumber(model:Evaluator, block:Block, prefix:String, key:String,
      expectedDim:Null<String>, ownerId:String, diagnostics:Array<ComponentDiagnostic>):Null<Float> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Number(n, dim)):
        if (!Math.isFinite(n)) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateValue", ownerId,
            'Mate "$ownerId" field "$key" must be a finite number', Error, block.start));
          return null;
        }
        if (dim != "" && expectedDim != null && dim != expectedDim) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
            'Mate "$ownerId" field "$key" has incompatible unit dimension "$dim" (expected "$expectedDim")', Error,
            block.start));
        }
        n;
      case Ok(Nil):
        null;
      default:
        diagnostics.push(new ComponentDiagnostic("assembly.invalidMateValue", ownerId,
          'Mate "$ownerId" field "$key" must be a number', Error, block.start));
        null;
    };
  }

  static function resolveJointFrame(parentOcc:ResolvedOccurrence, fromPortName:String, parentPose:BlueprintPose,
      childOcc:ResolvedOccurrence, toPortName:String, childPose:BlueprintPose):BlueprintPose {
    final fromPort = parentOcc.blueprint?.port(fromPortName);
    if (fromPort != null) if (fromPort.anchor is DatumFrame(localFrom)) return composePose(parentPose, localFrom);
    final toPort = childOcc.blueprint?.port(toPortName);
    if (toPort != null) if (toPort.anchor is DatumFrame(localTo)) return composePose(childPose, localTo);
    return new BlueprintPose(childPose.ox, childPose.oy, childPose.oz,
      parentPose.xx, parentPose.xy, parentPose.xz,
      parentPose.yx, parentPose.yy, parentPose.yz,
      parentPose.zx, parentPose.zy, parentPose.zz);
  }

  static function rotationAroundAxis(px:Float, py:Float, pz:Float, ux:Float, uy:Float, uz:Float,
      angleDeg:Float):BlueprintPose {
    final rad = angleDeg * Math.PI / 180.0;
    final c = Math.cos(rad);
    final s = Math.sin(rad);
    final t = 1.0 - c;

    // Columns of Rodrigues rotation matrix R(u, rad).
    final xx = t * ux * ux + c;
    final xy = t * ux * uy + s * uz;
    final xz = t * ux * uz - s * uy;

    final yx = t * ux * uy - s * uz;
    final yy = t * uy * uy + c;
    final yz = t * uy * uz + s * ux;

    final zx = t * ux * uz + s * uy;
    final zy = t * uy * uz - s * ux;
    final zz = t * uz * uz + c;

    // Origin shift: o = p - R * p so pivot p remains fixed.
    final rpx = xx * px + yx * py + zx * pz;
    final rpy = xy * px + yy * py + zy * pz;
    final rpz = xz * px + yz * py + zz * pz;
    return new BlueprintPose(px - rpx, py - rpy, pz - rpz, xx, xy, xz, yx, yy, yz, zx, zy, zz);
  }

  static function collectDownstream(startOcc:String, parentOcc:String,
      childrenByOcc:Map<String, Array<String>>):Array<String> {
    final visited = new Map<String, Bool>();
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

  static function invertPose(p:BlueprintPose):BlueprintPose {
    final ox = -(p.xx * p.ox + p.xy * p.oy + p.xz * p.oz);
    final oy = -(p.yx * p.ox + p.yy * p.oy + p.yz * p.oz);
    final oz = -(p.zx * p.ox + p.zy * p.oy + p.zz * p.oz);
    return new BlueprintPose(ox, oy, oz, p.xx, p.yx, p.zx, p.xy, p.yy, p.zy, p.xz, p.yz, p.zz);
  }

  static function posesClose(a:BlueprintPose, b:BlueprintPose, posTol:Float = 1e-3, rotTol:Float = 1e-3):Bool {
    return Math.abs(a.ox - b.ox) <= posTol && Math.abs(a.oy - b.oy) <= posTol && Math.abs(a.oz - b.oz) <= posTol
      && Math.abs(a.xx - b.xx) <= rotTol && Math.abs(a.xy - b.xy) <= rotTol && Math.abs(a.xz - b.xz) <= rotTol
      && Math.abs(a.yx - b.yx) <= rotTol && Math.abs(a.yy - b.yy) <= rotTol && Math.abs(a.yz - b.yz) <= rotTol
      && Math.abs(a.zx - b.zx) <= rotTol && Math.abs(a.zy - b.zy) <= rotTol && Math.abs(a.zz - b.zz) <= rotTol;
  }

  static function composePose(parent:BlueprintPose, child:BlueprintPose):BlueprintPose {
    final ox = parent.ox + parent.xx * child.ox + parent.yx * child.oy + parent.zx * child.oz;
    final oy = parent.oy + parent.xy * child.ox + parent.yy * child.oy + parent.zy * child.oz;
    final oz = parent.oz + parent.xz * child.ox + parent.yz * child.oy + parent.zz * child.oz;
    final xx = parent.xx * child.xx + parent.yx * child.xy + parent.zx * child.xz;
    final xy = parent.xy * child.xx + parent.yy * child.xy + parent.zy * child.xz;
    final xz = parent.xz * child.xx + parent.yz * child.xy + parent.zz * child.xz;
    final yx = parent.xx * child.yx + parent.yx * child.yy + parent.zx * child.yz;
    final yy = parent.xy * child.yx + parent.yy * child.yy + parent.zy * child.yz;
    final yz = parent.xz * child.yx + parent.yz * child.yy + parent.zz * child.yz;
    final zx = parent.xx * child.zx + parent.yx * child.zy + parent.zx * child.zz;
    final zy = parent.xy * child.zx + parent.yy * child.zy + parent.zy * child.zz;
    final zz = parent.xz * child.zx + parent.yz * child.zy + parent.zz * child.zz;
    return new BlueprintPose(ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz);
  }

  static function resolveOptionalString(model:Evaluator, block:Block, prefix:String, key:String):Null<String> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Text(s)): s;
      default: null;
    };
  }

  static function resolveFloat(model:Evaluator, key:String):Float {
    return switch model.resolve(key) {
      case Ok(Number(n, _)): n;
      default: 0.0;
    };
  }

  static function resolveFloatWithDefault(model:Evaluator, key:String, fallback:Float):Float {
    return switch model.resolve(key) {
      case Ok(Number(n, _)): n;
      default: fallback;
    };
  }

  static function resolveOptionalFloat(model:Evaluator, block:Block, prefix:String, key:String):Null<Float> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Number(n, _)): n;
      default: null;
    };
  }
}
