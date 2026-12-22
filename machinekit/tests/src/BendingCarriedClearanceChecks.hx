import cadkit.modeling.Vector;
import collisionkit.CollisionDescription;
import collisionkit.CollisionGeometry;
import kinematicskit.KinematicSnapshot;
import machinekit.pressbrake.planning.ConvexPrism;
import machinekit.pressbrake.planning.PressCollisionBody;
import machinekit.pressbrake.planning.PressCollisionOwner;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import robotkit.kinematics.RobotKinematics;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Endpoints and a clear robot do not prove clearance of the complete carried material. */
class BendingCarriedClearanceChecks {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function box(wall:Int, centre:Vec3):PressCollisionBody {
    var x = centre.x * 1000, y = centre.y * 1000, z = centre.z * 1000;
    return new PressCollisionBody(SheetWall(wall), [
      new ConvexPrism('wall-$wall', [
        new Vector(x - 10, y - 10, z - 10),
        new Vector(x + 10, y - 10, z - 10),
        new Vector(x + 10, y + 10, z - 10),
        new Vector(x - 10, y + 10, z - 10)
      ], new Vector(0, 0, 20))
    ], 0);
  }

  public static function main():Void run();

  public static function run():Void {
    checks = 0;
    var source = new CobotArm(Reach1300, new BendingVacuumTool());
    var robot = new BendingRobotGeometry(source), arm = robot.arm;
    var start = source.ready(), finish = start.copy();
    finish[0] += 0.2;
    var middle = [for (i in 0...start.length)(start[i] + finish[i]) / 2];
    function carrier(q:Array<Float>):Transform3 {
      var snapshot = KinematicSnapshot.of(arm.stateOf(q));
      return snapshot.bodyPose(arm.model.bodyIndex(arm.flangeLink));
    }
    var first = carrier(start), mid = carrier(middle);
    var root = first.translation().add(new Vec3(0, 0, 2));
    var branch = first.translation().add(new Vec3(2, 0, 2));
    var crossing = mid.transformPointVec(first.inverse().transformPointVec(branch));
    var fixture = new CollisionDescription();
    fixture.addFixed("extraction-obstacle", new Transform3(crossing.x, crossing.y, crossing.z),
      CollisionGeometry.Box(0.005, 0.005, 0.005), 1);
    var stock = [box(1, root), box(2, branch)];
    var carried = BendingReachClearance.carrying(arm, start, Transform3.identity(), [], stock, fixture);
    try {
      check(carried.violation(start) == null, "complete stock clears the extraction start");
      check(carried.violation(finish) == null, "complete stock clears the extraction end");
      var hit = carried.violation(middle);
      check(hit != null && hit.indexOf("SheetWall(2)") >= 0 && hit.indexOf("extraction-obstacle") >= 0,
        "a non-root sheet wall hits while the mounted arm and tool remain clear");
      check(!carried.edgeClear(start, finish),
        "continuous certification rejects the carried-wall crossing between clear endpoints");
    } catch (error:Dynamic) {
      carried.dispose();
      throw error;
    }
    carried.dispose();
    var fixed = new BendingReachClearance(arm, start, Transform3.identity(), [], stock, fixture);
    try check(fixed.edgeClear(start, finish), "a fixture-held sheet stays fixed for released-tool checks")
    catch (error:Dynamic) {
      fixed.dispose();
      throw error;
    }
    fixed.dispose();
    var missingWall = BendingReachClearance.carrying(arm, start, Transform3.identity(), [], [stock[0]], fixture);
    try check(missingWall.edgeClear(start, finish),
      "the obstruction is on the other wall, so checking only the root misses it")
    catch (error:Dynamic) {
      missingWall.dispose();
      throw error;
    }
    missingWall.dispose();
    var free = BendingReachClearance.carrying(arm, start, Transform3.identity(), [], stock);
    try check(free.edgeClear(start, finish), "complete carried material certifies when the obstacle is removed")
    catch (error:Dynamic) {
      free.dispose();
      throw error;
    }
    free.dispose();
    var blocked = new CollisionDescription();
    blocked.addFixed("material-overlap", new Transform3(branch.x, branch.y, branch.z),
      CollisionGeometry.Box(0.005, 0.005, 0.005), 1);
    var fixedPose = BendingHandlingReach.solveFixed(arm, start, arm.tcpPose(start), Transform3.identity(), [], stock,
      blocked);
    check(fixedPose.length == start.length,
      "released-tool pose selection permits a fixture-held sheet away from the tool");
    var refused = false;
    try BendingHandlingReach.solveFixed(arm, start, arm.tcpPose(start), Transform3.identity(), [], stock, blocked,
      false,
      null, true)
    catch (failure:cadkit.sheetmetal.SheetDiagnosis) {
      var detail = failure.toString();
      refused = detail.indexOf("SheetWall(2)") >= 0 && detail.indexOf("material-overlap") >= 0;
    }
    check(refused,
      "carried pose selection rejects an otherwise reachable target whose other sheet wall overlaps a fixture");
    var emptyRejected = false;
    try {
      var empty = BendingReachClearance.carrying(arm, start, Transform3.identity(), [],
        [new PressCollisionBody(SheetWall(1), [], 0)]);
      empty.dispose();
    } catch (failure:Dynamic) emptyRejected = '$failure'.indexOf("no material pieces") >= 0;
    check(emptyRejected, "an empty material decomposition cannot certify carried stock");
    println('Bending carried clearance checks passed ($checks assertions)');
  }
}
