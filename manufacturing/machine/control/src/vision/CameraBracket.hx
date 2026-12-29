package materia.machine.control.vision;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * An aluminium post and bar hold the camera `reachMm` along +Y and `standOffMm` along +Z from the mounting bolt.
 * The post starts at `mount`; the camera bolts to the bar's outer face at Z = standOffMm + thicknessMm.
 */
class CameraBracket extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public function new(public final reachMm:Float, public final widthMm:Float = 20, public final thicknessMm:Float = 5,
      public final standOffMm:Float = 60) {
    if (!(reachMm > widthMm / 2) || !(widthMm > 0) || !(thicknessMm > 0) || !(standOffMm >= 0)
      || !Math.isFinite(reachMm + widthMm + thicknessMm + standOffMm)) {
      throw "Camera bracket needs a reach beyond its own width";
    }
    super('CAMERA-BRACKET-${reachMm}MM', "Camera bracket", "aluminium 6061");
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("camera", Mount, AssemblyFrames.axial(0, reachMm, standOffMm + thicknessMm));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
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
