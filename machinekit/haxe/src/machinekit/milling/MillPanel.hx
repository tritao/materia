package machinekit.milling;

import materia.assembly.AssemblyFrames;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.MachineComponent;

/** Rectangular fabricated panel or block, centred in X/Y with its bottom at Z zero. */
class MillPanel extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(width:Float, depth:Float, height:Float, material:String = "steel") {
    if (!(width > 0) || !(depth > 0)
      || !(height > 0) || !Math.isFinite(width + depth + height)) throw "Mill panel needs finite positive dimensions";
    super('MILL-PANEL-${width}x${depth}x${height}-$material', "Fabricated mill panel", material);
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    this.width = width;
    this.depth = depth;
    this.height = height;
    // Exact box geometry needs no tessellation hull or outward mesh offset.
    addFacet(machinekit.component.CollisionHullFacet.fromBoxes([[
      -width / 2,
      -depth / 2,
      0,
      width / 2,
      depth / 2,
      height
    ]]));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Face, AssemblyFrames.axial(0, 0, height));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Panel");
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType(
      "machinekit.milling.panel",
      [
        ComponentRecipeSupport.length("width", 100),
        ComponentRecipeSupport.length("depth", 2),
        ComponentRecipeSupport.length("height", 100)
      ],
      v -> new MillPanel(v.number("width"), v.number("depth"), v.number("height")),
      false,
      true
    ).numbered(v -> 'MILL-PANEL-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}-${materia.project.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()}')
      .procured(_ -> Make("cutting and machining")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("width", width).setNumber(
    "depth",
    depth
  ).setNumber(
    "height",
    height
  ).setToken(
    "material",
    materialSpec()
  );
}
