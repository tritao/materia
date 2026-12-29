import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMargins;
import materia.collision.native.NativeCollisionWorld;
import materia.spatial.Transform3;

/** A cup allowance must not admit a nearby carrier bar or another non-contact tool member. */
class BendingStockClearanceChecks {
  public static function main():Void run();

  public static function run():Void {
    BendingSupportClearanceChecks.run();
    final tool = BendingVacuumTool().build(materia.machine.robotics.RobotFlange(50));
    final contacts = BendingStockClearance.contacts(tool);
    if (contacts.length != 4 || contacts.contains("bar") || !contacts.contains("cup1"))
      throw "Stock clearance must use the mounted tool's typed suction facets";
    for (described in [false, true]) {
      for (barGap in [0.0026, 0.01]) {
        final scene = CollisionDescription(0.005);
        final carrier = scene.addBody("tool", 0, false);
        final cup = scene.addObject("cup", carrier, Transform3(0, 0, 0.002 + BendingVacuumTool.HOLD_GAP_METRES),
          CollisionGeometry.Box(0.005, 0.005, 0.002));
        final bar = scene.addObject("bar", carrier, Transform3(0, 0, barGap + 0.002),
          CollisionGeometry.Box(0.02, 0.02, 0.002));
        scene.setObjectRule(cup, bar, materia.collision.CollisionPairRule.Allow,
          materia.collision.CollisionPairStatus.Rigid);
        final stock = scene.addFixed("stock", Transform3(0, 0, -0.001),
          CollisionGeometry.Box(0.1, 0.1, 0.001), 2);
        if (described) BendingStockClearance.describe(scene, [stock], [cup]);
        final world = NativeCollisionWorld();
        final build = scene.build(world);
        defer world.dispose();
        if (!described) BendingStockClearance.apply(world, [build.objects[stock]], [build.objects[cup]]);
        final hit = world.violation(CollisionMargins(3, 0.005));
        if (barGap < 0.005) {
          if (hit == null || (hit.a != build.objects[bar] && hit.b != build.objects[bar]) || hit.required != 0.005)
            throw 'A 2.6 mm bar gap must be rejected at the 5 mm air margin despite a valid cup: described=$described bar=${build.objects[bar]} hit=${hit == null ? "null" : hit.a + "/" + hit.b + " distance=" + hit.distance + " required=" + hit.required}';
        } else if (hit != null) throw "A clear bar and a cup at its nominal gap must pass";
      }
    }
    println("Bending stock clearance passed: cup allowance preserves bar clearance in both collision consumers");
  }
}
