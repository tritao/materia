import materia.project.SceneArtifact;

class CabinetContactConfigChecks {
	static function rejects(action:Void->Void, message:String):Void {
		var rejected = false; try action() catch (_:Dynamic) rejected = true;
		if (!rejected) throw message;
	}
	public static function run():Void {
		var scene = CabinetPlacementCell.scene(), mission = scene.mission;
		if (mission == null) throw "Contact cell needs a mission";
		var encoded = SceneArtifact.encode(scene), decoded = SceneArtifact.decode(encoded).mission;
		if (decoded == null || decoded.steps[1].contactSeat == null) throw "Contact seating was lost during serialization";
		var restored:materia.project.SceneArtifact.SceneArtifactContactSeat = cast decoded.steps[1].contactSeat;
		if (restored.part.occurrence != "controller" || restored.part.connector != "mount" || restored.searchDistance != 0.003 ||
			restored.searchSpeed != 0.002 || restored.minimumSupportForceN != 0.5 || restored.positionTolerance != 0.0005 || restored.angleTolerance != 0.02)
			throw "Contact seating must retain every authored acceptance parameter";
		var step = mission.steps[1], seat:materia.project.SceneArtifact.SceneArtifactContactSeat = cast step.contactSeat;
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
		Sys.println("Contact seating configuration: round trip, geometry references and bounded search gates passed.");
	}
}
