package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Local collision material placed by the assembly's compiled forward kinematics. */
class PressMachineMember {
  final solids:Array<ConvexPrism>;
  var lastPose:Null<Location> = null;
  var lastBody:Null<PressCollisionBody> = null;

  public function new(public final id:String, pieces:ReadonlyArray<ConvexPrism>,
      final poseAt:(Float, Float, Float, Float) -> Location) {
    if (id == null || id == "" || poseAt == null || pieces == null || pieces.length == 0) {
      throw SheetDiagnosis("press.machine-volume",
        "Machine material needs an identity, kinematics and nonempty pieces");
    }
    for (piece in pieces) {
      if (piece == null) {
        throw SheetDiagnosis("press.machine-volume",
          "Machine material has a null piece",
          [id]);
      }
    }
    solids = pieces.copy();
  }

  public function at(ramTravel:Float, gaugeX:Float, gaugeR:Float, depthTravel:Float = 0):PressCollisionBody {
    final pose = poseAt(ramTravel, gaugeX, gaugeR, depthTravel);
    final cachedBody = lastBody;
    final cachedPose = lastPose;
    if (cachedBody != null && cachedPose != null) {
      if (pose == cachedPose) return cachedBody;
      if (same(pose.plane.origin, cachedPose.plane.origin) && same(pose.plane.xDirection, cachedPose.plane.xDirection)
        && same(pose.plane.normal, cachedPose.plane.normal)) {
        return cachedBody;
      }
    }
    final body = PressCollisionBody(MachineMember(id), [for (piece in solids) piece.placed(pose)], 0);
    lastPose = pose;
    lastBody = body;
    return body;
  }

  static function same(a:Vector, b:Vector):Bool return a.x == b.x && a.y == b.y && a.z == b.z;
}
