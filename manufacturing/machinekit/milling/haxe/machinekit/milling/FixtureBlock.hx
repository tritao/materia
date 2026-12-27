package machinekit.milling;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.HoldingContact;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/**
 * A hardened workholding block, such as a vise jaw, parallel or end stop: centred in X/Y with its bottom at
 * Z zero. It locates and clamps stock, so it meets it with a hard holding contact.
 */
class FixtureBlock extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(width:Float, depth:Float, height:Float, material:String = "steel") {
    if (!(width > 0) || !(depth > 0) || !(height > 0)
      || !Math.isFinite(width + depth + height)) {
      throw "Fixture block needs finite positive dimensions";
    }
    super('FIXTURE-BLOCK-${width}x${depth}x${height}-$material', "Hardened fixture block", material);
    this.width = width;
    this.depth = depth;
    this.height = height;
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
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

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Block");
  }

  override public function simulationContact():Null<materia.project.SceneContactSurface> return HoldingContact.surface();

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.milling.fixture-block",
      [
        ComponentRecipeSupport.length("width", 100),
        ComponentRecipeSupport.length("depth", 15),
        ComponentRecipeSupport.length("height", 30)
      ],
      v -> new FixtureBlock(v.number("width"), v.number("depth"), v.number("height")),
      false,
      true)
      .numbered(v -> 'FIXTURE-BLOCK-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}-${materialkit.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()}')
      .procured(_ -> Make("machining")));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return new ComponentValues().setNumber("width", width)
    .setNumber("depth", depth).setNumber("height", height).setToken("material", materialSpec());
}
