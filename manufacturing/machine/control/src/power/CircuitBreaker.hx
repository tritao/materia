package materia.machine.control.power;

import materia.assembly.AssemblyFrames as F;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import std.thread.Once;

/** Assumed catalogue-class three-pole circuit breaker. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class CircuitBreaker extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.quantity("ratedCurrent", 32, "A"),
    P.quantity("ratedVoltage", 400, "V"),
    P.quantity("breakingCapacity", 6000, "A"),
    P.count("poles", 3),
    P.length("poleWidth", 18),
    P.length("depth", 75),
    P.length("height", 90)
  ];
  public function new(?v:ComponentValues) {
    super("circuit-breaker", "three-pole circuit breaker", "device housing", inputs(), v);
    positive(["ratedCurrent", "ratedVoltage", "breakingCapacity", "poleWidth", "depth", "height"]);
    require(parameterCount("poles") > 0, "breaker needs poles");
    addConnector("din", Mount, F.translation(0, 0, 0));
    for (name in ["line", "load"]) {
      addPort({
        name: name,
        kind: ElectricalPower,
        role: name == "line" ? Consumer : Supply,
        iface: Plug("power", parameterCount("poles")),
        required: true
      });
    }
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.power.circuit-breaker",
      inputs(),
      v -> CircuitBreaker(v)).numbered(v -> 'BREAKER-ASSUMED-${Dimension.format(v.number("ratedCurrent"))}A-'
      + '${Dimension.format(v.number("ratedVoltage"))}V-${Dimension.format(v.number("breakingCapacity"))}A-'
      + '${v.integer("poles")}P').procured(_ -> Buy(null, null, null)).requiringInputs([
        "ratedVoltage",
        "poles"
      ], [
        "ratedCurrent",
        "breakingCapacity"
      ], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** A housing, not a solid block: mass from the envelope at an assumed effective density. */
  override function effectiveDensity():Null<Float> return materia.machine
    .component.EffectiveDensities.DinRailSwitchgear;

  override public function presentationView():Null<materia.machine.component.ComponentView> return DinRailDevice.view();

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final width = n("poleWidth") * parameterCount("poles");
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, width, n("depth"),
      n("height")) : materia.machine.control.power.DinRailDevice.record(b, width, n("depth"), n("height"));
  }

}
