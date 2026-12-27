package app.core.hxon;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyDescriptor.PropertyInspectorSection;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.Exception;
import std.document.Block;
import std.document.Document;
import std.document.Field;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.schema.FieldProvenance;
import std.schema.Schema;
import std.schema.Schema.FieldRule;

/**
 * Policy hooks for projecting an HXON block's `std.schema` fields into `PropertyDescriptor` rows.
 *
 * Every hook is optional: supplying only `schema`, `document`, `model`, `context`, `blockKey`, and `onCommit`
 * yields a complete schema-driven inspector for any HXON block.
 */
class HxonSchemaFieldPolicy {
  public final onCommit:(Block, String, FieldRule, PropertyValue) -> PropertyEditResult;

  /** Globally marks projected rows read-only (for example while an unapplied text draft is active). */
  public var readOnlyAll:Bool = false;

  /** Optional field filter. Returning false omits the field. */
  public var includeField:Null<(Block, String, FieldRule) -> Bool> = null;

  /** Optional field ordering override. Receives available schema field names and returns the order to emit. */
  public var fieldOrder:Null<(Block, Array<String>) -> Array<String>> = null;

  /** Optional descriptor ID override (defaults to `blockKey(block) + "." + name`). */
  public var descriptorIdFor:Null<(Block, String, String) -> String> = null;

  /** Optional model lookup key override (for example inheriting a preset value from another block). */
  public var readKey:Null<(Block, String, String) -> String> = null;

  /** Optional custom descriptor provider for fields that own a specialized inspector (return null to use default). */
  public var customDescriptor:Null<(Block, String, FieldRule, String) -> Null<PropertyDescriptor>> = null;

  /** Optional category override. Defaults to the block's primary label or kind. */
  public var categoryFor:Null<(Block, String, FieldRule) -> String> = null;

  /** Optional label override. Defaults to humanized field name plus subtle provenance / formula indicator. */
  public var labelFor:Null<(Block, String, FieldRule, Null<FieldProvenance>, Bool) -> String> = null;

  /** Optional description override. Receives the default schema + provenance description as its last argument. */
  public var descriptionFor:Null<(Block, String, FieldRule, Null<FieldProvenance>, Bool,
    Null<String>) -> Null<String>> = null;

  /** Optional dropdown choices override. Return null to use schema `values` / `reference:KIND` automatically. */
  public var choicesFor:Null<(Block, String, FieldRule) -> Null<Array<PropertyOption>>> = null;

  /** Optional filter for candidate blocks in automatic `reference:KIND` pickers. */
  public var referenceFilter:Null<(Block, String, FieldRule, Block) -> Bool> = null;

  /** Optional option label formatter for candidate blocks in automatic `reference:KIND` pickers. */
  public var referenceLabelFor:Null<(Block, String, FieldRule, Block) -> String> = null;

  /** Optional label for the unset `"none"` option in automatic `reference:KIND` pickers. */
  public var noneLabelFor:Null<(Block, String, FieldRule) -> String> = null;

  /** Optional unit override. Return null to derive from `quantity:*` via `context`, or `""` to omit unit. */
  public var unitFor:Null<(Block, String, FieldRule) -> Null<String>> = null;

  /** Optional numeric step override. */
  public var stepFor:Null<(Block, String, FieldRule) -> Null<Float>> = null;

  /** Optional read-only predicate override. */
  public var readOnlyFor:Null<(Block, String, FieldRule, Null<Field>, Null<FieldProvenance>) -> Bool> = null;

  /** Optional value projection override (return null to use standard typed value mapping). */
  public var valueFor:Null<(Block, String, FieldRule, Value, Bool) -> Null<PropertyValue>> = null;

  /** Optional reset-to-default callback for explicit optional fields that have an inherited or schema default. */
  public var onReset:Null<(Block, String, FieldRule) -> Void> = null;

  /** Optional predicate controlling whether reset-to-default is offered for an explicit field. */
  public var canResetFor:Null<(Block, String, FieldRule, Null<FieldProvenance>) -> Bool> = null;

  /** Optional flag: when false, empty reference fields stay plain text unless `choicesFor` supplies options. */
  public var referencePickers:Bool = true;

  public function new(public final schema:Schema, public final document:Document, public final model:Evaluator,
      public final context:Context, public final blockKey:(Block) -> String,
      escaping onCommit:(Block, String, FieldRule, PropertyValue) -> PropertyEditResult) {
    this.onCommit = onCommit;
  }
}

