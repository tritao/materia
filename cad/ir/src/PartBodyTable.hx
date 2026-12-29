package materia.cad.ir;

import std.document.Block;
import std.expression.Evaluator;

/** Authored properties of a named body. */
struct PartBodyMetadata {
  /** Material ID, or null for the part's own material. */
  public final material:Null<String> = null;
  /** False for a tool or construction body, which stays out of the exported part and its parts list. */
  public final export:Bool = true;
}

/** One finished body of a part: its name, the feature that produced its final solid, and its properties. */
struct PartBodyHead {
  public final name:String;
  public final featureId:String;
  public final metadata:PartBodyMetadata;
}

/** Where a feature block says it works: its own `body` field and the `block "body"` around it. */
struct PartBodyScope {
  public final named:Null<String> = null;
  public final enclosing:Null<String> = null;
}

/** The two names that `keep = "both"` gives the halves of a split. */
struct SplitBodyNames {
  public final primary:String;
  public final secondary:String;
}

/**
 * The named bodies of a `.part.hxon` while its history is evaluated: which solid each body has reached,
 * and which body every solid belongs to. A solid is known by a key, so the pure lowerer (feature IDs) and
 * the B-Rep document compiler (block paths) share one set of rules:
 *
 * - A new solid belongs to the body it names, else the `body` block around it, else `"main"`.
 * - An operation without a reference works on the named, enclosing or most recent body, in that order.
 * - A body whose solid another operation uses up is gone, unless that operation gave it a new solid.
 */
class PartBodyTable {
  /** Name of the only body of a part that names none. */
  public static inline final MAIN = "main";

  final order:Array<String> = [];
  final heads:Map<String, String> = Map();
  final owners:Map<String, String> = Map();
  /** The other half of a two-sided split, by its positive half. */
  final otherHalf:Map<String, String> = Map();
  final spent:Map<String, Bool> = Map();
  /** Solids put into a body by a `body` field, which no older document has. */
  final placed:Array<String> = [];
  final metadata:Map<String, PartBodyMetadata> = Map();
  var active:String = MAIN;

  public function new() {}

  /** A trimmed body name, or why it cannot be one. */
  public static function parseName(raw:String):Result<String, String> {
    final name = raw.trim();
    if (name == "") return Err("A body name must not be empty");
    if (name.contains("#")) return Err('A body name must not contain "#": "$name"');
    return Ok(name);
  }

  /** The bodies declared by `body` blocks, with the material and export flag each one sets. */
  public static function declared(root:Block, keyOf:(Block) -> String,
      eval:Evaluator):Map<String, PartBodyMetadata> {
    final result = Map<String, PartBodyMetadata>();
    for (block in root.children) {
      if (block.kind == "body") result.set(labelOf(block), readMetadata(block, keyOf(block), eval));
    }
    return result;
  }

  /** The name a `body` block gives its body. */
  public static function labelOf(block:Block):String
    return (block.labels.length > 0 ? block.labels[0] : (block.id ?? MAIN)).trim();

  /** The `material` and `export` fields of a `body` block or of a feature that starts a solid. */
  public static function readMetadata(block:Block, key:String, eval:Evaluator):PartBodyMetadata {
    final material = block.field("material") == null ? "" : HxonLowererValues.resolveText(eval, '$key.material', "");
    return PartBodyMetadata(material.trim() == "" ? null : material.trim(),
      HxonLowererValues.resolveBool(eval, '$key.export', true));
  }

  /** Set properties of `name`; a later call replaces an earlier one. */
  public function describe(name:String, properties:PartBodyMetadata):Void metadata.set(name, properties);

  /** The current solid of `name`, or null when no such body exists at this point. */
  public function head(name:String):Null<String> return heads.get(name);

  /** The body `key` belongs to. */
  public function ownerOf(key:String):Null<String> return owners.get(key);

  /** Names of the bodies that exist now, in the order they first appeared. */
  public function names():Array<String> return [for (name in order) if (heads.exists(name)) name];

