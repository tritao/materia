package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Rebuildable block in stock coordinates [0,w] x [0,d] x [0,h].
 * Visual material is explicit; supplier/process evidence remains in CastingMoldCore.
 */
class ToolingBlock extends MachineComponent {
  public static function fromBox(b:materia.tooling.casting.CastingMoldPlan.MoldBox,
      material:String):ToolingBlock return ToolingBlock(ComponentValues().setNumber("width",
    b.width).setNumber("depth",
    b.depth).setNumber("height",
    b.height).setToken("material",
    material));

  public static function placedBox(b:materia.tooling.casting.CastingMoldPlan.MoldBox):Part {
    final local = fromBox(b, "unspecified").geometry();
    defer local.close();
    final world = local.translated(materia.cad.modeling.Vector(b.x, b.y, b.z));
    return world;
  }

  static final recipe = Once<ComponentType>();

  static function parameters():Array<materia.machine.component.ComponentParameter> return [
    P.length("width", 100),
    P.length("depth", 80),
    P.length("height", 50)
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.tooling.block", parameters(), v -> ToolingBlock(v), false,
      {materialInDesignation: true})
      .numbered(v -> 'TOOL-BLOCK-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}-${materia.material.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()}')
      .procured(_ -> Make("CNC machining")));
  }

  public function new(?input:ComponentValues) {
    final v = P.resolve(parameters(), input);
    for (k in ["width", "depth", "height"]) {
      if (v.number(k) <= 0) throw "Block dimensions must be positive";
    }
    super("TOOLING-BLOCK",
      "Tooling stock block",
      v.get("material") == null ? "unspecified" : v.token("material"),
      false,
      v);
    addConnector("mount", Mount, F.identity());
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(0, parameterNumber("width"), 0, parameterNumber("depth"), 0, parameterNumber("height")),
      "Block");
}
