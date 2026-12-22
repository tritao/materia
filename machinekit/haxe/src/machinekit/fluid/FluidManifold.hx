package machinekit.fluid;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.component.PortInterface;
import machinekit.component.PortKind;
import materia.assembly.AssemblyFrames;

/** One required inlet and N bridged outlets of the same fluid service. */
class FluidManifold extends MachineComponent {
  public final kind:PortKind;
  public final outlets:Int;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(kind:PortKind, outlets:Int) {
    requireKind(kind);
    if (outlets < 1 || outlets > 64) throw "Fluid manifold needs 1 to 64 outlets";
    super('MANIFOLD-$kind-$outlets',
      'Reference $outlets-outlet $kind manifold',
      kind == Hydraulic ? "steel" : "aluminium 6061",
      true);
    this.kind = kind;
    this.outlets = outlets;
    if ((cast FluidManifold:Class<FluidManifold>).isExactInstance(this))
      addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    var iface:PortInterface = kind == Hydraulic ? Thread("G1/2") : PushIn(6);
    addPort({name: "input", kind: kind, role: Consumer, iface: iface, required: true});
    for (i in 1...outlets + 1) {
      addPort({name: 'out$i', kind: kind, role: Supply, iface: iface, required: false});
      addBridge("input", 'out$i');
    }
  }

  public static function requireKind(kind:PortKind):Void switch kind {
    case Pneumatic, Hydraulic:
    default:
      throw "Cylinder components require Pneumatic or Hydraulic ports";
  }

  public static function parseKind(value:String):PortKind return switch value {
    case "Pneumatic":
      Pneumatic;
    case "Hydraulic":
      Hydraulic;
    default:
      throw 'Unknown fluid kind "$value"';
  };

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.fluid.manifold", [
      ComponentRecipeSupport.choice("kind", ["Pneumatic", "Hydraulic"], "Pneumatic"),
      new machinekit.component.ComponentParameter("outlets", Count, Integer(2), null, 1, 64)
    ], v -> new FluidManifold(parseKind(v.token("kind")), v.integer("outlets")), true)
      .numbered(v -> v.token("kind") == "Hydraulic"
      ? 'HYD-MANIFOLD-ASSUMED-${v.integer("outlets")}OUT' : 'MANIFOLD-${v.integer("outlets")}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> v.token("kind") == "Hydraulic" ? [
        machinekit.component.Procurement.ProcurementCodec.requirement("outlets", "1", v.integer("outlets")),
        machinekit.component.Procurement.ProcurementCodec.choice("portThread", "G1/2")
      ] : [
        machinekit.component.Procurement.ProcurementCodec.requirement("outlets", "1", v.integer("outlets")),
        machinekit.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null, 6)
      ]));
  }

  override public function componentType():Null<ComponentType> return (cast FluidManifold:Class<FluidManifold>)
    .isExactInstance(this) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues().setToken("kind",
    '$kind').setInteger("outlets",
    outlets).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /** The distribution bar with its outlets drilled. Envelope detail is the bar, which also sets the mass. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var width = kind == Hydraulic ? 24 : 20, depth = kind == Hydraulic ? 24 : 10;
    var length = kind == Hydraulic ? 16 + 12 * outlets : 12 + 8 * outlets;
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, width, depth,
      length) : machinekit.pneumatic.PneumaticBodies.manifold(b, width, depth, length, outlets);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
