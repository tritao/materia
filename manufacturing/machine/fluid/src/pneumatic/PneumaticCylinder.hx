package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.CylinderSpec;
import materia.machine.fluid.FluidCylinderRod;
import std.thread.Once;

/** Double-acting cylinder body. Lengths are mm, pressure is Pa and forces are N.
 * Catalogue bore/rod pairs are reference sizes; envelopes and flow-limited speeds are assumed.
 * The rod belongs to the guided moving member, so the cylinder adds no second mechanical joint.
 */
class PneumaticCylinder extends MachineComponent implements CylinderSpec {
  public final rod:Float;
  /** Assumed compression of the internal end cushion under pressure, in mm. */
  public final endStopCompliance:Float = 2.0;
  public final capLength:Float;
  public final bodyLength:Float;
  public final bodyWidth:Float;
  public final stemLength:Float;
  static final recipe = Once<ComponentType>();

  public function new(public final family:String, public final bore:Float, public final stroke:Float,
      public final ratedSpeed:Float) {
    final bores = if (family == "ISO6432") [8,
      10, 12, 16, 20, 25] else if (family == "ISO15552") [
        32,
        40,
        50,
        63,
        80,
        100,
        125
      ] else null;
    final rods = family == "ISO6432" ? [4, 4, 6, 6, 8, 10] : [12, 16, 20, 20, 25, 25, 32];
    if (bores == null) throw 'Unknown cylinder family "$family"';
    var index = -1;
    for (i in 0...bores.length) {
      if (bores[i] == bore) index = i;
    }
    if (index < 0 || !(stroke > 0) || !(ratedSpeed > 0)
      || !Math.isFinite(stroke + ratedSpeed)) {
      throw "Cylinder needs a catalogue bore, finite positive stroke and speed";
    }
    super('$family-${bore}x$stroke', "Reference double-acting pneumatic cylinder", "aluminium 6061", true);
    this.rod = rods[index];
    capLength = Math.max(8, bore * 0.25);
    bodyLength = stroke + 2 * capLength;
    bodyWidth = bore + 12;
    stemLength = rod * 1.5;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("extension", Axis, AssemblyFrames.axial(0, 0, bodyLength + stemLength));
    addConnector("portA", Face, AssemblyFrames.alongY(bodyWidth / 2, 0, capLength, 1, 0, 0));
    addConnector("portB",
      Face,
      AssemblyFrames.alongY(bodyWidth / 2, 0, bodyLength - capLength, 1, 0, 0));
    addPort({name: "A", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true, connector: "portA"});
    addPort({name: "B", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true, connector: "portB"});
  }

  public function pistonArea():Float return Math.PI * bore * bore / 4e6;
  public function annularArea():Float return Math.PI * (bore * bore - rod * rod) / 4e6;
  public function extendForce(pressurePa:Float):Float return checkedPressure(pressurePa) * pistonArea();
  public function retractForce(pressurePa:Float):Float return checkedPressure(pressurePa) * annularArea();
  public function boreMm():Float return bore;
  public function rodMm():Float return rod;
  public function strokeMm():Float return stroke;
  public function controlSpec():materia.machine.fluid.CylinderControlSpec return PressureEffort(ratedSpeed);
  override public function cylinderSpec():Null<CylinderSpec> return this;
  static function checkedPressure(value:Float):Float {
    if (!(value >= 0) || !Math.isFinite(value)) throw "Cylinder pressure must be finite and nonnegative";
    return value;
  }
  public function movingRod():FluidCylinderRod {
    return FluidCylinderRod(Pneumatic, rod, stroke + stemLength, bom.partNumber);
  }
  override public function hasGeometry():Bool return true;
  /** The barrel, square for ISO 15552 and round for ISO 6432, bored for the piston between its caps and for the rod bearing. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final barrel:materia.cad.parametric.Feature = family == "ISO15552" ? b.boxBetween(-bodyWidth / 2, bodyWidth / 2,
      -bodyWidth / 2, bodyWidth / 2, 0, bodyLength)
      : b.cylinderZ(bodyWidth / 2, 0, bodyLength);
    return b.label(b.cutAll(b.label(barrel, "Barrel"),
      [CylinderBores.record(b, bore, rod + 0.2, capLength, bodyLength, 0.1)]), "Bores");
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pneumatic.cylinder",
      [
        ComponentRecipeSupport.choice("family", ["ISO6432", "ISO15552"], "ISO6432"),
        ComponentRecipeSupport.length("bore", 25),
        ComponentRecipeSupport.length("stroke", 100),
        materia.machine.component.ComponentParameter("ratedSpeed", Scalar, Number(300), "mm/s", 0)
      ],
      v -> PneumaticCylinder(v.token("family"), v.number("bore"), v.number("stroke"), v.number("ratedSpeed")))
      .numbered(v -> '${v.token("family")}-${Dimension.format(v.number("bore"))}x${Dimension.format(v.number("stroke"))}-ASSUMED-${Dimension.format(v.number("ratedSpeed"))}MMS')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["family", "bore", "stroke"], ["ratedSpeed"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("family",
    family).setNumber("bore",
    bore).setNumber("stroke",
    stroke).setNumber("ratedSpeed",
    ratedSpeed).setToken("material",
    materialSpec());
}
