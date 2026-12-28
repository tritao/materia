package machinekit.milling;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;

/** Tray with nominal seal clearance around the two bed support strips. */
class MillSupportTray extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [
    P.length("width", 1100),
    P.length("depth", 800),
    P.length("height", 2),
    P.signedQuantity("millX", 0, "mm"),
    P.signedQuantity("millY", 0, "mm")
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.support-tray",
      parameters(),
      v -> MillSupportTray(v)).numbered(_ -> "MILL-SUPPORT-TRAY")
      .procured(_ -> Make("sheet cutting and machining")));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    final width = v.number("width");
    final depth = v.number("depth");
    final height = v.number("height");
    final millX = v.number("millX");
    final millY = v.number("millY");
    if (width <= 0 || depth <= 0 || height <= 0 || Math.abs(millX) + 261 >= width / 2
      || Math.abs(millY) + 276 >= depth / 2) {
      throw "Tray must surround the mill support slots";
    }
    super("MILL-SUPPORT-TRAY",
      "Mill chip tray with support penetrations",
      v.get("material") == null ? "steel" : v.token("material"),
      false,
      v);
    addFacet(EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final h = parameterNumber("height");
    final w = parameterNumber("width");
    final d = parameterNumber("depth");
    final x = parameterNumber("millX");
    final y = parameterNumber("millY");
    final slots:Array<cadkit.parametric.Feature> = [for (side in [-1, 1]) b.boxBetween(x + side * 247.5 - 13.5,
      x + side * 247.5 + 13.5, y - 276, y + 276, -1, h + 1)];
    return b.label(b.cutAll(b.label(b.boxBetween(-w / 2, w / 2, -d / 2, d / 2, 0, h), "Tray"), slots, [
      "seat slot 1",
      "seat slot 2"
    ]),
      "Seat slots");
  }
}
