package machinekit.pressbrake.planning;

import cadkit.modeling.Location;
import cadkit.modeling.Vector;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Local collision material placed by the assembly's compiled forward kinematics. */
class PressMachineMember {
  public final id:String;
  final solids:Array<ConvexPrism>;
  var lastPose:Null<Location> = null;
  var lastBody:Null<PressCollisionBody> = null;
  final poseAt:(Float, Float, Float, Float) -> Location;

  public function new(id:String, pieces:ReadonlyArray<ConvexPrism>, poseAt:(Float, Float, Float, Float) -> Location) {
    if (id == null || id == "" || poseAt == null || pieces == null || pieces.length == 0) {
      throw new SheetDiagnosis("press.machine-volume",
        "Machine material needs an identity, kinematics and nonempty pieces");
    }
    for (piece in pieces) {
      if (piece == null) {
        throw new SheetDiagnosis("press.machine-volume",
          "Machine material has a null piece",
          [id]);
      }
    }
    this.id = id;
    this.poseAt = poseAt;
    solids = pieces.copy();
  }

  public function at(ramTravel:Float, gaugeX:Float, gaugeR:Float, depthTravel:Float = 0):PressCollisionBody {
    var pose = poseAt(ramTravel, gaugeX, gaugeR, depthTravel);
    var cachedBody = lastBody, cachedPose = lastPose;
    if (cachedBody != null && cachedPose != null) {
      if (pose == cachedPose) return cachedBody;
      if (same(pose.plane.origin, cachedPose.plane.origin) && same(pose.plane.xDirection, cachedPose.plane.xDirection)
        && same(pose.plane.normal, cachedPose.plane.normal)) {
        return cachedBody;
      }
    }
    var body = new PressCollisionBody(MachineMember(id), [for (piece in solids) piece.placed(pose)], 0);
    lastPose = pose;
    lastBody = body;
    return body;
  }

  static function same(a:Vector, b:Vector):Bool return a.x == b.x && a.y == b.y && a.z == b.z;
}
