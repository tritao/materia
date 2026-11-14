package machinekit.tooling;

import cadkit.modeling.Part;
import machinekit.component.MachineComponent;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import materia.assembly.AssemblyFrames as F;

/** Rebuildable block in stock coordinates [0,w] x [0,d] x [0,h].
 * Visual material is explicit; supplier/process evidence remains in CastingMoldCore.
 */
class ToolingBlock extends MachineComponent {
  public static function fromBox(b:materia.tooling.casting.CastingMoldPlan.MoldBox,
    material:String):ToolingBlock return new ToolingBlock(new ComponentValues().setNumber(
      "width",
      b.width
    ).setNumber(
      "depth",
      b.depth
    ).setNumber(
      "height",
      b.height
    ).setToken(
      "material",
      material
    ));

  public static function placedBox(b:materia.tooling.casting.CastingMoldPlan.MoldBox):Part {
    var local = fromBox(b, "unspecified").geometry();
    try {
      var world = local.translated(new cadkit.modeling.Vector(b.x, b.y, b.z));
      local.close();
      return world;
    } catch (e:Dynamic) {
      local.close();
      throw e;
    }
  }

  static final recipe = new machinekit.cache.Once<ComponentType>();

  static function parameters():Array<machinekit.component.ComponentParameter> return [
    P.length("width", 100),
    P.length("depth", 80),
    P.length("height", 50)
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.tooling.block", parameters(), v -> new ToolingBlock(v), false, true)
      .numbered(v -> 'TOOL-BLOCK-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}-${materia.project.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()}')
      .procured(_ -> Make("CNC machining")));
  }

  public function new(?input:ComponentValues) {
    var v = P.resolve(parameters(), input);
    for (k in ["width", "depth", "height"]) if (v.number(k) <= 0) throw "Block dimensions must be positive";
    super(
      "TOOLING-BLOCK",
      "Tooling stock block",
      v.get("material") == null ? "unspecified" : v.token("material"),
      false,
      v
    );
    addConnector("mount", Mount, F.identity());
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.boxBetween(0, parameterNumber("width"), 0, parameterNumber("depth"), 0, parameterNumber("height")), "Block");
}
