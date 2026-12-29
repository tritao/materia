package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Grip position in wall-local mm on one material face; wall ownership is explicit. */
class SheetGrip {
  /** In-plane rotation about the outward stock normal, in radians. */
  public final rotation:Float;

  public function new(public final wall:Int, public final center:Vec2, public final faceA:Bool, rotation:Float = 0) {
    if (wall <= 0) throw SheetDiagnosis("press.grip", "A grip needs an authored wall and finite local center");
    if (!Math.isFinite(rotation)) {
      throw SheetDiagnosis("press.grip-rotation",
        "Grip rotation must be finite radians");
    }
    this.rotation = rotation;
  }

  /** The grip frame follows wall FK; its normal always points away from stock material. */
  public function frame(sheet:Sheet, pose:PressSheetPose):Location return pose.wall(wall).compose(localFrame(sheet));

  /** Stock-local contact geometry, shared by table pickup and press targets. */
  public function localFrame(sheet:Sheet):Location return Location(Plane(Vector(center.x,
    center.y,
    faceA ? 0 : -sheet.thickness()),
    Vector(Math.cos(rotation), (faceA ? 1 : -1) * Math.sin(rotation), 0),
    faceA ? Vector.Z() : Vector.Z().scale(-1)));
}
