package materia.component;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.schema.Schema;
import std.text.StringBuilder;
import std.text.TextCursor;

enum ComponentSourceKind {
  Code;
  HxonPart;
  PinnedAsset;
  Assembly;
}

/** One authored parameter exposed by a component. */
struct InputSpec {
  public final name:String;
  public final type:String;
  public final defaultValue:Null<Value> = null;
  public final unit:Null<String> = null;
  public final hints:ParameterHints = ParameterHints();
  public final description:String = "";
  public final required:Bool = false;
}

/** One context input supplied by the hosting assembly or parent (e.g. wall depth or DAG measurement). */
struct HostInputSpec {
  public final name:String;
  public final type:String;
  public final required:Bool = true;
  public final description:String = "";
}

/** Dynamic inspector/validation metadata for a single input returned by `describe()`. */
struct FieldControl {
  public final hints:ParameterHints;
  public final enabled:Bool = true;
  public final visible:Bool = true;
  public final defaultValue:Null<Value> = null;
}

/** Output of `describe(inputs, host)`: dynamic choices, bounds, visibility and pre-build findings. */
struct InterfaceState {
  public final controls:Map<String, FieldControl>;
  public final findings:ReadonlyArray<ComponentDiagnostic>;
}

/** Identity metadata for a `ComponentDescriptor`. */
typedef ComponentMeta = {
  id:String,
  label:String,
  version:String,
  sourceKind:ComponentSourceKind,
  /** The file the component was read from, when it has one. */
  ?sourcePath:String
}

/** Neutral, domain-independent definition of any component (code, CAD part, pinned asset or assembly).
    Implements the ADR-006 two-function pure protocol: `describe()` and `build()`. */
class ComponentDescriptor {
  public final id:String;
  public final label:String;
  public final version:String;
  public final sourceKind:ComponentSourceKind;
  public final sourcePath:Null<String>;
  public final inputs:ReadonlyArray<InputSpec>;
  public final hostInputs:ReadonlyArray<HostInputSpec>;
  final describeFn:Null<(Map<String, Value>, Map<String, Value>) -> InterfaceState>;
  final byName:Map<String, InputSpec>;

  public function new(meta:ComponentMeta,
      inputs:Array<InputSpec>, hostInputs:Array<HostInputSpec>,
      final buildFn:(Map<String, Value>, Map<String, Value>) -> Result<Blueprint, String>,
      ?describeFn:(Map<String, Value>, Map<String, Value>) -> InterfaceState) {
    id = meta.id;
    label = meta.label;
    version = meta.version;
    sourceKind = meta.sourceKind;
    sourcePath = meta.sourcePath;
    this.inputs = inputs;
    this.hostInputs = hostInputs;
    this.describeFn = describeFn;
    byName = Map();
    for (spec in inputs) byName.set(spec.name, spec);
  }

  public function input(name:String):Null<InputSpec> return byName.get(name);

  public function defaultValues():Map<String, Value> {
    final values = Map<String, Value>();
    for (spec in inputs) {
      if (spec.defaultValue != null) values.set(spec.name, spec.defaultValue);
    }
    return values;
  }

  /** Merge authored inputs with declared defaults and return dynamic control state. */
  public function describe(authored:Map<String, Value>, ?host:Map<String, Value>):InterfaceState {
    final resolved = mergeDefaults(authored);
    final hostValues = host ?? Map();
    final controls = Map<String, FieldControl>();
    for (spec in inputs) controls.set(spec.name, FieldControl(spec.hints, true, true, spec.defaultValue));
    if (describeFn == null) return InterfaceState(controls, []);
    final dynamicState = describeFn(resolved, hostValues);
    for (key => control in dynamicState.controls) controls.set(key, control);
    return InterfaceState(controls, dynamicState.findings);
  }

