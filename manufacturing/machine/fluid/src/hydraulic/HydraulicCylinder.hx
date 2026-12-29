package materia.machine.fluid.hydraulic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.CylinderControlSpec;
import materia.machine.fluid.CylinderSpec;
import materia.machine.fluid.FluidCylinderRod;
import std.thread.Once;

/** Assumed double-acting hydraulic cylinder body. Its guided ram owns the moving rod.
 * Dimensions are mm; pressure is Pa and force is N. Setup owns the flow phase speeds.
 */
class HydraulicCylinder extends MachineComponent implements CylinderSpec {
  static final recipe = Once<ComponentType>();
  public var bodyLength:Float {
    get return stroke + 2 * capLength;
  }
  public var outerDiameter:Float {
    get return bore + 2 * wall;
  }

  public function new(public final bore:Float,
      public final rod:Float, public final stroke:Float, public final wall:Float = 20,
      public final capLength:Float = 40, public final stemLength:Float = 50) {
    if (!Math.isFinite(bore)
      || !Math.isFinite(rod) || !Math.isFinite(stroke) || !Math.isFinite(wall) || !Math.isFinite(capLength)
      || !Math.isFinite(stemLength) || !(bore > rod && rod > 0 && stroke > 0 && wall > 0 && capLength > 0
      && stemLength > 0)) {
      throw "Hydraulic cylinder needs positive finite dimensions and a rod smaller than its bore";
    }
    super('HYDRAULIC-${Dimension.format(bore)}-${Dimension.format(rod)}x${Dimension.format(stroke)}',
      "Assumed double-acting press-brake cylinder body",
      "steel",
      true);
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    if (!Math.isFinite(bodyLength + outerDiameter + stemLength)) throw "Hydraulic cylinder dimensions overflow";
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("extension", Axis, AssemblyFrames.axial(0, 0, bodyLength + stemLength));
    for (name in ["A", "B"]) {
      addPort({
        name: name,
        kind: Hydraulic,
        role: Consumer,
        iface: Thread("G1/2"),
        required: true
      });
    }
  }

  public function boreMm():Float return bore;
  public function rodMm():Float return rod;
  public function strokeMm():Float return stroke;
  public function controlSpec():CylinderControlSpec return FlowLimited;
  override public function cylinderSpec():Null<CylinderSpec> return this;
  public function pistonArea():Float return Math.PI * bore * bore / 4e6;
  public function annularArea():Float return Math.PI * (bore * bore - rod * rod) / 4e6;
  public function extendForce(pressurePa:Float):Float return checkedPressure(pressurePa) * pistonArea();
  public function retractForce(pressurePa:Float):Float return checkedPressure(pressurePa) * annularArea();
  static function checkedPressure(value:Float):Float {
    if (!Math.isFinite(value) || value < 0) throw "Hydraulic pressure must be finite and nonnegative";
    return value;
  }
  public function movingRod():FluidCylinderRod {
    return FluidCylinderRod(Hydraulic, rod, stroke + capLength + stemLength, bom.partNumber);
  }
  override public function hasGeometry():Bool return true;
  /** The barrel between its two end caps, bored for the piston and the rod bearing. Envelope detail keeps a plain barrel, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final r = outerDiameter / 2;
    final neck = r - wall / 2;
    final cap = capLength;
    final top = bodyLength;
    final barrel:materia.cad.parametric.Feature = detail == Envelope ? b.cylinderZ(r, 0,
      top) : materia.cad.parametric.recording.Outline(0, 0).line(r, 0).line(r, cap)
      .line(neck, cap).line(neck, top - cap).line(r, top - cap).line(r, top).line(0, top).close().turned(b);
    return b.label(b.cutAll(b.label(barrel, "Barrel"),
      [materia.machine.fluid.pneumatic.CylinderBores.record(b, bore, rod, cap, top, 1)]), "Bores");
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pressbrake.hydraulic-cylinder",
      [
        ComponentRecipeSupport.length("bore", 160),
        ComponentRecipeSupport.length("rod", 100),
        ComponentRecipeSupport.length("stroke", 100),
        ComponentRecipeSupport.length("wall", 20),
        ComponentRecipeSupport.length("capLength", 40),
        ComponentRecipeSupport.length("stemLength", 50)
      ],
      v -> HydraulicCylinder(v.number("bore"),
      v.number("rod"),
      v.number("stroke"),
      v.number("wall"),
      v.number("capLength"),
      v.number("stemLength")))
      .numbered(v -> 'HYD-CYL-ASSUMED-${materia.machine.component.Dimension.format(v.number("bore"))}x${materia.machine.component.Dimension.format(v.number("rod"))}x${materia.machine.component.Dimension.format(v.number("stroke"))}')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["bore", "rod", "stroke"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("bore",
    bore).setNumber("rod",
    rod).setNumber("stroke",
    stroke).setNumber("wall",
    wall).setNumber("capLength",
    capLength).setNumber("stemLength",
    stemLength).setToken("material",
    materialSpec());
}
