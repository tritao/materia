package machinekit.authoring;

import componentkit.ComponentContract;
import std.document.Block;
import std.expression.Evaluator;

/**
 * Persistent suppression of `linkedPart` blocks. A suppressed part keeps its source, ID and placement but has no
 * occurrence in any projection. Relations and patterns that need it are refused rather than suppressed with it.
 */
@:access(machinekit.authoring.RecipeDocument)
class LinkedPartSuppression {
  static inline final FIELD = "suppressed";

  /** Whether `id` is a suppressed linked part of `base` itself. Parts inside linked assemblies have no ID here. */
  public static function suppressed(base:RecipeDocument, id:String):Bool {
    final block = base.document.byId(id);
    return block != null && read(base.model, block);
  }

  /** Suppress or restore one linked part. Only a literal or omitted field is written, never a formula. */
  public static function set(base:RecipeDocument, id:String, value:Bool):Result<RecipeDocument, String> {
    final block = base.document.byId(id);
    if (block == null || block.kind != "linkedPart") return Err("Unknown linked part #" + id);
    final field = block.field(FIELD);
    if (field != null && !field.expression.match(Boolean(_))) return Err('Edit the $FIELD expression in HXON.');
    if (read(base.model, block) == value) return Ok(base);
    // Restoring writes `false`: removing the field would leave its whitespace behind on every toggle.
    return switch base.document.setField(block, FIELD, value ? "true" : "false") {
      case Ok(next): RecipeDocument.validate(base.binding, next);
      case Err(problem): Err(problem.describe(base.document.source));
    };
  }

  /** The evaluated state of a block after schema validation. */
  internal static function read(model:Evaluator, block:Block):Bool {
    if (block.kind != "linkedPart") return false;
    return switch model.resolve(ComponentContract.path(block) + "." + FIELD).unwrap() {
      case Boolean(value): value;
      default: throw new Exception("Expected a boolean for " + FIELD);
    };
  }
}
