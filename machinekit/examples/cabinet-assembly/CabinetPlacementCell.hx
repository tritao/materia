import haxe.io.Bytes;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.AssemblyPreview;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.robotics.ArmGripperTool;
import machinekit.robot.RobotScene;
import machinekit.control.RobotController;
import machinekit.pneumatic.AirSupply;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;

/** One prepared backplate, one loose module and a real pneumatic parallel gripper. */
class CabinetPlacementCell extends MachineAssembly {
	public static inline var ID = "cabinet-controller-placement";
	public static inline var TABLE_Z = 240.0;
	/** Reference study settings, pending real module load specifications. */
	public static inline var GRIPPER_PRESSURE_PA = 60000.0;
	public static inline var MAX_PAIR_LOAD_N = 60.0;
	public final product = new CabinetProduct();
	public final arm:CobotArm;
	public final tray:PartTray;
	public function new(dx:Float = 0, dy:Float = 0, yaw:Float = 0, fixtureDx:Float = 0, fixtureDy:Float = 0,
			pressurePa:Float = GRIPPER_PRESSURE_PA, supportsInstalled:Bool = true,
			padContactTimeConstantSec:Float = machinekit.robotics.ParallelGripperSpec.FINGER_PAD_CONTACT_TIME_CONSTANT_SEC) {
		super();
		arm = new CobotArm(Reach850, new ArmGripperTool(32, 70, 40, 16, false, padContactTimeConstantSec));
		include("arm", arm, AssemblyFrames.translation(0, 0, 220));
		addComponent("robotController", new RobotController(6, 0, 0, 2), AssemblyFrames.translation(1000, 600, 0));
		for (i in 1...7) connectPorts('axis$i', "robotController", 'axis$i', 'arm/driver$i', "bus");
		addComponent("air", new AirSupply(pressurePa), AssemblyFrames.translation(1000, 700, 0));
		connectPorts("gripper-air", "air", "air", "arm", "compressedAir");
		connectPorts("close-coil", "robotController", "valve1", "arm/tool/valve", "coilA");
		connectPorts("open-coil", "robotController", "valve2", "arm/tool/valve", "coilB");
		addComponent("fixture", new CabinetParts("fixture", "CUSTOM-PLACEMENT-FIXTURE", 360, 320, 20),
			AssemblyFrames.translation(fixtureDx, -500 + fixtureDy, TABLE_Z - 20));
		addComponent("backplate", product.plate, AssemblyFrames.translation(fixtureDx, -500 + fixtureDy, TABLE_Z));
		product.plate.target("controller-miss", -85, 65, 13);
		product.plate.target("controller-coarse", -88.5, 65, 13);
		product.plate.target("controller-outside", -84, 65, 13);
		if (supportsInstalled) for (i in 1...3) {
			var entry = product.member('controller-support$i');
			addComponent(entry.id, entry.component);
			addMate(entry.id + "-seat", "fixed", "backplate", entry.connector, entry.id, "mount");
		}
		tray = new PartTray(1, 1, 92, 70, 120, 90);
		include("tray", tray, AssemblyFrames.translation(300, -500, TABLE_Z));
		var pose = AssemblyFrames.translation(300 + dx, -500 + dy, TABLE_Z + PartTray.SEAT_Z);
		pose.qz = Math.sin(yaw / 2); pose.qw = Math.cos(yaw / 2);
		addComponent("controller", product.member("controller").component, pose);
	}

	public static function scene(dx:Float = 0, dy:Float = 0, yaw:Float = 0, fixtureDx:Float = 0, fixtureDy:Float = 0,
			pressurePa:Float = GRIPPER_PRESSURE_PA, supportsInstalled:Bool = true,
			padContactTimeConstantSec:Float = machinekit.robotics.ParallelGripperSpec.FINGER_PAD_CONTACT_TIME_CONSTANT_SEC):SceneArtifact.SceneArtifactData {
		var cell = new CabinetPlacementCell(dx, dy, yaw, fixtureDx, fixtureDy, pressurePa,
			supportsInstalled, padContactTimeConstantSec), scene = AssemblyPreview.scene(cell, ID);
		var state = new AssemblyState(scene.assemblyDefinition);
		var ready = cell.arm.ready();
		for (i in 0...6) state.setJoint('arm/j${i + 1}', ready[i]);
		scene.assemblyState = state.record();
		var tool = cell.arm.tool;
		if (tool == null) throw "Placement cell needs its physical gripper";
		scene.robotTools = RobotScene.robotTools(tool, "arm/tool");
		SceneArtifact.assignToolControllers(scene);
		scene.missions = [{controllerId: "robotController", loop: false, steps: [
			{kind: "pick", at: {occurrence: "controller", connector: "grasp"}, timeoutSeconds: 90.0, approachDistance: 0.08},
			{kind: "place", at: {occurrence: "backplate", connector: "controller"}, yaw: 0.0, timeoutSeconds: 90.0, approachDistance: 0.08,
				contactSpeed: 0.02, travelSpeed: 0.05},
			{kind: "verifyPlacement", timeoutSeconds: 5.0, placement: {
				part: {occurrence: "controller", connector: "mount"}, target: {occurrence: "backplate", connector: "controller"},
				positionTolerance: 0.0005, angleTolerance: 0.02, settleSeconds: 0.25,
				maxLinearSpeed: 0.003, maxAngularSpeed: 0.02}}
		]}];
		for (step in scene.missions[0].steps) step.contactLimits = {maxPairLoadN: MAX_PAIR_LOAD_N, maxNetForceN: 8.0,
			maxTorqueNm: 0.5, maxObservationAgeSeconds: 0.03};
		scene.missions[0].steps[1].contactSeat = {part: {occurrence: "controller", connector: "mount"}, searchDistance: 0.003,
			overtravel: 0.0005,
			searchSpeed: 0.002, minimumSupportForceN: 0.5, positionTolerance: 0.0005, angleTolerance: 0.02,
			recovery: {maxAttempts: 2, clearance: 0.006, maxTranslation: 0.004, maxAngle: 0.05, maxAngularSpeed: 0.03}};
		return scene;
	}
	public static function preview():Bytes return SceneArtifact.encode(scene());
}
