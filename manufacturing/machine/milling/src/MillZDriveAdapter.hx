package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** One flat T plate. Origin at column rail tops, centre X/Y.
 * Rear face +Y supports the pinned M80E STEP base; front M6 blind taps.
 * Stem clears both rails. Plate strength and casting anchors remain unqualified.
 */
class MillZDriveAdapter extends MachineComponent {
  static final recipe = Once<ComponentType>();
  static function parameters():Array<ComponentParameter> return [
    P.length("motorOffset", 60),
    P.length("stemHeight", 60),
    P.length("width", 220),
    P.length("spacing", 180),
    P.length("thickness", 20),
    P.length("stemWidth", 110)
  ];
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("width") <= v.number("spacing") + 12 || v.number("stemWidth") >= v.number("spacing") - 30
      || v.number("thickness") < 16 || v.number("stemHeight") < 114 - v.number("motorOffset")
      || v.number("motorOffset") > 76) {
      throw "Z adapter needs rail and anchor clearance";
    }
    super("MILL-Z-DRIVE-ADAPTER", "Flat T adapter for HZMotion M80E-BK15-C", "steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.z-drive-adapter",
      parameters(),
      v -> MillZDriveAdapter(v)).numbered(_ -> "MILL-Z-DRIVE-ADAPTER"));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final t = parameterNumber("thickness");
    final w = parameterNumber("width");
    final stem = parameterNumber("stemWidth");
    final drop = parameterNumber("stemHeight");
    final body = b.label(b.unionAll([
      b.label(b.boxBetween(-w / 2, w / 2, -t / 2, t / 2, 0, 40), "Plate"),
      b.label(b.boxBetween(-stem / 2, stem / 2, -t / 2, t / 2, -drop, 0), "Stem")
    ]), "Plate and stem");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    function across(r:Float, y0:Float, x:Float, z:Float, label:String):Void {
      tools.push(b.cylinderAlong(Vector(x, 0, z), Vector.Y(), r, y0, t / 2 + 1));
      labels.push(label);
    }
    for (k => side in [-1, 1]) across(3.3, -t / 2 - 1, side * parameterNumber("spacing") / 2, 10, 'anchor ${k + 1}');
    final asset = materia.machine.catalog.HzMotionCatalog.cadAsset("M80E-BK15-C");
    if (asset.interfaces == null) throw "Z adapter requires measured STEP holes";
    for (k => h in asset.interfaces.baseHoles) {
      across(2.5, t / 2 - 15, -h.x, parameterNumber("motorOffset") - h.z,
        'motor tap ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Anchors and taps");
  }
}
