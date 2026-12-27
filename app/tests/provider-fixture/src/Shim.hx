package supplier;

import cadkit.modeling.Part;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** An external family compiled without the editor or its authoring adapter. */
class Shim extends MachineComponent {
  public static inline final ID = "test.provider-isolation";
  final bound:ComponentType;
  final size:Float;
  final thickness:Float;
  final recorded:Bool;

  public static function recipe(thickness:Float, connector:String, recorded:Bool):ComponentType {
    var type:Null<ComponentType> = null;
    final made = new ComponentType(ID, [ComponentRecipeSupport.length("size", 10)],
      v -> new Shim(type ?? throw new Exception("Missing type"), v.number("size"), thickness, connector, recorded))
      .numbered(v -> 'PROVIDER-$connector-${Dimension.format(v.number("size"))}');
    type = made;
    return made;
  }

  function new(type:ComponentType, size:Float, thickness:Float, connectorName:String, recorded:Bool) {
    super("TEST-UNUSED", "Provider part", "steel");
    bound = type;
    this.size = size;
    this.thickness = thickness;
    this.recorded = recorded;
    addConnector(connectorName, Face, AssemblyFrames.axial(0, 0, thickness));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (!recorded) return null;
    final side = b.parameter("size");
    final stock = b.length("thickness", thickness).fixedBy("Supplier stock");
    return b.label(b.box(side, side, stock), "Shim");
  }

  override public function geometry(detail:ComponentDetail = Preview):Part
    return recorded ? super.geometry(detail) : Part.box(size, size, thickness);

  override public function componentType():Null<ComponentType> return bound;
  override public function values():ComponentValues return new ComponentValues().setNumber("size", size)
    .setToken("material", materialSpec());
}
