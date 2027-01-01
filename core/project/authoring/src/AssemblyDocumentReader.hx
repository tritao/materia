package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.AssemblyBomItem;
import materia.project.authoring.ComponentAssembly.AssemblyConnection;
import materia.project.authoring.ComponentAssembly.AssemblyParam;
import materia.project.authoring.ComponentAssemblyInputs.AssemblySchemaInput;
import materia.project.authoring.ComponentAssembly.AssemblyUse;
import materia.project.authoring.ComponentAssembly.AssemblyVariant;
import materia.project.authoring.ComponentAssembly.AuthoredAssignment;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import materia.project.authoring.SubAssemblyDescriptor.SubAssemblyEvalContext;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Value;
import std.json.JsonValue;
import std.schema.Binding;

/**
 * Reads the declarations, occurrences, connections and BOM items of one bound assembly document, each into its own list.
 * `ComponentAssemblyEval.open` calls the readers in the order in which their findings are reported.
 */
internal class AssemblyDocumentReader {
  public final input:AssemblySchemaInput;
  public final diagnostics:Array<ComponentDiagnostic> = [];
  public final uses:Array<AssemblyUse> = [];
  public final params:Array<AssemblyParam> = [];
  public final variants:Array<AssemblyVariant> = [];
  public final resolved:Array<ResolvedOccurrence> = [];
  public final unresolved:Array<UnresolvedOccurrence> = [];
  public final resolvedById = Map<String, ResolvedOccurrence>();
  public final unresolvedById = Map<String, UnresolvedOccurrence>();
  /** Where each `component` block starts, by occurrence ID. */
  public final occOffsets = Map<String, Int>();
  public final connections:Array<AssemblyConnection> = [];
  public final bomItems:Array<AssemblyBomItem> = [];

  final pathFn:(Block) -> String;
  final blocksByKind = Map<String, Array<Block>>();
  final usesByAlias = Map<String, AssemblyUse>();
  final useErrors = Map<String, ComponentDiagnostic>();
  final paramNames = Map<String, Bool>();
  final variantsById = Map<String, AssemblyVariant>();

  public function new(root:Block, final bound:Binding<AssemblySchemaInput>, escaping pathFn:(Block) -> String) {
    this.pathFn = pathFn;
    input = bound.value;
    for (child in root.children) {
      var list = blocksByKind.get(child.kind);
      if (list == null) {
        list = [];
        blocksByKind.set(child.kind, list);
      }
      list.push(child);
    }
  }

  /** The root's `kind` blocks in source order, which is the order of the bound inputs. */
  public function blocks(kind:String):Array<Block> return blocksByKind.get(kind) ?? [];

  /** Resolves every `use` against `registry`. */
  public function readUses(registry:ComponentRegistry):Void {
    final useBlocks = blocks("use");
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
  }

  public function readParams():Void {
    final paramBlocks = blocks("param");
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
      final formula = valField != null && !ComponentAssemblyEditHelpers.isLiteral(valField.expression);
      params.push(AssemblyParam(name, value, paramInput.export, formula, valField?.text(), block.start,
        paramInput.header.id));
    }
  }

  public function readVariants():Void {
    final variantBlocks = blocks("variant");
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
  }

  /** Describes and builds every `component` occurrence. `subAssemblyStack` lists the sub-assemblies being built. */
  public function readOccurrences(subAssemblyStack:ReadonlyArray<String>):Void {
    final compBlocks = blocks("component");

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
  }

  public function readConnections():Void {
    final connBlocks = blocks("connection");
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
      AssemblyPortReferences.validateConnectionEndpoint(conn.from, conn.kind, ownerId, block.start, resolvedById,
        unresolvedById, diagnostics);
      AssemblyPortReferences.validateConnectionEndpoint(conn.to, conn.kind, ownerId, block.start, resolvedById,
        unresolvedById, diagnostics);
      connections.push(AssemblyConnection(conn.header.id, connLabel, conn.kind, conn.from, conn.to, conn.spec,
        length, block.start));
    }
  }

  public function readBomItems():Void {
    final bomBlocks = blocks("bomItem");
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
      final formula = !ComponentAssemblyEditHelpers.isLiteral(valField.expression);
      map.set(name, AuthoredAssignment(name, value, valField.text(), formula, child.start));
    }
    return map;
  }

  static function hasAuthoredPose(block:Block):Bool {
    return block.field("x") != null || block.field("y") != null || block.field("z") != null
      || block.field("yaw") != null || block.field("pitch") != null || block.field("roll") != null;
  }

  static function parseJointOverrides(raw:Null<JsonValue>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):Map<String, Float> {
    final out = Map<String, Float>();
    if (raw == null || raw.match(JsonValue.Null)) return out;
    switch raw {
      case Object(entries):
        for (entry in entries) {
          final num = AssemblyMateReader.jsonNumber(entry.value);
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
}
