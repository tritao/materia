package machinekit.milling;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Steel Y-drive risers, mm. Z up, Y toward motor. Separate receiving holes
 * match HZMotion's checked pattern; external anchor bores meet the frame insert.
 * Tap bores are nominal machining requirements, not a joint strength calculation.
 */
class MillYDriveSeat extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.hzmotion-y-drive-seat",
      [P.flag("floating", false)],
      v -> MillYDriveSeat(v.boolean("floating"))).numbered(v -> v.boolean("floating")
      ? "MILL-Y-BF12-SEAT" : "MILL-Y-BK12-C-SEAT"));
  }
  public function new(public final floating:Bool = false) {
    super(floating ? "MILL-Y-BF12-SEAT-v1" : "MILL-Y-BK12-C-SEAT-v1",
      "Machined steel seat for selected HZMotion Y drive",
      "steel");
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setBoolean("floating", floating)
    .setToken("material", materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final depth = floating ? 20.0 : 83.0;
    final up = Vector.Z();
    final tools:Array<cadkit.parametric.Feature> = [];
    final labels:Array<String> = [];
    function post(r:Float, z0:Float, z1:Float, x:Float, y:Float, label:String):Void {
      tools.push(b.cylinderAlong(Vector(x, y, 0), up, r, z0, z1));
      labels.push(label);
    }
    if (!floating) {
      tools.push(b.boxBetween(-50.5, 50.5, depth / 2 - 14.005, depth / 2 + 0.005, 0, 16));
      labels.push("pocket");
    }
    if (floating) {
      for (k => x in [-23.0, 23]) post(2.5, 0, 16, x, 0, 'support tap ${k + 1}');
    }
    else {
      for (k => hole in machinekit.catalog.HzMotionCatalog.get("M60D-BK12-C").baseHoles) {
        post(2.5, 0, 16, hole.x,
          41.5 - hole.z, 'support tap ${k + 1}');
      }
    }
    for (k => x in [-42.0, 42]) post(3.3, -1, 16, x, floating ? 0 : -10, 'anchor ${k + 1}');
    return b.label(b.cutAll(b.label(b.boxBetween(-50, 50, -depth / 2, depth / 2, 0, 15), "Seat"), tools, labels),
      "Pocket and taps");
  }
}
