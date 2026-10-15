import nativekit.sim.SimSession;
import nativekit.sim.SimObject;

typedef CabinetWorldContactPair = {bodyA:String,bodyB:String,contacts:Int,loadN:Float};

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
	var forceRegulation:Null<motionkit.robot.ContactPlaceRunner.SeatingForceProgress>;
	var observedBody:String;
	var worldContacts:Int;
	var worldActiveContacts:Int;
	var largestWorldPairLoadN:Float;
	var largestWorldContactPairs:Array<CabinetWorldContactPair>;
}

/** Evaluation telemetry uses one captured frame for contact geometry, loads and time. */
class CabinetContactTrace {
	public final samples:Array<CabinetContactSample> = [];
	public var peakSampledContactForceN(default, null) = 0.0;
	public function new() {}
	public function sample(session:SimSession, object:SimObject, step:Int, seatingPhase:String = "",
			?forceRegulation:motionkit.robot.ContactPlaceRunner.SeatingForceProgress):Void {
		var frame = session.capture();
		try {
			var body = object.nativeBody(), total = frame.contactWrenchOn(body);
			if (total == null) throw "Cabinet contact evaluation requires complete measured force feedback";
			var count = 0, largest = 0.0, worldCount = 0;
			var pairs:Map<String,CabinetWorldContactPair> = [];
			for (i in 0...frame.contactCount()) {
				var contact = frame.contactAt(i);
				if (!contact.active) continue;
				var load = contact.wrenchOnB;
				if (load == null) throw "An active world contact lost its solver load";
				worldCount++;
				var magnitude = Math.sqrt(load.forceX * load.forceX + load.forceY * load.forceY + load.forceZ * load.forceZ);
				var a = Std.string(contact.bodyA), b = Std.string(contact.bodyB);
				if (a > b) {var swap = a; a = b; b = swap;}
				var key = a+":"+b, pair = pairs.get(key);
				if (pair == null) {pair = {bodyA:a,bodyB:b,contacts:0,loadN:0}; pairs.set(key,pair);}
				pair.contacts++; pair.loadN += magnitude;
				if (contact.bodyA != body && contact.bodyB != body) continue;
				count++;
				largest = Math.max(largest, magnitude);
			}
			var ranked = [for (pair in pairs) pair], worldLargest = 0.0;
			for (pair in ranked) worldLargest = Math.max(worldLargest,pair.loadN);
			ranked.sort((a,b) -> a.contacts == b.contacts ? Reflect.compare(a.bodyA+":"+a.bodyB,b.bodyA+":"+b.bodyB) : b.contacts-a.contacts);
			peakSampledContactForceN = Math.max(peakSampledContactForceN, largest);
			var pose = frame.objectPose(object);
			samples.push({timeSeconds: frame.simulationTime(), missionStep: step,
				seatingPhase: seatingPhase, positionM: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw],
				forceRegulation:forceRegulation,
				observedBody:Std.string(body),worldContacts:frame.contactCount(),worldActiveContacts:worldCount,
				largestWorldPairLoadN:worldLargest,largestWorldContactPairs:ranked.slice(0,8),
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
