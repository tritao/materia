package machinekit.authoring;

import componentkit.ComponentContract;
import std.document.Block;
import std.document.Document;
import std.json.Json;

/** A link edit whose dependencies are not resolved yet. */
typedef LinkedAssemblyProposal = {
  /** The authored `linkedAssembly` or `linkedPart` block that was added or changed. */
  final id:String;
  final document:Document;
}

/**
 * Edits of `linkedAssembly` blocks, and of the document a `linkedPart` names. A link change is made in two steps:
 * propose the source, let the host read the documents that source needs from its project, then `publish` it. The
 * host checks that each document has the kind its link expects. Existing source text is kept.
 */
@:access(machinekit.authoring.RecipeDocument)
class LinkedAssemblyEdit {
  /** The fields of a `placement` block. */
  public static final AXES = ["x", "y", "z", "roll", "pitch", "yaw"];

  static function isContainer(source:RecipeDocument, id:String):Bool
    return source.document.byId(id)?.kind == NestedAssembly.KIND;

  /** The authored link `id`. Pattern copies and nested parts have none. */
  static function link(source:RecipeDocument, id:String):Null<Block> {
    final block = source.document.byId(id);
    return block != null && RecipeDocument.isLink(block) ? block : null;
  }

  /** The project document a linked part or assembly names, or null when it is written as an expression. */
  public static function target(source:RecipeDocument, id:String):Null<String> {
    final field = link(source, id)?.field("document");
    if (field == null) return null;
    return switch field.expression {
      case Text(value): value;
      default: null;
    };
  }

  public static function insert(source:RecipeDocument, label:String,
      document:String):Result<LinkedAssemblyProposal, String> {
    final root = source.document.roots[0];
    if (root.kind != "assembly") return Err("Linked assemblies can be inserted into assemblies only");
    var index = 1;
    while (source.document.byId("e" + index) != null) index++;
    final id = "e" + index;
    var name = label;
    var copy = 1;
    while (root.children.exists(block -> block.labels.length > 0 && block.labels[0] == name))
      name = label + " " + (++copy);
    final line = 'linkedAssembly ${Json.print(Text(name))} #$id { document = ${Json.print(Text(document))} }';
    return switch source.document.restructure([Insert(root, line)], ComponentContract.path) {
      case Ok(next): Ok({id: id, document: next});
      case Err(problem): Err(problem.describe(source.document.source));
    };
  }

  /** Name another document, changing only that field. Relations are checked when the result is projected. */
  public static function retarget(source:RecipeDocument, id:String,
      document:String):Result<LinkedAssemblyProposal, String> {
    final block = link(source, id);
    if (block == null) return Err("Unknown linked part or assembly #" + id);
    if (target(source, id) == null) return Err("Edit the document expression in HXON.");
    // Nothing projects a suppressed part, so a replacement that cannot be built would go unnoticed.
    if (LinkedPartSuppression.suppressed(source, id)) return Err('#$id is suppressed. Restore it first');
    return switch source.document.setField(block, "document", Json.print(Text(document))) {
      case Ok(next): Ok({id: id, document: next});
      case Err(problem): Err(problem.describe(source.document.source));
    };
  }

  /** Validate a proposal against `parts`, the snapshots of every document it links directly or indirectly. */
  public static function publish(base:RecipeDocument, proposal:LinkedAssemblyProposal,
      parts:Map<String, String>):Result<RecipeDocument, String> {
    final binding = try base.binding.withParts(parts);
    return RecipeDocument.validate(binding, proposal.document);
  }

  /** A literal or omitted placement value of a linked assembly, or null when HXON drives it. */
  public static function placementValue(source:RecipeDocument, id:String, axis:String):Null<Float>
    return isContainer(source, id) && AXES.contains(axis) ? source.literalPlacement(id, axis) : null;

  /** Millimetres for `x`, `y` and `z`; degrees for `roll`, `pitch` and `yaw`. */
  public static function setPlacement(source:RecipeDocument, id:String, axis:String,
      value:Float):Result<RecipeDocument, String> {
    final initial = placementValue(source, id, axis);
    if (initial == null || !Math.isFinite(value)) return Err("Invalid or driven placement");
    return initial == value ? Ok(source) : source.writePlacement(id, axis, value);
  }
}
