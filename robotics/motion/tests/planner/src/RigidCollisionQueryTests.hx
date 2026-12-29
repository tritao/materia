import materia.collision.CollisionDescription;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.kinematics.ModelBodies;
import materia.collision.native.NativeCollisionWorld;
import materia.kinematics.JointKind;
import materia.kinematics.KinematicModelBuilder;
import materia.kinematics.KinematicState;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.RigidCollisionQuery;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class RigidCollisionQueryTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run():Void {
    for (scenario in [
      "clear",
      "overlap",
      "wall",
      "world-rule",
      "margin",
      "rule",
      "groups",
      "rigid-compound",
      "compound-override",
      "compound-external"
    ]) {
      final builder = KinematicModelBuilder();
      final base = builder.addBody("base");
      final slider = builder.addBody("slider");
      builder.addJoint("slide", JointKind.Prismatic, base, slider, Transform3.identity(), Transform3.identity(), {
        axis: Vec3(1, 0, 0),
        lower: -2,
        upper: 2
      });
      final model = builder.build();
      final source = CollisionDescription(0.005);
      final mapping = ModelBodies.describe(source, model, "rigid-query", 0, KinematicState(model, [-0.5]), "start",
        true);
      final a = mapping.carry(slider, "a", 1);
      final b = mapping.carry(slider, "b", scenario == "groups" ? 2 : 1);
      if (scenario == "groups") source.setGroupMargins(1, 0, 0.03, 0.03);
      final first = source.addObject("part-a", a, Transform3.identity(), Sphere(0.02));
      final second = source.addObject("part-b", b,
        Transform3.fromTranslation(0, scenario == "overlap" ? 0.03 : 0.05, 0),
        Sphere(0.02));
      if (scenario == "rigid-compound" || scenario == "compound-override" || scenario == "compound-external")
        source.setBodyRule(a, b, CollisionPairRule.Allow, CollisionPairStatus.Rigid);
      if (scenario == "compound-override") {
        source.setObjectRule(first, second, CollisionPairRule.Check, CollisionPairStatus.Checked);
        source.setObjectMargins(first, second, 0.011, 0.011);
      }
      var carrierObject = -1;
      if (scenario == "compound-external") {
        carrierObject = source.addObject("carrier-material", mapping.bodies[slider],
          Transform3.identity(), Sphere(0.02));
      }
      if (scenario == "rule") {
        source.setObjectRule(first, second, CollisionPairRule.Allow,
          CollisionPairStatus.ProcessContact);
      }
      if (scenario == "margin") source.setObjectMargins(first, second, 0.011, 0.011);
      if (scenario == "world-rule") {
        source.setBodyRule(mapping.bodies[slider], -1, CollisionPairRule.Allow, CollisionPairStatus.ProcessContact);
        source.addObject("world-wall", -1, Transform3.identity(), Box(0.01, 0.01, 0.2));
      }
      if (scenario == "wall") source.addFixed("wall", Transform3.identity(), Box(0.01, 0.01, 0.2), 0);
      mapping.declare();
      final query = RigidCollisionQuery.project(source, mapping);
      final live = mapping.copyForDescription(query);
      final world = NativeCollisionWorld();
      defer world.dispose();
      final build = query.build(world);
      final space = CollisionPlannerSpace(query, build, live, query.margins);
      check(source.objects[first].body != source.objects[second].body,
        "Projection must preserve the original transfer-capable description");
      check((query.objects[first].body == query.objects[second].body) == (scenario != "groups"),
        "Only equivalent margins may share a rigid query body");
      check(query.objects[first].member == source.objects[first].member,
        "Projection must retain physical member identity");
      if (scenario == "compound-external") {
        check(query.objects[first].body != query.objects[carrierObject].body
          && query.objectRules.length == 0,
          "A qualified compound must stay distinct from colliding carrier material without dense shape exceptions");
      }
      if (scenario == "overlap" || scenario == "margin" || scenario == "compound-override"
        || scenario == "compound-external") {
        check(space.invalid([-0.5]) != null, "Rigid internal/external penetration must still refuse a point");
        check(space.lastViolation != null, "Invalid point must record lastViolation");
      } else {
        check(space.invalid([-0.5]) == null, "Valid rigid reference must remain clear");
        final clear = space.edgesClear([-0.5, 0.5], 1)[0];
        check(clear == (scenario != "wall" && scenario != "world-rule"),
          "Projection must preserve swept external obstacle refusal");
        if (!clear) {
          check(space.blockedState != null && space.lastViolation != null,
            "Blocked edge must record blockedState and lastViolation");
        }
        if (scenario == "clear") {
          check(space.queries == 1, "Rigid internal clearance must not force global-motion subdivision");
          check(world.pairStatus(build.objects[first], build.objects[second]) == CollisionPairStatus.Checked,
            "Rigid internal clearance must remain checked, not exempted");
        }
        if (scenario == "rigid-compound") {
          check(world.pairStatus(build.objects[first],
            build.objects[second]) == CollisionPairStatus.Rigid,
            "Qualified fixed payload children must retain their rigid policy after projection");
        }
        if (scenario == "rule") {
          check(world.pairStatus(build.objects[first],
            build.objects[second]) == CollisionPairStatus.ProcessContact,
            "Authored process-contact status must survive projection");
        }
      }
    }
    println("Rigid collision projection: internal checks, external sweep refusal and authored rules/margins passed.");
  }
}
