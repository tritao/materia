package app;

import app.HxonCodeIndex.HxonCodeBlock;
import app.HxonCodeIndex.HxonCodeToken;
import archkit.BuildingInput;
import projectkit.authoring.DocumentVariant;
import std.document.Block;
import std.document.Field;
import std.expression.Units;
import std.expression.Value;
import std.json.Json;
import std.schema.Binding;
import std.schema.FieldProvenance;
import std.schema.Schema;

/** What the Code panel says about the text under the pointer. */
struct HxonHint implements Equatable {
  public final title:String;
  public final detail:String = "";
}

/** One text that the schema allows at the caret. */
struct HxonSuggestion {
  public final label:String;
  public final text:String;
}

/** What can be written at the caret. A suggestion replaces the codepoints from `start` to `end`. */
struct HxonCompletion {
  public final title:String;
  public final start:Int;
  public final end:Int;
  public final items:Array<HxonSuggestion>;
}

/**
 * Explains and completes HXON text from its schema. `binding` is the accepted document when the text is that document, and
 * null for unapplied text, whose values are not known yet.
 */
class HxonCodeHints {
  static inline final MAX_VALUES = 6;

  final index:HxonCodeIndex;
  final schema:Schema;
  final binding:Null<Binding<BuildingInput>>;
  final variant:Null<DocumentVariant>;

  public function new(index:HxonCodeIndex, schema:Schema, ?binding:Binding<BuildingInput>, ?variant:DocumentVariant) {
    this.index = index;
    this.schema = schema;
    this.binding = binding;
    this.variant = variant;
  }

  // ---- Hover ----

  public function hover(offset:Int):Null<HxonHint> {
    final token = index.tokenAt(offset);
    if (token == null || token.kind == Comment) return null;
    final target = token.target;
    if (target != null) {
      final definition = index.definition(target);
      return definition == null ? new HxonHint(title: 'Unresolved reference #$target')
        : new HxonHint(title: definition.description() + "  ·  Ctrl-click to jump", detail: ownValues(definition));
    }
    final owner = index.enclosing(token.start);
    // The header of a block: its kind, labels and ID.
    final block = index.blockAt(token.start);
    if (block != null && block != owner)
      return new HxonHint(title: block.description(), detail: effectiveValues(block));
    final name = token.kind == Field ? token.text : index.fieldAt(offset);
    return owner == null || name == null ? null : fieldHint(owner, name);
  }

  function fieldHint(owner:HxonCodeBlock, name:String):HxonHint {
    final kind = owner.header.text, rule = ruleText(kind, name), found = resolve(owner);
    final field = found?.block?.field(name);
    if (found == null || field == null) return new HxonHint(title: '$kind.$name', detail: rule);
    final file = origin(found.path, field);
    if (index.isDefaults(owner)) return new HxonHint(title: '$name = ${oneLine(field.text())}',
      detail: joined(["default for every " + kind + (file == "" ? "" : " in " + file), rule]));
    final hidden = found.block.inherited(name);
    return new HxonHint(title: '$name = ${oneLine(field.text())}${evaluated(found.block, field)}',
      detail: joined([
        file == "" ? "set here" : "set in " + file,
        hidden == null ? "" : 'instead of ${oneLine(hidden.text())} from defaults $kind',
        rule
      ]));
  }

  /** The fields that the block itself sets. */
  function ownValues(block:HxonCodeBlock):String {
    final found = resolve(block);
    if (found == null) return "";
    return joined([for (field in found.block.fields.slice(0, MAX_VALUES)) '${field.name} = ${oneLine(field.text())}']);
  }

  /** The values that the block does not set itself, with where each comes from. The defaults of the schema go last. */
  function effectiveValues(block:HxonCodeBlock):String {
    final found = resolve(block), bound = binding, rule = schema.rule(block.header.text);
    if (found == null || bound == null || rule == null || index.isDefaults(block)) return "";
    final given:Array<String> = [], plain:Array<String> = [];
    // An empty text stands for a choice that is not made.
    function add(to:Array<String>, name:String, value:String, source:String):Void
      if (value != '""') to.push('$name = $value ($source)');
    final type = switch found.block.field("type")?.expression {
      case Text(id), Reference(id): bound.document.byId(id);
      default: null;
    };
    for (name in rule.fields.keys()) {
      final from = bound.fieldProvenance(found.block, name);
      switch from {
        case Inherited(field, scope):
          final holder = found.path.findIndex(outer -> outer.defaults.contains(scope));
          final file = origin(found.path.slice(0, holder + 1).concat([scope]), field);
          given.push('$name = ${oneLine(field.text())} (defaults ${scope.kind}, line ${field.range().from().line}'
            + (file == "" ? ")" : ' of $file)'));
        case Contextual(_):
          // What the type leaves out is a default of the schema there.
          if (type?.field(name) == null) add(plain, name, effective(found.block, name), "schema default");
          else add(given, name, effective(found.block, name), 'from ${type?.kind} #${type?.id}');
        case SchemaDefault(_):
          add(plain, name, effective(found.block, name), "schema default");
        case Explicit(_), null:
      }
    }
    final all = given.concat(plain), rest = all.length - MAX_VALUES;
    return joined(all.slice(0, MAX_VALUES)) + (rest > 0 ? '  ·  $rest more' : "");
  }

  /** The value of a formula. A literal says it already. */
  function evaluated(block:Block, field:Field):String return switch field.expression {
    case Text(_), Boolean(_), Decimal(_, _), Negative(Decimal(_, _)), Nil, Reference(_), Items(_): "";
    default: " → " + effective(block, field.name);
  };

