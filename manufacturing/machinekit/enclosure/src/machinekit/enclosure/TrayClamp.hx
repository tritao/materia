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
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final height:Float;
  public function new(height:Float = TraySeat.TOP) {
    if (!(height > 0) || !Math.isFinite(height)) throw "Clamp needs a finite positive seat height";
    super("TRAY-TOE-CLAMP-M6-" + height, "Stepped laminate tray toe clamp, M6 clearance", "steel");
    this.height = height;
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("head", Mount, AssemblyFrames.axial(0, 0, height + 4));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.enclosure.tray-toe-clamp",
      [ComponentRecipeSupport.length("height", TraySeat.TOP)],
      v -> new TrayClamp(v.number("height")),
      true).procured(_ -> Make("CNC machining")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("height",
    height).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var w = WIDTH / 2;
    var heel = b.label(b.boxBetween(-15, 5, -w, w, 0, height), "Heel"),
      toe = b.label(b.boxBetween(-15, 25, -w, w, height, height + 4), "Toe");
    return b.label(b.cutAll(b.label(b.unionAll([heel, toe]), "Clamp"), [b.cylinderZ(3.3, -1, height + 5)], ["Bolt"]),
      "Drilled clamp");
  }
}
