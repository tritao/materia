import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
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
		for (part in 1...(p1Only ? 2 : 5)) parts.push(new BendingPartPlan(part));
		var firstLayout = Sys.args().indexOf("--first-layout") >= 0;
		var found = false;
		for (cls in firstLayout ? [Reach1300] : [Reach1300, Reach850])
			for (offset in firstLayout ? [BendingVacuumTool.FLANGE_OFFSET] : [BendingVacuumTool.FLANGE_OFFSET, 220.0])
				if (study(cls, parts, offset, firstLayout)) found = true;
		if (!found && Sys.args().indexOf("--require-candidate") >= 0)
			throw "No sampled-stroke bending candidate was established in the declared study domain";
	}

	static function study(cls:CobotClass, parts:Array<BendingPartPlan>, offset:Float, firstLayout:Bool):Bool {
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
		for (height in firstLayout ? [450.0] : [450.0, 550.0, 650.0])
			for (standOff in firstLayout ? [550.0] : [550.0, 700.0, 850.0]) {
				if (found) continue;
				var baseFromPress = new Transform3(new Vec3(0, standOff * 0.001, -height * 0.001), Quat.identity());
				var factory = new BendingRobotGripFactory(tool, arm, source.ready(), baseFromPress, gripFromTcp);
				var accepted = true;
				for (definition in parts) {
					if (!accepted) break;
					Sys.println('Bending reach: planning P${definition.part} for $cls/$offset/$height/$standOff with robot reach');
					Sys.stdout().flush();
					switch definition.plan(factory) {
						case Planned(program):
							for (step in program.steps()) {
								var stroke = factory.strokeFor(step);
								Sys.println('P${definition.part} bend ${step.setup.bend}: reachable grip wall ${step.grip.wall} at ${step.grip.center.x}/${step.grip.center.y}, faceA ${step.grip.faceA}, rotation ${step.grip.rotation}, reverse ${step.setup.orientation.reverse}; ${stroke.samples().length} joint samples, joint margin ${stroke.jointMargin}, wrist sine ${stroke.wristSine}');
							}
						case NoSequence(failures):
							accepted = false;
							Sys.println('Bending reach rejected P${definition.part} in the declared grip/setup/IK domain');
							for (failure in failures) Sys.println(failure.diagnosis.toString());
						case SearchLimit(_, reason):
							accepted = false;
							Sys.println('Bending reach search incomplete for P${definition.part}: ' + reason.toString());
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
