import nativekit.sim.SimSession;
import nativekit.sim.SimObject;

typedef CabinetContactSample = {
	var timeSeconds:Float;
	var missionStep:Int;
	var forceN:Array<Float>;
	var torqueNm:Array<Float>;
	var activeContacts:Int;
	var largestContactN:Float;
	var seatingPhase:String;
	var positionM:Array<Float>;
	var rotation:Array<Float>;
}

/** Evaluation telemetry uses one captured frame for contact geometry, loads and time. */
class CabinetContactTrace {
	public final samples:Array<CabinetContactSample> = [];
	public var peakSampledContactForceN(default, null) = 0.0;
	public function new() {}
	public function sample(session:SimSession, object:SimObject, step:Int, seatingPhase:String = ""):Void {
		var frame = session.capture();
		try {
			var body = object.nativeBody(), total = frame.contactWrenchOn(body);
			if (total == null) throw "Cabinet contact evaluation requires complete measured force feedback";
			var count = 0, largest = 0.0;
			for (i in 0...frame.contactCount()) {
				var contact = frame.contactAt(i);
				if (!contact.active || (contact.bodyA != body && contact.bodyB != body)) continue;
				var load = contact.wrenchOnB;
				if (load == null) throw "An active controller contact lost its solver load";
				count++;
				largest = Math.max(largest, Math.sqrt(load.forceX * load.forceX + load.forceY * load.forceY + load.forceZ * load.forceZ));
			}
			peakSampledContactForceN = Math.max(peakSampledContactForceN, largest);
			var pose = frame.objectPose(object);
			samples.push({timeSeconds: frame.simulationTime(), missionStep: step,
				seatingPhase: seatingPhase, positionM: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw],
				forceN: [total.forceX, total.forceY, total.forceZ], torqueNm: [total.torqueX, total.torqueY, total.torqueZ],
				activeContacts: count, largestContactN: largest});
			frame.dispose();
		} catch (error:Dynamic) {frame.dispose(); throw error;}
	}
	public function verifySupport(weightN:Float):Void {
		if (samples.length == 0 || !Math.isFinite(weightN) || weightN <= 0) throw "Support verification needs a body weight and contact samples";
		var last = samples[samples.length - 1];
		if (last.activeContacts == 0 || Math.abs(last.forceN[2] - weightN) > Math.max(0.02, weightN * 0.03))
			throw 'Released module load ${last.forceN[2]} N does not balance its weight $weightN N';
	}
	public function report():Dynamic return {forceUnit: "N", torqueUnit: "N m", axes: "world", torqueOrigin: "body-frame origin",
		peakSampledContactForceN: peakSampledContactForceN, samples: samples};
}
