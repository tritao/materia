package machinekit.pressbrake.planning;

import cadkit.modeling.Location;
import cadkit.sheetmetal.SheetDiagnosis;

/** Local collision material placed by the assembly's compiled forward kinematics. */
class PressMachineMember {
	public final id:String;
	final solids:Array<ConvexPrism>;
	var lastPose:Null<Location>;
	var lastBody:Null<PressCollisionBody>;
	final poseAt:(Float, Float, Float, Float)->Location;
	public function new(id:String, pieces:Array<ConvexPrism>, poseAt:(Float, Float, Float, Float)->Location) {
		if (id == null || id.length == 0 || poseAt == null || pieces == null || pieces.length == 0)
			throw new SheetDiagnosis("press.machine-volume", "Machine material needs an identity, kinematics and nonempty pieces");
		for (piece in pieces) if (piece == null)
			throw new SheetDiagnosis("press.machine-volume", "Machine material has a null piece", [id]);
		this.id = id; this.poseAt = poseAt; solids = pieces.copy();
	}
	public function at(ramTravel:Float, gaugeX:Float, gaugeR:Float, depthTravel:Float = 0):PressCollisionBody {
		var pose = poseAt(ramTravel, gaugeX, gaugeR, depthTravel);
		if (pose == lastPose) return lastBody;
		if (lastPose != null && same(pose.plane.origin, lastPose.plane.origin)
			&& same(pose.plane.xDirection, lastPose.plane.xDirection) && same(pose.plane.normal, lastPose.plane.normal)) return lastBody;
		lastPose = pose;
		lastBody = new PressCollisionBody(MachineMember(id), [for (piece in solids) piece.placed(pose)], 0);
		return lastBody;
	}
	static function same(a:cadkit.modeling.Vector, b:cadkit.modeling.Vector):Bool
		return a.x == b.x && a.y == b.y && a.z == b.z;
}