/** Display and interaction options for `HxonSchemaInspector.render`. */
typedef SchemaInspectorRenderOptions = {
  ?label:String,
  ?style:LayoutStyle,
  ?controller:PropertyInspectorController,
  ?enabled:Bool,
  ?labelWidth:Float,
  ?scrollable:Bool
}

private typedef ResetFieldTarget = {
  block:Block,
  name:String,
  spec:FieldRule,
  provenance:Null<FieldProvenance>,
  current:PropertyValue,
  isDropdown:Bool,
  isReference:Bool
}

/**
 * Reusable `std.schema`-driven HXON inspector.
 *
 * Maps `FieldRule` metadata directly to `PropertyDescriptor` controls rendered by `PropertyInspector`:
 * - `quantity:*` -> unit-aware numeric field (`PropertyType.Float` + canonical unit suffix from `Context`)
 * - `values = [...]` -> choice dropdown (`PropertyType.Enum`)
 * - `reference:KIND` / `reference` -> kind-filtered block picker (`PropertyType.Enum`)
 * - `Bool` / `Int` / `Float` / `String` -> standard typed controls
 * - `description` + `FieldProvenance` -> help caption, provenance indicator, and reset-to-default hook
 */
class HxonSchemaInspector {
  /** Key used in dropdown options to represent an empty string or unset optional reference. */
  public static inline final NONE_KEY = "none";

  /** Project all eligible schema fields of `block` into sorted `PropertyDescriptor` rows. */
  public static function blockDescriptors(block:Block, policy:HxonSchemaFieldPolicy,
      ?into:Array<PropertyDescriptor>):Array<PropertyDescriptor> {
    final result = into ?? [];
    final rule = policy.schema.rule(block.kind);
    if (rule == null) return result;
    final rawNames = [for (name in rule.fields.keys()) name];
    rawNames.sort((a, b) -> std.Comparison.compare(a, b));
    final names = policy.fieldOrder != null ? policy.fieldOrder(block, rawNames) : rawNames;
    final prefix = policy.blockKey(block);
    for (name in names) {
      final spec = rule.fields.get(name);
      if (spec == null) continue;
      if (policy.includeField != null && !policy.includeField(block, name, spec)) continue;
      final key = prefix + "." + name;
      final descriptorId = policy.descriptorIdFor != null ? policy.descriptorIdFor(block, name, key) : key;
      if (policy.customDescriptor != null) {
        final custom = policy.customDescriptor(block, name, spec, descriptorId);
        if (custom != null) {
          result.push(custom);
          continue;
        }
      }
      final descriptor = fieldDescriptor(block, name, spec, key, policy);
      if (descriptor != null) result.push(descriptor);
    }
    return result;
  }

  /** Look up `name` in `policy.schema` for `block` and project it into a `PropertyDescriptor`. */
  public static function singleField(block:Block, name:String,
      policy:HxonSchemaFieldPolicy):Null<PropertyDescriptor> {
    final spec = policy.schema.fieldRule(block.kind, name);
    if (spec == null) return null;
    return fieldDescriptor(block, name, spec, policy.blockKey(block) + "." + name, policy);
  }

