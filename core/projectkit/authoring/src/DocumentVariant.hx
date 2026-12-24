package projectkit.authoring;

import std.document.Block;
import std.document.Document;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;

struct VariantField {
  public final name:String;
  public final text:String;
}

/** One block of the composed document. Expressions keep their source text. */
class VariantBlock {
  public final kind:String;
  public final labels:Array<String>;
  public final id:Null<String>;
  public final fields:Array<VariantField>;
  public final children:Array<VariantBlock>;

  public function new(source:String, block:Block) {
    final bytes = std.bytes.Bytes.ofString(source);
    kind = block.kind;
    labels = block.labels.copy();
    id = block.id;
    fields = [for (f in block.fields) new VariantField(f.name, bytes.getString(f.start, f.end - f.start))];
    children = [for (child in block.children) new VariantBlock(source, child)];
  }

  public function assign(field:VariantField):Void {
    final at = fields.findIndex(f -> f.name == field.name);
    if (at < 0) fields.push(field);
    else fields[at] = field;
  }

  /** The list that holds the identified block, and its position there. */
  public function locate(target:String):Null<{owner:VariantBlock, at:Int}> {
    final at = children.findIndex(c -> c.id == target);
    if (at >= 0) return {owner: this, at: at};
    for (child in children) {
      final found = child.locate(target);
      if (found != null) return found;
    }
    return null;
  }

  public function write(out:StringBuilder, indent:String):Void {
    out.append(indent + kind);
    for (label in labels) out.append(' "' + label.replace("\\", "\\\\").replace("\"", "\\\"") + '"');
    if (id != null) out.append(' #$id');
    out.append(" {\n");
    for (f in fields) out.append('$indent  ${f.name} = ${f.text}\n');
    for (child in children) child.write(out, indent + "  ");
    out.append(indent + "}\n");
  }
}

/**
 * A small file that starts from another HXON document and changes identified blocks.
 * It knows nothing about the kind of document. The owning kit validates the composed text
 * exactly as it validates a document written by hand.
 */
class DocumentVariant {
  /** Read a document, composing it first when the file is a variant. */
  public static function open(path:String):Result<String, String> {
    final source = try read(path);
    final base = try baseOf(source).mapErr(e -> '$path: $e');
    if (base == null) return Ok(source);
    final parent = Path.of(path).parent() ?? Path.of(".");
    return compose(source, try read(parent.join(base).toString())).mapErr(e -> '$path: $e');
  }

  /** The base file a variant names, or null for an ordinary document. */
  public static function baseOf(source:String):Result<Null<String>, String> {
    final root = try variantRoot(source);
    if (root == null) return Ok(null);
    final base = try baseName(root);
    return Ok(base);
  }

  /** Apply the changes in file order. Every target must still exist in the base. */
  public static function compose(variant:String, base:String):Result<String, String> {
    final root = try variantRoot(variant);
    if (root == null) return Err("Expected one variant block");
    _ = try baseName(root);
    final parsed = try Document.parse(base).mapErr(e -> 'Base: ${e.describe(base)}');
    if (parsed.roots.length != 1) return Err("The base needs one root block");
    if (parsed.roots[0].kind == "variant") return Err("The base of a variant must be a complete document");
    final result = new VariantBlock(base, parsed.roots[0]);
    // The document says which option it shows on every sheet and report made from it.
    result.labels[0] = (result.labels[0] ?? "") + " · " + root.labels[0];
    final assigned:Map<String, Bool> = [];
    for (change in root.children) try apply(result, change, variant, assigned);
    final out = new StringBuilder();
    result.write(out, "");
    final text = out.toString();
    _ = try Document.parse(text).mapErr(e -> e.describe(text));
    return Ok(text);
  }

  static function apply(root:VariantBlock, change:Block, source:String,
      assigned:Map<String, Bool>):Result<Void, String> {
    if (change.kind == "replace") {
      if (change.labels.length > 0 || change.fields.length > 0 || change.children.length == 0)
        return Err("replace holds only the new blocks");
      for (block in change.children) {
        final id = block.id;
        if (id == null) return Err('replace needs an #ID on ${block.kind}');
        final found = try locate(root, id, "replace");
        if (found.owner.children[found.at].kind != block.kind)
          return Err('replace #$id must keep the kind ${found.owner.children[found.at].kind}');
        found.owner.children[found.at] = new VariantBlock(source, block);
      }
      return Ok();
    }
    if (!["set", "add", "remove"].contains(change.kind)) return Err('Unknown change ${change.kind}');
    if (change.labels.length != 1 || change.id != null) return Err('${change.kind} needs one target ID in quotes');
    final target = change.labels[0];
    final own = root.id == target;
    if (change.kind == "remove") {
      if (own) return Err("The root block cannot be removed");
      if (change.fields.length > 0 || change.children.length > 0) return Err('remove "$target" must be empty');
      final found = try locate(root, target, "remove");
      found.owner.children.splice(found.at, 1);
      return Ok();
    }
    var block = root;
    if (!own) {
      final found = try locate(root, target, change.kind);
      block = found.owner.children[found.at];
    }
    if (change.kind == "add") {
      if (change.fields.length > 0 || change.children.length == 0) return Err('add "$target" holds only new blocks');
      for (child in change.children) block.children.push(new VariantBlock(source, child));
      return Ok();
    }
    if (change.children.length > 0 || change.fields.length == 0) return Err('set "$target" holds only values');
    for (field in new VariantBlock(source, change).fields) {
      final key = target + "." + field.name;
      if (assigned.exists(key)) return Err('$key is set twice');
      assigned.set(key, true);
      block.assign(field);
    }
    return Ok();
  }

  static function locate(root:VariantBlock, id:String, change:String):Result<{owner:VariantBlock, at:Int}, String> {
    final found = root.locate(id);
    return found == null ? Err('Cannot $change #$id. The base has no such block') : Ok(found);
  }

  static function variantRoot(source:String):Result<Null<Block>, String> {
    final parsed = try Document.parse(source).mapErr(e -> e.describe(source));
    final root = parsed.roots.find(r -> r.kind == "variant");
    if (root == null) return Ok(null);
    if (parsed.roots.length != 1 || root.labels.length != 1 || root.labels[0].trim() == "")
      return Err("Expected one named variant block");
    return Ok(root);
  }

  static function baseName(root:Block):Result<String, String> {
    if (root.fields.length != 1) return Err("A variant sets only base");
    return switch root.field("base")?.expression {
      case Text(name): _ = try ProjectReader.checkSource(name).mapErr(e -> 'base $e');
        Ok(name);
      default: Err("Expected base as a file name");
    };
  }

  static function read(path:String):Result<String, String>
    return Files.readText(path).mapErr(e -> 'Cannot read $path: ${e.describe()}');
}
