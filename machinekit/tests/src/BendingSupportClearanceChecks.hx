import collisionkit.CollisionDescription;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.native.NativeCollisionWorld;
import spatialkit.Transform3;

/** Only declared cups working at the selected support top get the existing contact margin. */
class BendingSupportClearanceChecks {
  public static function main():Void run();

  public static function run():Void {
    for (test in [
      {cupGap: 0.0024, column: false, barGap: 0.01, working: true, expected: "clear"},
      {cupGap: 0.0024, column: false, barGap: 0.0026, working: true, expected: "bar"},
      {cupGap: 0.0024, column: true, barGap: 0.01, working: true, expected: "cup"},
      {cupGap: 0.0002, column: false, barGap: 0.01, working: true, expected: "cup"},
      {cupGap: -0.0001, column: false, barGap: 0.01, working: true, expected: "cup"},
      {cupGap: 0.0024, column: false, barGap: 0.01, working: false, expected: "cup"}
    ]) {
      var scene = new CollisionDescription(0.005), tool = scene.addBody("tool", 0, false);
      var cup = scene.addObject("cup", tool, new Transform3(test.column ? 0.3 : 0, 0, 0.002 + test.cupGap),
        CollisionGeometry.Box(0.005, 0.005, 0.002));
      var bar = scene.addObject("bar", tool, new Transform3(0, 0, 0.002 + test.barGap),
        CollisionGeometry.Box(0.02, 0.02, 0.002));
      scene.setObjectRule(cup, bar, collisionkit.CollisionPairRule.Allow, collisionkit.CollisionPairStatus.Rigid);
      scene.addFixed("stand/top", new Transform3(0, 0, -0.001), CollisionGeometry.Box(0.1, 0.1, 0.001), 1);
      scene.addFixed("stand/column", new Transform3(0.3, 0, -0.001),
        CollisionGeometry.Box(0.02, 0.02, 0.001), 1);
      if (test.working) BendingSupportClearance.describe(scene, "stand/top", [cup]);
      var world = new NativeCollisionWorld(), build = scene.build(world);
      try {
        var hit = world.violation(new CollisionMargins(2, 0.005));
        if (test.expected == "clear") {
          if (hit != null) throw "Declared cup working above its support top must clear";
        } else {
          var wanted = test.expected == "bar" ? build.objects[bar] : build.objects[cup];
          var margin = test.expected == "bar" || test.column || !test.working ? 0.005
            : robotkit.collision.CollisionClearance.CONTACT_MARGIN;
          if (hit == null || (hit.a != wanted && hit.b != wanted) || hit.required != margin)
            throw 'Support working policy lost its selected member or margin: cupGap=${test.cupGap} column=${test.column} barGap=${test.barGap} working=${test.working} expected=${test.expected}';
        }
      } catch (error:Exception) {
        world.dispose();
        throw error;
      }
      world.dispose();
    }
    println("Support working-contact checks passed: selected cup/top only; bars, columns, air and real interference retained");
  }
}
