import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.CobotArm;
import machinekit.pneumatic.AirSupply;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import robotkit.model.Frame;
import robotkit.manipulation.Manipulator;

/** Robot geometry for the installed tool, shared by press reach and table handling. */
class BendingRobotGeometry {
	public final arm:Manipulator;
	public function new(source:CobotArm) {
		if (source == null) throw "Bending robot geometry needs its installed cobot";
		var assembly = new MachineAssembly();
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
		arm = new Manipulator(converted.model, converted.model.links[base.link].id, frame.id,
			null, null, null, converted.profile);
	}
}
