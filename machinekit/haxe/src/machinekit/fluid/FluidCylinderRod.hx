package machinekit.fluid;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.MachineComponent;
import machinekit.component.PortKind;
import machinekit.component.Solids;

/** Cylinder rod mounted at its tip, extending along local -Z. */
class FluidCylinderRod extends MachineComponent {
	public final kind:PortKind;
	public final diameter:Float;
	public final length:Float;
	static var recipe:Null<ComponentType>;
	public function new(kind:PortKind, diameter:Float, length:Float) {
		FluidManifold.requireKind(kind);
		if (!(diameter > 0 && length > 0) || !Math.isFinite(diameter + length))
			throw "Cylinder rod needs positive finite dimensions";
		super('CYLINDER-ROD-$kind-${diameter}x$length', 'Reference $kind cylinder rod', "steel", true);
		this.kind = kind; this.diameter = diameter; this.length = length;
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.named(Part.cylinderSpan(diameter / 2, -length, 0), "rod");
	public static function recipeType():ComponentType {
		if (recipe == null) recipe = new ComponentType("machinekit.fluid.cylinder-rod", [
			ComponentRecipeSupport.choice("kind", ["Pneumatic", "Hydraulic"], "Pneumatic"),
			ComponentRecipeSupport.length("diameter", 10), ComponentRecipeSupport.length("length", 115)
		], v -> new FluidCylinderRod(FluidManifold.parseKind(v.token("kind")), v.number("diameter"), v.number("length")));
		return recipe;
	}
	override public function componentType():Null<ComponentType> return recipeType();
	override public function values():ComponentValues return new ComponentValues().setToken("kind", Std.string(kind))
		.setNumber("diameter", diameter).setNumber("length", length).setToken("material", materialSpec());
}
