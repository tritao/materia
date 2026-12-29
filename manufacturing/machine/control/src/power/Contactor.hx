package materia.machine.control.power;

import materia.assembly.AssemblyFrames as F;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineIo;
import std.thread.Once;

/** Assumed catalogue-class power contactor with auxiliary feedback. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class Contactor extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.quantity("ratedCurrent", 32, "A"),
    P.quantity("ratedVoltage", 400, "V"),
    P.quantity("coilVoltage", 24, "V"),
    P.count("poles", 3),
    P.length("width", 55),
    P.length("depth", 80),
    P.length("height", 90)
  ];
  public function new(?v:ComponentValues) {
    super("contactor", "power contactor with auxiliary feedback", "device housing", inputs(), v);
    positive(["ratedCurrent", "ratedVoltage", "coilVoltage", "width", "depth", "height"]);
    require(parameterCount("poles") > 0, "contactor needs poles");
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
    addPort({name: "coil", kind: ElectricalPower, role: Consumer, iface: Plug("24V", 2), required: true});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.power.contactor", inputs(), v -> Contactor(v))
      .numbered(v -> 'CONTACTOR-ASSUMED-${Dimension.format(v.number("ratedCurrent"))}A-'
      + '${Dimension.format(v.number("ratedVoltage"))}V-${Dimension.format(v.number("coilVoltage"))}V-'
      + '${v.integer("poles")}P').procured(_ -> Buy(null, null, null)).requiringInputs([
        "ratedVoltage",
        "coilVoltage",
        "poles"
      ], ["ratedCurrent"], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** A housing, not a solid block: mass from the envelope at an assumed effective density. */
  override function effectiveDensity():Null<Float> return materia.machine
    .component.EffectiveDensities.DinRailSwitchgear;

  override public function presentationView():Null<materia.machine.component.ComponentView> return DinRailDevice.view();

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, n("width"), n("depth"),
      n("height")) : materia.machine.control.power.DinRailDevice.record(b, n("width"), n("depth"), n("height"));
  }
  override public function io():MachineIo return {inputs: ["feedback"], outputs: ["coil"], analogOutputs: []};

}
