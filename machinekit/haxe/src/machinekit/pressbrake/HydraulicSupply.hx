package machinekit.pressbrake;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.fluid.PressureSource;
import materia.assembly.AssemblyFrames;

/** Assumed pressure-regulated hydraulic service, including its tank return.
 * Pressure is gauge Pa. The envelope declares no pump flow or power rating.
 */
class HydraulicSupply extends MachineComponent implements PressureSource {
  public final pressurePa:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public function new(pressurePa:Float) {
    if (!Math.isFinite(pressurePa) || pressurePa < 0) throw "Hydraulic supply pressure must be finite and nonnegative";
    super('HYDRAULIC-SUPPLY-$pressurePa', "Assumed regulated hydraulic service", "steel", true);
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.pressurePa = pressurePa;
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
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    if (detail == Envelope) return machinekit.power.DeviceHousing.envelope(b, 100, 100, 200);
    return b.label(b.unionAll([
      b.label(b.boxBetween(-50, 50, -50, 50, 0, 110), "Tank"),
      b.label(b.cylinderAlong(new cadkit.modeling.Vector(30, 30, 0), cadkit.modeling.Vector.Z(), 12, 109.99, 112),
        "Filler cap"),
      b.label(new cadkit.parametric.recording.Outline(0, 109.99).line(28, 109.99).line(28, 128).line(46, 128).line(46,
        192).line(40, 200)
        .line(0, 200).close().turned(b), "Pump bell and motor")
    ]), "Power pack");
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.pressbrake.hydraulic-supply",
      [new machinekit.component.ComponentParameter("pressurePa", Scalar, Number(0), "Pa", 0)],
      v -> new HydraulicSupply(v.number("pressurePa")))
      .numbered(v -> 'HYD-SUPPLY-ASSUMED-${Dimension.format(v.number("pressurePa"))}PA')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        machinekit.component.Procurement.ProcurementCodec.requirement("pressure", "Pa", v.number("pressurePa")),
        machinekit.component.Procurement.ProcurementCodec.choice("portThread", "G1/2")
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("pressurePa",
    pressurePa).setToken("material",
    materialSpec());
}