  /** Project a single schema field of `block` into a `PropertyDescriptor`, or null for unsupported non-scalar values. */
  public static function fieldDescriptor(block:Block, name:String, spec:FieldRule, key:String,
      policy:HxonSchemaFieldPolicy):Null<PropertyDescriptor> {
    final field = block.field(name);
    final provenance = policy.schema.fieldProvenance(block, name);
    final isFormula = field != null && !isEditableExpression(field.expression);
    final refKind = isListType(spec.type) ? null : Schema.referenceKind(spec.type);
    final defaultDesc = buildDescription(block, name, spec, provenance, isFormula);

    final options = PropertyDescriptorOptions {
      category = policy.categoryFor != null ? policy.categoryFor(block, name, spec) : defaultCategory(block),
      recordHistory = false,
      description = policy.descriptionFor != null
        ? policy.descriptionFor(block, name, spec, provenance, isFormula, defaultDesc) : defaultDesc
    };

    final explicitChoices = policy.choicesFor != null ? policy.choicesFor(block, name, spec) : null;
    final allowedValues = spec.values;
    if (explicitChoices != null) {
      for (choice in explicitChoices) options.options.push(choice);
    } else if (allowedValues != null && allowedValues.length > 0 && !isListType(spec.type)) {
      for (choice in allowedValues) {
        final optionKey = choice == "" ? NONE_KEY : choice;
        options.options.push(PropertyOption(optionKey, optionKey));
      }
    } else if (policy.referencePickers && refKind != null) {
      final noneLabel = policy.noneLabelFor != null ? policy.noneLabelFor(block, name, spec) : null;
      final refFilter = policy.referenceFilter;
      final refLabel = policy.referenceLabelFor;
      for (opt in referenceOptions(policy.document, block, spec, refKind, noneLabel,
        refFilter == null ? null : c -> refFilter(block, name, spec, c),
        refLabel == null ? null : c -> refLabel(block, name, spec, c))) {
        options.options.push(opt);
      }
    }

    final lookupKey = policy.readKey != null ? policy.readKey(block, name, key) : key;
    final resolvedValue = resolveFieldValue(policy.model, lookupKey, field, spec, refKind);
    if (resolvedValue == null) return null;

    final isDropdown = options.options.length > 0;
    final elemType = Schema.elementType(spec.type);
    var quantityDim = elemType.startsWith("quantity:") ? elemType.removePrefix("quantity:") : null;
    if (quantityDim == null && elemType == "Any") {
      switch resolvedValue {
        case Number(_, dim) if (dim != ""): quantityDim = dim;
        default:
      }
    }
    final type = isDropdown ? PropertyType.Enum : switch elemType {
      case "Bool": PropertyType.Bool;
      case "Int": PropertyType.Int;
      case "Float": PropertyType.Float;
      case _ if (quantityDim != null): PropertyType.Float;
      case "Any":
        switch resolvedValue {
          case Number(_, _): PropertyType.Float;
          case Boolean(_): PropertyType.Bool;
          default: PropertyType.Text;
        }
      default: PropertyType.Text;
    };

    if (!isDropdown && quantityDim != null) {
      options.unit = Units.canonicalSuffix(policy.context, quantityDim);
      options.step = defaultStep(quantityDim);
    }
    if (policy.unitFor != null) {
      final customUnit = policy.unitFor(block, name, spec);
      if (customUnit != null) options.unit = customUnit == "" ? null : customUnit;
    }
    if (policy.stepFor != null) {
      final customStep = policy.stepFor(block, name, spec);
      if (customStep != null) options.step = customStep;
    }

    final current = projectValue(block, name, spec, resolvedValue, isDropdown, refKind != null, policy);
    if (current == null) return null;

    if (isDropdown) ensureOptionPresent(options.options, current, policy.document);

    options.readOnly = policy.readOnlyAll || (policy.readOnlyFor != null
      ? policy.readOnlyFor(block, name, spec, field, provenance) : isFormula);

    final label = policy.labelFor != null
      ? policy.labelFor(block, name, spec, provenance, isFormula)
      : defaultLabel(name, provenance, isFormula);

    wireReset({
      block: block,
      name: name,
      spec: spec,
      provenance: provenance,
      current: current,
      isDropdown: isDropdown,
      isReference: refKind != null
    }, options, policy);

    final descriptorId = policy.descriptorIdFor != null ? policy.descriptorIdFor(block, name, key) : key;
    options.commit = (_, value, _) -> policy.onCommit(block, name, spec, value);
    return PropertyDescriptor(descriptorId, label, type, () -> current, (_, _) -> {}, options);
  }

  /** Build a read-only derived caption row to accompany schema-backed fields in a `PropertyInspector`. */
  public static function readOnlyRow(id:String, label:String, value:String, category:String,
      ?description:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {
      category,
      description,
      readOnly = true,
      recordHistory = false
    };
    return PropertyDescriptor(id, label, PropertyType.Text, () -> PropertyValue.Text(value), (_, _) -> {},
      options);
  }

  /** Render a list of descriptors or sections inside a standard `PropertyInspector` view. */
  public static function render(?descriptors:Array<PropertyDescriptor>, ?sections:Array<PropertyInspectorSection>,
      ?options:SchemaInspectorRenderOptions):PropertyInspector {
    final inspectorStyle = options?.style ?? LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return PropertyInspector(descriptors, inspectorStyle, null, sections, options?.controller,
      options?.label ?? "HXON properties", enabled: options?.enabled ?? true,
      labelWidth: options?.labelWidth ?? 112.0, scrollable: options?.scrollable ?? true);
  }

