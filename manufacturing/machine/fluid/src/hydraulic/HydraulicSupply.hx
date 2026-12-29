package materia.machine.fluid.hydraulic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.PressureSource;
import std.thread.Once;

/** Assumed pressure-regulated hydraulic service, including its tank return.
 * Pressure is gauge Pa. The envelope declares no pump flow or power rating.
 */
class HydraulicSupply extends MachineComponent implements PressureSource {
  static final recipe = Once<ComponentType>();
  public function new(public final pressurePa:Float) {
    if (!Math.isFinite(pressurePa) || pressurePa < 0) throw "Hydraulic supply pressure must be finite and nonnegative";
    super('HYDRAULIC-SUPPLY-$pressurePa', "Assumed regulated hydraulic service", "steel", true);
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "P", kind: Hydraulic, role: Supply, iface: Thread("G1/2"), required: false});
    addPort({name: "T", kind: Hydraulic, role: Consumer, iface: Thread("G1/2"), required: false});
  }
  public function outputPressure(port:String):Float {
    if (port != "P") throw 'Unknown hydraulic pressure outlet "$port"';
    return pressurePa;
  }
  public function regulatedFrom(port:String):Null<String> return null;
  override public function pressureSource():Null<PressureSource> return this;
  override public function hasGeometry():Bool return true;
  /** A power pack: the oil tank, the pump bell on it and the motor above. Envelope detail is the box, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (detail == Envelope) return materia.machine.control.power.DeviceHousing.envelope(b, 100, 100, 200);
    return b.label(b.unionAll([
      b.label(b.boxBetween(-50, 50, -50, 50, 0, 110), "Tank"),
      b.label(b.cylinderAlong(materia.cad.modeling.Vector(30, 30, 0), materia.cad.modeling.Vector.Z(), 12, 109.99, 112),
        "Filler cap"),
      b.label(materia.cad.parametric.recording.Outline(0, 109.99).line(28, 109.99).line(28, 128).line(46, 128).line(46,
        192).line(40, 200)
        .line(0, 200).close().turned(b), "Pump bell and motor")
    ]), "Power pack");
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pressbrake.hydraulic-supply",
      [materia.machine.component.ComponentParameter("pressurePa", Scalar, Number(0), "Pa", 0)],
      v -> HydraulicSupply(v.number("pressurePa")))
      .numbered(v -> 'HYD-SUPPLY-ASSUMED-${Dimension.format(v.number("pressurePa"))}PA')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("pressure", "Pa", v.number("pressurePa")),
        materia.machine.component.Procurement.ProcurementCodec.choice("portThread", "G1/2")
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("pressurePa",
    pressurePa).setToken("material",
    materialSpec());
}
