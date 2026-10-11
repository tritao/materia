import machinekit.assembly.MachineAssembly;
import machinekit.component.Solids;
import machinekit.pneumatic.SuctionCup;
import machinekit.pneumatic.VacuumGenerator;
import machinekit.robotics.ArmTool;
import machinekit.robotics.EndEffector;
import machinekit.robotics.EndEffectorPlate;
import machinekit.robotics.RobotFlange;
import PressBrake.PressBlock;

/** One inlet and four separately connected vacuum outlets, all on the same physical gallery. */
class BendingVacuumManifold extends machinekit.component.MachineComponent {
	public function new() {
		super("BENDING-VACUUM-MANIFOLD-4", "Assumed four-cup vacuum distributor", "aluminium 6061", true);
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
		addPort({name: "input", kind: Vacuum, role: Consumer, iface: PushIn(6), required: true});
		for (index in 1...5) {
			var port = "out" + index;
			addPort({name: port, kind: Vacuum, role: Supply, iface: PushIn(6), required: true});
			addBridge("input", port);
		}
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:machinekit.component.ComponentDetail = Preview):cadkit.modeling.Part
		return cadkit.modeling.Part.box(20, 14, 20);
}

/** Compact four-cup tool for the reference parts; the contact footprint is independent of the flange adapter. */
class BendingVacuumTool implements ArmTool {
	public static inline var CUP_DIAMETER:Float = 10;
	public static inline var CUP_HEIGHT:Float = 12;
	public static inline var PITCH_X:Float = 20;
	public static inline var PITCH_Y:Float = 50;
	public static inline var BAR_HEIGHT:Float = 40;

	public function new() {}
	public function expose(arm:MachineAssembly):Void {
		arm.exposeConnector("toolContact", "tool/bar", "contact");
		arm.exposePort("compressedAir", "tool/ejector", "air");
	}
	public function build(flange:RobotFlange):EndEffector {
		var tool = new EndEffector();
		tool.addComponent("plate", new EndEffectorPlate(flange));
		tool.mount("plate", "robot");
		tool.addComponent("bar", new PressBlock("Four-cup carrier", PITCH_X + CUP_DIAMETER,
			PITCH_Y + CUP_DIAMETER, BAR_HEIGHT));
		tool.addMate("bar-mount", "fixed", "plate", "tool", "bar", "mount");
		tool.addMemberConnector("bar", "contact", Solids.axial(0, 0, BAR_HEIGHT + CUP_HEIGHT));
		tool.workingFrame("contact", "bar", "contact", true);
		// Assumed ejector rating; no cup holding force or moment rating is inferred.
		tool.addComponent("ejector", new VacuumGenerator(60));
		tool.addMemberConnector("bar", "ejectorSeat", Solids.axial(0, 0, 5));
		tool.addMate("ejector-mount", "fixed", "bar", "ejectorSeat", "ejector", "mount");
		tool.addComponent("manifold", new BendingVacuumManifold());
		tool.addMemberConnector("bar", "manifoldSeat", Solids.axial(0, 0, 20));
		tool.addMate("manifold-mount", "fixed", "bar", "manifoldSeat", "manifold", "mount");
		tool.connectPorts("ejector-manifold", "ejector", "vacuum", "manifold", "input");
		var index = 0;
		for (x in [-PITCH_X / 2, PITCH_X / 2]) for (y in [-PITCH_Y / 2, PITCH_Y / 2]) {
			var id = "cup" + (++index), seat = id + "Seat";
			tool.addComponent(id, new SuctionCup(CUP_DIAMETER, CUP_HEIGHT));
			tool.addMemberConnector("bar", seat, Solids.axial(x, y, BAR_HEIGHT));
			tool.addMate(id + "-mount", "fixed", "bar", seat, id, "mount");
			tool.connectPorts(id + "-vacuum", "manifold", "out" + index, id, "vacuum");
		}
		tool.exposePort("compressedAir", "ejector", "air");
		return tool;
	}
}
