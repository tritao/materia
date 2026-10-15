package app;

import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillStatus;
import robotkit.skill.SkillResult;
import robotkit.core.RobotSnapshot;
import materia.project.SceneArtifact.SceneArtifactPlacementCheck;

typedef PlacementMeasurement = {
	var time:Float;
	var position:Array<Float>;
	var rotation:Array<Float>;
	var targetPosition:Array<Float>;
	var targetRotation:Array<Float>;
	var released:Bool;
}

typedef PlacementVerificationResult = {
	var positionErrorM:Float;
	var angleErrorRad:Float;
	var linearSpeedMps:Float;
	var angularSpeedRadps:Float;
	var stableSeconds:Float;
	/** Released and within motion limits, independently of mounting pose error. */
	var motionStableSeconds:Float;
}

/** Fresh physics observations must remain within seating limits after release. */
class PlacementVerificationSkill implements Skill {
	final check:SceneArtifactPlacementCheck;
	final observe:Void->PlacementMeasurement;
	final accepted:PlacementVerificationResult->Void;
	final lifecycle = new SkillLifecycle();
	var previous:Null<PlacementMeasurement>;
	var stable = 0.0;
	var motionStable = 0.0;
	public var measured(default, null):Null<PlacementVerificationResult>;

	public function new(check:SceneArtifactPlacementCheck, observe:Void->PlacementMeasurement,
			accepted:PlacementVerificationResult->Void) {
		this.check = check; this.observe = observe; this.accepted = accepted;
	}
	public function start():Void {previous = null; stable = 0; motionStable = 0; measured = null; lifecycle.begin();}
	public function cancel():Void lifecycle.cancel();
	public function status():SkillStatus return lifecycle.status();
	public function result():Null<SkillResult> return lifecycle.result();

	public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
		if (!lifecycle.isRunning()) return status();
		var now = observe();
		if (!finite(now)) {stable = 0; motionStable = 0; previous = null; measured = null; return status();}
		var prior = previous;
		if (prior != null && now.time <= prior.time) return status();
		previous = {time: now.time, position: now.position.copy(), rotation: now.rotation.copy(),
			targetPosition: now.targetPosition.copy(), targetRotation: now.targetRotation.copy(), released: now.released};
		if (prior == null) return status();
		var dt = now.time - prior.time;
		if (!Math.isFinite(durationSeconds) || durationSeconds <= 0 || dt > durationSeconds * 1.5 + 1e-9) {
			stable = 0; motionStable = 0; measured = null; return status();
		}
		var positionError = distance(now.position, now.targetPosition), angleError = angle(now.rotation, now.targetRotation);
		var linearSpeed = distance(now.position, prior.position) / dt, angularSpeed = angle(now.rotation, prior.rotation) / dt;
		var settled = now.released && prior.released && linearSpeed <= check.maxLinearSpeed && angularSpeed <= check.maxAngularSpeed;
		motionStable = settled ? motionStable + dt : 0;
		var seated = settled && positionError <= check.positionTolerance && angleError <= check.angleTolerance &&
			distance(prior.position, prior.targetPosition) <= check.positionTolerance && angle(prior.rotation, prior.targetRotation) <= check.angleTolerance;
		stable = seated ? stable + dt : 0;
		var result:PlacementVerificationResult = {positionErrorM: positionError, angleErrorRad: angleError, linearSpeedMps: linearSpeed,
			angularSpeedRadps: angularSpeed, stableSeconds: stable, motionStableSeconds: motionStable};
		measured = result;
		if (stable >= check.settleSeconds) {accepted(result); lifecycle.succeed("Released part is seated and stable");}
		return status();
	}

	static function finite(m:PlacementMeasurement):Bool {
		if (m == null || !Math.isFinite(m.time)) return false;
		for (v in [m.position, m.targetPosition]) if (v == null || v.length != 3) return false;
		for (v in [m.rotation, m.targetRotation]) if (v == null || v.length != 4) return false;
		for (v in [m.position, m.rotation, m.targetPosition, m.targetRotation]) for (value in v) if (!Math.isFinite(value)) return false;
		for (q in [m.rotation,m.targetRotation]) {
			var norm = 0.0; for (value in q) norm += value*value;
			if (!Math.isFinite(norm) || norm <= 0) return false;
		}
		return true;
	}
	static function distance(a:Array<Float>, b:Array<Float>):Float {
		var sum = 0.0; for (i in 0...3) sum += (a[i] - b[i]) * (a[i] - b[i]); return Math.sqrt(sum);
	}
	static function angle(a:Array<Float>, b:Array<Float>):Float {
		var dot = 0.0, aa = 0.0, bb = 0.0;
		for (i in 0...4) {dot += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i];}
		if (aa <= 0 || bb <= 0) return Math.POSITIVE_INFINITY;
		return 2 * Math.acos(Math.min(1.0, Math.abs(dot) / Math.sqrt(aa * bb)));
	}
}
