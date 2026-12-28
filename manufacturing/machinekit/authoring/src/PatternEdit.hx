package machinekit.authoring;

import componentkit.ComponentContract;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Value;
import std.json.Json;

/**
 * The text a pattern edit writes. `fields` holds only the fields that are literal in the source, so a formula is
 * never rewritten. `suppressed` is null when `suppress` is a formula.
 */
typedef PatternSpec = {
  /** Null creates a new block. */
  id:Null<String>,
  kind:String,
  seed:String,
  fields:Map<String, String>,
  suppressed:Null<Array<Int>>
}

/** Source edits of `linearPattern` and `circularPattern` blocks, evaluated by `OccurrencePattern`. */
class PatternEdit {
  static final LINEAR_FIELDS:ReadonlyArray<String> = ["space", "count", "dx", "dy", "dz"];
  static final CIRCULAR_FIELDS:ReadonlyArray<String> = [
    "space",
    "count",
    "angle",
    "axis",
    "centerX",
    "centerY",
    "centerZ"
  ];

  /** The fields an editor shows, in order. `seed` and `suppress` are handled separately. */
  public static function keys(kind:String):Array<String>
    return (kind == OccurrencePattern.LINEAR ? LINEAR_FIELDS : CIRCULAR_FIELDS).copy();

  /** Why `seed` cannot be patterned, or null. */
  public static function refusal(source:RecipeDocument, seed:String):Null<String> {
    if (source.document.byId(seed)?.kind != "linkedPart") return "Only a directly linked part can be patterned";
    if (LinkedPartSuppression.suppressed(source, seed)) return '#$seed is suppressed. Restore it first';
    return null;
  }

  /** A jointed seed can only be patterned in seed space, where the copies move with it. */
  public static function jointed(source:RecipeDocument, seed:String):Bool
    return OccurrencePattern.jointed(seed, source.joints, source.turns);

  /** Whether a pattern must follow its seed through joint motion or a parent placement. */
  public static function requiresSeedSpace(source:RecipeDocument, seed:String):Bool
    return OccurrencePattern.requiresSeedSpace(seed, source.placementParent(seed) != null, source.joints, source.turns);

  static function isText(key:String):Bool return key == "axis" || key == "space";

  /** The pattern blocks of `seed`, in source order. */
  public static function patternsOf(source:RecipeDocument, seed:String):Array<Block> {
    return source.document.roots[0].children.filter(block -> OccurrencePattern.isPattern(block.kind)
      && block.id != null && resolve(source, block, "seed").match(Text(_ == seed => true)));
  }

  static function resolve(source:RecipeDocument, block:Block, key:String):Value
    return RecipeDocument.resolveField(source.model, block, key);

  /** The current values of a pattern, and the evaluated text of each field a formula drives. */
  public static function read(source:RecipeDocument, id:String):{spec:PatternSpec, locked:Map<String, String>} {
    final block = source.document.byId(id);
    if (block == null || !OccurrencePattern.isPattern(block.kind)) throw Exception("No pattern #" + id);
    final fields = Map<String, String>(), locked = Map<String, String>();
    for (key in keys(block.kind)) {
      final text = display(resolve(source, block, key));
      final expression = block.field(key)?.expression;
      final literal = expression == null || switch expression {
        case Decimal(_, _) | Negative(Decimal(_, _)): !isText(key);
        case Text(_): isText(key);
        default: false;
      };
      if (literal) fields.set(key, text) else locked.set(key, text);
    }
    final listed:Array<Int> = [];
    var suppressed:Null<Array<Int>> = listed;
    final list = block.field("suppress")?.expression;
    if (list != null) {
      switch list {
        case Items(values) if (!values.exists(value -> !value.match(Decimal(_, _)))):
          if (resolve(source, block, "suppress") is List(items)) {
            for (item in items) {
              if (item is Number(n, _)) listed.push(n.toInt());
            }
          }
        default: suppressed = null;
      }
    }
    final seed = switch resolve(source, block, "seed") {
      case Text(value): value;
      default: throw Exception("Invalid pattern seed");
    };
    return {spec: {id: id, kind: block.kind, seed: seed, fields: fields, suppressed: suppressed}, locked: locked};
  }

  static function display(value:Value):String return switch value {
    case Number(n, _): "" + n;
    case Text(text): text;
    default: "";
  }

  static function number(key:String, text:String):Float {
    final value = Float.parse(text.trim().replace(",", ".")).unwrapOr(Math.NaN);
    if (!Math.isFinite(value)) throw Exception("Enter a number for " + key);
    if (key == "count" && value != Math.floor(value)) throw Exception("Enter a whole number for count");
    return value;
  }

