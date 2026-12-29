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

/** Assumed catalogue-class VFD braking resistor. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class BrakeResistor extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.quantity("resistance", 80, "ohm"),
    P.quantity("continuousPower", 1000, "W"),
    P.quantity("pulseEnergy", 15000, "J"),
    P.length("width", 80),
    P.length("length", 300),
    P.length("height", 60)
  ];
  public function new(?v:ComponentValues) {
    super("brake-resistor", "VFD braking resistor", "aluminium 6061", inputs(), v);
    positive(["resistance", "continuousPower", "pulseEnergy", "width", "length", "height"]);
    addConnector("mount", Mount, F.translation(0, 0, 0));
    addPort({name: "brake", kind: ElectricalPower, role: Consumer, iface: Plug("DC-brake", 2), required: true});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.power.brake-resistor",
      inputs(),
      v -> BrakeResistor(v)).numbered(v -> 'BRK-RESISTOR-ASSUMED-${Dimension.format(v.number("resistance"))}OHM-'
      + '${Dimension.format(v.number("continuousPower"))}W-${Dimension.format(v.number("pulseEnergy"))}J')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["resistance"], [
        "continuousPower",
        "pulseEnergy"
      ], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** A housing, not a solid block: mass from the envelope at an assumed effective density. */
  override function effectiveDensity():Null<Float> return materia.machine.component.EffectiveDensities.BrakeResistor;

  /** A finned aluminium extrusion on slotted mounting tabs (`DeviceHousing.finnedResistor`). */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, n("width"), n("length"),
      n("height"))
      : materia.machine.control.power.DeviceHousing.finnedResistor(b, n("width"), n("length"), n("height"));
  }

}
