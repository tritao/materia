package machinekit.fluid;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.MachineComponent;
import machinekit.component.PortKind;
import machinekit.component.PortInterface;
import machinekit.component.Solids;

/** One required inlet and N bridged outlets of the same fluid service. */
class FluidManifold extends MachineComponent {
	public final kind:PortKind;
	public final outlets:Int;
	static var recipe:Null<ComponentType>;
	public function new(kind:PortKind, outlets:Int) {
		requireKind(kind);
		if (outlets < 1 || outlets > 64) throw "Fluid manifold needs 1 to 64 outlets";
		super('MANIFOLD-$kind-$outlets', 'Reference $outlets-outlet $kind manifold', kind == Hydraulic ? "steel" : "aluminium 6061", true);
		this.kind = kind; this.outlets = outlets;
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
		var iface:PortInterface = kind == Hydraulic ? Thread("G1/2") : PushIn(6);
		addPort({name: "input", kind: kind, role: Consumer, iface: iface, required: true});
		for (i in 1...outlets + 1) {
			addPort({name: 'out$i', kind: kind, role: Supply, iface: iface, required: false});
			addBridge("input", 'out$i');
		}
	}
	public static function requireKind(kind:PortKind):Void switch kind {
		case Pneumatic, Hydraulic:
		default: throw "Cylinder components require Pneumatic or Hydraulic ports";
	}
	public static function parseKind(value:String):PortKind return switch value {
		case "Pneumatic": Pneumatic;
		case "Hydraulic": Hydraulic;
		default: throw 'Unknown fluid kind "$value"';
	};
	public static function recipeType():ComponentType {
		if (recipe == null) recipe = new ComponentType("machinekit.fluid.manifold", [
			ComponentRecipeSupport.choice("kind", ["Pneumatic", "Hydraulic"], "Pneumatic"),
			new machinekit.component.ComponentParameter("outlets", Count, Integer(2), null, 1, 64)
		], v -> new FluidManifold(parseKind(v.token("kind")), v.integer("outlets")));
		return recipe;
	}
	override public function componentType():Null<ComponentType> return recipeType();
	override public function values():ComponentValues return new ComponentValues().setToken("kind", Std.string(kind))
		.setInteger("outlets", outlets).setToken("material", materialSpec());
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return kind == Hydraulic ? Solids.named(Part.box(24, 24, 16 + 12 * outlets), "hydraulic-manifold")
			: Part.box(20, 10, 12 + 8 * outlets);
}
