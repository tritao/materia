package machinekit.pressbrake;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.project.SceneContactSurface;
import materia.project.SceneContactFilter;

/**
 * Assumed gravity-return contact finger. Its stock datum is z=0, its hinge is
 * 50 mm behind the front face and 20 mm below the datum. The top projects 1 mm
 * above the datum so thin stock can engage it after the finger drops.
 * Contact compliance is an explicit simulation assumption, not a material rating.
 */
class GaugeFinger extends MachineComponent {
	static var recipe:Null<ComponentType>;
	public static inline final WIDTH_MM = 20.0;
	public static inline final DEPTH_MM = 60.0;
	public static inline final HEIGHT_MM = 21.0;
	public static inline final DATUM_HEIGHT_MM = 20.0;
	public static inline final PIVOT_DEPTH_MM = 50.0;
	/** Assumed nominal hinge travel and observed-position fault margin, radians. */
	public static final DROP_ANGLE = Math.PI / 360;
	public static inline final OVERTRAVEL = 0.001;
	public static inline final SWITCH_WINDOW = 0.001;
	public static inline final SWITCH_HYSTERESIS = 0.0001;

	/** A pressed finger stays registered through its existing elastic upper-stop compression. */
	public static function contactWindow():materia.assembly.AssemblyDefinition.AssemblyJointLimits
		return {lower: -SWITCH_WINDOW, upper: OVERTRAVEL, velocity: null, effort: null};

	public function new() {
		super("PRESS-GAUGE-FINGER", "Assumed gravity-return backgauge contact finger", "steel", true);
		// Keep the raised nose as a separate convex envelope; the hinge bore belongs to the parent joint interface.
		addFacet(machinekit.component.CollisionHullFacet.fromBoxes([
			[-WIDTH_MM / 2, 31, -DATUM_HEIGHT_MM, WIDTH_MM / 2, DEPTH_MM, 1],
			[-WIDTH_MM / 2, 0, 0.6, WIDTH_MM / 2, 31, 1]
		]));
		addConnector("mount", Mount, Solids.axial(0, PIVOT_DEPTH_MM, -DATUM_HEIGHT_MM));
		addConnector("contact", Face, Solids.axial(0, 0, 0));
		addPort({name: "contact", kind: Signal, role: Supply, iface: Plug("generic", 3), required: false});
	}

	override public function hasGeometry():Bool return true;
	/** Raised nose clears the die shoulder at X=0, including the gravity-drop angle. */
	override public function geometry(detail:ComponentDetail = Preview):Part {
		var body = Solids.union([
			Solids.named(Part.box(WIDTH_MM, 29, HEIGHT_MM).translated(new Vector(0, 45.5, -DATUM_HEIGHT_MM)), "rear-body"),
			Solids.named(Part.box(WIDTH_MM, 31, 0.4).translated(new Vector(0, 15.5, 0.6)), "contact-nose")]);
		// Put the cylinder's angular seam below the body, so the open bore has one strongly named side face.
		var drill = Part.cylinderSpan(3, -WIDTH_MM / 2 - 1, WIDTH_MM / 2 + 1);
		var tool = drill.placed(new cadkit.modeling.Location(new cadkit.modeling.Plane(
			new Vector(0, PIVOT_DEPTH_MM, -DATUM_HEIGHT_MM), new Vector(0, 0, -1), new Vector(1, 0, 0))));
		drill.close();
		return Solids.cut(body, [Solids.named(tool, "hinge-bore")]);
	}

	override public function simulationContact():Null<SceneContactSurface>
		return {friction: [0, 0, 0], frictionDimensions: 0, contactTimeConstant: stopResponse().timeConstantSec,
			contactDampingRatio: 1, filter: SceneContactFilter.PairsAndEnvironment};

	/** Assumed elastic contact absorbs the complete gravity-drop energy within the declared compression. */
	public static function stopResponse():materia.assembly.AssemblyJointStop {
		var properties = new GaugeFinger().massProperties(), inertia = properties.inertia;
		if (inertia == null || properties.mass <= 0) throw "Gauge finger needs geometric mass and inertia";
		var y = (properties.centreOfMass.y - PIVOT_DEPTH_MM) * 0.001;
		var z = (properties.centreOfMass.z + DATUM_HEIGHT_MM) * 0.001;
		var inertiaPerMass = inertia.xx * 1e-6 / properties.mass + y * y + z * z;
		var energyPerMass = 9.80665 * (z - (y * Math.sin(DROP_ANGLE) + z * Math.cos(DROP_ANGLE)));
		var stiffnessPerMass = 2 * energyPerMass / (OVERTRAVEL * OVERTRAVEL);
		return {timeConstantSec: Math.sqrt(inertiaPerMass / stiffnessPerMass), dampingRatio: 1};
	}

	public static function recipeType():ComponentType {
		if (recipe == null) recipe = new ComponentType("machinekit.pressbrake.gauge-finger", [], _ -> new GaugeFinger());
		return recipe;
	}
	override public function componentType():Null<ComponentType> return recipeType();
	override public function values():ComponentValues return new ComponentValues().setToken("material", materialSpec());
}
