package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Machined steel crossplate supporting a bearing unit on its rear (+Y) face.
 * Origin at plate centre X/Y and bottom Z. Mounting holes are nominal clearances.
 */
class MillZBearingPlate extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [
    P.length("bearingTapDepth", 0),
    P.length("bearingPitch", 46),
    P.length("bearingHole", 5.5),
    P.flag("guideRelief", false),
    P.length("guideSpacing", 220),
    P.length("guideWidth", 15),
    P.flag("topAnchors", false),
    P.length("width", 220),
    P.length("height", 80),
    P.length("thickness", 20),
    P.length("crossShaftZ", 0),
    P.length("bearingZ", 40),
    P.length("anchorZ", 10),
    P.length("anchorSpacing", 180)
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.z-bearing-plate",
      parameters(),
      v -> MillZBearingPlate(v)).numbered(_ -> "MILL-Z-BEARING-PLATE"));
  }
  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("width") <= v.number("anchorSpacing") + 12
      || v.number("height") < 20 || v.number("thickness") <= 0 || v.number("bearingZ") < 6
      || v.number("bearingZ") > v.number("height") - 6 || v.number("anchorZ") < 6 || v.number("anchorZ")
      > v.number("height") - 6) {
      throw "Bearing plate must retain material around its mounting holes";
    }
    final cross = v.number("crossShaftZ");
    if (cross > 0 && (cross < 18 || cross + 18 > v.number("height") || Math.abs(cross - v.number("bearingZ"))
      < 31)) {
      throw "Cross-axis shaft passage leaves insufficient bearing-plate material";
    }
    super("MILL-Z-BEARING-PLATE",
      "Machined Z screw bearing crossplate",
      v.get("material") == null ? "steel" : v.token("material"),
      false,
      v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final t = parameterNumber("thickness");
    final w = parameterNumber("width");
    final h = parameterNumber("height");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    function across(r:Float, from:Float, x:Float, z:Float, label:String):Void {
      tools.push(b.cylinderAlong(materia.cad.modeling.Vector(x, 0, z), materia.cad.modeling.Vector.Y(), r, from,
        t / 2 + 1));
      labels.push(label);
    }
    final tap = parameterNumber("bearingTapDepth");
    final pitch = parameterNumber("bearingPitch") / 2;
    for (k => x in [-pitch, pitch]) {
      across(parameterNumber("bearingHole") / 2, tap > 0 ? t / 2 - tap : -t / 2 - 1, x, parameterNumber("bearingZ"),
        'bearing ${k + 1}');
    }
    for (k => side in [-1, 1]) {
      across(3.3, -t / 2 - 1, side * parameterNumber("anchorSpacing") / 2,
        parameterNumber("anchorZ"), 'anchor ${k + 1}');
    }
    if (parameterNumber("crossShaftZ") > 0) across(12, -t / 2 - 1, 0, parameterNumber("crossShaftZ"), "cross shaft");
    if (values().boolean("guideRelief")) {
      for (k => side in [-1, 1]) {
        final x = side * parameterNumber("guideSpacing") / 2;
        final half = (parameterNumber("guideWidth") + 6) / 2;
        tools.push(b.boxBetween(x - half, x + half, -t / 2 - 1, -t / 2 + 6, -1, 18));
        labels.push('guide relief ${k + 1}');
      }
    }
    if (values().boolean("topAnchors")) {
      for (k => x in [-70.0, 70.0]) {
        tools.push(b.cylinderAlong(materia.cad.modeling.Vector(x, 0, 0), materia.cad.modeling.Vector.Z(), 2.5, h - 14,
          h + 1));
        labels.push('top anchor ${k + 1}');
      }
    }
    final plate = b.label(b.boxBetween(-w / 2, w / 2, -t / 2, t / 2, 0, h), "Plate");
    return b.label(b.cutAll(plate, tools, labels), "Bores and reliefs");
  }
}
