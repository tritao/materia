package machinekit.authoring;

import componentkit.ComponentContract;
import componentkit.TypeFamily;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.standard.PropertyClass.PropertyClasses;
import std.document.Block;
import std.json.Json;

/**
 * Catalogue hardware added to one recipe assembly revision as a single restructure: recipe declarations and types only
 * where no compatible one exists, then occurrences and fixed mates. Existing source text is kept.
 */
@:access(machinekit.authoring.RecipeDocument)
class HardwareInsert {
  final source:RecipeDocument;
  var contract:RecipeContract;
  final declarations:Array<String> = [];
  final taken = new Map<String, Bool>();
  final labels = new Map<String, Bool>();
  final types = new Map<String, String>();
  /** Members already mated to the plate, whose formula types it may share. */
  final onPlate:Array<Null<Block>>;
  var failure:Null<String>;

  public function new(source:RecipeDocument, plate:String) {
    this.source = source;
    contract = source.binding;
    final model = source.model;
    onPlate = [for (block in source.document.roots[0].children) if (block.kind == "fixedMate"
      && model.resolve(ComponentContract.path(block) + ".parent").unwrap().match(Text(_ == plate => true)))
      switch model.resolve(ComponentContract.path(block) + ".child").unwrap() {
        case Text(child): source.document.byId(child);
        default: null;
      }];
  }

  function fresh(prefix:String):String {
    var index = 1;
    while (source.document.byId(prefix + index) != null || taken.exists(prefix + index)) index++;
    taken.set(prefix + index, true);
    return prefix + index;
  }

  /** The alias bound to `recipe`, declaring one close to `preferred` when the file has none. */
  public function recipe(preferred:String, recipe:ComponentType):String {
    final bound = contract.aliasOf(recipe.id);
    if (bound != null) return bound;
    final root = source.document.roots[0];
    var index = 1;
    var candidate = preferred;
    while (contract.family(candidate) != null || contract.family(candidate + "Type") != null
      || root.children.exists(block -> block.kind == candidate || block.kind == candidate + "Type"))
      candidate = preferred + (++index);
    switch contract.withRecipe(candidate, recipe) {
      case Ok(value): contract = value;
      case Err(reason): failure = reason;
    }
    declarations.push('recipe ${Json.print(Text(candidate))} ${Json.print(Text(recipe.id))} #${fresh("b")} '
      + '{ version = ${recipe.generatorVersion} }');
    return candidate;
  }

  /** A new occurrence of a screw of `size` and `length` mm in the default property class. */
  public function screw(alias:String, size:String, length:Float):String {
    final propertyClass = PropertyClasses.token(Steel129);
    return occurrence(alias, "Screw", '$size x $length screw', 'size = ${Json.print(Text(size))} length = ${length}mm',
      values -> values.token("size") == size && values.number("length") == length
      && values.token("propertyClass") == propertyClass);
  }

  /** A new washer or nut occurrence, chosen by size. */
  public function sized(alias:String, label:String, noun:String, size:String):String
    return occurrence(alias, label, '$size $noun', 'size = ${Json.print(Text(size))}',
      values -> values.token("size") == size);

  function occurrence(alias:String, label:String, typeName:String, fields:String,
      matches:ComponentValues->Bool):String {
    final root = source.document.roots[0];
    final key = alias + "/" + fields;
    var type = types.get(key);
    if (type == null) for (block in root.children) if (type == null && block.kind == alias + "Type") {
      final id = block.id ?? continue;
      // A formula may follow another part. Share it only where this plate already does.
      if (block.fields.exists(field -> !TypeFamily.literal(field.expression)) && !onPlate.exists(member -> member
        != null && member.field("type")?.expression.match(Text(_ == id => true)) == true)) continue;
      final current = switch source.values(id) {
        case Ok(value): value;
        case Err(reason):
          failure = reason;
          continue;
      };
      if (matches(current)) type = id;
    }
    if (type == null) {
      final id = fresh("a");
      type = id;
      declarations.push('${alias}Type ${Json.print(Text(typeName + " " + id))} #$id { $fields }');
    }
    types.set(key, type);
    var number = 1;
    while (labels.exists('$label $number')
      || root.children.exists(block -> block.labels.length > 0 && block.labels[0] == '$label $number')) number++;
    labels.set('$label $number', true);
    final member = fresh("c");
    declarations.push('$alias "$label $number" #$member { type = ${Json.print(Text(type))} }');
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
