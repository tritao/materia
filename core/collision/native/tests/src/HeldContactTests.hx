import materia.collision.CollisionDescription;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.spatial.Transform3;

class HeldContactTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function dense(d:CollisionDescription, body:Int, contacts:Array<Int>, margin:Float):Void {
    for (other in -1...d.bodies.length) {
      if (other != body) d.setBodyRule(body, other, Check, Checked);
    }
    for (i in 0...d.objects.length) {
      if (d.objects[i].body == body) {
        for (j in 0...d.objects.length) {
          if (d.objects[j].body != body) {
            final contact = contacts.contains(j);
            d.setObjectRule(i, j, contact ? Allow : Check, contact ? ProcessContact : Checked);
            if (contact) d.setObjectMargins(i, j, margin, margin);
          }
        }
      }
    }
  }

  public static function run():Void {
    final source = CollisionDescription(0.001);
    final held = source.addBody("panel", 0, false);
    final fixture = source.addBody("fixture", 0, true);
    final inside = [];
    final outside = [];
    for (i in 0...50) {
      inside.push(source.addObject('piece$i', held, Transform3.fromTranslation(i * 0.02, 0, 0),
        Sphere(0.002)));
    }
    for (i in 0...200) {
      outside.push(source.addObject('fixture$i', fixture, Transform3.fromTranslation(i * 0.02, 0.015,
        0), Sphere(0.002)));
    }
    outside.push(source.addObject("world", -1, Transform3.fromTranslation(0.1, 0.02, 0), Sphere(0.002)));
    source.setBodyRule(held, fixture, Allow, Rigid);
    source.setObjectRule(inside[1], outside[1], Allow, Adjacent);
    source.setObjectRule(inside[2], outside[2], Touch, DeclaredContact);
    source.setObjectMargins(inside[0], outside[0], 0.02, 0.01);
    final sparse = source.copy();
    for (contacts in [[outside[0], outside[0]], [outside[3]], []]) {
      final reference = source.copy();
      dense(reference, held, contacts, 0.003);
      sparse.setHeldContacts(held, contacts, Allow, ProcessContact, 0.003);
      check(sparse.objectRules.length <= 152,
        "Held contact policy must stay proportional to authored/contact pairs, not every hull pair");
      final a = NativeCollisionWorld();
      final b = NativeCollisionWorld();
      defer {
        a.dispose();
        b.dispose();
      }
      final first = sparse.build(a);
      final second = reference.build(b);
      for (i in inside) {
        for (j in outside) {
          check(a.pairStatus(first.objects[i], first.objects[j]) == b.pairStatus(second.objects[i], second.objects[j]),
            "Sparse held rules must revoke authored structural/process exemptions exactly like dense rules");
          check(sparse.marginBetweenObjects(i, j) == reference.marginBetweenObjects(i, j)
            && sparse.marginBetweenObjects(i, j, true) == reference.marginBetweenObjects(i, j, true),
            "Replacing contacts must restore authored air/contact margins, including duplicate contact ids");
        }
      }
      final av = a.colliding(0.02);
      final bv = b.colliding(0.02);
      check(av.length == bv.length, "Sparse and dense held policies must return identical native collision sets");
      for (i in 0...av.length) {
        check(av[i].a == bv[i].a && av[i].b == bv[i].b,
          "Sparse/dense native object identities must agree");
      }
    }
    println("Held contact policy: compact compound rules match dense native statuses, collisions and replaced/duplicate contact margins.");
  }
}
