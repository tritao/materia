package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.PartRecordings;
import std.thread.Once;

/** Assumed catalogue-class ISO30 ER32 tool holder. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class ToolHolder extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("gaugeDiameter", 31.75),
    P.length("taperLength", 45),
    P.length("flangeDiameter", 50),
    P.length("flangeThickness", 8),
    P.length("noseDiameter", 40),
    P.length("gaugeLength", 60),
    P.length("colletBore", 33.1),
    P.length("colletSeatLength", 40)
  ];
  public function new(?v:ComponentValues) {
    super("tool-holder", "ISO30 ER32 tool holder", "steel", inputs(), v);
    positive([
      "gaugeDiameter",
      "taperLength",
      "flangeDiameter",
      "flangeThickness",
      "noseDiameter",
      "gaugeLength",
      "colletBore",
      "colletSeatLength"
    ]);
    require(n("gaugeDiameter") > n("taperLength") * 7 / 24
      && n("colletBore") < n("noseDiameter") && n("colletSeatLength") < n("gaugeLength") - n("flangeThickness"),
      "invalid holder sections");
    addConnector("gauge", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("fork", Mount, AssemblyFrames.axial(0, 0, -n("flangeThickness")));
    addConnector("collet", Mount, AssemblyFrames.axial(0, 0, -n("gaugeLength") + n("colletSeatLength")));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.tool-holder", inputs(), v -> ToolHolder(v))
      .numbered(v -> 'ISO30-ER32-HOLDER-ASSUMED-L${Dimension.format(v.number("gaugeLength"))}').procured(_ -> Buy(null,
      null, null)).requiringInputs([
        "gaugeDiameter",
        "taperLength",
        "flangeDiameter",
        "flangeThickness",
        "colletBore"
      ], [], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** The turned holder with the two drive slots across its flange. Envelope detail is the turned body, which also sets the mass. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final holder = body(b);
    if (detail == Envelope) return holder;
    final half = 16.1 / 2;
    final flange = n("flangeDiameter") / 2;
    final thickness = n("flangeThickness");
    final depth = Math.min(8.0, 0.4 * flange);
    final low = -thickness - 0.1;
    final high = -0.01;
    return b.label(b.cutAll(holder, [
      b.boxBetween(-half, half, -flange - 1, depth - flange, low, high),
      b.boxBetween(-half, half, flange - depth, flange + 1, low, high)
    ], [
      "Drive slot 1",
      "Drive slot 2"
    ]), "Slotted holder");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(body);

  function body(b:DocumentBuilder):Feature {
    final bore = n("colletBore") / 2;
    final nose = n("noseDiameter") / 2;
    final flange = n("flangeDiameter") / 2;
    final gauge = n("gaugeDiameter") / 2;
    final bottom = -n("gaugeLength");
    final seat = bottom + n("colletSeatLength");
    final shoulder = -n("flangeThickness");
    final taper = n("taperLength");
    return b.label(Outline(bore, bottom).line(nose, bottom).line(nose, shoulder).line(flange, shoulder)
      .line(flange, 0).line(gauge, 0).line(gauge - taper * 7 / 48, taper).line(0, taper).line(0, seat).line(bore, seat)
      .close("collet-bore").turned(b), "Holder");
  }
}
