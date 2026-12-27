package machinekit.authoring;

import componentkit.ComponentContract;
import componentkit.TypeFamily;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import std.json.Json;

import projectkit.authoring.ProjectReader;

/** Assemble declarations, shared types, occurrences and mates in one source-preserving edit. */
class RecipeInsert {
  final source:RecipeDocument;
  var contract:RecipeContract;
  final declarations:Array<String> = [];
  final taken = new Map<String, Bool>();
  final labels = new Map<String, Bool>();
  final types = new Map<String, String>();
  var failure:Null<String>;

  public function new(source:RecipeDocument) {
    this.source = source;
    contract = source.binding;
  }

  internal function shareFormula(_id:String):Bool return false;

  function fresh(prefix:String):String {
    var index = 1;
    while (source.document.byId(prefix + index) != null || taken.exists(prefix + index)) index++;
    taken.set(prefix + index, true);
    return prefix + index;
  }

  /** The alias bound to `recipe`, declaring one close to `preferred` when the file has none. */
  public function recipe(preferred:String, recipe:ComponentType):String
    return declare(preferred, recipe, false);

  internal function projectFamily(type:ComponentType):String
    return declare("part_" + type.id.removePrefix(ProjectReader.PROJECT_PART), type, true);

  function declare(preferred:String, recipe:ComponentType, project:Bool):String {
    final bound = contract.aliasOf(recipe.id);
    if (bound != null) return bound;
    final root = source.document.roots[0];
    var index = 1;
    var candidate = preferred;
    while (contract.family(candidate) != null || contract.family(candidate + "Type") != null
      || root.children.exists(block -> block.kind == candidate || block.kind == candidate + "Type")) {
      candidate = preferred + (++index);
    }
    switch (project ? contract.withFamily(candidate, recipe) : contract.withRecipe(candidate, recipe)) {
      case Ok(value): contract = value;
      case Err(reason): failure = reason;
    }
    declarations.push('recipe ${Json.print(Text(candidate))} ${Json.print(Text(recipe.id))} #${fresh("b")} '
      + '{ version = ${recipe.generatorVersion} }');
    return candidate;
  }

  internal function occurrence(alias:String, label:String, typeName:String, fields:String,
      matches:(ComponentValues) -> Bool):String {
    final root = source.document.roots[0];
    final key = alias + "/" + fields;
    var type = types.get(key);
    if (type == null) {
      for (block in root.children) {
        if (type == null && block.kind == alias + "Type") {
          final id = block.id ?? continue;
          if (block.fields.exists(field -> !TypeFamily.literal(field.expression)) && !shareFormula(id)) continue;
          final current = switch source.values(id) {
            case Ok(value): value;
            case Err(reason):
              failure = reason;
              continue;
          };
          if (matches(current)) type = id;
        }
      }
    }
    if (type == null) {
      final id = fresh("a");
      type = id;
      declarations.push('${alias}Type ${Json.print(Text(typeName + " " + id))} #$id { $fields }');
    }
    types.set(key, type);
    var number = 1;
    while (labels.exists('$label $number')
      || root.children.exists(block -> block.labels.length > 0 && block.labels[0] == '$label $number')) {
      number++;
    }
    labels.set('$label $number', true);
    final member = fresh("c");
    declarations.push('$alias ${Json.print(Text(label + " " + number))} #$member { type = ${Json.print(Text(type))} }');
    return member;
  }

  public function mate(parent:String, parentConnector:String, child:String, childConnector:String):Void {
    declarations.push('fixedMate #${fresh("d")} { parent = ${Json.print(Text(parent))} parentConnector = '
      + '${Json.print(Text(parentConnector))} child = ${Json.print(Text(child))} childConnector = '
      + '${Json.print(Text(childConnector))} }');
  }

  public function apply():Result<RecipeDocument, String> {
    final reason = failure;
    if (reason != null) return Err(reason);
    final root = source.document.roots[0];
    return switch source.document.restructure([for (line in declarations) Insert(root, line)], ComponentContract.path) {
      case Ok(next): RecipeDocument.validate(contract, next);
      case Err(problem): Err(problem.describe(source.document.source));
    };
  }
}