  /** Build dropdown options for a `reference:KIND` schema field, with optional filtering and label customization. */
  public static function referenceOptions(document:Document, owner:Block, spec:FieldRule, targetKind:String,
      ?noneLabel:String, ?filter:(Block) -> Bool, ?labelFor:(Block) -> String):Array<PropertyOption> {
    final into:Array<PropertyOption> = [];
    if (!spec.required || isNullableType(spec.type)) into.push(PropertyOption(NONE_KEY, noneLabel ?? "None"));
    for (candidate in collectBlocks(document, targetKind)) {
      if (candidate == owner) continue;
      if (filter != null && !filter(candidate)) continue;
      final id = candidate.id ?? "";
      final label = if (labelFor != null) labelFor(candidate) else if (candidate.labels.length > 0
        && candidate.labels[0] != "") candidate.labels[0] + " #" + id else "#" + id;
      into.push(PropertyOption(id, label));
    }
    return into;
  }

  /** Convert an edited `PropertyValue` back to `std.expression.Value` according to `spec.type`. */
  public static function toExpressionValue(spec:FieldRule, value:PropertyValue,
      emptyChoiceStoresNone:Bool = false):Null<Value> {
    final elemType = Schema.elementType(spec.type);
    final quantityDim = elemType.startsWith("quantity:") ? elemType.removePrefix("quantity:") : "";
    return switch value {
      case Float(n): Number(n, quantityDim);
      case Int(n): Number(n, quantityDim);
      case Bool(b): Boolean(b);
      case Text(s): Text(s);
      case Enum(s):
        final isRef = Schema.referenceKind(spec.type) != null;
        if (s == NONE_KEY && isRef) Nil;
        else if (s == NONE_KEY && !emptyChoiceStoresNone) Text("");
        else Text(s);
      default: null;
    };
  }

  /** Collect all identified blocks in `document` matching `kind` (or any kind when `kind == ""`). */
  public static function collectBlocks(document:Document, kind:String):Array<Block> {
    final result:Array<Block> = [];
    function visit(blocks:Array<Block>):Void {
      for (block in blocks) {
        if (block.id != null && block.id != "" && (kind == "" || block.kind == kind)) result.push(block);
        visit(block.children);
      }
    }
    visit(document.roots);
    return result;
  }

  /** Whether an HXON field expression can be edited directly as a scalar literal or block reference. */
  public static function isEditableExpression(expr:Expression):Bool {
    return switch expr {
      case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Reference(_), Nil, Boolean(_): true;
      default: false;
    };
  }

  /** Humanize a camelCase or snake_case schema field name (`frameWidth` -> `Frame width`, `rail_height` -> `Rail height`). */
  public static function humanize(name:String):String {
    if (name == "") return "";
    final words = name.replace("_", " ");
    final firstEnd = words.indexAfter(words.startIndex());
    var prev = words.slice(words.startIndex(), firstEnd);
    var result = prev.toUpperCase();
    var cursor = firstEnd;
    final end = words.endIndex();
    while (cursor.isBefore(end)) {
      final after = words.indexAfter(cursor);
      final ch = words.slice(cursor, after);
      if (ch != " " && prev != " " && ch != ch.toLowerCase() && prev == prev.toLowerCase())
        result += " " + ch.toLowerCase();
      else result += ch;
      prev = ch;
      cursor = after;
    }
    return result;
  }

  /** Concise provenance summary suitable for an inspector field caption. */
  public static function provenanceSummary(block:Block, name:String, provenance:Null<FieldProvenance>,
      isFormula:Bool):String {
    if (provenance == null) return "";
    return switch provenance {
      case Explicit(_):
        final hidden = block.inheritedFrom(name);
        final base = isFormula ? "Formula" : "";
        if (hidden != null)(base == "" ? "" : base + " · ") + 'Overrides defaults ${hidden.kind}';
        else base;
      case Inherited(_, scope): 'Inherited from defaults ${scope.kind}';
      case Contextual(_): "Inherited default";
      case SchemaDefault(_): "Schema default";
    };
  }

  static function defaultCategory(block:Block):String {
    return block.labels.length > 0 && block.labels[0] != "" ? block.labels[0] : humanize(block.kind);
  }

  static function defaultLabel(name:String, provenance:Null<FieldProvenance>, isFormula:Bool):String {
    final base = humanize(name);
    if (isFormula) return base + " (fx)";
    return switch provenance {
      case Inherited(_, _): base + " (defaults)";
      case SchemaDefault(_) | Contextual(_): base + " (default)";
      default: base;
    };
  }

  static function buildDescription(block:Block, name:String, spec:FieldRule, provenance:Null<FieldProvenance>,
      isFormula:Bool):Null<String> {
    final parts:Array<String> = [];
    final desc = spec.description;
    if (desc != null && desc.trim() != "") parts.push(desc.trim());
    final origin = provenanceSummary(block, name, provenance, isFormula);
    if (origin != "") parts.push(origin);
    return parts.length == 0 ? null : parts.join(" · ");
  }

