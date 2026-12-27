package materia.hxon;

import materia.assembly.AssemblyDefinitionCodec;
import std.document.Block;
import std.document.Document;
import std.document.Field;
import std.document.Problem;

enum AssemblyContractKind {
  /** ProjectKit structure: components, occurrences, mates and joints. Compiled by `AssemblyHxon`. */
  Structural;
  /** Generated components and linked parts, bound by the host's recipe registry. */
  Recipe;
}

/**
 * Decides which authoring contract an assembly document follows, from its content alone. File names are not
 * consulted and nothing is compiled or generated. A host asks once, then uses only the chosen compiler: a
 * failure there is final.
 */
class AssemblyContract {
  public static inline final FIELD = "contract";
  public static inline final STRUCTURAL = "projectkit.structure";
  public static inline final RECIPE = "machinekit.recipe";
  public static inline final RECIPE_VERSION = 1;

  static final structuralBlocks = [
    "param",
    "component",
    "group",
    "occurrence",
    "mate",
    "joint",
    "coupling",
    "state"
  ];
  static final recipeBlocks = [
    "recipe",
    "linkedPart",
    "linkedAssembly",
    "linearPattern",
    "circularPattern",
    "placement",
    "fixedMate",
    "faceMate",
    "coaxialMate",
    "prismaticJoint",
    "revoluteJoint"
  ];

  /** Accepts `assembly` and `components` roots. The error names the source line that decided it. */
  public static function resolve(document:Document):Result<AssemblyContractKind, String> {
    final source = document.source;
    function reject(at:Int, message:String):Result<AssemblyContractKind, String>
      return Err("Assembly contract: " + Problem(at, message).describe(source));
    if (document.roots.length != 1) return reject(0, "expected one root block");
    final root = document.roots[0];
    var declared:Null<String> = null;
    final contract = root.field(FIELD);
    if (contract != null) {
      switch contract.expression {
        case Text(value) if (value == STRUCTURAL || value == RECIPE): declared = value;
        default:
          return reject(contract.start, 'unknown contract. Use "$STRUCTURAL" or "$RECIPE"');
      }
    }
    final version = root.field("version");
    var number:Null<Int> = null;
    if (version != null) {
      number = literalInt(version);
      if (number == null) return reject(version.start, "version must be a literal integer");
    }

    if (root.kind == "components") {
      if (declared == STRUCTURAL) return reject(root.start, 'a "components" root cannot declare "$STRUCTURAL"');
      if (number == null) return reject(root.start, "a component recipe requires a version");
      // The host checks this against the registered generator before constructing anything.
      return Ok(Recipe);
    }
    if (root.kind != "assembly") return reject(root.start, 'unsupported root "${root.kind}"');

    // A recipe alias may also be a structural keyword. Only an instance linked to
    // a matching type declaration is evidence for that alias.
    final aliases = [for (block in root.children) if (block.kind == "recipe" && block.labels.length == 2)
      block.labels[0] => true];
    function recipeInstance(block:Block):Bool {
      if (!aliases.exists(block.kind)) return false;
      final field = block.field("type");
      if (field == null) return false;
      return switch field.expression {
        case Text(id): document.byId(id)?.kind == block.kind + "Type";
        default: false;
      };
    }
    final structural = root.children.find(block -> structuralBlocks.contains(block.kind) && !recipeInstance(block));
    final recipe = root.children.find(block -> recipeBlocks.contains(block.kind));
    if (structural != null && recipe != null) {
      final later = structural.start > recipe.start ? structural : recipe;
      return reject(later.start,
        'conflicting blocks: "${structural.kind}" is structural and "${recipe.kind}" belongs to a recipe assembly');
    }
    final found = structural ?? recipe;
    final evidence = if (structural != null) STRUCTURAL else if (recipe != null) RECIPE else null;
    if (declared != null && found != null && declared != evidence)
      return reject(found.start, 'block "${found.kind}" contradicts contract "$declared"');

    var chosen = declared ?? evidence;
    // Without blocks, only the structural schema version is distinctive. Recipes always declare some.
    if (chosen == null && number == AssemblyDefinitionCodec.VERSION) chosen = STRUCTURAL;
    if (chosen == null) {
      return reject(root.start,
        'ambiguous document: no structural or recipe blocks. Add contract = "$STRUCTURAL" or "$RECIPE"');
    }

    if (chosen == STRUCTURAL) {
      // An omitted version takes the structural schema's default.
      if (version != null && number != AssemblyDefinitionCodec.VERSION) {
        return reject(version.start,
          'unsupported structural assembly version $number; expected ${AssemblyDefinitionCodec.VERSION}');
      }
      return Ok(Structural);
    }
    if (version == null) return reject(root.start, 'a recipe assembly requires version = $RECIPE_VERSION');
    if (number != RECIPE_VERSION) {
      return reject(version.start,
        'unsupported recipe assembly version $number; expected $RECIPE_VERSION');
    }
    return Ok(Recipe);
  }

  static function literalInt(field:Field):Null<Int> return switch field.expression {
    case Decimal(spelling, ""): switch Int.parse(spelling) {
        case Ok(value): value;
        default: null;
      }
    default: null;
  };
}
