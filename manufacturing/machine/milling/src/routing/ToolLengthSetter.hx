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
import materia.machine.component.MachineIo;
import materia.machine.component.PartRecordings;
import std.thread.Once;

/** Assumed catalogue-class tool length setter. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class ToolLengthSetter extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("diameter", 40),
    P.length("height", 60),
    P.length("stroke", 5),
    P.quantity("repeatability", 0.005, "mm")
  ];
  public function new(?v:ComponentValues) {
    super("tool-length-setter", "tool length setter", "steel", inputs(), v);
    positive(["diameter", "height", "stroke", "repeatability"]);
    require(n("stroke") < n("height"), "setter stroke exceeds height");
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("trigger", Axis, triggerFrame());
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.tool-length-setter",
      inputs(),
      v -> ToolLengthSetter(v))
      .numbered(v -> 'TOOL-SETTER-ASSUMED-${Dimension.format(v.number("diameter"))}x${Dimension.format(v.number("height"))}-'
      + 'S${Dimension.format(v.number("stroke"))}-R${Dimension.format(v.number("repeatability"))}')
      .procured(_ -> Buy(null, null, null)).requiringInputs([
        "diameter",
        "height"
      ], ["stroke"], ["repeatability"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** A base, a body and the sprung plunger on top. Envelope detail is its cylinder, which also sets the mass. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return envelope(b);
    final r = n("diameter") / 2;
    final h = n("height");
    return b.label(Outline(0, 0).line(r, 0).line(r, 0.5 * h).line(0.85 * r, 0.55 * h).line(0.75 * r, 0.55 * h)
      .line(0.75 * r, 0.9 * h).line(0.45 * r, 0.9 * h).line(0.45 * r, h).line(0, h).close().turned(b), "Setter");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(envelope);

  function envelope(b:DocumentBuilder):Feature
    return b.label(b.cylinderZ(n("diameter") / 2, 0, n("height")), "Setter envelope");
  public function triggerFrame():materia.assembly.AssemblyRecord.AssemblyFrame return AssemblyFrames.axial(0,
    0,
    n("height") - n("stroke") / 2);
  override public function io():MachineIo return {inputs: ["trigger"], outputs: ["air_blast"], analogOutputs: []};

}
