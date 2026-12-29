package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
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

/** Assumed catalogue-class ER32 collet. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class Collet extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("diameter", 33),
    P.length("length", 40),
    P.length("toolDiameter", 8)
  ];
  public function new(?v:ComponentValues) {
    super("collet", "ER32 collet", "steel", inputs(), v);
    positive(["diameter", "length", "toolDiameter"]);
    require(n("toolDiameter") < n("diameter"), "tool bore exceeds collet body");
    addConnector("holder", Mount, AssemblyFrames.axial(0, 0, n("length")));
    addConnector("tool", Axis, AssemblyFrames.axial(0, 0, 0));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.collet", inputs(), v -> Collet(v))
      .numbered(v -> 'COLLET-ASSUMED-ER32-${Dimension.format(v.number("toolDiameter"))}MM').procured(_ -> Buy(null,
      null, null)).requiringInputs([
        "diameter",
        "length",
        "toolDiameter"
      ], [], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * An ER collet: the short front cone and the long rear cone either side of its widest ring, the tool bore, and
   * eight slots cut alternately from each end. Envelope detail is its cylinder, which also sets the mass.
   */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return envelope(b);
    final r = n("diameter") / 2;
    final l = n("length");
    final bore = n("toolDiameter") / 2;
    final body = b.label(Outline(bore, 0).line(0.9 * r, 0).line(r, 0.22 * l).line(0.62 * r, l).line(bore, l)
      .close("bore").turned(b), "Collet");
    final slots:Array<Feature> = [for (i in 0...8) {
      final angle = Math.PI * i / 4;
      final front = i % 2 == 0;
      b.label(b.place(b.boxBetween(-0.5, 0.5, 0, r + 1, 0, 0.75 * l), 0, 0, front ? -0.01 : 0.25 * l + 0.01,
        Vector(Math.cos(angle), Math.sin(angle), 0), Vector.Z()), 'Slot ${i + 1}');
    }];
    return b.label(b.cutAll(body, slots), "Slotted collet");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(envelope);

  function envelope(b:DocumentBuilder):Feature
    return b.label(b.cutAll(b.label(b.cylinderZ(n("diameter") / 2, 0, n("length")), "Collet envelope"),
      [b.cylinderZ(n("toolDiameter") / 2, -1, n("length") + 1)], ["Tool bore"]), "Bored envelope");
}
