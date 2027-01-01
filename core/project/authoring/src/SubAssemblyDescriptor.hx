package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssemblyInputs.AssemblySchemaInput;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Value;
import std.schema.Hxon;

/** How the assembly being evaluated embeds a sub-assembly. */
internal struct SubAssemblyEvalContext {
  public final activeSubAssemblies:ReadonlyArray<String> = [];
  public final flexible:Bool = false;
  public final jointOverrides:Null<Map<String, Float>> = null;
}

/** A component whose blueprint is another assembly, evaluated again for each set of inputs. */
internal class SubAssemblyDescriptor extends ComponentDescriptor {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;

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

  /** Describes the assembly in `source` as a component: its exported params, or else all of them, are the inputs. */
  public static function fromSource(id:String, version:String, source:String, registry:ComponentRegistry,
      ?label:String):Result<ComponentDescriptor, String> {
    final trimmedId = id.trim();
    if (trimmedId == "") return Err("Sub-assembly component ID must not be empty");
    final trimmedVersion = version.trim();
    if (trimmedVersion == "") return Err('Sub-assembly "$trimmedId" version must not be empty');

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err('Sub-assembly "$trimmedId": expected one assembly root block');
    final root = doc.roots[0];
    final pathFn = ComponentAssemblyEditHelpers.blockPaths();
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

      final effectiveSource = switch ComponentAssemblyComponentEdits.applyParamsWithDimensions(source, inputs,
        dimensionsByParam) {
          case Ok(s): s;
          case Err(reason):
            return InterfaceState(controls, [
              ComponentDiagnostic("assembly.invalidSubAssemblyParams", trimmedId, reason, Error)
            ]);
        };
      return switch ComponentAssemblyEval.open(effectiveSource, registry, nextStack) {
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

      final effectiveSource = try ComponentAssemblyComponentEdits.applyParamsWithDimensions(source, inputs,
        dimensionsByParam);
      var evaluated = try ComponentAssemblyEval.open(effectiveSource, registry, nextStack);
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
}