  static function literal(key:String, text:String):String {
    if (isText(key)) return Json.print(Text(text));
    final value = number(key, text);
    return "" + value + (if (key == "count") "" else if (key == "angle") "deg" else "mm");
  }

  /** Slots at or beyond a literal count no longer exist, so their suppression is not written. */
  static function slots(spec:PatternSpec, count:Null<Float>):Array<Int> {
    final kept = (spec.suppressed ?? []).filter(slot -> count == null || slot < count);
    kept.sort((a, b) -> std.Comparison.compare(a, b));
    return kept;
  }

  /** The source with `spec` applied, and the ID of its block. Only changed fields are rewritten. */
  static function rewrite(source:RecipeDocument, spec:PatternSpec):{document:Document, id:String} {
    final refused = refusal(source, spec.seed);
    if (refused != null) throw Exception(refused);
    final existing = spec.id;
    final countText = spec.fields.get("count");
    final count = countText == null ? null : number("count", countText);
    function accept(result:Result<Document, std.document.Problem>, on:Document):Document return switch result {
      case Ok(value): value;
      case Err(problem): throw Exception(problem.describe(on.source));
    };
    var next = source.document;
    if (existing == null) {
      var index = 1;
      while (next.byId("f" + index) != null) index++;
      final root = next.roots[0];
      final word = spec.kind == OccurrencePattern.LINEAR ? "Linear pattern" : "Circular pattern";
      var suffix = 1;
      while (root.children.exists(block -> block.labels.length > 0 && block.labels[0] == '$word $suffix')) suffix++;
      final assigned = [for (key in keys(spec.kind))
        if (spec.fields.exists(key) && !(key == "space" && spec.fields.get(key) == "world"))
        key + " = " + literal(key, spec.fields.get(key) ?? "")];
      final suppressed = slots(spec, count);
      if (suppressed.length > 0) assigned.push("suppress = [" + suppressed.join(", ") + "]");
      final line = '${spec.kind} ${Json.print(Text('$word $suffix'))} #f$index { seed = '
        + '${Json.print(Text(spec.seed))} ${assigned.join(" ")} }';
      return {
        document: accept(next.restructure([Insert(root, line)], ComponentContract.path), next),
        id: "f" + index
      };
    }
    final current = read(source, existing);
    function block():Block return next.byId(existing) ?? throw Exception("Missing pattern #" + existing);
    for (key in keys(spec.kind)) {
      final text = spec.fields.get(key);
      if (text == null || !current.spec.fields.exists(key)) continue;
      final changed = isText(key)
        ? text != current.spec.fields.get(key) : number(key, text) != number(key, current.spec.fields.get(key) ?? "");
      if (changed) next = accept(next.setField(block(), key, literal(key, text)), next);
    }
    final before = current.spec.suppressed;
    if (before != null) {
      final after = slots(spec, count);
      final previous = before.copy();
      previous.sort((a, b) -> std.Comparison.compare(a, b));
      if (after.join(",") != previous.join(",")) {
        final field = block().field("suppress");
        if (after.length > 0) next = accept(next.setField(block(), "suppress", "[" + after.join(", ") + "]"), next);
        else if (field != null) next = accept(next.removeField(field), next);
      }
    }
    return {document: next, id: existing};
  }

  /** The pattern `spec` describes, without building any CAD. */
  public static function preview(source:RecipeDocument, spec:PatternSpec):Result<OccurrencePattern, String> {
    try {
      final candidate = rewrite(source, spec);
      final model = switch source.binding.schema.validate(candidate.document, RecipeDocument.units(),
        ComponentContract.path) {
          case Ok(value): value;
          case Err(reason): return Err('$reason');
        };
      final block = candidate.document.byId(candidate.id) ?? throw Exception("Missing pattern");
      final pattern = OccurrencePattern.read(block, model);
      if (pattern.space != "seed" && requiresSeedSpace(source, pattern.seed))
        return Err("Use seed space to follow moving part #" + pattern.seed);
      return Ok(pattern);
    } catch (failure:RecipeFailure) {
      return Err(failure.issue.message);
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  /** The fully validated revision. An unchanged spec returns `source` itself. */
  public static function propose(source:RecipeDocument, spec:PatternSpec):Result<RecipeDocument, String> {
    try {
      final candidate = rewrite(source, spec);
      if (candidate.document.source == source.document.source) return Ok(source);
      return RecipeDocument.validate(source.binding, candidate.document);
    } catch (error:Exception) {
      return Err(error.message);
    }
  }
}
