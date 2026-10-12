import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.pressbrake.planning.BendSequenceFailure;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.pneumatic.AirSupply;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import robotkit.model.Frame;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Transform3;
import robotkit.spatial.Quat;
import robotkit.spatial.Vec3;

/** Sampled stroke reach uses the full mounted tool, press and manufactured stock geometry.
 * Table approaches and continuous transit certification remain separate required checks.
 */
class BendingReach {
	public static function main():Void {
		var parts:Array<BendingPartPlan> = [];
		var p1Only = Sys.args().indexOf("--p1-only") >= 0;
		var p4Only = Sys.args().indexOf("--p4-only") >= 0;
		if (p1Only && p4Only) throw "Choose one focused part domain";
		for (part in (p4Only ? 4 : 1)...(p1Only ? 2 : 5)) parts.push(new BendingPartPlan(part));
		var firstLayout = Sys.args().indexOf("--first-layout") >= 0;
		var heights = dimensions("--height-mm", firstLayout ? [450.0] : [450.0, 550.0, 650.0]);
		var standOffs = dimensions("--stand-off-mm", firstLayout ? [550.0] : [550.0, 700.0, 850.0]);
		var maxSetups = budget("--max-setups", 100000);
		var found = false;
		for (cls in firstLayout ? [Reach1300] : [Reach1300, Reach850])
			for (offset in firstLayout ? [BendingVacuumTool.FLANGE_OFFSET] : [BendingVacuumTool.FLANGE_OFFSET, 220.0])
				if (study(cls, parts, offset, heights, standOffs, maxSetups)) found = true;
		if (!found && Sys.args().indexOf("--require-candidate") >= 0)
			throw "No sampled-stroke bending candidate was established in the declared study domain";
	}

	/** Focused studies report their explicit placement rather than changing the reference grid. */
	static function dimensions(flag:String, fallback:Array<Float>):Array<Float> {
		var args = Sys.args(), at = args.indexOf(flag);
		if (at < 0) return fallback;
		if (at + 1 >= args.length) throw '$flag needs a finite positive millimetre value';
		var token = args[at + 1];
		var number = new EReg("^[+]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$", "");
		if (!number.match(token)) throw '$flag needs a finite positive millimetre value';
		var value = Std.parseFloat(token);
		if (!Math.isFinite(value) || value <= 0) throw '$flag needs a finite positive millimetre value';
		return [value];
	}

	static function budget(flag:String, fallback:Int):Int {
		var args = Sys.args(), at = args.indexOf(flag);
		if (at < 0) return fallback;
		if (at + 1 >= args.length) throw '$flag needs a positive integer setup count';
		var token = args[at + 1], number = new EReg("^[0-9]+$", "");
		if (!number.match(token)) throw '$flag needs a positive integer setup count';
		var value = Std.parseFloat(token);
		if (!Math.isFinite(value) || value < 1 || value > 2147483647 || Math.floor(value) != value)
			throw '$flag needs a positive integer setup count';
		return Std.int(value);
	}
	static function printFailures(failures:Array<BendSequenceFailure>, factory:BendingRobotGripFactory):Void {
		for (failure in failures) Sys.println(failure.diagnosis.toString());
		Sys.println("Additional bounded deepest robot-grip witnesses:");
		for (failure in factory.reachFailures())
			Sys.println('Completed ${failure.completed().join(",")}, bend ${failure.bend}: ' + failure.diagnosis.toString());
	}

	static function study(cls:CobotClass, parts:Array<BendingPartPlan>, offset:Float, heights:Array<Float>, standOffs:Array<Float>, maxSetups:Int):Bool {
		var source = new CobotArm(cls, new BendingVacuumTool(offset)), assembly = new MachineAssembly();
		assembly.include("arm", source);
		assembly.addComponent("air", new AirSupply(), AssemblyFrames.translation(2000, 0, 0));
		assembly.connectPorts("arm-air", "air", "air", "arm", "compressedAir");
		assembly.exposePort("vacuumControl", "arm/tool/valve", "control");
		var scene = SceneArtifact.decode(SceneArtifact.encode(AssemblyPreview.scene(assembly, "bending-reach")));
		var converted = AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition,
			AssemblyPhysicalPartView.fromSceneArtifact(scene));
		var tool = source.tool;
		if (tool == null || tool.primaryFrame == null) throw "Bending reach needs the mounted primary contact frame";
		var contact = tool.workingFrameReference(tool.primaryFrame);
		var carrier = converted.partLinks.get("arm/tool/" + contact.instanceId);
		var base = converted.partLinks.get("arm/baseFlange");
		if (carrier == null || base == null) throw "Bending reach lost the arm base or tool carrier";
		var local = tool.memberConnectorFrame(contact.instanceId, contact.connectorName);
		var tcp = AssemblyFrames.compose(carrier.offset, {x: local.x * 0.001, y: local.y * 0.001,
			z: local.z * 0.001, qx: local.qx, qy: local.qy, qz: local.qz, qw: local.qw});
		var frame = converted.model.addFrame(new Frame("bending-contact", converted.model.links[carrier.link]));
		frame.position = [tcp.x, tcp.y, tcp.z]; frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
		var arm = new Manipulator(converted.model, converted.model.links[base.link].id, frame.id,
			null, null, null, converted.profile);
		var gripFromTcp = BendingVacuumTool.gripFromTcp();
		var found = false;
		for (height in heights) for (standOff in standOffs) {
			if (found) continue;
			var baseFromPress = new Transform3(new Vec3(0, standOff * 0.001, -height * 0.001), Quat.identity());
			var accepted = true;
			for (definition in parts) {
				if (!accepted) break;
				var factory = new BendingRobotGripFactory(tool, arm, source.ready(), baseFromPress, gripFromTcp);
				Sys.println('Bending reach: planning P${definition.part} for $cls/$offset/$height/$standOff with robot reach, setup budget $maxSetups');
				Sys.stdout().flush();
				switch definition.plan(factory, maxSetups) {
					case Planned(program):
						for (step in program.steps()) {
							var stroke = factory.strokeFor(step);
							Sys.println('P${definition.part} bend ${step.setup.bend}: reachable grip wall ${step.grip.wall} at ${step.grip.center.x}/${step.grip.center.y}, faceA ${step.grip.faceA}, rotation ${step.grip.rotation}, reverse ${step.setup.orientation.reverse}; ${stroke.samples().length} joint samples, joint margin ${stroke.jointMargin}, wrist sine ${stroke.wristSine}');
						}
					case NoSequence(failures):
						accepted = false;
						Sys.println('Bending reach rejected P${definition.part} in the declared grip/setup/IK domain');
						printFailures(failures, factory);
					case SearchLimit(failures, reason):
						accepted = false;
						Sys.println('Bending reach search incomplete for P${definition.part}: ' + reason.toString());
						printFailures(failures, factory);
				}
				Sys.stdout().flush();
			}
			if (accepted) {
				found = true;
				Sys.println('Bending reach sampled-stroke candidate: $cls, offset $offset mm, riser $height mm, stand-off $standOff mm; every selected grip clears a complete sampled stroke with 10% joint margin; tables, fence, riser and continuous transit certification pending');
			}
		}
		if (!found) Sys.println('Bending reach: no sampled-stroke candidate established for $cls with $offset mm tool offset in the declared layout grid');
		return found;
	}
}