  /** The value the document works with, wherever it comes from. */
  function effective(block:Block, name:String):String {
    final key = binding?.key(block);
    return key == null ? "?" : switch binding?.model?.resolve(key + "." + name) {
      case Ok(value): valueText(value);
      case Err(_), null: "?";
    };
  }

  function valueText(value:Value):String return switch value {
    case Number(amount, dimension):
      final bound = binding, unit = bound == null ? null : Units.canonicalSuffix(bound.context, dimension);
      '${(amount * 1000).round() / 1000}' + (dimension == "" ? "" : unit ?? " " + dimension);
    case Text(text): oneLine(Json.print(Text(text)));
    case Boolean(on): on ? "true" : "false";
    case Nil: "null";
    case List(items): oneLine("[" + [for (item in items) valueText(item)].join(", ") + "]");
    case Record(_): "{…}";
  }

  /** The file of a composed document that a field is from, and empty for an ordinary document. */
  function origin(path:Array<Block>, field:Field):String return variant?.fieldSource(path, field)?.fileName() ?? "";

  /** The parsed block at the place of an indexed one, after the blocks around it. */
  function resolve(block:HxonCodeBlock):Null<{path:Array<Block>, block:Block}> {
    final document = binding?.document;
    if (document == null) return null;
    final at = index.byteOffset(block.header.start), path:Array<Block> = [];
    function enter(blocks:Array<Block>):Bool {
      for (item in blocks) {
        final range = item.range();
        if (item.file != document.files[0] || at < range.start || at >= range.end) continue;
        path.push(item);
        if (!enter(item.children)) _ = enter(item.defaults);
        return true;
      }
      return false;
    }
    if (!enter(document.roots)) _ = enter(document.files[0].defaultBlocks());
    if (path.length == 0) return null;
    final found = path[path.length - 1];
    return found.kind == block.header.text ? {path: path, block: found} : null;
  }

  /** The type, the allowed values and the description of a field. */
  function ruleText(kind:String, name:String):String {
    final rule = schema.fieldRule(kind, name);
    if (rule == null) return schema.rule(kind) == null ? "" : '$kind has no field $name';
    final target = Schema.referenceKind(rule.type), values = rule.values;
    final type = if (values != null) "one of " + [for (value in values) value == "" ? '""' : value].join(", ");
    else if (target != null)(rule.type.contains("List<") ? "references to " : "reference to ")
      + (target == "" ? "any block" : target);
    else Schema.elementType(rule.type).replace("quantity:", "");
    return joined([type, rule.description ?? ""]);
  }

  static function joined(parts:Array<String>):String return parts.filter(part -> part != "").join("  ·  ");

  static function oneLine(text:String):String {
    final line = text.split("\n").map(part -> part.trim()).join(" ");
    return line.codePointCount() <= 60 ? line : HxonCodeIndex.slice(line, 0, 59) + "…";
  }

  // ---- Completion ----

  /** The fields, blocks, values or references that fit at the caret, or null where the schema has nothing to say. */
  public function complete(offset:Int):Null<HxonCompletion> {
    final place = index.placeAt(offset);
    if (place == null) return null;
    final typed = place.typed, start = typed?.start ?? offset;
    // An open string runs to the end of its line, over text that is not part of it.
    final open = typed?.kind == StringValue && (typed?.text == "\"" || typed?.text?.endsWith("\"") != true);
    final end = open ? offset : typed?.end ?? offset;
    final field = place.field, kind = place.block?.header?.text;
    final items:Array<HxonSuggestion> = [];
    var title = "";
    if (field != null) {
      if (kind == null) return null;
      final rule = schema.fieldRule(kind, field);
      if (rule == null) return null;
      title = '$kind.$field';
      final values = rule.values, target = Schema.referenceKind(rule.type);
      if (values != null) for (value in values) {
        final text = Json.print(Text(value));
        items.push(new HxonSuggestion(label: value == "" ? '""' : value, text:));
      } else if (target != null) for (id => block in index.identified())
        if (block != place.block && (target == "" || block.header.text == target))
        items.push(new HxonSuggestion(label: '#$id' + (block.label == "" ? "" : " " + block.label), text: '#$id'));
      if (values == null && Schema.elementType(rule.type) == "Bool")
        for (text in ["true", "false"]) items.push(new HxonSuggestion(label: text, text:));
    } else if (kind == null) {
      if (place.defaults) for (name in schema.kinds()) items.push(new HxonSuggestion(label: name, text: name));
      title = "defaults";
    } else {
      final rule = schema.rule(kind), block = place.block;
      if (rule == null || block == null) return null;
      title = "Add to " + kind;
      final set = index.fieldsOf(block), current = typed?.text ?? "", optional:Array<HxonSuggestion> = [];
      for (name => item in rule.fields) if (!set.contains(name) || name == current)
        (item.required ? items : optional).push(new HxonSuggestion(label: name,
        text: place.assigned ? name : '$name = '));
      for (item in optional) items.push(item);
      if (!index.isDefaults(block))
        for (name in rule.children) items.push(new HxonSuggestion(label: '$name { }', text: '$name '));
    }
    final fitting = matching(items, typed, offset);
    return fitting.length == 0 ? null : new HxonCompletion(title:, start:, end:, items: fitting);
  }

  /** What is typed narrows the list. A complete choice shows the others instead, so that it can be changed. */
  static function matching(items:Array<HxonSuggestion>, typed:Null<HxonCodeToken>,
      offset:Int):Array<HxonSuggestion> {
    if (typed == null) return items;
    if (items.exists(item -> item.text.trim() == typed.text)) return items.filter(item -> item.text.trim()
      != typed.text);
    final text = HxonCodeIndex.slice(typed.text, 0, offset - typed.start).toLowerCase();
    return items.filter(item -> item.text.toLowerCase().startsWith(text));
  }
}
