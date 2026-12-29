import materia.cad.modeling.Vector;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.kinematics.KinematicSnapshot;
import materia.machine.pressbrake.planning.ConvexPrism;
import materia.machine.pressbrake.planning.PressCollisionBody;
import materia.machine.pressbrake.planning.PressCollisionOwner;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Endpoints and a clear robot do not prove clearance of the complete carried material. */
class BendingCarriedClearanceChecks {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function box(wall:Int, centre:Vec3):PressCollisionBody {
    final x = centre.x * 1000;
    final y = centre.y * 1000;
    final z = centre.z * 1000;
    return PressCollisionBody(SheetWall(wall), [
      ConvexPrism('wall-$wall', [
        Vector(x - 10, y - 10, z - 10),
        Vector(x + 10, y - 10, z - 10),
        Vector(x + 10, y + 10, z - 10),
        Vector(x - 10, y + 10, z - 10)
      ], Vector(0, 0, 20))
    ], 0);
  }

  public static function main():Void run();

  public static function run():Void {
    checks = 0;
    final source = CobotArm(Reach1300, BendingVacuumTool());
    final robot = BendingRobotGeometry(source);
    final arm = robot.arm;
    final start = source.ready();
    final finish = start.copy();
    finish[0] += 0.2;
    final middle = [for (i in 0...start.length)(start[i] + finish[i]) / 2];
    function carrier(q:Array<Float>):Transform3 {
      final snapshot = KinematicSnapshot.of(arm.stateOf(q));
      return snapshot.bodyPose(arm.model.bodyIndex(arm.flangeLink));
    }
    final first = carrier(start);
    final mid = carrier(middle);
    final root = first.translation().add(Vec3(0, 0, 2));
    final branch = first.translation().add(Vec3(2, 0, 2));
    final crossing = mid.transformPointVec(first.inverse().transformPointVec(branch));
    final fixture = CollisionDescription();
    fixture.addFixed("extraction-obstacle", Transform3(crossing.x, crossing.y, crossing.z),
      CollisionGeometry.Box(0.005, 0.005, 0.005), 1);
    final stock = [box(1, root), box(2, branch)];
    final carried = BendingReachClearance.carrying(arm, start, Transform3.identity(), [], stock, fixture);
    {
      defer carried.dispose();
      check(carried.violation(start) == null, "complete stock clears the extraction start");
      check(carried.violation(finish) == null, "complete stock clears the extraction end");
      final hit = carried.violation(middle);
      check(hit != null && hit.contains("SheetWall(2)") && hit.contains("extraction-obstacle"),
        "a non-root sheet wall hits while the mounted arm and tool remain clear");
      check(!carried.edgeClear(start, finish),
        "continuous certification rejects the carried-wall crossing between clear endpoints");
    }
    final fixed = BendingReachClearance(arm, start, Transform3.identity(), [], stock, {fixtures: fixture});
    {
      defer fixed.dispose();
      check(fixed.edgeClear(start, finish), "a fixture-held sheet stays fixed for released-tool checks");
    }
    final missingWall = BendingReachClearance.carrying(arm, start, Transform3.identity(), [], [stock[0]], fixture);
    {
      defer missingWall.dispose();
      check(missingWall.edgeClear(start, finish),
        "the obstruction is on the other wall, so checking only the root misses it");
    }
    final free = BendingReachClearance.carrying(arm, start, Transform3.identity(), [], stock);
    {
      defer free.dispose();
      check(free.edgeClear(start, finish), "complete carried material certifies when the obstacle is removed");
    }
    final blocked = CollisionDescription();
    blocked.addFixed("material-overlap", Transform3(branch.x, branch.y, branch.z),
      CollisionGeometry.Box(0.005, 0.005, 0.005), 1);
    final fixedPose = BendingHandlingReach.solveFixed(arm, start, arm.tcpPose(start), {
      rootFromPress: Transform3.identity(),
      press: [],
      stock: stock,
      fixtures: blocked
    });
    check(fixedPose.length == start.length,
      "released-tool pose selection permits a fixture-held sheet away from the tool");
    var refused = false;
    try BendingHandlingReach.solveFixed(arm, start, arm.tcpPose(start), {
      rootFromPress: Transform3.identity(),
      press: [],
      stock: stock,
      fixtures: blocked
    }, {
      preferUnwound: false,
      stockCarried: true
    })
    catch (failure:materia.material.sheetmetal.SheetDiagnosis) {
      final detail = failure.toString();
      refused = detail.contains("SheetWall(2)") && detail.contains("material-overlap");
    }
    check(refused,
      "carried pose selection rejects an otherwise reachable target whose other sheet wall overlaps a fixture");
    var emptyRejected = false;
    try {
      final empty = BendingReachClearance.carrying(arm, start, Transform3.identity(), [],
        [PressCollisionBody(SheetWall(1), [], 0)]);
      empty.dispose();
    } catch (failure:Exception) emptyRejected = '$failure'.contains("no material pieces");
    check(emptyRejected, "an empty material decomposition cannot certify carried stock");
    println('Bending carried clearance checks passed ($checks assertions)');
  }
}
