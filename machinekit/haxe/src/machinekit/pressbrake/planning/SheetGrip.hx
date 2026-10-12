package machinekit.pressbrake.planning;

import cadkit.sheetmetal.Point2;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.Sheet;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;

/** A grip belongs to authored wall material, at wall-local coordinates on one stock face. */
class SheetGrip {
	public final wall:Int;
	public final center:Point2;
	public final faceA:Bool;
	/** In-plane rotation about the outward stock normal, in radians. */
	public final rotation:Float;
	public function new(wall:Int, center:Point2, faceA:Bool, rotation:Float = 0) {
		if (wall <= 0 || center == null)
			throw new SheetDiagnosis("press.grip", "A grip needs an authored wall and finite local center");
		if (!Math.isFinite(rotation))
			throw new SheetDiagnosis("press.grip-rotation", "Grip rotation must be finite radians");
		this.wall = wall; this.center = center; this.faceA = faceA; this.rotation = rotation;
	}
	/** The grip frame follows wall FK; its normal always points away from stock material. */
	public function frame(sheet:Sheet, pose:PressSheetPose):Location
		return pose.wall(wall).compose(localFrame(sheet));

	/** Stock-local contact geometry, shared by table pickup and press targets. */
	public function localFrame(sheet:Sheet):Location
		return new Location(new Plane(new Vector(center.x,center.y,faceA ? 0 : -sheet.thickness()),
			new Vector(Math.cos(rotation), (faceA ? 1 : -1) * Math.sin(rotation), 0),
			faceA ? Vector.Z() : Vector.Z().scale(-1)));
}
