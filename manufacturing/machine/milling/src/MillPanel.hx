package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Rectangular fabricated panel or block, centred in X/Y with its bottom at Z zero. */
class MillPanel extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public function new(public final width:Float, public final depth:Float, public final height:Float,
      material:String = "steel") {
    if (!(width > 0) || !(depth > 0)
      || !(height > 0) || !Math.isFinite(width + depth + height)) {
      throw "Mill panel needs finite positive dimensions";
    }
    super('MILL-PANEL-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}-$material',
      "Fabricated mill panel",
      material);
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    // Exact box geometry needs no tessellation hull or outward mesh offset.
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([[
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
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Panel");
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.panel",
      [
        ComponentRecipeSupport.length("width", 100),
        ComponentRecipeSupport.length("depth", 2),
        ComponentRecipeSupport.length("height", 100)
      ],
      v -> MillPanel(v.number("width"), v.number("depth"), v.number("height")),
      false, {materialInDesignation: true})
      .numbered(v -> 'MILL-PANEL-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}-${materia.material.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()}')
      .procured(_ -> Make("cutting and machining")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("width",
    width).setNumber("depth",
    depth).setNumber("height",
    height).setToken("material",
    materialSpec());
}
