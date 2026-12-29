package materia.machine.hmi.pendant;

import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.hmi.PanelSolid;
import std.thread.Once;

/**
 * The pendant's face plate as an editable recipe. Its inputs are the case's dimensions; the shell and board follow the
 * same values, so editing the plate in the Inspector regenerates the whole pendant. The material is fixed in code.
 */
class PendantCasePlate extends PanelSolid {

  public function new(public final size:PendantSize) {
    super("PENDANT-PLATE", "pendant face plate", null, "PA12 nylon", b -> {
      // The recipe's inputs (the case's width, height, thickness, wall and depth) are declared before the plate draws.
      PendantCaseDocument.recordPlate(b, ReferencePendant.pendantCase(size), true);
    });
  }

  static final recipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> {
      final reference = ReferencePendant.size();
      return ComponentType("machinekit.pendant.plate",
        [
          ComponentRecipeSupport.length("width", reference.width),
          ComponentRecipeSupport.length("height", reference.height),
          ComponentRecipeSupport.length("thickness", reference.thickness),
          ComponentRecipeSupport.length("wall", reference.wall),
          ComponentRecipeSupport.length("depth", reference.depth)
        ],
        v -> PendantCasePlate(sizeOf(v)),
        false, {materialEditable: false}).numbered(_ -> "PENDANT-PLATE");
    });
  }

  /** The dimensions a set of recipe inputs describes. */
  public static function sizeOf(values:ComponentValues):PendantSize return {
    width: values.number("width"),
    height: values.number("height"),
    thickness: values.number("thickness"),
    wall: values.number("wall"),
    depth: values.number("depth")
  };

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setNumber("width",
    size.width).setNumber("height",
    size.height).setNumber("thickness", size.thickness).setNumber("wall", size.wall).setNumber("depth", size.depth);
}
