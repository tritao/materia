package machinekit.authoring;

import componentkit.ComponentContract;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.document.StructureEdit;
import std.expression.Expression;
import std.json.Json;

/** A link edit whose dependencies are not resolved yet. */
typedef LinkedAssemblyProposal = {
  /** The authored `linkedAssembly` or `linkedPart` block that was added, changed or removed. */
  final id:String;
  final document:Document;
}

/**
 * Edits of `linkedAssembly` and `linkedPart` blocks. A link change is made in two steps: propose the source, let the
 * host read the documents that source needs from its project, then `publish` it. The host checks that each document
 * has the kind its link expects. Other source text is kept.
 */
class LinkedAssemblyEdit {
  /** The fields of a `placement` block. */
  public static final AXES:ReadonlyArray<String> = ["x", "y", "z", "roll", "pitch", "yaw"];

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
      document:String):Result<LinkedAssemblyProposal, String>
    return insertLink(source, NestedAssembly.KIND, "Linked assemblies", label, document);

  /** Add a `linkedPart` at the assembly origin. A name already in use gets a number. */
  public static function insertPart(source:RecipeDocument, name:String,
      document:String):Result<LinkedAssemblyProposal, String>
    return insertLink(source, "linkedPart", "Linked parts", name, document);

  static function insertLink(source:RecipeDocument, kind:String, plural:String, label:String,
      document:String):Result<LinkedAssemblyProposal, String> {
    final root = source.document.roots[0];
    if (root.kind != "assembly") return Err(plural + " can be inserted into assemblies only");
    var index = 1;
    while (source.document.byId("e" + index) != null) index++;
    final id = "e" + index;
    var name = label;
    var copy = 1;
    while (root.children.exists(block -> block.labels.length > 0 && block.labels[0] == name))
      name = label + " " + (++copy);
    final line = '$kind ${Json.print(Text(name))} #$id { document = ${Json.print(Text(document))} }';
    return switch source.document.restructure([Insert(root, line)], ComponentContract.path) {
      case Ok(next): Ok({id: id, document: next});
      case Err(problem): Err(problem.describe(source.document.source));
    };
  }

  /**
   * Remove the linked part `id`, suppressed or not, together with its placement. A part that a mate, a pattern or an
   * expression still names is refused. Pattern copies and parts inside linked assemblies have no block to remove.
   */
  public static function removePart(source:RecipeDocument, id:String):Result<LinkedAssemblyProposal, String> {
    final block = source.document.byId(id);
    if (block == null || block.kind != "linkedPart") return Err("Unknown linked part #" + id);
    final changes:Array<StructureEdit> = [Delete(block)];
    final placement = source.placement(id);
    if (placement != null) {
      // A formula may place another part once its inputs change, so the placement is not this part's alone.
      if (placement.field("member")?.expression.match(Text(_) | Reference(_)) != true)
        return Err('Placement #${placement.id} chooses its member by expression. Edit it in HXON first.');
      changes.push(Delete(placement));
    }
    for (other in source.document.roots[0].children) {
      if (other != placement) {
        for (key in memberFields(other.kind)) {
          if (names(source, other, key, id))
            return Err('#${other.id} needs #$id as its $key. Remove or change #${other.id} first.');
        }
      }
    }
    // This refuses paths and `#id` values that name either block, even in a branch no formula takes.
    return switch source.document.restructure(changes, ComponentContract.path) {
      case Ok(next):
        _ = try requireOccurrence(source, next);
        Ok({id: id, document: next});
      // The position of the problem is in the shortened text, not in the source the user sees.
      case Err(problem): Err('Cannot remove #$id: ${problem.message}');
    };
  }

  /** The fields of a block that name an occurrence by plain text, which `restructure` does not follow. */
  static function memberFields(kind:String):Array<String> {
    if (OccurrencePattern.isPattern(kind)) return ["seed"];
    return switch kind {
      case "placement": ["member", "parent"];
      case "faceMate" | "coaxialMate" | "fixedMate": ["parent", "child"];
      default: [];
    };
  }

  /** Whether a field names `id` now, or would in another branch of its expression. */
  static function names(source:RecipeDocument, block:Block, key:String, id:String):Bool {
    if (block.field(key) == null) return false;
    if (RecipeDocument.resolveField(source.model, block, key).match(Text(_ == id => true)))
      return true;
    final field = block.field(key);
    return field != null && namesLiteral(field.expression, id);
  }

  // Test only possible results. A condition can compare a project document ID with the same spelling.
  static function namesLiteral(expression:Expression, id:String):Bool return switch expression {
    case Text(value): value == id;
    case Conditional(_, yes, no): namesLiteral(yes, id) || namesLiteral(no, id);
    default: false;
  };

  /** Projection refuses an assembly whose links are all suppressed, but not one without any occurrence block. */
  static function requireOccurrence(base:RecipeDocument, document:Document):Result<Void, String>
    return document.roots[0].children.exists(block -> RecipeDocument.isLink(block)
      || base.binding.isMember(block.kind)) ? Ok() : Err("Keep at least one part active in the assembly.");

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
    _ = try requireOccurrence(base, proposal.document);
    // Match the contract used on reopen, including after removing the last link beside generated hardware.
    final linked = proposal.document.roots[0].children.exists(RecipeDocument.isLink);
    final binding = try base.binding.withParts(linked ? parts : null);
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
