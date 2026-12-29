package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.RoundHousing.HousingStep;
import std.thread.Once;

/** Optional dynamic properties for a `Gearbox`: input inertia and output torsional stiffness. */
typedef GearboxDynamics = {
  ?inputInertia:Float,
  ?inertiaAssumed:Bool,
  ?outputStiffness:Float,
  ?stiffnessAssumed:Bool
}

/** A drive-level reduction in an assumed cylindrical housing. Ratio and efficiency are stated
 * unless explicitly marked assumed. Output torsional compliance is modeled only when explicitly declared.
 * Teeth, shaft bearings and backlash are not modelled.
 */
class Gearbox extends MachineComponent {
  static final recipe = Once<ComponentType>();
  /** Equivalent rotating inertia at the input shaft, kg m². */
  public final inputInertia:Float;
  public final inertiaAssumed:Bool;
  /** Output-shaft torsional stiffness, N m/rad; zero leaves it unspecified. */
  public final outputStiffness:Float;
  public final stiffnessAssumed:Bool;
  /** Assumed steel-class mass derived from the housing on every rebuild. */
  public final massKg:Float;

  public function new(public final ratio:Float,
      public final efficiency:Float,
      public final diameter:Float = 60,
      public final length:Float = 40,
      public final bore:Float = 8,
      public final assumed:Bool = false,
      ?dynamics:GearboxDynamics) {
    final inputInertia = dynamics?.inputInertia ?? 0.000005;
    final inertiaAssumed = dynamics?.inertiaAssumed ?? true;
    final outputStiffness = dynamics?.outputStiffness ?? 0.0;
    final stiffnessAssumed = dynamics?.stiffnessAssumed ?? false;
    this.inertiaAssumed = inertiaAssumed;
    this.stiffnessAssumed = stiffnessAssumed;
    for (value in [ratio, efficiency, diameter, length,
      bore]) {
      if (!(value > 0) || !Math.isFinite(value)) throw "A gearbox needs finite positive ratings and dimensions";
    }
    if (efficiency > 1
      || bore >= diameter) {
      throw "A gearbox needs efficiency at most one and a bore inside its housing";
    }
    if (!Math.isFinite(inputInertia) || inputInertia < 0) throw "Gearbox input inertia must be finite and non-negative";
    if (!Math.isFinite(outputStiffness) || outputStiffness < 0 || (outputStiffness == 0 && stiffnessAssumed))
      throw "Gearbox stiffness must be finite and nonnegative; a fixed assumption needs a positive value";
    super('GEARBOX-${Dimension.format(ratio)}-${Dimension.format(efficiency)}-'
      + '${Dimension.format(diameter)}x${Dimension.format(length)}-B${Dimension.format(bore)}-' + (assumed
      ? "ASSUMED" : "STATED"),
      'Gearbox, ${Dimension.format(ratio)}:1',
      "aluminium 6061");
    // A 60 x 40 mm gearhead is assumed to contribute 5e-6 kg m² at its
    // input; smaller heads scale with section and length until catalog data exists.
    this.inputInertia = inertiaAssumed ? 0.000005 * Math.pow(diameter / 60, 2) * length / 40 : inputInertia;
    this.outputStiffness = outputStiffness;
    // An annular steel-class envelope is the declared mass assumption.
    this.massKg = 7.85e-6 * Math.PI * (diameter * diameter - bore * bore) / 4 * length;
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", assumed ? "Assumed" : "Stated")
      .setToken("errorsBasis", "Assumed").setToken("source", "")));
    final radial = (diameter * diameter + bore * bore) / 4;
    final transverse = this.massKg * (3 * radial + length * length) / 12;
    declareMass(this.massKg,
      materia.cad.modeling.Vector(0, 0, length / 2),
      materia.cad.InertiaTensor(transverse, 0, 0, transverse, 0, this.massKg * radial / 2));
    addConnector("input", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("output", Mount, AssemblyFrames.axial(0, 0, length));
  }

  override public function reducerSpec():Null<ReducerSpec> return {
    ratio: ratio,
    efficiency: efficiency,
    inputInertia: inputInertia,
    inertiaAssumed: inertiaAssumed,
    assumed: assumed,
    diameter: diameter,
    length: length,
    bore: bore,
    outputStiffness: outputStiffness,
    stiffnessAssumed: stiffnessAssumed
  };
  public function jointTorque(motorTorque:Float):Float return motorTorque * ratio * efficiency;
  public function jointSpeed(motorSpeed:Float):Float return motorSpeed / ratio;
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.gearbox",
      [
        ComponentRecipeSupport.scalar("ratio", 10),
        ComponentRecipeSupport.scalar("efficiency", 0.9),
        ComponentRecipeSupport.length("diameter", 60),
        ComponentRecipeSupport.length("length", 40),
        ComponentRecipeSupport.length("bore", 8),
        ComponentRecipeSupport.choice("basis", ["stated", "assumed"], "stated"),
        ComponentRecipeSupport.scalar("inputInertia", 0.000005),
        ComponentRecipeSupport.choice("inertiaBasis", ["stated", "assumed"], "assumed"),
        ComponentRecipeSupport.scalar("outputStiffness", 0),
        ComponentRecipeSupport.choice("stiffnessBasis", ["unspecified", "stated", "assumed"], "unspecified")
      ],
      v -> Gearbox(v.number("ratio"),
      v.number("efficiency"),
      v.number("diameter"),
      v.number("length"),
      v.number("bore"),
      v.token("basis") == "assumed", {
        inputInertia: v.number("inputInertia"),
        inertiaAssumed: v.token("inertiaBasis") == "assumed",
        outputStiffness: v.number("outputStiffness"),
        stiffnessAssumed: v.token("stiffnessBasis") == "assumed"
      }),
      false, {materialInDesignation: true})
      .numbered(v -> 'GEARBOX-${Dimension.format(v.number("ratio"))}-${Dimension.format(v.number("efficiency"))}-'
      + '${Dimension.format(v.number("diameter"))}x${Dimension.format(v.number("length"))}-B${Dimension.format(v.number("bore"))}-'
      + v.token("basis").toUpperCase()
      + (if (v.token("material") == "aluminium 6061") "" else if (v.token("material") == "steel") "-STL" else "-"
      + materia.material.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()))
      .procured(_ -> Buy(null, null, null)).requiringInputs(["ratio", "diameter", "length", "bore"], ["efficiency"]));
  }
  override public function componentType():Null<ComponentType> return isExactly(Gearbox) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setNumber("ratio",
    ratio).setNumber("efficiency",
    efficiency).setNumber("diameter",
    diameter).setNumber("length",
    length).setNumber("bore",
    bore).setToken("basis",
    assumed ? "assumed" : "stated").setNumber("inputInertia",
    inputInertia).setToken("inertiaBasis",
    inertiaAssumed ? "assumed" : "stated").setNumber("outputStiffness",
    outputStiffness).setToken("stiffnessBasis",
    if (outputStiffness == 0) "unspecified" else if (stiffnessAssumed) "assumed" else "stated").setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /**
   * The envelope is the bored cylinder. The preview has a bolted output flange at z = 0, the gear housing and an
   * input adapter at the far end, around the bore.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final flange = length * 0.14;
    final adapter = length * 0.22;
    if (detail == Envelope) return RingParts.annulus(b, diameter, bore, length);
    return RoundHousing.record(b, [
      HousingStep(z0: 0, z1: flange, diameter:),
      HousingStep(z0: flange, z1: length - adapter, diameter: diameter * 0.88),
      HousingStep(z0: length - adapter, z1: length, diameter: diameter * 0.95)
    ], bore, 0, 4, diameter * 0.8, Math.max(2.5, diameter * 0.06));
  }

  /** Its mass is that of the plain bored cylinder (the drawn steps and holes do not set it). */
  override public function massGeometry():Null<Part> return materia.machine.component.PartRecordings
    .evaluate(b -> RingParts.annulus(b, diameter, bore, length));
}
