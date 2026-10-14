import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Location;
import machinekit.pressbrake.PressBendFollowTarget;
import machinekit.pressbrake.planning.BendProgram;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import robotkit.spatial.Transform3;
import robotkit.spatial.Quat;
import robotkit.spatial.Vec3;

/** Generate the single-bend cell mission from its accepted mounted-tool branch and live support datums. */
class BendingMission {
	public static inline final APPROACH_METRES:Float = 0.100;
	public static inline final REGISTRATION_GAP_METRES:Float = 0.006;
	public static inline final REGISTRATION_HEIGHT_METRES:Float = 0.010;
	public static inline final RETRACT_FORWARD_METRES:Float = 0.050;
	public static inline final RETRACT_LIFT_METRES:Float = 0.020;
	public static inline final CREEP_SPEED_METRES_PER_SECOND:Float = 0.001;
	public static inline final MAXIMUM_CREEP_METRES:Float = 0.025;
	public static inline final DEADLINE_SECONDS:Float = 90;

	public static function generate(cell:BendingCell, part:BendingPartPlan, program:BendProgram,
			robot:BendingRobotGeometry, factory:BendingRobotGripFactory, channel:String):SceneArtifactMission {
		var steps = program.steps();
		if (steps.length != 1) throw "The SM13 cell mission requires one bend; multi-bend preparation belongs to SM14";
		var step = steps[0], grip = step.grip, checked = factory.strokeFor(step);
		var model = new AssemblyModel("mm"); cell.addTo(model, "");
		var state = new AssemblyState(model.definition("bending-mission"));
		var blank = state.worldPose("blank"), source = transform(blank);
		var local = transformLocation(part.sheet.evaluate(part.sheet.flat()).wall(grip.wall).compose(grip.localFrame(part.sheet)))
			.compose(BendingVacuumTool.gripFromTcp());
		var pickup = cell.baseFromPress.compose(cell.cellFromPress.inverse()).compose(source).compose(local);
		var first = PressBendFollowTarget.atPose(part.sheet, step.setup.stroke()[0], grip,
			cell.baseFromPress, BendingVacuumTool.gripFromTcp());
		var gaugeAxis = cell.baseFromPress.rotation.rotate(new Vec3(0, 1, 0));
		var vertical = cell.baseFromPress.rotation.rotate(new Vec3(0, 0, 1));
		var contactGrip = PressBendFollowTarget.atPose(part.sheet, step.setup.stroke()[0], grip,
			Transform3.identity(), Transform3.identity());
		var registrationEntry = contactGrip.translation.sub(new Vec3(0, REGISTRATION_GAP_METRES, 0));
		var approach = new Transform3(first.translation.sub(gaugeAxis.scale(REGISTRATION_GAP_METRES))
			.add(vertical.scale(REGISTRATION_HEIGHT_METRES)), first.rotation);
		var registrationAxis = new Vec3(0, 1, 0);
		var fixtures = BendingHandlingReach.fixtures(cell, cell.baseFromPress.compose(cell.cellFromPress.inverse()));
		for (support in [cell.centringSeat, cell.regripSeat]) {
			var seat = transform(state.worldConnector(support.occurrence, support.connector));
			var supported = new Transform3(seat.translation, source.rotation);
			var toolPose = cell.baseFromPress.compose(cell.cellFromPress.inverse()).compose(supported).compose(local);
			var above = new Transform3(toolPose.translation.add(new Vec3(0, 0, APPROACH_METRES)), toolPose.rotation);
			var branch = BendingHandlingReach.solve(robot.arm, cell.arm.ready(), above, cell.baseFromPress,
				fixtures, part.sheet, local);
		}
		var entry = BendingHandlingReach.solve(robot.arm, checked.samples()[0], approach, cell.baseFromPress,
			fixtures, part.sheet, local);
		var lastPose = step.setup.stroke()[step.setup.stroke().length - 1];
		var last = PressBendFollowTarget.atPose(part.sheet, lastPose, grip, cell.baseFromPress, BendingVacuumTool.gripFromTcp());
		var folded = part.sheet.evaluate(part.sheet.folded());
		var retract = new Transform3(last.translation.sub(gaugeAxis.scale(RETRACT_FORWARD_METRES))
			.add(cell.baseFromPress.rotation.rotate(new Vec3(0, 0, RETRACT_LIFT_METRES))), last.rotation);
		var exit = BendingHandlingReach.solve(robot.arm, checked.samples()[checked.samples().length - 1], retract,
			cell.baseFromPress, fixtures, part.sheet, local, folded);
		var seat = state.worldConnector(cell.outfeedSeat.occurrence, cell.outfeedSeat.connector);
		var rotation = Quat.fromAxisAngle(new Vec3(1, 0, 0), Math.PI);
		var landing = transform(seat).compose(new Transform3(Vec3.zero(), rotation));
		var landingTool = cell.baseFromPress.compose(cell.cellFromPress.inverse()).compose(landing).compose(local);
		var above = new Transform3(landingTool.translation.add(new Vec3(0, 0, APPROACH_METRES)), landingTool.rotation);
		var outfeed = BendingHandlingReach.solve(robot.arm, exit, above, cell.baseFromPress, fixtures, part.sheet, local, folded);
		var tool = cell.arm.tool;
		if (tool == null || tool.primaryFrame == null) throw "Bending mission lost its mounted tool";
		var primary = tool.workingFrameReference(tool.primaryFrame);
		var endpoint = {occurrence: "arm/tool/" + primary.instanceId, connector: primary.connectorName};
		return {controllerId: "robotController", steps: [
			{kind: "pick", tool: channel, at: {occurrence: "blank", connector: "grasp"},
				toolRotation: quaternion(pickup.rotation), approachAxis: [0.0, 0.0, 1.0],
				approachDistance: APPROACH_METRES, timeoutSeconds: DEADLINE_SECONDS},
			{kind: "moveVia", at: endpoint, poses: [{joints: joints(cell.arm.ready())}, {joints: joints(entry)}], timeoutSeconds: DEADLINE_SECONDS},
			{kind: "bend", tool: channel, at: cell.bendToolFrame, timeoutSeconds: DEADLINE_SECONDS,
				bend: {stock: "blank", bend: step.setup.bend, programStep: 0,
					orientation: {faceAUp: step.setup.orientation.faceAUp, reverse: step.setup.orientation.reverse,
						bedCenterMm: step.setup.orientation.bedCenter},
					grip: {wall: grip.wall, xMm: grip.center.x, yMm: grip.center.y, faceA: grip.faceA, rotation: grip.rotation},
					registrationAxis: [registrationAxis.x, registrationAxis.y, registrationAxis.z],
					registrationEntry: [registrationEntry.x, registrationEntry.y, registrationEntry.z],
					withdrawalTranslation: [0.0, -RETRACT_FORWARD_METRES, RETRACT_LIFT_METRES],
					control: {creepSpeedMetresPerSecond: CREEP_SPEED_METRES_PER_SECOND,
						maximumCreepMetres: MAXIMUM_CREEP_METRES, phaseTimeoutSeconds: DEADLINE_SECONDS,
						gain: 20.0, maximumLinearSpeed: 0.1, maximumAngularSpeed: 0.5, maximumFollowDeviationMetres: 0.001,
						registrationDistanceMetres: 0.00005, registrationAngleRadians: 0.0001}}},
			{kind: "moveVia", at: endpoint, poses: [{joints: joints(outfeed)}], timeoutSeconds: DEADLINE_SECONDS},
			{kind: "place", tool: channel, at: cell.outfeedSeat, toolRotation: quaternion(landingTool.rotation),
				approachAxis: [0.0, 0.0, 1.0], approachDistance: APPROACH_METRES, timeoutSeconds: DEADLINE_SECONDS}
		]};
	}
	static function joints(values:Array<Float>):Array<SceneArtifactJointTarget>
		return [for (index in 0...values.length) {joint: 'arm/j${index + 1}', position: values[index]}];
	static function quaternion(value:Quat):Array<Float> return [value.x, value.y, value.z, value.w];
	static function transform(frame:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3 return new Transform3(
		new Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001), new Quat(frame.qx, frame.qy, frame.qz, frame.qw));
	static function transformLocation(location:Location):Transform3 {
		var plane = location.plane, p = plane.origin, x = plane.xDirection, y = plane.yDirection, z = plane.normal;
		return new Transform3(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
			Quat.fromRotationMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
	}
}
