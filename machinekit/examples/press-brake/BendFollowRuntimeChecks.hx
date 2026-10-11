import haxe.Int64;
import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.assembly.AssemblyPreview;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import motionkit.robot.ServoPlan.ServoPlanOptions;
import processkit.skill.BendFollow;
import processkit.tool.BendFollowTarget;
import robotkit.core.RobotCommand;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.TrajectorySegment;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.SimulationHarness;
import robotkit.simulation.SimulatedRobot;
import robotkit.spatial.Transform3;

/** Known reachable poses isolate streamed follow control from sheet contact and collision planning. */
private class ReachableFollowTarget implements BendFollowTarget {
	final arm:Manipulator;
	final start:Array<Float>;
	public function new(arm:Manipulator, start:Array<Float>) { this.arm = arm; this.start = start.copy(); }
	public function atRamPosition(ramPositionMm:Float):Transform3 {
		var q = start.copy(); q[0] += ramPositionMm * 0.001;
		return arm.tcpPose(q);
	}
}

/** Actual assembled cobot runtime: tracking, stationary readings and a streamed stop. */
class BendFollowRuntimeChecks {
	public static function main():Void {
		BendFollowChecks.run();
		checkTool();
		PressBrakeDeviceChecks.run();
		PressBrakeInterfaceTests.run();
		var source = new CobotArm(Reach1300);
		var scene = materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(
			AssemblyPreview.scene(source, "follow-arm")));
		BendingCellMotion.configure(scene.assemblyDefinition, "");
		var converted = AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition,
			AssemblyPhysicalPartView.fromSceneArtifact(scene));
		var tip = converted.partLinks.get("toolFlange"), root = converted.partLinks.get("baseFlange");
		if (tip == null || root == null) throw "Follow test arm lost its flange or base";
		var frame = converted.model.addFrame(new Frame("follow-tcp", converted.model.links[tip.link]));
		frame.position = [tip.offset.x, tip.offset.y, tip.offset.z];
		frame.rotation = [tip.offset.qx, tip.offset.qy, tip.offset.qz, tip.offset.qw];
		var arm = new Manipulator(converted.model, converted.model.links[root.link].id, frame.id,
			null, null, null, converted.profile);
		converted.model.addSensor(new robotkit.model.Sensor("measured-ram", "analog_input", 0.0, "measured-ram"));
		var blueprint = RobotRuntimeCompiler.compile(converted.model, converted.profile);
		var harness = new SimulationHarness(0.01);
		var runtime = harness.simulation.addRobot(blueprint);
		var robot = new SimulatedRobot("bend-follow", runtime, converted.model.name,
			[for (link in converted.model.links) link.name], [for (joint in converted.model.joints) joint.name]);
		var tick = 0;
		for (_ in 0...20) harness.step(Int64.ofInt(++tick));
		runtime.publishSensorFrame("measured-ram", [182.25], Int64.ofInt(1),
			robot.snapshot().sourceTimestampNs, "cell.controller.tick");
		var from = [for (i in 0...6) robot.snapshot().positions.get(i)], start = source.ready();
		var span = 4.0;
		var coefficients = [for (j in 0...6) {
			var delta = start[j] - from[j];
			[from[j], 0.0, 0.0, 10 * delta / Math.pow(span, 3),
				-15 * delta / Math.pow(span, 4), 6 * delta / Math.pow(span, 5)];
		}];
		var zero = [for (_ in 0...6) 0.0];
		robot.submit(RobotCommand.ExecutionPlan(new ExecutionPlanSubmission(Int64.ofInt(1),
			Int64.ofInt(blueprint.revision), Int64.ofInt(blueprint.calibrationRevision), 1,
			from, zero, zero, [new TrajectorySegment(Int64.ofInt(0), Int64.fromFloat(span * 1e9), coefficients)])));
		for (_ in 0...450) harness.step(Int64.ofInt(++tick));
		var measured = false;
		var snapshot = robot.snapshot();
		for (index in 0...snapshot.sensors.length) {
			var sensor = snapshot.sensors.get(index);
			if (sensor.sensorId == "measured-ram" && sensor.values.length == 1 && sensor.values.get(0) == 182.25)
				measured = true;
		}
		if (!measured) throw "Native analog wire changed the measured ram value";
		var follow = new BendFollow(robot, arm, new ReachableFollowTarget(arm, start),
			new ServoPlanOptions(Int64.ofInt(blueprint.revision), Int64.ofInt(blueprint.calibrationRevision)),
			0.01, 20, 0.1, 0.5);
		var worst = 0.0;
		for (sample in 0...400) {
			// The first half changes the measured coordinate; the second holds it steady.
			var ram = sample < 200 ? sample * 0.02 : 4.0;
			follow.update(ram); harness.step(Int64.ofInt(++tick));
			worst = Math.max(worst, follow.deviationMetres);
			if (robot.snapshot().faultCode != 0) throw "Follow stream faulted";
		}
		if (worst >= 0.001) throw 'Streamed follow exceeds 1 mm: $worst m';
		if (follow.deviationMetres > 0.00005) throw "Stationary ram reading failed to settle the measured TCP";
		follow.stop();
		var stopped = false;
		for (_ in 0...200) {
			if (follow.brake()) { stopped = true; break; }
			harness.step(Int64.ofInt(++tick));
		}
		if (!stopped) throw "Follow execution stream did not brake to rest";
		follow.dispose();
		harness.dispose();
		trace('Bend follow runtime passed: maximum deviation ${worst * 1000} mm');
	}
	static function checkTool():Void {
		var tool = new BendingVacuumTool().build(new machinekit.robotics.RobotFlange(50));
		var warnings = tool.validate();
		var controls = machinekit.robot.EndEffectorControls.derive(tool, "arm/tool");
		if (controls.suctions.length != 4 || controls.vacuumChannel() != "arm/tool/ejector.enable")
			throw "Bending tool must derive its four cup contacts and shared vacuum channel";
		var solved = tool.solvedPoses();
		var contact = tool.mountTFrame("contact").raw();
		for (cup in controls.suctions) {
			var pose = solved.get(cup.member);
			if (pose == null) throw "Bending tool lost a cup placement";
			var local = materia.assembly.AssemblyFrames.compose(pose,
				tool.memberConnectorFrame(cup.member, cup.connector));
			var mount = tool.solve().mountWorld;
			var frame = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(mount), local);
			var relative = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(contact), frame);
			if (Math.abs(relative.y) > 1e-9)
				throw "Four cup contacts must share the central TCP contact plane";
		}
	}
}
