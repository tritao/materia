package machinekit.pneumatic;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.component.Procurement.ProcurementCodec;
import machinekit.fluid.PressureSource;

/**
 * A precision relieving air regulator: it holds its outlet at `pressurePa` gauge from a higher supply at its inlet and
 * vents what flows back, so a counterbalance's cylinders keep one pressure as the head moves. Body envelope assumed.
 */
class PressureRegulator extends MachineComponent implements PressureSource {
  public final pressurePa:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(pressurePa:Float) {
    if (!(pressurePa > 0) || !Math.isFinite(pressurePa)) throw "Air regulator needs a finite positive setting";
    super('AIR-REGULATOR-$pressurePa', "Reference precision relieving air regulator", "aluminium 6061", true);
    this.pressurePa = pressurePa;
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0));
    addPort({name: "in", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
    addPort({name: "out", kind: Pneumatic, role: Supply, iface: PushIn(6), required: false});
  }

  public function outputPressure(port:String):Float {
    if (port != "out") throw 'Unknown regulator outlet "$port"';
    return pressurePa;
  }

  public function regulatedFrom(port:String):Null<String> {
    if (port != "out") throw 'Unknown regulator outlet "$port"';
    return "in";
  }

  override public function pressureSource():Null<PressureSource> return this;
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder,
      detail:ComponentDetail):Null<Feature> return b.label(b.boxBetween(-25, 25,
    -25, 25, 0, 90), "Body");

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.pneumatic.pressure-regulator", [
      new machinekit.component.ComponentParameter("pressurePa", Scalar, Number(300000), "Pa", 0)
    ], v -> new PressureRegulator(v.number("pressurePa")))
      .numbered(v -> 'AIR-REGULATOR-ASSUMED-${Dimension.format(v.number("pressurePa"))}PA')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        ProcurementCodec.requirement("pressure", "Pa", v.number("pressurePa")),
        ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null, 6)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("pressurePa", pressurePa)
    .setToken("material", materialSpec());
}
