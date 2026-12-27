package machinekit.milling;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;
/** Fabricated plate: four table through holes and four top taps, centred on rectangular patterns. */
class MillFixtureAdapter extends MachineComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final height:Float;
  public final pneumatic:Bool;
  public function new(height:Float = 20, pneumatic:Bool = false) {
    if (!Math.isFinite(height) || height < 18) throw "Fixture adapter needs at least 18 mm thickness";
    this.height = height;
    this.pneumatic = pneumatic;
    super("MILL-FIXTURE-ADAPTER-" + (pneumatic ? "200x190-128" : "180x190-82") + "x" + height,
      "Tapped workholding table adapter",
      "steel");
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var w = pneumatic ? 200 : 180, up = Vector.Z(), hole = 0;
    var tools:Array<cadkit.parametric.Feature> = [], labels:Array<String> = [];
    for (x in pneumatic ? [-85, 85] : [-70, 70]) {
      for (y in [-80, 80]) {
        tools.push(b.cylinderAlong(new Vector(x, y, 0), up, 3.3, -1, height + 1));
        labels.push('bolt ${++hole}');
      }
    }
    // M10 tapped holes 16 deep from the top, marked with their thread.
    var bolt = SocketHeadCapScrew.metric("M10", 25), tap = 0;
    for (x in pneumatic ? [-64, 64] : [-41, 41]) {
      for (y in pneumatic ? [-64, 64] : [-41, 41]) {
        tools.push(b.thread(b.cylinderAlong(new Vector(x, y, 0), up, bolt.spec.tapDrill / 2, height - 16, height + 0.1),
          "cyl.side", bolt.thread.mating(),
          AxisMaximum, 16, 0.1));
        labels.push('tap ${++tap}');
      }
    }
    return b.label(b.cutAll(b.label(b.boxBetween(-w / 2, w / 2, -95, 95, 0, height), "Plate"), tools, labels),
      "Bolts and taps");
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.milling.fixture-adapter",
      [P.length("height", 20), P.choice("pattern", ["82-square", "128-square"], "82-square")],
      v -> new MillFixtureAdapter(v.number("height"), v.token("pattern") == "128-square"))
      .numbered(v -> v.token("pattern") == "128-square" ? "MILL-FIXTURE-ADAPTER-128" : "MILL-FIXTURE-ADAPTER-82"));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("height",
    height).setToken("pattern",
    pneumatic ? "128-square" : "82-square").setToken("material", materialSpec());
}
