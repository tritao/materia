package componentkit;

import componentkit.TypeFamily;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.schema.Schema;

/** Domain metadata absent from a structural HXON field rule. */
struct ParameterHints {
  public final choices:Array<String> = [];
  public final minimum:Null<Float> = null;
  public final maximum:Null<Float> = null;
  public final catalog:Bool = false;
}

/** The fallback is schema syntax, not a second evaluated default. */
struct ParameterSpec {
  public final key:String;
  public final type:String;
  public final fallback:Null<Expression>;
  public final hints:ParameterHints;
}

enum ParameterSource {
  SchemaDefault;
  Authored;
  Inherited(definitionId:String);
}

/** A read from a validated binding. Presence is independent of value equality. */
struct ParameterState {
  public final spec:ParameterSpec;
  public final value:Value;
  public final source:ParameterSource;
  public final formula:Bool;
  public final canReset:Bool;
}

/** One family in an HXON schema. The host owns the binding and transaction. */
class ComponentContract {
  public final family:TypeFamily;
  public final schema:Schema;
  public final parameters:ReadonlyArray<ParameterSpec>;
  final byKey = new Map<String, ParameterSpec>();
  final unit:String->Null<String>;

  public function new(family:TypeFamily, schema:Schema, unit:String->Null<String>, hints:String->ParameterHints) {
    this.family = family;
    this.schema = schema;
    this.unit = unit;
    final rule = schema.rule(family.definition);
    if (rule == null) throw new Exception("Missing definition " + family.definition);
    final specs:Array<ParameterSpec> = [];
    for (key in family.properties(schema)) {
      final field = rule.fields.get(key);
      if (field != null) specs.push(new ParameterSpec(key, field.type, field.fallback, hints(key)));
    }
    parameters = specs;
    for (spec in specs) byKey.set(spec.key, spec);
  }

  public function unitSuffix(dimension:String):Null<String> return unit(dimension);

  public static function path(block:std.document.Block):String
    return block.kind + ".id_" + block.id;

  public function inspect(doc:Document, model:Evaluator, id:String, key:String):Result<ParameterState, String> {
    final block = doc.byId(id);
    if (block == null || (block.kind != family.definition && block.kind != family.instance))
      return Err('Unknown component #$id');
    final spec = byKey.get(key);
    if (spec == null) return Err('Unknown parameter $key');
    final parent = block.kind == family.instance ? try family.reference(block) : "";
    final local = block.field(key);
    final inherited = local == null && parent != "";
    final field = inherited ? doc.byId(parent)?.field(key) : local;
    final source:ParameterSource = inherited ? Inherited(parent) : local == null ? SchemaDefault : Authored;
    final formula = field != null && !TypeFamily.literal(field.expression);
    final resettable = parent != "" || (block.kind == family.definition && spec.fallback != null);
    return Ok(new ParameterState(spec, try model.resolve(path(block) + "." + key), source, formula,
      local != null && !formula && resettable));
  }

  /** No candidate is published here. Hosts validate the entire result once. */
  public function edit(doc:Document, id:String, changes:Map<String, Value>):Result<Document, String> {
    return patch(doc, id, [for (key in changes.keys()) key => changes.get(key)]);
  }

  /** A null entry removes an assignment. Value.Nil writes an explicit null. */
  public function patch(doc:Document, id:String, changes:Map<String, Null<Value>>):Result<Document, String> {
    var next = doc;
    final keys = [for (name in changes.keys()) name];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    for (key in keys) next = try family.set(schema, next, id, key, changes.get(key), unit);
    return Ok(next);
  }

  /** Fork a named, flat type under the document root, retaining authored expressions and local overrides.
      The member ID stays stable, so all constraints still address the same part. */
  public function makeUnique(document:Document, id:String, typeId:String, label:String):Result<Document, String> {
    final member = document.byId(id);
    if (member == null) return Err("Missing member #" + id);
    final parent = document.byId(try family.reference(member));
    if (parent == null || parent.kind != family.definition) return Err("Missing component type");
    if (parent.labels.length != 1 || parent.children.length != 0 || !document.roots[0].children.contains(parent))
      return Err("Expected a named, flat component type under the root");
    final idBytes = typeId.utf8Bytes();
    if (idBytes.length == 0 || idBytes.length > 16 || document.byId(typeId) != null) return Err("Invalid new type ID");
    for (i in 0...idBytes.length) {
      final c = idBytes.get(i);
      if (!((c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "f".code))) return Err("Invalid new type ID");
    }
    final bytes = Bytes.ofString(document.source);
    final fields = [for (f in parent.fields) f.name + " = " + bytes.getString(f.start, f.end - f.start)];
    final text = family.definition + " " + Json.print(Text(label)) + " #" + typeId + " { " + fields.join(" ") + " }";
    final expanded = switch document.restructure([Insert(document.roots[0], text)], path) {
      case Ok(value): value;
      case Err(problem): return Err(problem.message);
    };
    return family.assign(schema, expanded, id, typeId, _ -> Err("Expected a typed member"));
  }

  public function reset(doc:Document, id:String, key:String):Result<Document, String> {
    return family.set(schema, doc, id, key, null, unit);
  }
}
