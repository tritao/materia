package machinekit.pressbrake.planning;

import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.Sheet;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

/** Grip position in wall-local mm on one material face; wall ownership is explicit. */
class SheetGrip {
  public final wall:Int;
  public final center:Vec2;
  public final faceA:Bool;
  /** In-plane rotation about the outward stock normal, in radians. */
  public final rotation:Float;

  public function new(wall:Int, center:Vec2, faceA:Bool, rotation:Float = 0) {
    if (wall <= 0) throw new SheetDiagnosis("press.grip", "A grip needs an authored wall and finite local center");
    if (!Math.isFinite(rotation)) {
      throw new SheetDiagnosis("press.grip-rotation",
        "Grip rotation must be finite radians");
    }
    this.wall = wall;
    this.center = center;
    this.faceA = faceA;
    this.rotation = rotation;
  }

  /** The grip frame follows wall FK; its normal always points away from stock material. */
  public function frame(sheet:Sheet, pose:PressSheetPose):Location return pose.wall(wall).compose(localFrame(sheet));

  /** Stock-local contact geometry, shared by table pickup and press targets. */
  public function localFrame(sheet:Sheet):Location return new Location(new Plane(new Vector(center.x,
    center.y,
    faceA ? 0 : -sheet.thickness()),
    new Vector(Math.cos(rotation), (faceA ? 1 : -1) * Math.sin(rotation), 0),
    faceA ? Vector.Z() : Vector.Z().scale(-1)));
}
