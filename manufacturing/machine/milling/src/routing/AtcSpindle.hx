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

/** Assumed catalogue-class ISO30 ATC spindle. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class AtcSpindle extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("diameter", 125),
    P.length("length", 320),
    P.length("taperDiameter", 31.75),
    P.length("taperLength", 45),
    P.quantity("power", 6000, "W"),
    P.quantity("minRpm", 6000, "rpm"),
    P.quantity("maxRpm", 24000, "rpm"),
    P.length("releaseBore", 80),
    P.length("releaseStroke", 6),
    P.quantity("airPressure", 600000, "Pa"),
    P.quantity("clampForce", 2200, "N")
  ];
  public function new(?v:ComponentValues) {
    super("atc-spindle", "ISO30 ATC spindle", "aluminium 6061", inputs(), v);
    positive([
      "diameter",
      "length",
      "taperDiameter",
      "taperLength",
      "power",
      "minRpm",
      "maxRpm",
      "releaseBore",
      "releaseStroke",
      "airPressure",
      "clampForce"
    ]);
    require(n("minRpm") <= n("maxRpm") && n("taperDiameter") < n("diameter")
      && n("taperLength") < n("length") && n("taperDiameter") > n("taperLength") * 7 / 24,
      "invalid speed range or taper envelope");
    releaseCylinder();
    require(releaseForce() > n("clampForce"), "release cylinder cannot overcome assumed clamp force");
    addConnector("gauge", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, n("length") / 2));
    addConnector("release", Mount, AssemblyFrames.axial(0, 0, n("length")));
    for (name in ["release_air", "purge_air"]) {
      addPort({
        name: name,
        kind: Pneumatic,
        role: Consumer,
        iface: PushIn(6),
        required: true
      });
    }
    addPort({name: "motor", kind: ElectricalPower, role: Consumer, iface: Plug("3-phase-PE", 4), required: true});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.atc-spindle", inputs(), v -> AtcSpindle(v))
      .numbered(v -> 'ATC-SPINDLE-ASSUMED-${Dimension.format(v.number("power"))}W-'
      + '${Dimension.format(v.number("maxRpm"))}RPM').procured(_ -> Buy(null, null, null)).requiringInputs([
        "diameter",
        "taperDiameter",
        "taperLength",
        "airPressure"
      ], [
        "power",
        "maxRpm",
        "clampForce"
      ], ["minRpm"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * The spindle: a nose collar, the main body with two coolant-jacket grooves, and the rear cap, revolved about its
   * axis, with the ISO30 taper in the nose. Envelope detail is the body cylinder, which also sets the mass.
   */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return envelope(b);
    final r = n("diameter") / 2;
    final l = n("length");
    final body = Outline(0, 0).line(0.72 * r, 0).line(0.72 * r, 0.05 * l).line(0.9 * r, 0.07 * l).line(r, 0.09 * l)
      .line(r, 0.8 * l).line(0.92 * r, 0.82 * l).line(0.92 * r, 0.95 * l).line(0.6 * r, l).line(0, l).close().turned(b);
    final tools = [taper(b)];
    for (k => z in [0.35 * l, 0.6 * l]) {
      tools.push(b.label(Outline(r - 1.5, z).line(r + 1, z).line(r + 1, z + 3)
        .line(r - 1.5, z + 3).close().turned(b), 'Coolant groove ${k + 1}'));
    }
    return b.label(b.cutAll(b.label(body, "Spindle body"), tools), "Taper and grooves");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(envelope);

  function envelope(b:DocumentBuilder):Feature
    return b.label(b.cutAll(b.label(b.cylinderZ(n("diameter") / 2, 0, n("length")), "Spindle envelope"), [taper(b)]),
      "Bored envelope");

  function taper(b:DocumentBuilder):Feature {
    final gauge = n("taperDiameter") / 2;
    final length = n("taperLength");
    return b.label(Outline(0, -1).line(gauge, -1).line(gauge, 0).line(gauge - length * 7 / 48, length)
      .line(0, length).close().turned(b), "ISO30 taper");
  }
  /** Reference cylinder body, assembled as a separate BOM component in SR3. */
  public function releaseCylinder():materia.machine.fluid.pneumatic.PneumaticCylinder return materia.machine
    .fluid.pneumatic.PneumaticCylinder("ISO15552",
    n("releaseBore"),
    n("releaseStroke"),
    50);
  public function releaseForce():Float return Math.PI * Math.pow(n("releaseBore") / 2000, 2) * n("airPressure");
  /** Motor speed/drive feedback belong to the VFD; this spindle owns clamp I/O. */
  override public function io():MachineIo return {
    inputs: ["clamped", "released", "tool_present"],
    outputs: ["release", "purge"],
    analogOutputs: []
  };
}
