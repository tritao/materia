package materia.machine.fluid;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import std.thread.Once;

/** One required inlet and N bridged outlets of the same fluid service. */
class FluidManifold extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public function new(public final kind:PortKind, public final outlets:Int) {
    requireKind(kind);
    if (outlets < 1 || outlets > 64) throw "Fluid manifold needs 1 to 64 outlets";
    super('MANIFOLD-$kind-$outlets',
      'Reference $outlets-outlet $kind manifold',
      kind == Hydraulic ? "steel" : "aluminium 6061",
      true);
    if (isExactly(FluidManifold))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    final iface:PortInterface = kind == Hydraulic ? Thread("G1/2") : PushIn(6);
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
    return recipe.get(() -> ComponentType("machinekit.fluid.manifold", [
      ComponentRecipeSupport.choice("kind", ["Pneumatic", "Hydraulic"], "Pneumatic"),
      materia.machine.component.ComponentParameter("outlets", Count, Integer(2), null, 1, 64)
    ], v -> FluidManifold(parseKind(v.token("kind")), v.integer("outlets")), true)
      .numbered(v -> v.token("kind") == "Hydraulic"
      ? 'HYD-MANIFOLD-ASSUMED-${v.integer("outlets")}OUT' : 'MANIFOLD-${v.integer("outlets")}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> v.token("kind") == "Hydraulic" ? [
        materia.machine.component.Procurement.ProcurementCodec.requirement("outlets", "1", v.integer("outlets")),
        materia.machine.component.Procurement.ProcurementCodec.choice("portThread", "G1/2")
      ] : [
        materia.machine.component.Procurement.ProcurementCodec.requirement("outlets", "1", v.integer("outlets")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null, 6)
      ]));
  }

  override public function componentType():Null<ComponentType> return isExactly(FluidManifold) ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues().setToken("kind",
    '$kind').setInteger("outlets",
    outlets).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /** The distribution bar with its outlets drilled. Envelope detail is the bar, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final width = kind == Hydraulic ? 24 : 20;
    final depth = kind == Hydraulic ? 24 : 10;
    final length = kind == Hydraulic ? 16 + 12 * outlets : 12 + 8 * outlets;
    return detail == Envelope ? materia.machine.contracts.DeviceHousing.envelope(b, width, depth,
      length) : FluidBodies.manifold(b, width, depth, length, outlets);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
