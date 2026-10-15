import app.PlacementVerificationSkill;
import app.PlacementVerificationSkill.PlacementMeasurement;
import haxe.Int64;
import robotkit.core.RobotSnapshot;

class PlacementVerificationChecks {
	public static function run():Void {
		var snapshot = new RobotSnapshot("verification", Int64.ofInt(0), Int64.ofInt(0), [], [], [], 0, 0);
		var observed:PlacementMeasurement = {time: 0.0, position: [0.0, 0.0, 0.0], rotation: [0.0, 0.0, 0.0, 1.0],
			targetPosition: [0.0, 0.0, 0.0], targetRotation: [0.0, 0.0, 0.0, 1.0], released: false};
		var accepted = 0;
		var skill = new PlacementVerificationSkill({part: {occurrence: "part", connector: "mount"},
			target: {occurrence: "fixture", connector: "seat"}, positionTolerance: 0.0005, angleTolerance: 0.02,
			settleSeconds: 0.25, maxLinearSpeed: 0.003, maxAngularSpeed: 0.02}, () -> observed,
			result -> accepted++);
		function sample(dt:Float = 0.05):Void {
			observed.time += dt; skill.update(snapshot, 0.05);
		}
		skill.start();
		for (_ in 0...10) sample();
		if (accepted != 0) throw "A held part must not pass even at the target";
		observed.released = true;
		for (_ in 0...20) skill.update(snapshot, 0.05);
		if (accepted != 0) throw "Repeated frames must not accumulate seating time";
		observed.position[0] = 0.001;
		for (_ in 0...10) sample();
		if (accepted != 0) throw "A stable misplaced part must not pass";
		var settled = skill.measured;
		if (settled == null || settled.motionStableSeconds < 0.25 || settled.stableSeconds != 0)
			throw "Settled motion must be reported separately from a wrong mounting pose";
		observed.position[0] = 0;
		observed.rotation = [0, 0, Math.sin(0.03 / 2), Math.cos(0.03 / 2)];
		for (_ in 0...10) sample();
		if (accepted != 0) throw "A stable tilted part must not pass";
		observed.rotation = [0, 0, 0, 1];
		sample(1.0);
		if (accepted != 0) throw "A gap in observations must not count as continuous seating";
		if (skill.measured != null) throw "A gap must clear the earlier measurement rather than leave stale settling evidence";
		observed.position[0] = Math.NaN; sample();
		if (accepted != 0) throw "Invalid measurements must not pass";
		if (skill.measured != null) throw "Invalid observations must clear earlier measurement evidence";
		observed.position[0] = 0;
		observed.rotation = [0,0,0,0]; sample();
		if (accepted != 0 || skill.measured != null) throw "A zero quaternion must not become seating evidence with an infinite angle";
		observed.rotation = [0,0,0,1];
		// Both endpoints lie within the position tolerance, but rapid motion is not settled.
		for (i in 0...10) {observed.position[0] = i % 2 == 0 ? 0.0004 : -0.0004; sample();}
		if (accepted != 0) throw "A moving aligned part must not pass";
		observed.position[0] = 0;
		observed.rotation = [0, 0, 0, -1];
		for (_ in 0...8) sample();
		if (accepted != 1) throw "Released, aligned and stationary part should pass once";
		for (_ in 0...5) sample();
		if (accepted != 1) throw "Seating acceptance must not repeat";
		Sys.println("Seating checks: held, stale, misplaced, tilted, moving, missing and invalid observations rejected; quaternion sign handled.");
	}
}
