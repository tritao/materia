package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.motion.RoundHousing.HousingStep;
import std.thread.Once;

/** Assumed catalogue-class planetary reducer. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class PlanetaryReducer extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.scalar("ratio", 5, 1),
    P.scalar("efficiency", 0.95, 0, 1),
    P.length("diameter", 80),
    P.length("length", 100),
    P.length("bore", 19),
    P.quantity("backlash", 5, "arcmin"),
    P.quantity("torsionalStiffness", 12000, "N m/rad"),
    P.quantity("ratedOutputTorque", 80, "N m"),
    P.quantity("peakOutputTorque", 160, "N m"),
    P.quantity("axialLoad", 1500, "N"),
    P.quantity("radialLoad", 2000, "N"),
    P.quantity("inputInertia", 0.00002, "kg m2")
  ];
  public function new(?v:ComponentValues) {
    super("planetary-reducer", "planetary reducer", "aluminium 6061", inputs(), v);
    positive([
      "ratio",
      "efficiency",
      "diameter",
      "length",
      "bore",
      "torsionalStiffness",
      "ratedOutputTorque",
      "peakOutputTorque",
      "axialLoad",
      "radialLoad",
      "inputInertia"
    ]);
    require(n("bore") < n("diameter") && n("peakOutputTorque") >= n("ratedOutputTorque"), "bore/rating mismatch");
    addConnector("input", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("output", Axis, AssemblyFrames.axial(0, 0, n("length")));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.planetary-reducer",
      inputs(),
      v -> PlanetaryReducer(v)).numbered(v -> 'PLANETARY-ASSUMED-${Dimension.format(v.number("ratio"))}R-'
      + '${Dimension.format(v.number("ratedOutputTorque"))}NM-'
      + '${Dimension.format(v.number("backlash"))}AM-${Dimension.format(v.number("bore"))}B').procured(_ -> Buy(null,
      null, null)).requiringInputs([
        "ratio",
        "bore"
      ], [
        "ratedOutputTorque",
        "peakOutputTorque",
        "axialLoad",
        "radialLoad",
        "torsionalStiffness"
      ], ["backlash"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * The envelope is the bored housing cylinder. The preview has an input adapter at z = 0, the planetary housing
   * and a bolted output flange at the far end, around the bore.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final d = n("diameter");
    final l = n("length");
    final adapter = l * 0.25;
    final flange = l * 0.12;
    if (detail == Envelope) return RingParts.annulus(b, d, n("bore"), l);
    return RoundHousing.record(b, [
      HousingStep(z0: 0, z1: adapter, diameter: d * 0.96),
      HousingStep(z0: adapter, z1: l - flange, diameter: d * 0.86),
      HousingStep(z0: l - flange, z1: l, diameter: d)
    ], n("bore"), 2, 4, d * 0.8, Math.max(3, d * 0.07));
  }

  /** Its mass is that of the plain bored housing (the drawn steps and holes do not set it). */
  override public function massGeometry():Null<Part>
    return materia.machine.component.PartRecordings.evaluate(b -> RingParts.annulus(b, n("diameter"), n("bore"),
      n("length")));
  override public function reducerSpec():Null<ReducerSpec> return {
    ratio: n("ratio"),
    efficiency: n("efficiency"),
    inputInertia: n("inputInertia"),
    inertiaAssumed: true,
    assumed: true,
    diameter: n("diameter"),
    length: n("length"),
    bore: n("bore"),
    outputStiffness: n("torsionalStiffness"),
    stiffnessAssumed: true
  };
  public function jointTorque(motorTorque:Float):Float return motorTorque * n("ratio") * n("efficiency");
  public function jointSpeed(motorSpeed:Float):Float return motorSpeed / n("ratio");
  public function backlashRadians():Float return n("backlash") * Math.PI / (180 * 60);
  /** SI torsional stiffness on the reducer output shaft. */
  public function outputDeflection(torque:Float):Float return torque / n("torsionalStiffness");
}
