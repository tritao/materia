import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.pneumatic.AirSupply;
import machinekit.pressbrake.PressBendFollowTarget;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import robotkit.model.Frame;
import robotkit.manipulation.Manipulator;
import robotkit.manipulation.IkOptions;
import robotkit.spatial.Transform3;
import robotkit.spatial.Quat;
import robotkit.spatial.Vec3;

/** Sampled stroke reach uses the full mounted tool, press and manufactured stock geometry.
 * Table approaches and continuous transit certification remain separate required checks.
 */
class BendingReach {
	public static function main():Void {
		var parts:Array<BendingPartPlan> = [];
		for (part in 1...5) {
			Sys.println('Bending reach: planning P$part with the actual four-cup footprint');
			Sys.stdout().flush();
			var definition = new BendingPartPlan(part);
			parts.push(definition);
			for (step in definition.program.steps())
				Sys.println('P$part bend ${step.setup.bend}: grip wall ${step.grip.wall} at ${step.grip.center.x}/${step.grip.center.y}, faceA ${step.grip.faceA}, rotation ${step.grip.rotation}, reverse ${step.setup.orientation.reverse}');
			Sys.stdout().flush();
		}
		for (cls in [Reach1300, Reach850]) for (offset in [BendingVacuumTool.FLANGE_OFFSET, 220.0]) study(cls, parts, offset);
	}

	static function study(cls:CobotClass, parts:Array<BendingPartPlan>, offset:Float):Void {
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
		var options = new IkOptions(0.00001, 0.0001, 250, 0.001).reaching();
		var toolRotation = Quat.fromAxisAngle(new Vec3(1, 0, 0), -Math.PI / 2);
		var gripFromTcp = new Transform3(new Vec3(0, 0, robotkit.runtime.SimulatedSuctionTool.CLEARANCE), toolRotation);
		var found = false;
		for (height in [450.0, 550.0, 650.0]) for (standOff in [550.0, 700.0, 850.0]) {
			if (found) continue;
			var baseFromPress = new Transform3(new Vec3(0, standOff * 0.001, -height * 0.001), Quat.identity());
			var margin = 1.0, samples = 0, failure:Null<String> = null;
			for (part in 0...parts.length) {
				if (failure != null) break;
				var definition = parts[part], initial = definition.sheet.flat();
				var geometry = PressGeometry.of(definition.press);
				for (step in definition.program.steps()) {
					if (failure != null) break;
					var target = new PressBendFollowTarget(definition.sheet, initial, step.setup, step.grip,
						geometry, baseFromPress, gripFromTcp);
					var station = geometry.station(step.setup.station), seed = source.ready();
					var first = true;
					for (pose in step.setup.stroke()) {
						var travel = station.openTipHeight - station.dieTopHeight + pose.depth;
						var desired = target.atRamPosition(travel);
						var fixtures = PressCollisionGeometry.tools(geometry, travel);
						for (body in PressCollisionGeometry.machineMembers(geometry, travel, step.gauge.strokeX, step.gauge.r))
							fixtures.push(body);
						var clearance = new BendingReachClearance(arm, seed, baseFromPress,
							fixtures, PressCollisionGeometry.sheet(definition.sheet, pose));
						var selected:Null<Array<Float>> = null, reason = "No IK branch within joint/wrist margins";
						try {
							var solution = arm.solve(desired, seed, options);
							if (solution.converged && withinMargins(arm, solution.q)) {
								var hit = clearance.violation(solution.q);
								if (hit == null) selected = solution.q; else reason = hit;
							} else reason = 'IK ${solution.positionError}/${solution.orientationError}, joint margin ${jointMargin(arm, solution.q)}';
							if (selected == null && first) {
								for (pan in [-Math.PI, -Math.PI / 2, 0.0, Math.PI / 2])
									for (elbow in [-Math.PI / 2, Math.PI / 2])
										for (wrist in [-Math.PI / 2, Math.PI / 2]) if (selected == null) {
											var attempt = arm.solve(desired, [pan, -Math.PI / 2, elbow, -elbow, wrist, 0.0], options);
											if (attempt.converged && withinMargins(arm, attempt.q)) {
												var hit = clearance.violation(attempt.q);
												if (hit == null) selected = attempt.q; else reason = hit;
											}
										}
							}
						} catch (error:Dynamic) { clearance.dispose(); throw error; }
						clearance.dispose();
						if (selected == null) {
							failure = 'P${part + 1} bend ${step.setup.bend}, ram $travel mm, loaded depth ${pose.depth} mm: $reason';
							break;
						}
						seed = selected.copy(); first = false; margin = Math.min(margin, jointMargin(arm, seed)); samples++;
					}
					var applied = initial.set(step.setup.bend, step.setup.process.targetAngle);
				}
			}
			if (failure == null) {
				found = true;
				Sys.println('Bending reach sampled-stroke candidate: $cls, offset $offset mm, riser $height mm, stand-off $standOff mm, $samples stroke poses, margin $margin; tables, fence, riser and continuous transit certification pending');
			} else Sys.println('Bending reach rejected $cls/$offset/$height/$standOff: $failure');
		}
		if (!found) Sys.println('Bending reach: no sampled-stroke candidate for $cls with $offset mm tool offset in the declared layout grid');
	}

	static function withinMargins(arm:Manipulator, q:Array<Float>):Bool
		return jointMargin(arm, q) >= 0.1 && Math.abs(Math.sin(q[4])) >= 0.2;

	static function jointMargin(arm:Manipulator, q:Array<Float>):Float {
		var margin = 1.0;
		for (i in 0...6) {
			var limit = arm.group.limitsOf(i), span = limit.upper - limit.lower;
			margin = Math.min(margin, Math.min(q[i] - limit.lower, limit.upper - q[i]) / span);
		}
		return margin;
	}
}