  /** Validate required authored/host inputs, fill static & dynamic defaults, and produce a pure-data Blueprint. */
  public function build(authored:Map<String, Value>, ?host:Map<String, Value>):Result<Blueprint, String> {
    final resolved = mergeDefaults(authored);
    for (spec in inputs) {
      if (spec.required && !resolved.exists(spec.name))
        return Err('Component $id missing required input "${spec.name}"');
    }
    final hostValues = host ?? Map();
    for (spec in hostInputs) {
      if (spec.required && !hostValues.exists(spec.name))
        return Err('Component $id missing required host input "${spec.name}"');
    }
    final state = describe(resolved, hostValues);
    for (spec in inputs) {
      final control = state.controls.get(spec.name);
      if (!authored.exists(spec.name) && control != null && control.defaultValue != null) {
        resolved.set(spec.name, control.defaultValue);
      }
      final value = resolved.get(spec.name);
      if (value != null && control != null) {
        switch value {
          case Number(n, _):
            if (control.hints.minimum != null && n < control.hints.minimum)
              return Err('Input "${spec.name}" ($n) is below minimum ${control.hints.minimum}');
            if (control.hints.maximum != null && n > control.hints.maximum)
              return Err('Input "${spec.name}" ($n) exceeds maximum ${control.hints.maximum}');
          case Text(s) if (control.hints.choices.length > 0 && !control.hints.choices.contains(s)):
            return Err('Input "${spec.name}" ("$s") is not in allowed choices');
          default:
        }
      }
    }
    return buildFn(resolved, hostValues);
  }

  /** Derive a ComponentContract directly from this descriptor so TypeFamily / Inspector reuse works cleanly. */
  public function contract(definitionKind:String = "componentType",
      instanceKind:String = "component"):Result<ComponentContract, String> {
    final unitByDimension = Map<String, String>();
    for (spec in inputs) {
      if (spec.unit != null) {
        final cursor = TextCursor(spec.type);
        if (cursor.skipText("quantity:")) unitByDimension.set(spec.type.slice(cursor.index()), spec.unit);
      }
    }
    final unitFn = (dim:String) -> unitByDimension.get(dim);
    final schemaSource = try schemaSource(definitionKind, instanceKind, unitFn);
    final parsed = try Schema.parse(schemaSource);
    final family = TypeFamily(definitionKind, instanceKind);
    _ = try family.check(parsed);
    final contextual = parsed.withDefaults((block, key) -> family.inherited(parsed, block, key, (kind, id) -> [
      kind,
      "id_" + id
    ]));
    return Ok(ComponentContract(family, contextual, unitFn, key -> byName.get(key)?.hints ?? ParameterHints()));
  }

  function schemaSource(definitionKind:String, instanceKind:String,
      unitFn:(String) -> Null<String>):Result<String, String> {
    final rootKind = (definitionKind == "component" || instanceKind == "component") ? "document" : "component";
    final out = StringBuilder();
    out.append('schema "$rootKind" {\n');
    out.append('  block "$rootKind" { children = ["$definitionKind", "$instanceKind"] }\n');
    out.append('  block "$definitionKind" {\n    labels = 1\n');
    for (spec in inputs) try appendFieldRule(out, spec, true, unitFn);
    out.append('  }\n');
    out.append('  block "$instanceKind" {\n    labels = 1\n');
    out.append('    field "type" { type = "String" default = "" }\n');
    for (spec in inputs) try appendFieldRule(out, spec, false, unitFn);
    out.append('  }\n');
    out.append('}\n');
    return Ok(out.toString());
  }

  static function appendFieldRule(out:StringBuilder, spec:InputSpec, includeDefault:Bool,
      unitFn:(String) -> Null<String>):Result<Void, String> {
    out.append('    field "${spec.name}" { type = "${spec.type}"');
    if (includeDefault && spec.defaultValue != null) {
      final encoded = try TypeFamily.encode(spec.defaultValue, unitFn);
      out.append(' default = $encoded');
    } else if (!includeDefault) {
      out.append(' required = false');
    } else if (!spec.required) {
      out.append(' required = false');
    }
    if (spec.hints.choices.length > 0) {
      final items = [for (c in spec.hints.choices) std.json.Json.print(Text(c))];
      out.append(' values = [' + items.join(", ") + ']');
    }
    out.append(' }\n');
    return Ok();
  }

  function mergeDefaults(authored:Map<String, Value>):Map<String, Value> {
    final merged = Map<String, Value>();
    for (spec in inputs) {
      if (spec.defaultValue != null) merged.set(spec.name, spec.defaultValue);
    }
    for (key => value in authored) merged.set(key, value);
    return merged;
  }
}
