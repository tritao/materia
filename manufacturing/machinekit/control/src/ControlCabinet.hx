package machinekit.control;

import machinekit.component.AssumedCatalogComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import materia.assembly.AssemblyFrames as F;

/** Assumed catalogue-class control cabinet with DIN rows and derived I/O. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class ControlCabinet extends AssumedCatalogComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("width", 800),
    P.length("depth", 300),
    P.length("height", 1000),
    P.length("wall", 2),
    P.count("dinRows", 4),
    P.count("inputs", 0),
    P.count("outputs", 0),
    P.count("analogOutputs", 0)
  ];
  public function new(?v:ComponentValues) {
    super("control-cabinet", "control cabinet with DIN rows and derived I/O", "steel", inputs(), v);
    positive(["width", "depth", "height", "wall"]);
    require(parameterCount("dinRows") > 0, "cabinet needs DIN rows");
    require(n("height") / (parameterCount("dinRows") + 1) > 35
      && n("width") > 4 * n("wall") && n("depth") > 2 * n("wall") + 7.5,
      "DIN rows exceed cabinet interior");
    require(2 * n("wall") < Math.min(n("width"), Math.min(n("depth"), n("height"))), "cabinet wall consumes interior");
    addConnector("mount", Mount, F.translation(0, 0, 0));
    for (i in 0...parameterCount("dinRows")) {
      addConnector("din" + (i + 1),
        Mount,
        F.translation(0, -n("depth") / 2 + n("wall") + 7.5, (i + 1) * n("height") / (parameterCount("dinRows") + 1)));
    }
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.control.control-cabinet",
      inputs(),
      v -> ControlCabinet(v),
      false, {bomExcludedInputs: ["inputs", "outputs", "analogOutputs"]})
      .numbered(v -> 'CABINET-ASSUMED-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x'
      + '${Dimension.format(v.number("height"))}-${v.integer("dinRows")}R').procured(_ -> Buy(null, null,
      null)).requiringInputs([
        "width",
        "depth",
        "height"
      ], ["dinRows"], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final w = n("width");
    final d = n("depth");
    final h = n("height");
    final wall = n("wall");
    final rows = parameterCount("dinRows");
    // Open at the front (+y): the interior runs out through it.
    final shell = b.label(b.cutAll(b.boxBetween(-w / 2, w / 2, -d / 2, d / 2, 0, h),
      [b.boxBetween(-w / 2 + wall, w / 2 - wall, -d / 2 + wall, d / 2 + wall,
      wall, h - wall)]), "Shell");
    final back = -d / 2 + wall;
    final pieces:Array<cadkit.parametric.Feature> = [shell];
    for (i in 0...rows) {
      final z = (i + 1) * h / (rows + 1) - 17.5;
      pieces.push(b.boxBetween(-w / 2 + 2 * wall, w / 2 - 2 * wall, back, back + 7.5, z, z + 35));
    }
    return b.label(b.unionAll(pieces), "DIN rails");
  }
  /** Build-time count from actual components; channels remain named for SR17 wiring. */
  public static function forParts(parts:Array<{id:String,
    part:AssumedCatalogComponent}>, ?dimensions:ComponentValues):ControlCabinet {
    var v = dimensions?.copy() ?? ComponentValues(),
      inputs = 0,
      outputs = 0,
      analog = 0,
      seen:Map<String, Bool> = [];
    for (entry in parts) {
      if (entry.id == null
        || entry.id == "" || seen.exists(entry.id)) {
        throw "Cabinet component ids must be unique and nonempty";
      }
      seen.set(entry.id, true);
      final channels = entry.part.io();
      inputs += channels.inputs.length;
      outputs += channels.outputs.length;
      analog += channels.analogOutputs.length;
    }
    return ControlCabinet(v.setInteger("inputs", inputs).setInteger("outputs", outputs).setInteger("analogOutputs",
      analog));
  }

}
