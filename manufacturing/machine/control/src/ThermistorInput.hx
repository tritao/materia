package materia.machine.control;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.control.power.DcVoltage;
import std.thread.Once;

/** Controller ADC front end: NTC to ground, pull-up to an assumed ideal reference.
 * The envelope is authored, not a verified board layout; ADC quantization and pin
 * assignments belong to a concrete controller. All electrical values are explicit.
 */
class ThermistorInput extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public function new(public final pullupOhm:Float, public final reference:DcVoltage, public final channels:Int,
      public final width:Float, public final depth:Float, public final height:Float) {
    for (value in [pullupOhm, width, depth, height]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Thermistor front-end resistance and dimensions must be finite and positive";
      }
    }
    if (channels < 1 || channels > 64) throw "Thermistor front end needs 1 to 64 channels";
    super('THERMISTOR-INPUT-$channels',
      "Controller thermistor ADC front end (assumed ideal reference and envelope)",
      "plastic");
    if (isExactly(ThermistorInput))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    for (slot in 0...channels) {
      addPort({
        name: inputName(slot),
        kind: Signal,
        role: Consumer,
        iface: Unspecified,
        required: true
      });
    }
  }

  public function inputName(slot:Int):String {
    if (slot < 0 || slot >= channels) throw "Thermistor channel is outside the controller front end";
    return 'ntc$slot';
  }
  /** Divider voltage, including a short (zero ohms) and open circuit (positive infinity). */
  public function voltage(ohms:Float):Float {
    if (Math.isNaN(ohms) || ohms < 0) throw "NTC resistance must be nonnegative";
    return ohms == 0 ? 0 : reference.volts() / (1 + pullupOhm / ohms);
  }
  public function resistance(volts:Float):Float {
    if (!Math.isFinite(volts)
      || volts <= 0 || volts >= reference.volts()) {
      throw "NTC voltage must lie strictly between the reference rails";
    }
    return pullupOhm * volts / (reference.volts() - volts);
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.control.thermistor-input",
      [
        ComponentParameter("pullupOhm", Scalar, Number(4700), "ohm", 0),
        ComponentParameter("referenceVolts", Scalar, Number(3.3), "V", 0),
        ComponentRecipeSupport.count("channels", 2),
        ComponentRecipeSupport.length("width", 30),
        ComponentRecipeSupport.length("depth", 20),
        ComponentRecipeSupport.length("height", 4)
      ],
      v -> ThermistorInput(v.number("pullupOhm"),
      DcVoltage(v.number("referenceVolts")),
      v.integer("channels"),
      v.number("width"),
      v.number("depth"),
      v.number("height")))
      .numbered(v -> 'NTC-ADC-ASSUMED-${v.integer("channels")}CH-${Dimension.format(v.number("pullupOhm"))}R-${Dimension.format(v.number("referenceVolts"))}V')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["pullupOhm", "referenceVolts"], ["channels"]));
  }
  override public function componentType():Null<ComponentType> return isExactly(ThermistorInput) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setNumber("pullupOhm",
    pullupOhm).setNumber("referenceVolts",
    reference.volts()).setInteger("channels",
    channels).setNumber("width",
    width).setNumber("depth",
    depth).setNumber("height",
    height).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /** A module with two screw terminals per channel along one end (`DeviceHousing.panelModule`). */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, width, depth,
      height) : materia.machine.control.power.DeviceHousing.panelModule(b, width, depth, height, {
        vents: true,
        terminals: Math.min(16, 2 * channels).toInt()
      });
  }
  override public function massGeometry():Null<Part> return geometry(Envelope);
}
