package supplier;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** An external family compiled without the editor or its authoring adapter. */
class Shim extends MachineComponent {
  public static inline final ID = "test.provider-isolation";
  final bound:ComponentType;

  public static function recipe(thickness:Float, connector:String, recorded:Bool):ComponentType {
    var type:Null<ComponentType> = null;
    final made = ComponentType(ID, [ComponentRecipeSupport.length("size", 10)],
      v -> Shim(type ?? throw Exception("Missing type"), v.number("size"), thickness, connector, recorded))
      .numbered(v -> 'PROVIDER-$connector-${Dimension.format(v.number("size"))}');
    type = made;
    return made;
  }

  function new(type:ComponentType, final size:Float, final thickness:Float, connectorName:String, final recorded:Bool) {
    super("TEST-UNUSED", "Provider part", "steel");
    bound = type;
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
  override public function values():ComponentValues return ComponentValues().setNumber("size", size)
    .setToken("material", materialSpec());
}
