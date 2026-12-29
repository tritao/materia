package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Bearing riser: Z up, +Y toward motor. Rear base bolts leave room for front motor anchors. */
class MillScrewPedestal extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public static function parameters():Array<ComponentParameter> return [
    P.length("width", 100),
    P.length("depth", 25),
    P.length("height", 43),
    P.flag("motorAnchors", true)
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.screw-pedestal",
      parameters(),
      v -> MillScrewPedestal(v)).numbered(_ -> "MILL-SCREW-PEDESTAL"));
  }

  public function new(?values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    if (v.number("width") < 80
      || v.number("height") < 15 || v.number("depth") < 20) {
      throw "Screw pedestal is too small";
    }
    super("MILL-SCREW-PEDESTAL", "Machined bearing and motor mounting pedestal", "steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final w = parameterNumber("width");
    final d = parameterNumber("depth");
    final h = parameterNumber("height");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    function drill(r:Float, axis:materia.cad.modeling.Vector, from:Float, to:Float, x:Float, y:Float, z:Float,
        label:String):Void {
      tools.push(b.cylinderAlong(materia.cad.modeling.Vector(x, y, z), axis, r, from, to));
      labels.push(label);
    }
    for (k => x in [-23.0, 23.0]) {
      drill(2.5, materia.cad.modeling.Vector.Z(), Math.max(-1, h - 16), h + 1, x, 0, 0,
        'support tap ${k + 1}');
    }
    for (k => s in [-1, 1]) {
      final x = s * (w / 2 - 8);
      drill(3.3, materia.cad.modeling.Vector.Z(), -1, h + 1, x, -d / 2 + 6, 0, 'anchor ${k + 1}');
      if (values().boolean("motorAnchors")) {
        drill(2.5, materia.cad.modeling.Vector.Y(), d / 2 - 12, d / 2 + 1, x, 0, h / 2,
          'motor anchor ${k + 1}');
      }
    }
    return b.label(b.cutAll(b.label(b.boxBetween(-w / 2, w / 2, -d / 2, d / 2, 0, h), "Pedestal"), tools, labels),
      "Taps and anchors");
  }
}