  /**
   * The solid an operation works on. `ref` is the solid its `target` or `source` names, or null. A two-sided
   * split has one ID for both halves, so the body tells which half `ref` means.
   */
  public function select(scope:PartBodyScope, ref:Null<String>):Result<String, String> {
    final named = scope.named;
    final wanted = named ?? scope.enclosing;
    if (ref != null) {
      final other = otherHalf.get(ref);
      if (other != null && wanted != null && owners.get(other) == wanted) return Ok(other);
      final owner = owners.get(ref) ?? MAIN;
      return named == null || owner == named ? Ok(ref)
        : Err('The solid belongs to body "$owner", not "$named"');
    }
    // A `body` block may open with an operation on the solid before it.
    var current = wanted == null ? null : heads.get(wanted);
    if (current == null && named == null) current = heads.get(active);
    return current != null ? Ok(current) : Err(unknown(wanted ?? active));
  }

  /**
   * The solid a two-sided split divides. As its `body` may name the positive half, a name no body has yet
   * selects the solid as if it were absent.
   */
  public function selectForSplit(scope:PartBodyScope, ref:Null<String>):Result<String, String> {
    final named = scope.named;
    final fresh = named != null && !heads.exists(named);
    return select(fresh ? PartBodyScope(null, scope.enclosing) : scope, ref);
  }

  /** Names for the halves of a two-sided split of `input`. `secondary` defaults to the positive half's name and `_2`. */
  public function splitNames(scope:PartBodyScope, input:String,
      secondary:Null<String>):Result<SplitBodyNames, String> {
    final primary = scope.named ?? scope.enclosing ?? owners.get(input) ?? MAIN;
    final other = secondary ?? primary + "_2";
    if (other == primary) return Err('Both halves of the split are named "$primary"');
    if (heads.exists(other) && heads.get(other) != input) return Err('Body "$other" already exists');
    return Ok(SplitBodyNames(primary, other));
  }

  /** Mark `key` as used up by an operation. */
  public function spend(key:String):Void spent.set(key, true);

  /** Record that a feature produced `key`, from `input` unless it started a new solid. */
  public function commit(key:String, scope:PartBodyScope, ?input:String):Void {
    final name = scope.named ?? scope.enclosing ?? (input == null ? null : owners.get(input)) ?? MAIN;
    dropSpent();
    bind(name, key);
    if (scope.named != null) placed.push(key);
    active = name;
  }

  /** Record both halves of a two-sided split. The positive half becomes the most recent body. */
  public function commitSplit(positive:String, negative:String, names:SplitBodyNames):Void {
    dropSpent();
    bind(names.primary, positive);
    bind(names.secondary, negative);
    placed.push(positive);
    placed.push(negative);
    otherHalf.set(positive, negative);
    active = names.primary;
  }

  /** The bodies that remain, in the order they first appeared. */
  public function finish():Array<PartBodyHead> {
    dropSpent();
    final result:Array<PartBodyHead> = [];
    for (name in names()) {
      final key = heads.get(name);
      if (key != null) result.push(PartBodyHead(name, key, metadata.get(name) ?? PartBodyMetadata()));
    }
    return result;
  }

  /** What makes the named bodies inconsistent, or null. A part that names no body has no such problem. */
  public function problem():Null<String> {
    for (key in placed) {
      final name = owners.get(key) ?? MAIN;
      if (!spent.exists(key) && heads.get(name) != key)
        return 'Body "$name" has two separate solids; join them with a combine or name another body';
    }
    for (name => properties in metadata) {
      if (!order.contains(name) && (properties.material != null || !properties.export))
        return unknown(name);
    }
    return null;
  }

  function unknown(name:String):String {
    final known = names();
    return 'No body is named "$name"' + (known.length == 0 ? "" : ' (bodies: ${known.join(", ")})');
  }

  function bind(name:String, key:String):Void {
    if (!order.contains(name)) order.push(name);
    heads.set(name, key);
    owners.set(key, name);
  }

  function dropSpent():Void {
    for (name in order) {
      final key = heads.get(name);
      if (key != null && spent.exists(key)) heads.remove(name);
    }
  }
}
