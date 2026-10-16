import collisionkit.CollisionBuild;
import collisionkit.CollisionDescription;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.CollisionPose;
import collisionkit.native.NativeCollisionWorld;
import machinekit.pressbrake.planning.PressCollisionBody;
import motionkit.robot.CollisionPlannerSpace;
import motionkit.robot.ManipulatorPlannerSpace;
import robotkit.collision.CollisionClearance;
import robotkit.collision.RobotCollision;
import robotkit.collision.RobotCollision.RobotCollisionOptions;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** Full mounted arm/tool hulls against the press and the loaded stock at one measured stroke sample. */
class BendingReachClearance {
	final description:CollisionDescription;
	final build:CollisionBuild;
	final space:ManipulatorPlannerSpace;

	public function new(arm:Manipulator, reference:Array<Float>, baseFromPress:Transform3,
			press:Array<PressCollisionBody>, sheet:Array<PressCollisionBody>, ?fixtures:CollisionDescription,
			?supportContact:String) {
		description = new CollisionDescription();
		var options = new RobotCollisionOptions("bending-arm");
		options.reference = arm.stateOf(reference).q;
		var robot = RobotCollision.describe(description, arm.robot, options);
		addFixtures(press, baseFromPress, 1);
		addFixtures(sheet, baseFromPress, 2);
		if (fixtures != null) description.append(fixtures);
		var margins = new CollisionMargins(3, CollisionClearance.MARGIN);
		var tool = new BendingVacuumTool().build(new machinekit.robotics.RobotFlange(50));
		var members = BendingStockClearance.contacts(tool, "bending-arm/arm/tool/");
		var stockObjects = [for (i in 0...description.objects.length)
			if (description.objects[i].body >= 0 && description.bodies[description.objects[i].body].group == 2) i];
		var cupObjects = [for (i in 0...description.objects.length)
			if (members.indexOf(description.objects[i].name) >= 0) i];
		if (cupObjects.length == 0) throw "Bending reach lost the typed suction contact geometry";
		BendingStockClearance.describe(description, stockObjects, cupObjects);
		if (supportContact != null) BendingSupportClearance.describe(description, supportContact, cupObjects);
		build = description.build(new NativeCollisionWorld());
		space = new ManipulatorPlannerSpace(new CollisionPlannerSpace(description, build, robot.bodies, margins),
			arm, reference);
	}

	function addFixtures(bodies:Array<PressCollisionBody>, baseFromPress:Transform3, group:Int):Void {
		for (body in bodies) for (piece in body.pieces()) {
			var vertices:Array<Float> = [];
			for (point in piece.vertices()) {
				var placed = baseFromPress.transformPoint(new Vec3(point.x * 0.001, point.y * 0.001, point.z * 0.001));
				vertices.push(placed.x); vertices.push(placed.y); vertices.push(placed.z);
			}
			var object = description.addFixed(Std.string(body.owner) + "/" + piece.id,
				CollisionPose.identity(), CollisionGeometry.Convex(vertices), group, body.error * 0.001,
				"canonical press/stock sample");
		}
	}

	public function violation(q:Array<Float>):Null<String> {
		var found = space.violation(q);
		if (found == null) return null;
		var a = build.objectOf(found.a), b = build.objectOf(found.b);
		if (a < 0 || b < 0) throw "Bending reach collision lost its object ownership";
		return '${description.objects[a].name}/${description.objects[b].name}: ${found.distance} m, required ${found.required} m';
	}

	/** Certify every polynomial interval of a compiled handling motion, including between samples. */
	public function checkMotion(plan:motionkit.trajectory.ExecutionPlan, velocity:Array<Float>):Void {
		var motion = motionkit.trajectory.Trajectory.fromSegments(plan.segments());
		var clear:Bool, reason = "";
		try clear = motionkit.robot.JointPathTiming.certified(space, motion, velocity, 16, value -> reason = value)
		catch (failure:Dynamic) {
			motion.dispose();
			throw failure;
		}
		motion.dispose();
		if (!clear) throw "Handling trajectory cannot be certified clear of the cell fixtures: " + reason;
	}

	public function dispose():Void space.dispose();
}
