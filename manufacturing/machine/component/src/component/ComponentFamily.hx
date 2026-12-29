package materia.machine.component;

import std.collections.ReadonlyArray;

/** One interface contract, one serializable recipe, explicit manufacturing alternatives.
 * The recipe must carry the variant in its normal values/BOM key. Geometry-level
 * compliance with interfaceId is established by the family's own checks. */
class ComponentFamily {
  final alternatives:ReadonlyArray<ManufacturingVariant>;
  /** The recipe the family was made from, as the family's own (`ComponentType.manufacturingFamily`). */
  public final recipe:ComponentType;

  public function new(public final id:String,
      public final interfaceId:String,
      recipe:ComponentType,
      variants:Array<ManufacturingVariant>,
      public final variantParameter:String = "variant") {
    if (id == null || id == "" || interfaceId == null
      || interfaceId == "" || recipe == null || variants == null || variants.length == 0
      || recipe.materialEditable) {
      throw "Manufacturing family needs an interface, variants and a process-locked material recipe";
    }
    final ids:Array<String> = [];
    for (variant in variants) {
      if (ids.contains(variant.id)) throw 'Duplicate manufacturing variant ${variant.id}';
      ids.push(variant.id);
    }
    var found = false;
    for (parameter in recipe.parameters()) {
      if (parameter.name == variantParameter) {
        switch parameter.type {
          case Choice(options):
            if (options.length != ids.length) throw "Family variants differ from recipe choices";
            for (variantId in ids) {
              if (!options.contains(variantId)) throw "Family variant is absent from recipe";
            }
            found = true;
          default:
            throw "Family variant must be a choice parameter";
        }
      }
    }
    if (!found) throw "Recipe has no manufacturing variant choice";
    final keys:Array<String> = [];
    for (variant in variants) {
      materia.material.MaterialLibrary.fromSpec(variant.material);
      final key = recipe.bomKey(recipe.defaults().setToken(variantParameter, variant.id));
      if (keys.contains(key)) throw "Manufacturing variants must have distinct BOM keys";
      keys.push(key);
    }
    alternatives = variants.copy();
    this.recipe = recipe.inFamily(this);
  }
  public function variants():ReadonlyArray<ManufacturingVariant> return alternatives;
  public function variant(id:String):ManufacturingVariant {
    for (item in alternatives) {
      if (item.id == id) return item;
    }
    throw 'Unknown manufacturing variant "$id" in "${this.id}"';
  }
  public function create(variantId:String, ?values:ComponentValues):MachineComponent {
    variant(variantId);
    final inputs = values == null ? ComponentValues() : values.copy();
    inputs.setToken(variantParameter, variantId);
    return recipe.create(inputs);
  }
}
