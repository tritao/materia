package machinekit.vision;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/**
 * An aluminium post and bar hold the camera `reachMm` along +Y and `standOffMm` along +Z from the mounting bolt.
 * The post starts at `mount`; the camera bolts to the bar's outer face at Z = standOffMm + thicknessMm.
 */
class CameraBracket extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public function new(public final reachMm:Float, public final widthMm:Float = 20, public final thicknessMm:Float = 5,
      public final standOffMm:Float = 60) {
    if (!(reachMm > widthMm / 2) || !(widthMm > 0) || !(thicknessMm > 0) || !(standOffMm >= 0)
      || !Math.isFinite(reachMm + widthMm + thicknessMm + standOffMm)) {
      throw "Camera bracket needs a reach beyond its own width";
    }
    super('CAMERA-BRACKET-${reachMm}MM', "Camera bracket", "aluminium 6061");
    addFacet(machinekit.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("camera", Mount, AssemblyFrames.axial(0, reachMm, standOffMm + thicknessMm));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final halfW = widthMm / 2;
    final bar = b.label(b.boxBetween(-halfW, halfW, -halfW, reachMm + halfW, standOffMm, standOffMm + thicknessMm),
      "Bar");
    // The solid mounting post moves the housing toward the finger tips, clear of the wrist sweep.
    if (standOffMm == 0) return bar;
    final post = b.label(b.boxBetween(-halfW, halfW, -halfW, halfW, 0, standOffMm + thicknessMm), "Post");
    return b.label(b.add(bar, post), "Bracket");
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.vision.camera-bracket",
      [
        ComponentRecipeSupport.length("reach", 60),
        ComponentRecipeSupport.length("width", 20),
        ComponentRecipeSupport.length("thickness", 5),
        ComponentRecipeSupport.length("standoff", 60)
      ],
      v -> CameraBracket(v.number("reach"), v.number("width"), v.number("thickness"), v.number("standoff")),
      false)
      .numbered(v -> 'CAMERA-BRACKET-${Dimension.format(v.number("reach"))}MM')
      .procured(_ -> Make("machining")));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setNumber("reach", reachMm)
    .setNumber("width", widthMm).setNumber("thickness", thicknessMm).setNumber("standoff", standOffMm)
    .setToken("material", materialSpec());
}
