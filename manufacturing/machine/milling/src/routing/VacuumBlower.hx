package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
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

/** Assumed catalogue-class side-channel vacuum blower. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class VacuumBlower extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.quantity("power", 5500, "W"),
    P.quantity("freeFlow", 300, "m3/h"),
    P.quantity("shutoffPressure", 25000, "Pa"),
    P.length("diameter", 400),
    P.length("length", 500),
    P.length("portDiameter", 75)
  ];
  public function new(?v:ComponentValues) {
    super("vacuum-blower", "side-channel vacuum blower", "aluminium 6061", inputs(), v);
    positive(["power", "freeFlow", "shutoffPressure", "diameter", "length", "portDiameter"]);
    require(n("portDiameter") < n("diameter"), "port exceeds body");
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("vacuum", Mount, AssemblyFrames.axial(0, 0, n("length")));
    addPort({name: "vacuum", kind: Vacuum, role: Supply, iface: Thread("G2"), required: true, connector: "vacuum"});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.vacuum-blower",
      inputs(),
      v -> VacuumBlower(v)).numbered(v -> 'VAC-BLOWER-ASSUMED-${Dimension.format(v.number("power"))}W-'
      + '${Dimension.format(v.number("freeFlow"))}M3H-${Dimension.format(v.number("shutoffPressure"))}PA')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["portDiameter"], [
        "power",
        "freeFlow",
        "shutoffPressure"
      ], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * A side-channel blower: the impeller housing with its inlet and outlet ports in the front face, the finned motor
   * behind it and the fan cowl. Envelope detail is its cylinder, which also sets the mass.
   */
  override public function geometry(detail:ComponentDetail = Preview):Part {
    final r = n("diameter") / 2;
    final l = n("length");
    final port = Math.min(n("portDiameter"), 0.4 * r) / 2;
    return PartRecordings.evaluate(b -> {
      if (detail == Envelope) return b.label(b.cylinder(r, l), "blower-envelope");
      final outline = materia.cad.parametric.recording.Outline(0.0, 0.0).line(r, 0.0).line(r, 0.3 * l).line(0.62 * r,
        0.3 * l);
      // Cooling fins along the motor.
      final fins = 8, pitch = 0.6 * l / fins;
      for (i in 0...fins) {
        final z = 0.32 * l + i * pitch;
        outline.line(0.62 * r, z).line(0.72 * r, z).line(0.72 * r, z + pitch * 0.4).line(0.62 * r, z + pitch * 0.4);
      }
      outline.line(0.62 * r, 0.94 * l).line(0.66 * r, 0.94 * l).line(0.66 * r, l).line(0.0, l).close();
      final body = b.label(outline.turned(b), "blower");
      return b.cutAll(body,
        [for (k => x in [-0.5 * r, 0.5 * r]) b.label(b.cylinderZ(port, -0.1, 0.12 * l, x, 0), "port" + (k + 1))]);
    });
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(b -> b.label(b.cylinder(n("diameter")
    / 2,
    n("length")),
    "blower-envelope"));
  override public function io():MachineIo return {inputs: ["ready", "overload"], outputs: ["run"], analogOutputs: []};

}
