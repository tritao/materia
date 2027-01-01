package materia.project.authoring;

import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentContract.ParameterSource;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.AssemblyVariant;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import std.document.Document;
import std.expression.Value;

/** Uniform parameter inspection and `use` body registration for assemblies. */
internal class ComponentAssemblyInspector {
  /** Register the bodies that `use` blocks of `source` name. One that cannot be found is left for `open` to report. */
  internal static function registerBodyReferences(source:String, registry:ComponentRegistry):Void {
    if (!source.contains("#")) return;
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return;
    };
    for (root in doc.roots) {
      for (block in root.children) {
        if (block.kind != "use") continue;
        final reference = literalText(block, "component") ?? literalText(block, "package");
        if (reference == null || !reference.contains("#")) continue;
        final pin = literalText(block, "version");
        if (registry.has(reference, pin)) continue;
        if (registry.resolveReference(reference, pin) is Ok(descriptor))
          _ = registry.register(descriptor);
      }
    }
  }

  static function literalText(block:std.document.Block, field:String):Null<String> {
    return switch block.field(field)?.expression {
      case Text(text) if (text.trim() != ""): text;
      default: null;
    };
  }

  /**
   * Uniform inspector view across all component kinds (`Code`, `HxonPart`, `PinnedAsset`, `Assembly`),
   * unresolved missing-package occurrences, and shared `variant` blocks.
   */
  internal static function inspect(assembly:EvaluatedAssembly,
      targetId:String):Result<Array<AssemblyParameterState>, String> {
    final resolved = assembly.occurrence(targetId);
    if (resolved != null) return Ok(inspectResolvedOccurrence(assembly, resolved));

    final unresolved = assembly.unresolvedOccurrence(targetId);
    if (unresolved != null) return Ok(inspectUnresolvedOccurrence(assembly, unresolved));

    final variant = assembly.variant(targetId);
    if (variant != null) return Ok(inspectVariant(assembly, variant));

    return Err('Unknown component or variant #$targetId');
  }

  internal static function inspectParam(assembly:EvaluatedAssembly, targetId:String,
      paramName:String):Result<AssemblyParameterState, String> {
    final states = try inspect(assembly, targetId);
    for (state in states) {
      if (state.spec.name == paramName) return Ok(state);
    }
    return Err('Unknown parameter "$paramName" on #$targetId');
  }

  static function inspectResolvedOccurrence(assembly:EvaluatedAssembly,
      occ:ResolvedOccurrence):Array<AssemblyParameterState> {
    final variant = occ.variantId == null ? null : assembly.variant(occ.variantId);
    final result:Array<AssemblyParameterState> = [];
    for (spec in occ.descriptor.inputs) {
      final local = occ.authoredInputs.get(spec.name);
      final inherited = local == null ? variant?.authoredInputs?.get(spec.name) : null;
      final source:ParameterSource = if (local != null) Authored
        else if (inherited != null && occ.variantId != null) Inherited(occ.variantId)
        else SchemaDefault;
      final formula = local?.formula ?? inherited?.formula ?? false;
      final expr:Null<String> = local?.expression ?? inherited?.expression;
      final variantHasFallback = variant != null && variant.authoredInputs.exists(spec.name);
      final resettable = variantHasFallback || spec.defaultValue != null || !spec.required;
      final canReset = local != null && !local.formula && resettable;
      final value = occ.resolvedInputs.get(spec.name) ?? spec.defaultValue ?? Value.Nil;
      final control = occ.interfaceState.controls.get(spec.name)
        ?? FieldControl(spec.hints, true, true, spec.defaultValue);
      result.push(AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  static function inspectUnresolvedOccurrence(assembly:EvaluatedAssembly,
      occ:UnresolvedOccurrence):Array<AssemblyParameterState> {
    final variant = occ.variantId == null ? null : assembly.variant(occ.variantId);
    final names = Map<String, Bool>();
    for (k in occ.authoredInputs.keys()) names.set(k, true);
    if (variant != null) {
      for (k in variant.authoredInputs.keys()) names.set(k, true);
    }
    final sorted = [for (k in names.keys()) k];
    sorted.sort((a, b) -> std.Comparison.compare(a, b));
    final result:Array<AssemblyParameterState> = [];
    for (name in sorted) {
      final local = occ.authoredInputs.get(name);
      final inherited = local == null ? variant?.authoredInputs?.get(name) : null;
      final source:ParameterSource = if (local != null) Authored else if (occ.variantId != null)
        Inherited(occ.variantId) else SchemaDefault;
      final value = local?.value ?? inherited?.value ?? Value.Nil;
      final formula = local?.formula ?? inherited?.formula ?? false;
      final expr:Null<String> = local?.expression ?? inherited?.expression;
      final canReset = local != null && !local.formula;
      final spec = InputSpec(name, "Any");
      final control = FieldControl(ParameterHints(), true, true, null);
      result.push(AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  static function inspectVariant(assembly:EvaluatedAssembly,
      variant:AssemblyVariant):Array<AssemblyParameterState> {
    final useEntry = assembly.useByAlias(variant.alias);
    final descriptor = useEntry?.descriptor;
    if (descriptor == null) {
      final sorted = ComponentAssemblyEditHelpers.sortedKeys(variant.authoredInputs);
      final result:Array<AssemblyParameterState> = [];
      for (name in sorted) {
        final local = variant.authoredInputs.get(name);
        if (local == null) continue;
        final spec = InputSpec(name, "Any");
        final control = FieldControl(ParameterHints(), true, true, null);
        result.push(AssemblyParameterState(spec, local.value, Authored, local.formula, local.expression,
          !local.formula, control));
      }
      return result;
    }

    final resolvedInputs = Map<String, Value>();
    for (spec in descriptor.inputs) {
      final local = variant.authoredInputs.get(spec.name);
      if (local != null) resolvedInputs.set(spec.name, local.value);
      else if (spec.defaultValue != null) resolvedInputs.set(spec.name, spec.defaultValue);
    }
    final state = descriptor.describe(resolvedInputs, Map());
    final result:Array<AssemblyParameterState> = [];
    for (spec in descriptor.inputs) {
      final local = variant.authoredInputs.get(spec.name);
      final source:ParameterSource = local != null ? Authored : SchemaDefault;
      final value = resolvedInputs.get(spec.name) ?? spec.defaultValue ?? Value.Nil;
      final formula = local != null && local.formula;
      final expr = local?.expression;
      final resettable = spec.defaultValue != null || !spec.required;
      final canReset = local != null && !local.formula && resettable;
      final control = state.controls.get(spec.name) ?? FieldControl(spec.hints, true, true, spec.defaultValue);
      result.push(AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }
}
