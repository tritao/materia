package machinekit.enclosure;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Removable stepped toe clamp. Local +X points over the panel; M6 clearance bore is explicit. */
class TrayClamp extends MachineComponent {
  public static inline final WIDTH = 20.0;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public function new(public final height:Float = TraySeat.TOP) {
    if (!(height > 0) || !Math.isFinite(height)) throw "Clamp needs a finite positive seat height";
    super("TRAY-TOE-CLAMP-M6-" + height, "Stepped laminate tray toe clamp, M6 clearance", "steel");
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("head", Mount, AssemblyFrames.axial(0, 0, height + 4));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.enclosure.tray-toe-clamp",
      [ComponentRecipeSupport.length("height", TraySeat.TOP)],
      v -> TrayClamp(v.number("height")),
      true).procured(_ -> Make("CNC machining")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("height",
    height).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final w = WIDTH / 2;
    final heel = b.label(b.boxBetween(-15, 5, -w, w, 0, height), "Heel");
    final toe = b.label(b.boxBetween(-15, 25, -w, w, height, height + 4), "Toe");
    return b.label(b.cutAll(b.label(b.unionAll([heel, toe]), "Clamp"), [b.cylinderZ(3.3, -1, height + 5)], ["Bolt"]),
      "Drilled clamp");
  }
}
