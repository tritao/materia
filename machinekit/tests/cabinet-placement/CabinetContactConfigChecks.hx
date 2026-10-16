import materia.project.SceneArtifact;

class CabinetContactConfigChecks {
	public static function regulation():materia.project.SceneArtifact.SceneArtifactSeatingForce return {
		targetForceN:3.0,toleranceN:0.25,virtualMassKg:5000,dampingNsPerM:100000,maxSpeedMps:0.0002,
		maxAccelerationMps2:0.02,settleSeconds:0.25,timeoutSeconds:3.0,restSpeedMps:0.00005};
	static function rejects(action:Void->Void, message:String):Void {
		var rejected = false; try action() catch (_:Dynamic) rejected = true;
		if (!rejected) throw message;
	}
	public static function run():Void {
		var scene = CabinetPlacementCell.scene(), mission = scene.missions[0];
		if (mission == null) throw "Contact cell needs a mission";
		var authoredSeat:materia.project.SceneArtifact.SceneArtifactContactSeat = cast mission.steps[1].contactSeat;
		authoredSeat.target = {occurrence: "backplate", connector: "controller"};
		authoredSeat.regulation = regulation();
		var encoded = SceneArtifact.encode(scene), decoded = SceneArtifact.decode(encoded).missions[0];
		if (decoded == null || decoded.steps[1].contactSeat == null) throw "Contact seating was lost during serialization";
		var restored:materia.project.SceneArtifact.SceneArtifactContactSeat = cast decoded.steps[1].contactSeat;
		if (restored.part.occurrence != "controller" || restored.part.connector != "mount" || restored.searchDistance != 0.003 ||
			restored.searchSpeed != 0.002 || restored.minimumSupportForceN != 0.5 || restored.positionTolerance != 0.0005 || restored.angleTolerance != 0.02)
			throw "Contact seating must retain every authored acceptance parameter";
		if (restored.overtravel != 0.0005) throw "The bounded contact-search overtravel must survive serialization";
		if (haxe.Json.stringify(restored.regulation) != haxe.Json.stringify(regulation()))
			throw "Every authored force regulation parameter must survive serialization";
		var force:materia.project.SceneArtifact.SceneArtifactSeatingForce = cast authoredSeat.regulation;
		force.maxSpeedMps = 0.003;
		rejects(() -> SceneArtifact.encode(scene),"Regulation must not exceed the existing search speed");
		force.maxSpeedMps = regulation().maxSpeedMps; force.targetForceN = 0.6;
		rejects(() -> SceneArtifact.encode(scene),"The entire regulation band must provide minimum support");
		force.targetForceN = 60;
		rejects(() -> SceneArtifact.encode(scene),"The regulation band must remain below the independent pair-load guard");
		force.targetForceN = 3; force.settleSeconds = 3;
		rejects(() -> SceneArtifact.encode(scene),"Regulation must settle before its finite deadline");
		force.settleSeconds = 0.25; force.timeoutSeconds = 6;
		rejects(() -> SceneArtifact.encode(scene),"Regulation must not extend the contact-acquisition window");
		force.timeoutSeconds = 3; force.virtualMassKg = Math.NaN;
		rejects(() -> SceneArtifact.encode(scene),"Force tuning must be finite");
		force.virtualMassKg = regulation().virtualMassKg;
		var recovery:materia.project.SceneArtifact.SceneArtifactSeatingRecovery = cast restored.recovery;
		if (restored.target == null || restored.target.connector != "controller" || recovery == null || recovery.maxAttempts != 2 ||
			recovery.clearance != 0.006 || recovery.maxTranslation != 0.004 || recovery.maxAngle != 0.05 || recovery.maxAngularSpeed != 0.03)
			throw "Measured seat datum and recovery bounds must survive serialization";
		var step = mission.steps[1], seat:materia.project.SceneArtifact.SceneArtifactContactSeat = cast step.contactSeat;
		seat.overtravel = -0.0001;
		rejects(() -> SceneArtifact.encode(scene), "Search overtravel must not be negative");
		seat.overtravel = seat.searchDistance;
		rejects(() -> SceneArtifact.encode(scene), "Overtravel must remain inside the contact-search envelope");
		seat.overtravel = 0.0005;
		seat.searchSpeed = 0.03;
		rejects(() -> SceneArtifact.encode(scene), "Search speed must not exceed the checked approach speed");
		seat.searchSpeed = 0.002; seat.searchDistance = 0.08;
		rejects(() -> SceneArtifact.encode(scene), "Search must remain inside the checked approach");
		seat.searchDistance = 0.003; seat.minimumSupportForceN = 0;
		rejects(() -> SceneArtifact.encode(scene), "Release requires a positive support-force threshold");
		seat.minimumSupportForceN = 0.5; seat.part.connector = "missing";
		rejects(() -> SceneArtifact.encode(scene), "Seat measurement needs an existing part connector");
		seat.part.connector = "mount"; var limits = step.contactLimits; step.contactLimits = null;
		rejects(() -> SceneArtifact.encode(scene), "Contact seating requires hard load guards");
		step.contactLimits = limits;
		seat.target = {occurrence: "backplate", connector: "missing"};
		rejects(() -> SceneArtifact.encode(scene), "Measured seat datum must exist");
		seat.target = {occurrence: "backplate", connector: "controller"};
		var bounds:materia.project.SceneArtifact.SceneArtifactSeatingRecovery = cast seat.recovery;
		bounds.maxAttempts = 0;
		rejects(() -> SceneArtifact.encode(scene), "Recovery needs at least one finite attempt");
		bounds.maxAttempts = 2; bounds.clearance = 0.003;
		rejects(() -> SceneArtifact.encode(scene), "Recovery must clear the final search region");
		bounds.clearance = 0.006; bounds.maxTranslation = 0.08;
		rejects(() -> SceneArtifact.encode(scene), "Recovery translation must remain inside the approach envelope");
		bounds.maxTranslation = 0.004; bounds.maxAngle = Math.NaN;
		rejects(() -> SceneArtifact.encode(scene), "Recovery angle must be finite");
		bounds.maxAngle = 0.05;
		bounds.maxAngularSpeed = 0;
		rejects(() -> SceneArtifact.encode(scene), "Recovery angular feed must be finite and positive");
		bounds.maxAngularSpeed = 0.03;
		var raw:Dynamic = haxe.Json.parse(haxe.Json.stringify(mission));
		var rawSteps:Array<Dynamic> = cast Reflect.field(raw, "steps");
		var rawRecovery:Dynamic = Reflect.field(Reflect.field(rawSteps[1], "contactSeat"), "recovery");
		Reflect.setField(rawRecovery, "maxAttempts", 1.5);
		rejects(() -> { @:privateAccess SceneArtifact.decodeMission(raw); }, "Serialized fractional attempt counts must not truncate to an integer");
		Reflect.setField(rawRecovery, "maxAttempts", 1e20);
		rejects(() -> { @:privateAccess SceneArtifact.decodeMission(raw); }, "Serialized excessive attempt counts must fail before integer conversion");
		Sys.println("Contact seating configuration: round trip, geometry references and bounded search gates passed.");
	}
}
