import materia.project.SceneArtifact;

/** Pad response is authored with its component and survives the actual scene exchange. */
class CabinetPadConfigChecks {
	static function rejects(action:Void->Void,message:String):Void {
		var rejected = false; try action() catch (_:Dynamic) rejected = true;
		if (!rejected) throw message;
	}
	public static function run():Void {
		var custom = new machinekit.robotics.ParallelGripperFinger(new machinekit.robotics.ParallelGripperSpec(32,70,40,16,false,null,null,0.004,0.8));
		var rebuilt = machinekit.robotics.ParallelGripperFinger.recipeType().create(custom.values());
		var rebuiltContact:materia.project.SceneContactSurface = cast rebuilt.simulationContact();
		if (rebuiltContact == null || rebuiltContact.contactTimeConstant != 0.004 || rebuiltContact.contactDampingRatio != 0.8 ||
			rebuiltContact.friction[0] != 1.5 || rebuiltContact.frictionDimensions != 3)
			throw "A saved pad recipe must retain its own contact response and friction";
		rejects(() -> new machinekit.robotics.ParallelGripperSpec(32,70,40,16,false,null,null,0,1),"Pad compliance must have a positive time constant");
		rejects(() -> new machinekit.robotics.ParallelGripperSpec(32,70,40,16,false,null,null,0.005,Math.NaN),"Pad damping must be finite");
		var scene = CabinetPlacementCell.scene(0,0,0,0,0,CabinetPlacementCell.GRIPPER_PRESSURE_PA,true,0.005);
		var restoredScene = SceneArtifact.decode(SceneArtifact.encode(scene));
		var motion:materia.project.SceneArtifact.SceneArtifactMachineMotion = cast restoredScene.machineMotion;
		if (motion == null || motion.contacts == null) throw "Authored pad surfaces must reach the exported physical scene";
		var pads = [for (entry in motion.contacts) if (StringTools.endsWith(entry.occurrence,"fingerLeft") || StringTools.endsWith(entry.occurrence,"fingerRight")) entry];
		if (pads.length != 2) throw "Both physical finger occurrences must carry their contact response";
		for (pad in pads) if (pad.surface.contactTimeConstant != 0.005 || pad.surface.contactDampingRatio != 1 ||
			pad.surface.friction[0] != 1.5 || pad.surface.frictionDimensions != 3)
			throw "Pad contact parameters must survive producer/export/decoder round trip";
		Sys.println("Gripper pads: recipes and scene round trip retain authored contact response; invalid parameters refused.");
	}
}
