package machinekit.pressbrake;

import machinekit.pressbrake.planning.PressGeometrySource;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.project.SceneArtifact.SceneArtifactPressBrakeStep;

/** Settings of a hosted press program that are not facts of the press itself. */
typedef PressBrakeControlSettings = {
	var positionToleranceMm:Float;
	var requestTimeoutSeconds:Float;
	/** Explicit simulation unloading criterion, not a chamber-pressure measurement. */
	var releaseTravelMm:Float;
	var releaseClosingForceN:Float;
	@:optional var extraction:materia.project.SceneArtifact.SceneArtifactPressExtraction;
}

/** A press cabinet's program record; its joint and switch roles are the press's own datums. */
class PressBrakeControlRecord {
	/** `prefix` is the press's occurrence path in the cell, such as "press/". */
	public static function of(source:PressGeometrySource, prefix:String, controllerId:String,
			steps:Array<SceneArtifactPressBrakeStep>, settings:PressBrakeControlSettings):SceneArtifactPressBrake {
		var datums = source.pressGeometryDatums(), gaugeR = datums.gaugeRJoint;
		if (datums.fingerSwitches.length != 2) throw "A press program needs both finger registration switches";
		return {
			controllerId: controllerId, ramJoint: prefix + datums.ramJoint, depthAxis: prefix + datums.depthJoint,
			gaugeX: prefix + datums.gaugeXJoint, gaugeR: gaugeR == null ? null : prefix + gaugeR,
			topSwitch: prefix + datums.topSwitch, fingerSwitches: [for (id in datums.fingerSwitches) prefix + id],
			steps: steps, positionToleranceMm: settings.positionToleranceMm,
			requestTimeoutSeconds: settings.requestTimeoutSeconds, releaseTravelMm: settings.releaseTravelMm,
			releaseClosingForceN: settings.releaseClosingForceN, extraction: settings.extraction
		};
	}
}
