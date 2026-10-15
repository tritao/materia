package machinekit.pressbrake;

import NativeKitSim;
import cadkit.sheetmetal.SheetDiagnosis;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import nativekit.sim.SimSession;
import robotkit.spatial.Quat;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** The live press body that carries stock through a stroke, bound to the session that owns it. */
class PressCarrier {
	public final session:SimSession;
	final body:nksim_body;

	/** A press link body, such as the bed of a simulated robot assembly. */
	public function new(session:SimSession, body:nksim_body) {
		if (session == null || body == null || body.rawValue() == 0)
			throw new SheetDiagnosis("press.carrier", "A press carrier needs its session and a live native body");
		this.session = session; this.body = body;
		var measured = session.bodyPose(body);
	}

	/** The body of one of the session's own objects. */
	public static function ofObject(session:SimSession, object:SimObject):PressCarrier {
		if (session == null || object == null)
			throw new SheetDiagnosis("press.carrier", "A press carrier needs its session and object");
		var found = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), object.handle);
		if (found.status != 0) throw new SheetDiagnosis("press.carrier", "The press carrier object has no native body");
		return new PressCarrier(session, found.out_body);
	}

	/** Measured world placement in metres. */
	public function pose():Transform3 {
		var value = session.bodyPose(body);
		return new Transform3(new Vec3(value.x, value.y, value.z), new Quat(value.qx, value.qy, value.qz, value.qw));
	}

	/** Drive `object` at `offset` from this carrier on every tick. */
	public function hold(object:SimObject, offset:Transform3):Void {
		var p = offset.translation, q = offset.rotation;
		session.holdObject(object, body, new SimPose(p.x, p.y, p.z, q.x, q.y, q.z, q.w));
	}
}
