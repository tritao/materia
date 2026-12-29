package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.PressureSource;
import std.thread.Once;

/** Regulated air service. Pressure is gauge pressure in Pa; the FRL envelope is assumed. */
class AirSupply extends MachineComponent implements PressureSource {
  static final recipe = Once<ComponentType>();
  public function new(public final pressurePa:Float = 600000) {
    if (!(pressurePa > 0) || !Math.isFinite(pressurePa)) throw "Air supply needs finite positive pressure";
    super('AIR-FRL-$pressurePa', "Reference regulated air supply", "aluminium 6061", true);
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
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
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, 60, 40,
      100) : materia.machine.fluid.pneumatic.PneumaticBodies.frl(b, 60, 40, 100);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pneumatic.air-supply",
      [materia.machine.component.ComponentParameter("pressurePa", Scalar, Number(600000), "Pa", 0)],
      v -> AirSupply(v.number("pressurePa")))
      .numbered(v -> 'AIR-FRL-ASSUMED-${Dimension.format(v.number("pressurePa"))}PA')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("pressure", "Pa", v.number("pressurePa")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null, 6)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("pressurePa",
    pressurePa).setToken("material",
    materialSpec());
}
