package machinekit.pressbrake;

import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetState;
import cadkit.sheetmetal.SheetDiagnosis;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.LoadedSheetMotion;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressSheetPose;
import machinekit.pressbrake.planning.SheetGrip;
import processkit.tool.BendFollowTarget;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;

/** The checked grip follows sheet FK at the measured ram position, independent of cycle timing. */
class PressBendFollowTarget implements BendFollowTarget {
	final sheet:Sheet;
	final grip:SheetGrip;
	final motion:LoadedSheetMotion;
	final openGapMm:Float;
	final baseFromPress:Transform3;
	final gripFromTcp:Transform3;

	/** Placements use metres; the authored press and its ram input use millimetres. */
	public function new(sheet:Sheet, initial:SheetState, setup:BendSetupResult, grip:SheetGrip,
			press:PressGeometry, baseFromPress:Transform3, gripFromTcp:Transform3) {
		if (sheet == null || initial == null || setup == null || grip == null || press == null
			|| baseFromPress == null || gripFromTcp == null)
			throw new SheetDiagnosis("press.follow-target", "Bend following needs stock, setup, grip and explicit reference frames");
		this.sheet = sheet.copy();
		this.sheet.wall(grip.wall);
		this.grip = grip;
		this.baseFromPress = baseFromPress;
		this.gripFromTcp = gripFromTcp;
		var station = press.station(setup.station);
		openGapMm = station.openTipHeight - station.dieTopHeight;
		motion = new LoadedSheetMotion(this.sheet, initial, setup.bend, setup.process,
			press.installedStation(setup.station).processTooling(), station, setup.orientation);
	}

	public function atRamPosition(ramPositionMm:Float):Transform3 {
		var depth = ramPositionMm - openGapMm;
		// Subtracting the open gap can lose a few ulps at either exact contact endpoint.
		if (Math.abs(depth - motion.contactDepth) <= 1e-9) depth = motion.contactDepth;
		if (Math.abs(depth - motion.loadedDepth) <= 1e-9) depth = motion.loadedDepth;
		return atPose(sheet, motion.atDepth(depth), grip, baseFromPress, gripFromTcp);
	}

	/** Canonical sampled and live targets share the same grip frame and unit conversion. */
	public static function atPose(sheet:Sheet, pose:PressSheetPose, grip:SheetGrip,
			baseFromPress:Transform3, gripFromTcp:Transform3):Transform3 {
		var plane = grip.frame(sheet, pose).plane;
		var x = plane.xDirection, y = plane.yDirection, z = plane.normal, p = plane.origin;
		var pressFromGrip = new Transform3(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
			Quat.fromRotationMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
		return baseFromPress.compose(pressFromGrip).compose(gripFromTcp);
	}
}
