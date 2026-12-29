package materia.component;

import std.document.Block;
import std.document.Document;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.schema.Schema;

/** A flat HXON definition supplies defaults for matching instance fields.
    The host owns reference paths, units, validation and publication. */
struct TypeFamily {
  public final definition:String;
  public final instance:String;
  public final field:String = "type";

  public function check(schema:Schema):Result<Void, String> {
    final spec = schema.rule(definition);
    final item = schema.rule(instance);
    if (spec == null || item == null || !links(item.fields.get(field)?.type ?? ""))
      return Err('Invalid family $definition for $instance.$field');
    for (name => property in spec.fields) {
      if (name == field || item.fields.get(name)?.type != property.type)
        return Err('Incompatible property $definition.$name on $instance');
    }
    return Ok();
  }

  /** Whether a type can name a definition: a reference to its kind, or plain text. */
  function links(type:String):Bool return type == "String" || Schema.referenceKind(type) == definition;

  public function properties(schema:Schema):Array<String> {
    final spec = schema.rule(definition);
    if (spec == null) return [];
    final names = [for (name in spec.fields.keys()) name];
    names.sort((a, b) -> std.Comparison.compare(a, b));
    return names;
  }

  public function contains(schema:Schema, name:String):Bool {
    final spec = schema.rule(definition);
    return spec != null && spec.fields.exists(name);
  }

  public function reference(block:Block):Result<String, String> {
    if (block.kind != instance) return Err('Expected $instance');
    final link = block.field(field);
    if (link == null) return Ok("");
    return switch link.expression {
      case Text(id), Reference(id): Ok(id);
      case Nil: Ok("");
      default: Err('$instance.$field must be a literal ID');
    }
  }

  public function inherited(schema:Schema, block:Block, name:String,
      path:(String, String) -> Array<String>):Null<Expression> {
    if (block.kind != instance || !contains(schema, name)) return null;
    return switch reference(block) {
      case Ok(id) if (id != ""): Path(path(definition, id).concat([name]));
      default: null;
    };
  }

  public static function literal(expr:Expression):Bool return switch expr {
    case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Reference(_), Boolean(_), Nil: true;
    default: false;
  };

  public static function encode(value:Value, unit:(String) -> Null<String>):Result<String, String> {
    return switch value {
      case Text(s): Ok(Json.print(Text(s)));
      case Nil: Ok("null");
      case Boolean(b): Ok('${b}');
      case Number(n, dimension) if (Math.isFinite(n)):
        final suffix = dimension == "" ? "" : unit(dimension);
        if (suffix == null) Err('Missing unit for $dimension') else Ok('${n}' + suffix);
      default: Err("Expected a finite scalar property");
    };
  }

  static function replace(doc:Document, id:String, name:String, text:Null<String>):Result<Document, String> {
    final block = doc.byId(id);
    if (block == null) return Err('Missing object #$id');
    final existing = block.field(name);
    if (existing != null && !literal(existing.expression)) return Err('Edit the $name expression in HXON');
    final edit = if (text != null) doc.setField(block, name, text)
      else if (existing != null) doc.removeField(existing) else Ok(doc);
    return switch edit {
      case Ok(next): Ok(next);
      case Err(problem): Err(problem.message);
    }
  }

  /** Null removes an override. The caller must bind and validate the candidate. */
  public function set(schema:Schema, doc:Document, id:String, name:String, value:Null<Value>,
      unit:(String) -> Null<String>):Result<Document, String> {
    final block = doc.byId(id);
    if (block == null || (block.kind != definition && block.kind != instance) || !contains(schema, name))
      return Err('Unknown $definition property $name');
    if (value == null) {
      final rule = schema.rule(definition);
      final resettable = block.kind == definition
        ? rule != null && rule.fields.get(name)?.fallback != null
        : (try reference(block)) != "";
      if (!resettable) return Err('No inherited value or schema default for $name');
    }
    return replace(doc, id, name, value == null ? null : try encode(value, unit));
  }

  /** First assignment adopts literals. Switching keeps overrides. Detaching
      snapshots only inherited values from the original evaluated document. */
  public function assign(schema:Schema, doc:Document, id:String, type:String,
      resolved:(String) -> Result<String, String>):Result<Document, String> {
    final block = doc.byId(id);
    if (block == null) return Err('Missing instance #$id');
    final previous = try reference(block);
    if (type != "" && doc.byId(type)?.kind != definition) return Err('Expected $definition #$type');
    if (previous == type) return Ok(doc);
    var next = doc;
    for (name in properties(schema)) {
      final existing = block.field(name);
      if (type == "" && existing == null) next = try replace(next, id, name, try resolved(name));
      if (previous == "" && existing != null && literal(existing.expression))
        next = try replace(next, id, name, null);
    }
    return replace(next, id, field, type == "" ? null : Json.print(Text(type)));
  }
}
