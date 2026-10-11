import cadkit.ConvexHullVertices;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.CollisionPose;
import collisionkit.native.NativeCollisionWorld;
import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.GeometricGripCheck;
import machinekit.pressbrake.planning.GripCandidateResult;
import machinekit.pressbrake.planning.GripCheck;
import machinekit.pressbrake.planning.PressCollisionBody;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import robotkit.collision.CollisionClearance;
import robotkit.spatial.Quat;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** Mounted tool hulls filter supported grips before bend-order search; arm IK is checked separately. */
class BendingToolGripCheck implements GripCheck {
	static inline var MESH_ERROR_MM:Float = 0.1;
	final patch:GeometricGripCheck;
	final press:PressGeometry;
	final hulls:Array<Array<Float>> = [];
	final names:Array<String> = [];
	public function new(press:PressGeometry, patch:GeometricGripCheck) {
		this.press = press; this.patch = patch;
		var tool = new BendingVacuumTool().build(new machinekit.robotics.RobotFlange(50));
		var solved = tool.solve();
		var contact = AssemblyFrames.compose(solved.mountWorld, tool.mountTFrame("contact").raw());
		for (member in tool.components()) if (member.component.hasGeometry()) {
			var frame = solved.poses.get(member.id);
			if (frame == null) throw 'Tool grip check lost ${member.id}';
			var tcpFromMember = transform(AssemblyFrames.compose(AssemblyFrames.inverse(contact), frame));
			var part = member.component.geometry();
			try {
				var mesh = part.shape.tessellate(MESH_ERROR_MM);
				var enclosing = ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, MESH_ERROR_MM, 0);
				var points = enclosing.vertices, hull:Array<Float> = [];
				for (i in 0...Std.int(points.length / 3)) {
					var p = tcpFromMember.transformPoint(new Vec3(points[i * 3] * 0.001,
						points[i * 3 + 1] * 0.001, points[i * 3 + 2] * 0.001));
					hull.push(p.x); hull.push(p.y); hull.push(p.z);
				}
				hulls.push(hull); names.push(member.id);
			} catch (error:Dynamic) { part.close(); throw error; }
			part.close();
		}
	}
	public function check(sheet:Sheet, setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke):Void {
		switch checkCandidates(sheet, setup, [grip], gauge)[0] {
			case GripAccepted(_):
			case GripRejected(_, diagnosis): throw diagnosis;
		}
	}
	public function checkCandidates(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>,
			gauge:BackgaugeStroke):Array<GripCandidateResult> {
		var result = patch.checkCandidates(sheet, setup, grips, gauge);
		var station = press.station(setup.station), stroke = setup.stroke();
		var gripFromTcp = new Transform3(new Vec3(0, 0, robotkit.runtime.SimulatedSuctionTool.CLEARANCE),
			Quat.fromAxisAngle(new Vec3(1, 0, 0), -Math.PI / 2));
		var margins = new CollisionMargins(3, CollisionClearance.MARGIN);
		var stockMargin = margins.set(0, 2, robotkit.runtime.SimulatedSuctionTool.CLEARANCE / 2);
		for (sample in 0...stroke.length) {
			var remaining = false;
			for (candidate in result) switch candidate {
				case GripAccepted(_): remaining = true;
				case GripRejected(_, _):
			}
			if (!remaining) break;
			var pose = stroke[sample], travel = station.openTipHeight - station.dieTopHeight + pose.depth;
			var world = new NativeCollisionWorld(), labels:Map<Int, String> = new Map();
			try {
				var carrier = world.addBody(0);
				for (i in 0...hulls.length) {
					var object = world.add(carrier, CollisionPose.identity(), CollisionGeometry.Convex(hulls[i]));
					world.setInflation(object, MESH_ERROR_MM * 0.001); labels.set(object, names[i]);
				}
				addFixtures(world, labels, PressCollisionGeometry.tools(press, travel), 1);
				for (x in sample == 0 ? gauge.withdrawal() : [gauge.strokeX])
					addFixtures(world, labels, PressCollisionGeometry.machineMembers(press, travel, x, gauge.r), 1);
				addFixtures(world, labels, PressCollisionGeometry.sheet(sheet, pose), 2);
				for (i in 0...grips.length) switch result[i] {
					case GripRejected(_, _):
					case GripAccepted(grip):
						var plane = grip.frame(sheet, pose).plane;
						var x = plane.xDirection, y = plane.yDirection, z = plane.normal, p = plane.origin;
						var target = new Transform3(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
							Quat.fromRotationMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z])).compose(gripFromTcp);
						var t = target.translation, q = target.rotation;
						world.setBodyPose(carrier, new CollisionPose(t.x, t.y, t.z, q.x, q.y, q.z, q.w));
						var hit = world.violation(margins);
						if (hit != null) {
							var a = labels.get(hit.a), b = labels.get(hit.b);
							if (a == null || b == null) throw "Tool grip check lost collision object ownership";
							result[i] = GripRejected(grip, new SheetDiagnosis("press.tool-grip-clearance",
								'$a/$b at sample $sample: ${hit.distance} m, required ${hit.required} m',
								["wall:" + grip.wall, a + "/" + b,
									'grip:${grip.center.x}/${grip.center.y}/faceA:${grip.faceA}/rotation:${grip.rotation}']));
						}
				}
			} catch (error:Dynamic) { world.dispose(); throw error; }
			world.dispose();
		}
		return result;
	}
	static function addFixtures(world:NativeCollisionWorld, labels:Map<Int, String>, bodies:Array<PressCollisionBody>, group:Int):Void {
		for (body in bodies) {
			var fixed = world.addBody(group); world.setBodyStatic(fixed, true);
			for (piece in body.pieces()) {
				var points:Array<Float> = [];
				for (p in piece.vertices()) { points.push(p.x * 0.001); points.push(p.y * 0.001); points.push(p.z * 0.001); }
				var object = world.add(fixed, CollisionPose.identity(), CollisionGeometry.Convex(points));
				world.setInflation(object, body.error * 0.001);
				labels.set(object, Std.string(body.owner) + "/" + piece.id);
			}
		}
	}
	static function transform(frame:AssemblyFrame):Transform3
		return new Transform3(new Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
			new Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
