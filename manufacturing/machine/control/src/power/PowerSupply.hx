package materia.machine.control.power;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.contracts.ElectricalRatings.ElectricalSource;
import materia.machine.contracts.ElectricalRatings.ElectricalSupplyRating;
import std.thread.Once;

/** A DC supply with stated output ratings and an assumed rectangular envelope.
 * Current is a DC output rating shared by all outlets. A regenerative rating
 * represents an integrated shunt and braking resistor, with an assumed envelope.
 */
class PowerSupply extends MachineComponent implements ElectricalSource {
  static final recipe = Once<ComponentType>();

  public function new(public final voltage:DcVoltage,
      public final current:DcCurrent,
      public final outlets:Int = 1,
      public final width:Float = 120,
      public final height:Float = 60,
      public final depth:Float = 30,
      public final regenerativePower:Float = 0) {
    if (outlets < 1 || outlets > 64) throw "A power supply needs from 1 to 64 output ports";
    for (value in [voltage.volts(), current.amps(), width, height, depth]) {
      if (!(value > 0)
        || !Math.isFinite(value)) {
        throw "A power supply needs finite positive ratings and dimensions";
      }
    }
    if (!(regenerativePower >= 0)
      || !Math.isFinite(regenerativePower)) {
      throw "Regenerative capacity must be finite and nonnegative";
    }
    super(numberFor(voltage.volts(), current.amps(), width, height, depth, outlets, regenerativePower),
      'DC supply, ${Dimension.format(voltage.volts())} V, ${Dimension.format(current.amps())} A',
      "aluminium 6061");
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    for (index in 1...outlets + 1) {
      addPort({
        name: 'power$index',
        kind: ElectricalPower,
        role: Supply,
        iface: Unspecified,
        required: false
      });
    }
  }

  override public function electricalSource():Null<ElectricalSource> return this;

  public function outputRating(name:String):ElectricalSupplyRating {
    port(name);
    return {voltage: voltage, current: current, regenerativePower: regenerativePower};
  }

  static function numberFor(voltage:Float, current:Float, width:Float, height:Float, depth:Float,
      outlets:Int, regenerativePower:Float):String {
    final readable = 'PSU-ASSUMED-${Dimension.format(voltage)}V${Dimension.format(current)}A-'
      + '${Dimension.format(width)}x${Dimension.format(height)}x${Dimension.format(depth)}-'
      + '${outlets}O-${Dimension.format(regenerativePower)}';
    if (readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH) return readable;
    final key = [for (value in [voltage, current, width, height, depth, outlets, regenerativePower])
      materia.machine.component.ComponentNumberKey.encode(value)].join("|");
    return materia.machine.component.PartNumbers.geometry("PSU", "ASSUMED", key);
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.power-supply",
      [
        ComponentParameter("voltage", ComponentParameterType.Scalar, ComponentValue.Number(24), "V", 0.001),
        ComponentParameter("current", ComponentParameterType.Scalar, ComponentValue.Number(10), "A DC", 0.001),
        ComponentRecipeSupport.count("outlets", 1),
        ComponentRecipeSupport.length("width", 120),
        ComponentRecipeSupport.length("height", 60),
        ComponentRecipeSupport.length("depth", 30),
        ComponentRecipeSupport.scalar("regenerativePower", 0, 0)
      ],
      v -> PowerSupply(DcVoltage(v.number("voltage")),
      DcCurrent(v.number("current")),
      v.integer("outlets"),
      v.number("width"),
      v.number("height"),
      v.number("depth"),
      v.number("regenerativePower"))).numbered(v -> numberFor(v.number("voltage"), v.number("current"),
      v.number("width"),
      v.number("height"), v.number("depth"), v.integer("outlets"), v.number("regenerativePower")))
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        final req = materia.machine.component.Procurement.ProcurementCodec.requirement;
        return [
          req("voltage", "V", null, null, v.number("voltage")),
          req("current", "A", v.number("current")),
          req("outlets", "count", v.integer("outlets")),
          req("regenerativePower", "W", v.number("regenerativePower"))
        ];
      }));
  }

  override public function componentType():Null<ComponentType> return isExactly(PowerSupply) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setNumber("voltage",
    voltage.volts()).setNumber("current",
    current.amps()).setInteger("outlets",
    outlets).setNumber("width",
    width).setNumber("height",
    height).setNumber("depth",
    depth).setNumber("regenerativePower",
    regenerativePower).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override function effectiveDensity():Null<Float> return materia.machine.component.EffectiveDensities.PowerSupply;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.contracts.DeviceHousing.envelope(b, width, height,
      depth) : materia.machine.contracts.DeviceHousing.panelModule(b, width, height, depth, {
        vents: true,
        terminals: Math.min(12, 3 + 2 * outlets).toInt()
      });
  }

  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .contracts.DeviceHousing
    .panelView();
}
