import collisionkit.CollisionDescription;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.native.NativeCollisionWorld;
import robotkit.simulation.SimulatedSuctionTool;
import spatialkit.Transform3;

/** A cup allowance must not admit a nearby carrier bar or another non-contact tool member. */
class BendingStockClearanceChecks {
  public static function main():Void run();

  public static function run():Void {
    BendingSupportClearanceChecks.run();
    var tool = new BendingVacuumTool().build(new machinekit.robotics.RobotFlange(50));
    var contacts = BendingStockClearance.contacts(tool);
    if (contacts.length != 4 || contacts.indexOf("bar") >= 0 || contacts.indexOf("cup1") < 0)
      throw "Stock clearance must use the mounted tool's typed suction facets";
    for (described in [false, true]) for (barGap in [0.0026, 0.01]) {
      var scene = new CollisionDescription(0.005), carrier = scene.addBody("tool", 0, false);
      var cup = scene.addObject("cup", carrier, new Transform3(0, 0, 0.002 + SimulatedSuctionTool.CLEARANCE),
        CollisionGeometry.Box(0.005, 0.005, 0.002));
      var bar = scene.addObject("bar", carrier, new Transform3(0, 0, barGap + 0.002),
        CollisionGeometry.Box(0.02, 0.02, 0.002));
      scene.setObjectRule(cup, bar, collisionkit.CollisionPairRule.Allow, collisionkit.CollisionPairStatus.Rigid);
      var stock = scene.addFixed("stock", new Transform3(0, 0, -0.001),
        CollisionGeometry.Box(0.1, 0.1, 0.001), 2);
      if (described) BendingStockClearance.describe(scene, [stock], [cup]);
      var world = new NativeCollisionWorld(), build = scene.build(world);
      try {
        if (!described) BendingStockClearance.apply(world, [build.objects[stock]], [build.objects[cup]]);
        var hit = world.violation(new CollisionMargins(3, 0.005));
        if (barGap < 0.005) {
          if (hit == null || (hit.a != build.objects[bar] && hit.b != build.objects[bar]) || hit.required != 0.005)
            throw 'A 2.6 mm bar gap must be rejected at the 5 mm air margin despite a valid cup: described=$described bar=${build.objects[bar]} hit=${hit == null ? "null" : hit.a + "/" + hit.b + " distance=" + hit.distance + " required=" + hit.required}';
        } else if (hit != null) throw "A clear bar and a cup at its nominal gap must pass";
      } catch (failure:Exception) {
        world.dispose();
        throw failure;
      }
      world.dispose();
    }
    println("Bending stock clearance passed: cup allowance preserves bar clearance in both collision consumers");
  }
}
