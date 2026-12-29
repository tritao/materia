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

/** Assumed full-bore, spring-return vacuum isolation valve with pneumatic actuator.
 * No pressure/flow or failure behaviour is inferred from this nominal envelope. */
class VacuumZoneValve extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("bore", 50),
    P.length("length", 120),
    P.length("diameter", 90),
    P.quantity("ratedVacuum", 40000, "Pa"),
    P.quantity("flow", 300, "m3/h")
  ];
  public function new(?v:ComponentValues) {
    super("vacuum-zone-valve", "vacuum zone isolation valve", "aluminium 6061", inputs(), v);
    positive(["bore", "length", "diameter", "ratedVacuum", "flow"]);
    require(n("bore") < n("diameter"), "bore consumes valve body");
    addConnector("inlet", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("outlet", Mount, AssemblyFrames.axial(0, 0, n("length")));
    addPort({name: "inlet", kind: Vacuum, role: Consumer, iface: Thread("G2"), required: true, connector: "inlet"});
    addPort({name: "outlet", kind: Vacuum, role: Supply, iface: Thread("G2"), required: true, connector: "outlet"});
    addPort({name: "actuator", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
    addBridge("inlet", "outlet");
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.vacuum-zone-valve",
      inputs(),
      v -> VacuumZoneValve(v)).numbered(v -> 'VAC-VALVE-ASSUMED-${Dimension.format(v.number("bore"))}MM-'
      + '${Dimension.format(v.number("ratedVacuum"))}PA-${Dimension.format(v.number("flow"))}M3H')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["bore"], [
        "ratedVacuum",
        "flow"
      ], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** A flanged valve body: end flanges and a waisted body with its bolt circle, on the flow bore. Envelope detail is the cylinder, which also sets the mass. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return envelope(b);
    final r = n("diameter") / 2;
    final bore = n("bore") / 2;
    final l = n("length");
    final flange = Math.min(0.18 * l, 12);
    final waist = 0.72 * r;
    final body = b.label(Outline(bore, 0).line(r, 0).line(r, flange).line(waist, flange).line(waist, l - flange)
      .line(r, l - flange).line(r, l).line(bore, l).close("bore").turned(b), "Valve body");
    final circle = (r + bore) / 2 + (r - bore) * 0.2;
    final bolt = Math.min(3.0, (r - bore) * 0.15);
    return b.label(b.cutAll(body, [for (i in 0...4) {
      final angle = Math.PI / 4 + i * Math.PI / 2;
      b.label(b.cylinderZ(bolt, -0.1, l + 0.1, circle * Math.cos(angle), circle * Math.sin(angle)), 'Bolt ${i + 1}');
    }]), "Bolt circle");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(envelope);

  function envelope(b:DocumentBuilder):Feature
    return b.label(b.cutAll(b.label(b.cylinderZ(n("diameter") / 2, 0, n("length")), "Valve envelope"),
      [b.cylinderZ(n("bore") / 2, -1, n("length") + 1)], ["Flow bore"]), "Bored envelope");
  override public function io():MachineIo return {inputs: [], outputs: ["open"], analogOutputs: []};
}
