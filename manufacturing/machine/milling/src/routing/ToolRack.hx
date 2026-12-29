package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames as F;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineIo;
import std.thread.Once;

/** Assumed catalogue-class linear covered tool rack. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class ToolRack extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.count("pockets", 8),
    P.length("pitch", 110),
    P.length("depth", 140),
    P.length("height", 80),
    P.length("forkHeight", 100),
    P.length("coverStroke", 180),
    P.length("coverBore", 25),
    P.length("wall", 4)
  ];
  public function new(?v:ComponentValues) {
    super("tool-rack", "linear covered tool rack", "steel", inputs(), v);
    positive(["pitch", "depth", "height", "forkHeight", "coverStroke", "coverBore", "wall"]);
    require(parameterCount("pockets") > 0, "rack has no pockets");
    require(2 * n("wall") < Math.min(n("height"), n("depth")), "rack walls consume section");
    coverCylinder();
    require(n("forkHeight") >= n("height"), "fork pockets below rack base");
    addConnector("mount", Mount, F.translation(0, 0, 0));
    for (i in 0...parameterCount("pockets")) addConnector("pocket" + (i + 1), Mount, pocketFrame(i));
    addConnector("cover", Mount, F.translation(0, 0, n("height")));
    addPort({name: "cover_air", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.tool-rack", inputs(), v -> ToolRack(v))
      .numbered(_ -> "ROUTER-TOOL-RACK").procured(_ -> Buy(null, null, null)).requiringInputs([
        "pitch",
        "depth",
        "height"
      ], [
        "pockets",
        "coverStroke"
      ], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final half = parameterCount("pockets") * n("pitch") / 2;
    final side = n("depth") / 2;
    final height = n("height");
    final wall = n("wall");
    return b.label(b.cutAll(b.label(b.boxBetween(-half, half, -side, side, 0, height), "Rack base"),
      [b.boxBetween(-half - 1, half + 1, wall - side, side - wall, wall, height - wall)], ["Hollow section"]),
      "Hollow rack");
  }
  public function coverCylinder():materia.machine.fluid.pneumatic.PneumaticCylinder return materia.machine
    .fluid.pneumatic.PneumaticCylinder("ISO6432",
    n("coverBore"),
    n("coverStroke"),
    200);
  public function pocketFrame(index:Int):materia.assembly.AssemblyRecord.AssemblyFrame {
    require(index >= 0 && index < parameterCount("pockets"), "pocket index outside rack");
    return F.axial((index - (parameterCount("pockets") - 1) / 2) * n("pitch"), 0, n("forkHeight"));
  }
  override public function io():MachineIo return {
    inputs: ["cover_open",
      "cover_closed"].concat([for (i in 0...parameterCount("pockets")) "pocket" + (i + 1) + "_occupied"]),
    outputs: ["cover"],
    analogOutputs: []
  };

}
