package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Simple rectangular robot tooling bar along local +Z. */
class FrameBar extends MachineComponent {

  public function new(public final width:Float, public final depth:Float, public final length:Float) {
    if (!Math.isFinite(width) || width <= 0 || !Math.isFinite(depth)
      || depth <= 0 || !Math.isFinite(length) || length <= 0) {
      throw "Frame bar needs positive dimensions";
    }
    super('FRAME-BAR-${Dimension.format(width)}-${Dimension.format(depth)}-${Dimension.format(length)}',
      "Generic end-effector frame bar",
      "aluminium 6061",
      true);
    if (isExactly(FrameBar)) {
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.axial(0, 0, length));
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.robotics.frame-bar",
      [
        ComponentRecipeSupport.length("width", 20),
        ComponentRecipeSupport.length("depth", 20),
        ComponentRecipeSupport.length("length", 100)
      ],
      v -> FrameBar(v.number("width"), v.number("depth"), v.number("length")),
      true).procured(_ -> Make("cutting and machining")));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(FrameBar) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setNumber("width",
    width).setNumber("depth",
    depth).setNumber("length",
    length).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, length), "Bar");
}
