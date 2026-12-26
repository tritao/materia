package machinekit.authoring;

import componentkit.ComponentContract;
import machinekit.standard.PropertyClass.PropertyClasses;
import std.document.Block;
import std.json.Json;

/**
 * Catalogue hardware added to one recipe assembly revision as a single restructure: recipe declarations and types only
 * where no compatible one exists, then occurrences and fixed mates. Existing source text is kept.
 */
@:access(machinekit.authoring.RecipeDocument)
class HardwareInsert extends RecipeInsert {
  /** Members already mated to the plate, whose formula types it may share. */
  final onPlate:Array<Null<Block>>;

  public function new(source:RecipeDocument, plate:String) {
    super(source);
    final model = source.model;
    onPlate = [for (block in source.document.roots[0].children) if (block.kind == "fixedMate"
      && model.resolve(ComponentContract.path(block) + ".parent").unwrap().match(Text(_ == plate => true)))
      switch model.resolve(ComponentContract.path(block) + ".child").unwrap() {
        case Text(child): source.document.byId(child);
        default: null;
      }];
  }

  override internal function shareFormula(id:String):Bool
    return onPlate.exists(member -> member != null
      && member.field("type")?.expression.match(Text(_ == id => true)) == true);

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

}
