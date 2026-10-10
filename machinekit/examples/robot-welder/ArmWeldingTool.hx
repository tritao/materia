import machinekit.robotics.ArmTool;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.EndEffector;
import machinekit.robotics.EndEffectorPlate;
import machinekit.robotics.RobotFlange;
import machinekit.welding.WeldingTorch;
import machinekit.welding.WeldingTorchNeck;
import machinekit.welding.WeldingTorchNozzle;

/** Welding tool for the arm's ISO 9409-1 style tool flange: an adapter plate and a MIG torch
 * with a breakaway mount. Its `tcp` working frame is the wire tip at nominal stickout, +Z along
 * the wire. The torch takes weld current, gas, wire and its trigger from a feeder, so the arm
 * publishes the `toolTcp` connector and the torch's four inlets as `torchPower`, `torchGas`,
 * `torchWire` and `torchControl`.
 */
class ArmWeldingTool implements ArmTool {
	/** The torch's inlets, as the tool and the arm name them. */
	static final INLETS:Array<{tool:String, arm:String}> = [
		{tool: "power", arm: "torchPower"}, {tool: "gas", arm: "torchGas"},
		{tool: "wire", arm: "torchWire"}, {tool: "control", arm: "torchControl"}];

	public final bendDegrees:Float;
	public final tracking:Bool;

	public function new(bendDegrees:Float = 45, tracking:Bool = false) {
		this.bendDegrees = bendDegrees; this.tracking = tracking;
	}

	public function build(flange:RobotFlange):EndEffector {
		var result = new EndEffector();
		result.addComponent("plate", new EndEffectorPlate(flange));
		result.addComponent("torch", new WeldingTorch(bendDegrees));
		result.addComponent("neck", new WeldingTorchNeck(bendDegrees));
		result.addComponent("nozzle", new WeldingTorchNozzle(bendDegrees));
		result.mount("plate", "robot");
		result.addMate("torch-mate", "fixed", "plate", "tool", "torch", "robot");
		result.addMate("neck-mate", "fixed", "torch", "neck", "neck", "base");
		result.addMate("nozzle-mate", "fixed", "neck", "nozzle", "nozzle", "base");
		for (inlet in INLETS) result.exposePort(inlet.tool, "torch", inlet.tool);
		result.workingFrame("tcp", "torch", "tcp", true);
		if (tracking) {
			result.addComponent("profiler",new machinekit.sensing.LaserLineProfiler());
			var tcp=result.memberConnectorFrame("torch","tcp");
			// Put the window beside the middle of the gas nozzle. The central ray
			// clears its front rim by the profiler's declared installation margin.
			var exposed=WeldingTorch.STICKOUT+WeldingTorch.TIP_PROTRUSION;
			var axial=exposed+0.5*WeldingTorch.NOZZLE_LENGTH;
			var lateral=axial*(WeldingTorch.NOZZLE_R+machinekit.sensing.LaserLineProfiler.OPTICAL_CLEARANCE)/exposed;
			var length=Math.sqrt(lateral*lateral+axial*axial),side=lateral/length,forward=axial/length;
			// Its +Z sheet normal follows the TCP travel (+X) axis.
			var optical=materia.assembly.AssemblyFrames.fromRotationMatrix(0,lateral,-axial,
				[0,0,1,-side,-forward,0,forward,-side,0]);
			result.addMemberConnector("torch","profilerMount",materia.assembly.AssemblyFrames.compose(tcp,optical));
			result.addMate("profiler-mate","fixed","torch","profilerMount","profiler","mount");
		}
		return result;
	}

	public function expose(arm:MachineAssembly):Void {
		arm.exposeConnector("toolTcp", "tool/torch", "tcp");
		for (inlet in INLETS) arm.exposePort(inlet.arm, "tool/torch", inlet.tool);
	}
}
