package machinekit.pneumatic;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.fluid.PressureSource;
import materia.assembly.AssemblyFrames;

/** Regulated air service. Pressure is gauge pressure in Pa; the FRL envelope is assumed. */
class AirSupply extends MachineComponent implements PressureSource {
  public final pressurePa:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public function new(pressurePa:Float = 600000) {
    if (!(pressurePa > 0) || !Math.isFinite(pressurePa)) throw "Air supply needs finite positive pressure";
    super('AIR-FRL-$pressurePa', "Reference regulated air supply", "aluminium 6061", true);
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.pressurePa = pressurePa;
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "air", kind: Pneumatic, role: Supply, iface: PushIn(6), required: false});
  }
  public function outputPressure(port:String):Float {
    if (port != "air") throw 'Unknown regulated-air outlet "$port"';
    return pressurePa;
  }
  public function regulatedFrom(port:String):Null<String> return null;
  override public function pressureSource():Null<PressureSource> return this;
  override public function hasGeometry():Bool return true;
  /** Head with its gauge, filter bowl and drain (`PneumaticBodies.frl`). The envelope box is also the mass model. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, 60, 40,
      100) : machinekit.pneumatic.PneumaticBodies.frl(b, 60, 40, 100);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.pneumatic.air-supply",
      [new machinekit.component.ComponentParameter("pressurePa", Scalar, Number(600000), "Pa", 0)],
      v -> new AirSupply(v.number("pressurePa")))
      .numbered(v -> 'AIR-FRL-ASSUMED-${Dimension.format(v.number("pressurePa"))}PA')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        machinekit.component.Procurement.ProcurementCodec.requirement("pressure", "Pa", v.number("pressurePa")),
        machinekit.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null, 6)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("pressurePa",
    pressurePa).setToken("material",
    materialSpec());
}
