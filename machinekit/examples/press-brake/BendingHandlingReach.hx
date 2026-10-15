import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetEvaluation;
import machinekit.pressbrake.planning.PressCollisionBody;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import robotkit.manipulation.IkOptions;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Quat;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** Select a conditioned table branch with the full mounted tool, carried stock and cell fixtures. */
class BendingHandlingReach {
	/** Every installed fixture participates, including curtains, cabinets and services. */
	public static function fixtures(cell:machinekit.assembly.MachineAssembly, rootFromPress:Transform3,
			?separatelyChecked:Array<String>):collisionkit.CollisionDescription {
		var result = new collisionkit.CollisionDescription(), poses = cell.solvedPoses();
		for (member in cell.components()) {
			if (separatelyChecked != null && separatelyChecked.indexOf(member.id) >= 0) continue;
			if (StringTools.startsWith(member.id, "arm/") || member.id == "blank" || !member.component.hasGeometry()) continue;
			var frame = poses.get(member.id);
			if (frame == null) throw 'Cell fixture "${member.id}" has no solved pose';
			var pose = rootFromPress.compose(new Transform3(new Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
				new Quat(frame.qx, frame.qy, frame.qz, frame.qw)));
			var authored = machinekit.component.CollisionHullFacet.of(member.component);
			var hulls:Array<Array<Float>> = [];
			if (authored != null) hulls = authored.hulls;
			else {
				var part = member.component.geometry();
				try {
					var mesh = part.shape.tessellate(0.1);
					hulls.push(cadkit.ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, 0.1, mesh.linearDeflection).vertices);
				} catch (failure:Dynamic) { part.close(); throw failure; }
				part.close();
			}
			for (i in 0...hulls.length) result.addFixed(hulls.length == 1 ? member.id : member.id + '/piece-$i',
				new collisionkit.CollisionPose(pose.translation.x, pose.translation.y, pose.translation.z,
					pose.rotation.x, pose.rotation.y, pose.rotation.z, pose.rotation.w),
				collisionkit.CollisionGeometry.Convex([for (value in hulls[i]) value * 0.001]), 1, 0.0, "complete authored fixture");
		}
		return result;
	}

	public static function solve(arm:Manipulator, reference:Array<Float>, target:Transform3, rootFromPress:Transform3,
			fixtures:collisionkit.CollisionDescription, sheet:Sheet, blankFromTool:Transform3,
			?evaluation:SheetEvaluation):Array<Float> {
		var pressFromBlank = rootFromPress.inverse().compose(target).compose(blankFromTool.inverse());
		var actual = evaluation == null ? sheet.evaluate(sheet.flat()) : evaluation;
		var stock = PressCollisionGeometry.placed(sheet, actual, millimetres(pressFromBlank));
		var clearance = new BendingReachClearance(arm, reference, rootFromPress, [], stock, fixtures);
		var starts = [reference.copy()], reasons:Array<String> = [];
		for (pan in [-Math.PI, -Math.PI / 2, 0.0, Math.PI / 2])
			for (elbow in [-Math.PI / 2, Math.PI / 2]) for (wrist in [-Math.PI / 2, Math.PI / 2])
				starts.push([pan, -Math.PI / 2, elbow, -elbow, wrist, 0.0]);
		var options = new IkOptions(0.00001, 0.0001, 250, 0.001).reaching();
		var chosen:Null<Array<Float>> = null, distance = Math.POSITIVE_INFINITY;
		var minimumPosition = Math.POSITIVE_INFINITY, correspondingAngle = Math.POSITIVE_INFINITY, converged = 0;
		try {
			for (seed in starts) {
				var result = arm.solve(target, seed, options);
				if (result.positionError < minimumPosition) { minimumPosition = result.positionError; correspondingAngle = result.orientationError; }
				if (!result.converged) continue;
				converged++;
				var reason = BendingRobotGripCheck.marginFailure(arm, result.q);
				if (reason == null) reason = clearance.violation(result.q);
				if (reason != null) { if (reasons.indexOf(reason) < 0) reasons.push(reason); continue; }
				var cost = 0.0;
				for (index in 0...reference.length) cost += (result.q[index] - reference[index]) * (result.q[index] - reference[index]);
				if (cost < distance) { chosen = result.q.copy(); distance = cost; }
			}
		} catch (failure:Dynamic) { clearance.dispose(); throw failure; }
		clearance.dispose();
		if (chosen == null) {
			if (converged == 0) throw 'No declared IK seed converges: smallest position residual $minimumPosition m, corresponding orientation residual $correspondingAngle rad';
			throw "No converged IK branch clears the target: " + reasons.join("; ");
		}
		return chosen;
	}

	static function millimetres(pose:Transform3):Location {
		var x = pose.rotation.rotate(new Vec3(1, 0, 0)), z = pose.rotation.rotate(new Vec3(0, 0, 1)), p = pose.translation;
		return new Location(new Plane(new Vector(p.x * 1000, p.y * 1000, p.z * 1000),
			new Vector(x.x, x.y, x.z), new Vector(z.x, z.y, z.z)));
	}
}
