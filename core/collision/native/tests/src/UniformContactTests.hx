import materia.collision.CollisionDescription;
import materia.collision.UniformContactPolicy;
import materia.collision.native.NativeCollisionWorld;
import materia.spatial.Transform3;

class UniformContactTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run():Void {
    final source = CollisionDescription(0.003);
    final panel = source.addBody("panel", 4, false);
    final support = source.addBody("support", 0, true);
    final tool = source.addBody("tool", 2, false);
    final other = source.addBody("other", 0, true);
    source.setGroupMargins(0, 2, 0.004, 0.002);
    source.setGroupMargins(4, 2, 0.005, 0.006);
    final panels = [];
    final supports = [];
    for (i in 0...60) {
      panels.push(source.addObject('panel$i', panel, Transform3.fromTranslation(i * 0.02, 0, 0),
        Box(0.004, 0.004, 0.004), {inflation: 0, source: "fixture", member: "panel"}));
    }
    for (i in 0...32) {
      supports.push(source.addObject('support$i', support, Transform3.fromTranslation(i * 0.02, 0.008,
        0), Box(0.004, 0.004, 0.004), {
          inflation: 0,
          source: "fixture",
          member: "support"
        }));
    }
    final cup = source.addObject("cup", tool, Transform3.fromTranslation(0, 0, 0.008), Box(0.004, 0.004, 0.004),
      {inflation: 0, source: "fixture", member: "cup"});
    source.addObject("frame", tool, Transform3.fromTranslation(0.2, 0, 0.012), Box(0.004, 0.004, 0.004),
      {inflation: 0, source: "fixture", member: "frame"});
    final obstacle = source.addObject("obstacle", other, Transform3.fromTranslation(0.4, 0.03, 0), Sphere(0.002),
      {inflation: 0, source: "fixture", member: "obstacle"});
    final split = [];
    for (i in 0...2) {
      final body = source.addBody('split$i', 2, false);
      split.push(source.addObject('split$i', body, Transform3.fromTranslation(i * 0.1, 0, 0.1), Sphere(0.002),
        {inflation: 0, source: "fixture", member: "split"}));
    }
    source.setObjectMargins(panels[0], obstacle, 0.011, 0.012);
    source.setObjectRule(panels[0], supports[0], Check, Checked);
    source.setObjectMargins(panels[0], supports[0], 0.01, 0.008);
    source.setObjectRule(panels[1], cup, Allow, DeclaredContact);
    source.setObjectMargins(panels[1], cup, 0.007, 0.009);
    final dense = source.copy();
    final compact = source.copy();
    final policy = UniformContactPolicy(compact);
    check(!policy.pair("missing", "panel", Touch, DeclaredContact), "Absent optional members must not mutate a query");
    for (i in panels) {
      for (j in supports) {
        dense.setObjectRule(i, j, Touch, DeclaredContact);
        dense.setObjectMargins(i, j, 0, 0);
      }
    }
    for (i in panels) {
      dense.setObjectRule(i, cup, Touch, ProcessContact);
      dense.setObjectMargins(i, cup, 0, 0);
    }
    for (i in panels) {
      for (j in split) {
        dense.setObjectRule(i, j, Touch, ProcessContact);
        dense.setObjectMargins(i, j, 0, 0);
      }
    }
    dense.setObjectRule(panels[0], supports[0], Check, Checked);
    dense.setObjectMargins(panels[0], supports[0], 0.01, 0.008);
    dense.setObjectRule(panels[1], cup, Allow, DeclaredContact);
    dense.setObjectMargins(panels[1], cup, 0.007, 0.009);
    policy.pair("panel", "support", Touch, DeclaredContact);
    policy.pair("cup", "panel", Touch, ProcessContact);
    policy.pair("split", "panel", Touch, ProcessContact);
    check(compact.objectRules.length == 3 * panels.length + 1,
      "Shared/spanning members need exact exceptions; whole-body compounds stay compact");
    for (i in 0...source.objects.length) {
      for (j in i + 1...source.objects.length) {
        check(compact.marginBetweenObjects(i, j) == dense.marginBetweenObjects(i, j)
          && compact.marginBetweenObjects(i, j, true) == dense.marginBetweenObjects(i, j, true),
          "Private interface rows must preserve every original/unrelated air and contact margin");
      }
    }
    final a = NativeCollisionWorld();
    final b = NativeCollisionWorld();
    {
      defer {
        a.dispose();
        b.dispose();
      }
      final first = compact.build(a);
      final second = dense.build(b);
      for (i in 0...source.objects.length) {
        for (j in i + 1...source.objects.length) {
          check(a.pairStatus(first.objects[i], first.objects[j]) == b.pairStatus(second.objects[i], second.objects[j]),
            "Compacted body interfaces must match dense native pair policy, including unrequested tool members");
        }
      }
      final av = a.violation(compact.margins);
      final bv = b.violation(dense.margins);
      check(av != null && bv != null && av.a == bv.a && av.b == bv.b && av.required == bv.required,
        "Uniform defaults and authored overrides must yield identical native violations");
    }
    println("Uniform query contacts: compound compression, shared-body fallback and unchanged unrelated native rules/margins passed.");
  }
}
