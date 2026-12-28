package machinekit.routing;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.AssumedCatalogComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import materia.assembly.AssemblyFrames as F;

/** Assumed catalogue-class open ISO30 rack fork. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class ToolFork extends AssumedCatalogComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("width", 80),
    P.length("depth", 100),
    P.length("thickness", 12),
    P.length("gripDiameter", 40),
    P.length("clearance", 0.5)
  ];
  public function new(?v:ComponentValues) {
    super("tool-fork", "open ISO30 rack fork", "PA12 nylon", inputs(), v);
    positive(["width", "depth", "thickness", "gripDiameter", "clearance"]);
    require(n("gripDiameter") + 2 * n("clearance") < Math.min(n("width"),
      n("depth")), "fork opening leaves no support");
    addConnector("mount", Mount, F.translation(0, -n("depth") / 2, 0));
    addConnector("pocket", Mount, F.axial(0, 0, n("thickness")));
    addConnector("approach", Mount, F.translation(0, n("depth"), n("thickness")));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.tool-fork", inputs(), v -> ToolFork(v))
      .numbered(_ -> "ROUTER-TOOL-FORK").procured(_ -> Buy(null, null, null)).requiringInputs([
        "width",
        "depth",
        "thickness",
        "gripDiameter",
        "clearance"
      ], [], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final width = n("width");
    final depth = n("depth");
    final thickness = n("thickness");
    final grip = n("gripDiameter") / 2 + n("clearance");
    return b.label(b.cutAll(b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, thickness), "Fork"), [
      b.cylinderZ(grip, -1, thickness + 1),
      b.boxBetween(-grip, grip, 0, depth, 0, thickness + 2)
    ], [
      "Grip",
      "Entry"
    ]), "Open fork");
  }
}