  static function defaultStep(dimension:String):Null<Float> {
    return switch dimension {
      case "length": 10.0;
      case "angle": 1.0;
      default: null;
    };
  }

  static function isListType(type:String):Bool {
    return type.startsWith("List<") || type.startsWith("Null<List<");
  }

  static function isNullableType(type:String):Bool {
    return type.startsWith("Null<");
  }

  static function resolveFieldValue(model:Evaluator, lookupKey:String, field:Null<Field>, spec:FieldRule,
      refKind:Null<String>):Null<Value> {
    if (!model.hasBinding(lookupKey)) {
      return !spec.required && (refKind != null || isNullableType(spec.type)) ? Value.Nil : null;
    }
    return switch model.resolve(lookupKey) {
      case Ok(found): found;
      case Err(_) if (field == null && !spec.required && refKind != null): Value.Nil;
      case Err(reason): throw Exception('Could not resolve $lookupKey: $reason');
    };
  }

  static function projectValue(block:Block, name:String, spec:FieldRule, resolved:Value, isDropdown:Bool,
      isReference:Bool, policy:HxonSchemaFieldPolicy):Null<PropertyValue> {
    if (policy.valueFor != null) {
      final custom = policy.valueFor(block, name, spec, resolved, isDropdown);
      if (custom != null) return custom;
    }
    final elemType = Schema.elementType(spec.type);
    return switch resolved {
      case Number(n, _) if (elemType == "Int"): PropertyValue.Int(n.toInt());
      case Number(n, _): PropertyValue.Float(n);
      case Boolean(b): PropertyValue.Bool(b);
      case Text(s): isDropdown ? PropertyValue.Enum(s == "" ? NONE_KEY : s) : PropertyValue.Text(s);
      case Nil if (isDropdown): PropertyValue.Enum(NONE_KEY);
      case Nil if (isReference || isNullableType(spec.type)): PropertyValue.Text("");
      default: null;
    };
  }

  static function ensureOptionPresent(options:Array<PropertyOption>, current:PropertyValue, document:Document):Void {
    if (current is PropertyValue.Enum(key)) {
      for (option in options) {
        if (option.key == key) return;
      }
      final target = key == NONE_KEY ? null : document.byId(key);
      final label = if (key == NONE_KEY) "None" else if (target != null && target.labels.length > 0) target.labels[0]
        + " #" + key else key;
      options.unshift(PropertyOption(key, label));
    }
  }

  static function wireReset(target:ResetFieldTarget, options:PropertyDescriptorOptions,
      policy:HxonSchemaFieldPolicy):Void {
    final resetHandler = policy.onReset;
    if (resetHandler == null || options.readOnly) return;
    if (target.provenance == null || !target.provenance.match(Explicit(_))) return;
    final inherited = target.block.inherited(target.name);
    final hasFallback = inherited != null || target.spec.fallback != null || !target.spec.required;
    if (!hasFallback) return;
    if (policy.canResetFor != null && !policy.canResetFor(target.block, target.name, target.spec, target.provenance))
      return;
    final fallbackExpr = inherited?.expression ?? target.spec.fallback;
    final fallbackVal = fallbackExpr == null ? null
      : literalPropertyValue(fallbackExpr, target.spec, target.isDropdown, target.isReference);
    options.defaultValue = fallbackVal ?? (if (target.isDropdown) PropertyValue.Enum(NONE_KEY) else target.current);
    options.modified = () -> true;
    options.reset = () -> resetHandler(target.block, target.name, target.spec);
  }

  static function literalPropertyValue(expr:Expression, spec:FieldRule, isDropdown:Bool,
      isReference:Bool):Null<PropertyValue> {
    final elemType = Schema.elementType(spec.type);
    return switch expr {
      case Boolean(b): PropertyValue.Bool(b);
      case Text(s): isDropdown ? PropertyValue.Enum(s == "" ? NONE_KEY : s) : PropertyValue.Text(s);
      case Reference(id): isDropdown ? PropertyValue.Enum(id) : PropertyValue.Text(id);
      case Nil: if (isDropdown) PropertyValue.Enum(NONE_KEY) else if (isReference) PropertyValue.Text("") else null;
      case Decimal(text, _):
        PropertyValue.parse(elemType == "Int" ? PropertyType.Int : PropertyType.Float, text);
      case Negative(Decimal(text, _)):
        PropertyValue.parse(elemType == "Int" ? PropertyType.Int : PropertyType.Float, "-" + text);
      default: null;
    };
  }
}
