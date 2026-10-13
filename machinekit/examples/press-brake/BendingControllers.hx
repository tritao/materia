import machinekit.assembly.MachineAssembly;
import machinekit.assembly.AssemblyPreview;
import machinekit.control.PressBrakeController;
import machinekit.control.RobotController;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.robot.RobotScene;
import machinekit.pneumatic.AirSupply;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import processkit.pressbrake.PressBrakeChannels;

/** Two physically wired controllers at an explicit trial placement; handling paths still need certification. */
class BendingControllers extends MachineAssembly {
	public final part:BendingPartPlan;
	public final press:PressBrake;
	public final arm:CobotArm;
	public function new(part:BendingPartPlan, cls:CobotClass, riser:Float, standOff:Float) {
		super();
		if (part == null || !Math.isFinite(riser) || riser <= 0 || !Math.isFinite(standOff) || standOff <= 0)
			throw "Bending controllers need a part and finite positive placement dimensions";
		this.part = part; press = part.press;
		arm = new CobotArm(cls, new BendingVacuumTool());
		include("press", press);
		var placement = AssemblyFrames.translation(0, -standOff, riser);
		var pedestal = AssemblyFrames.translation(0, -standOff, 0);
		addComponent("armRiser", new TendingCellRiser(riser), pedestal);
		include("arm", arm, placement);
		addMemberConnector("armRiser", "armSeat", TendingCellRiser.armSeatFrame(arm, pedestal, placement));
		addMate("arm-riser", "fixed", "armRiser", "armSeat", "arm/baseFlange", "floor");
		var feedback = PressBrakeChannels.declarations(), requests = PressBrakeChannels.requestDeclarations();
		var drives = press.withR ? ["depth", "gaugeX", "gaugeR"] : ["depth", "gaugeX"];
		addComponent("pressController", new PressBrakeController(drives.length, requests.length + 2,
			feedback.length, 2), AssemblyFrames.translation(1200, 350, 0));
		addComponent("robotController", new RobotController(arm.modules.length, feedback.length + 1,
			requests.length + 1, 0), AssemblyFrames.translation(1200, -350, 0));
		for (i in 0...drives.length) connectPorts('press-axis${i + 1}', "pressController", 'axis${i + 1}',
			'press/${drives[i]}-driver', "bus");
		for (i in 0...2) {
			connectPorts('press-valve${i + 1}', "pressController", 'valve${i + 1}', "press/ramValve", i == 0 ? "coilA" : "coilB");
			connectPorts('press-finger${i + 1}', i == 0 ? "press/fingerLeft" : "press/fingerRight", "contact",
				"pressController", 'input${requests.length + i + 1}');
		}
		for (i in 0...arm.modules.length) connectPorts('robot-axis${i + 1}', "robotController", 'axis${i + 1}',
			'arm/driver${i + 1}', "bus");
		addComponent("air", new AirSupply(), AssemblyFrames.translation(1500, 350, 0));
		connectPorts("robot-air", "air", "air", "arm", "compressedAir");
		if (arm.tool == null) throw "Bending controllers need their mounted vacuum tool";
		var tools = RobotScene.robotTools(arm.tool, "arm/tool", null, BendingVacuumTool.idealSimulation(arm.tool));
		if (tools.length != 1) throw "Bending controllers need one grouped vacuum output";
		if (tools[0].sensor == null) throw "Bending controllers need their physical vacuum pressure sensor";
		connectPorts(tools[0].sensor, "arm", "vacuumPressure", "robotController", 'input${feedback.length + 1}');
		connectPorts(tools[0].channel, "robotController", 'output${requests.length + 1}', "arm", "vacuumControl");
		for (i in 0...feedback.length) connectPorts(feedback[i].id, "pressController", 'output${i + 1}',
			"robotController", 'input${i + 1}');
		for (i in 0...requests.length) connectPorts(requests[i].id, "robotController", 'output${i + 1}',
			"pressController", 'input${i + 1}');
	}
	/** Stationary controller probe; the complete cell adds checked handling paths and stock. */
	public static function preview():haxe.io.Bytes {
		var part = new BendingPartPlan(1);
		var program = switch part.plan() {
			case Planned(value): value;
			case _: throw "The controller probe needs a checked press setup";
		};
		return SceneArtifact.encode(new BendingControllers(part, Reach1300, 450, 550).scene(program));
	}
	public static function main():Void {
		var artifact = SceneArtifact.decode(preview());
		trace('Bending controller probe: ${artifact.parts.length} parts');
	}
	public function scene(program:machinekit.pressbrake.planning.BendProgram):SceneArtifactData {
		var scene = AssemblyPreview.scene(this, "bending-controllers");
		if (arm.tool == null || scene.assemblyDefinition == null) throw "Bending controllers lost their arm/tool assembly";
		scene.robotTools = RobotScene.robotTools(arm.tool, "arm/tool", null, BendingVacuumTool.idealSimulation(arm.tool));
		BendingCellMotion.configure(scene.assemblyDefinition, "arm/");
		var state = new cadkit.modeling.AssemblyState(scene.assemblyDefinition, scene.assemblyState);
		var ready = arm.ready();
		for (i in 0...ready.length) state.setJoint('arm/j${i + 1}', ready[i]);
		scene.assemblyState = state.record();
		var motion = scene.machineMotion;
		if (motion == null || program == null) throw "Bending controllers need a rebuilt press program";
		var geometry = machinekit.pressbrake.planning.PressGeometry.of(press);
		motion.pressBrake = {
			controllerId: "pressController", ramJoint: "press/Y1", depthAxis: "press/depth",
			gaugeX: "press/X", gaugeR: press.withR ? "press/R" : null,
			topSwitch: "press/ram-top", fingerSwitches: ["press/fingerLeft-contact", "press/fingerRight-contact"],
			steps: [for (step in program.steps()) {
				var station = geometry.station(step.setup.station);
				{station: step.setup.station, gaugeXmm: step.gauge.registeredX, gaugeRmm: step.gauge.r,
					clampTravelMm: station.openTipHeight - station.dieTopHeight - part.sheet.thickness(),
					depthTravelMm: step.setup.ramTravel, withdrawalMm: step.gauge.strokeX - step.gauge.registeredX};
			}],
			positionToleranceMm: PressBrakeControlSettings.POSITION_TOLERANCE_MM,
			requestTimeoutSeconds: PressBrakeControlSettings.REQUEST_TIMEOUT_SECONDS,
			// The same explicit simulation assumptions used by the standalone feedback press.
			releaseTravelMm: PressBrakeControlSettings.RELEASE_TRAVEL_MM,
			releaseClosingForceN: PressBrakeControlSettings.RELEASE_CLOSING_FORCE_N
		};
		return scene;
	}
}
