import materia.gear.ConjugateRack;
import materia.gear.GearEvaluationRange;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.spatial.Vec2;

class GeometryTests {
  static var assertions = 0;
  static var rackError = 0.0;
  static var envelopeError = 0.0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, tolerance:Float,
      message:String):Void check(Math.isFinite(a) && Math.abs(a - b) <= tolerance,
    '$message: $a versus $b (tol $tolerance)');
  static function rejects(f:() -> Void, fragment:String):Void {
    var error = "";
    try f() catch (e:Exception) error = '$e';
    check(error.contains(fragment), 'expected "$fragment", got "$error"');
  }
  static function parallel(a:Vec2, b:Vec2, message:String):Void {
    final cross = (a.x * b.y - a.y * b.x) / (a.norm() * b.norm());
    near(cross, 0, 1e-7, message);
  }
  static function tangentCircle(p:Vec2):Vec2 return Vec2(p.y, -p.x);

  static function profileChecks(spec:GearSpec):Void {
    final profile = spec.profile();
    final rack = ConjugateRack.of(profile);
    final root = profile.rootFillet(1);
    final rootJoin = profile.rootFillet(0);
    near(root.norm(), spec.rootRadius(), 1e-11, "root circle");
    near(rootJoin.distanceTo(profile.flank(0)), 0, 1e-11, "root/involute continuity");
    parallel(profile.rootDerivative(0), profile.flankDerivative(0), "root/involute tangency");
    parallel(profile.rootDerivative(1), tangentCircle(root), "root circle tangency");
    final tip = profile.tipFillet(1);
    final tipJoin = profile.tipFillet(0);
    final h = 1e-6;
    near(tip.norm(), spec.tipRadius(), 1e-11, "tip circle");
    near(tipJoin.distanceTo(profile.flank(1)), 0, 1e-11, "tip/involute continuity");

    parallel(profile.tipDerivative(0), profile.flankDerivative(1), "tip/involute tangency");
    parallel(profile.tipDerivative(1), tangentCircle(tip), "tip circle tangency");
    for (i in 1...100) {
      final t = i / 100;
      final p = profile.rootFillet(t);
      final d = profile.rootDerivative(t);
      final before = profile.rootFillet(t - h);
      final after = profile.rootFillet(t + h);
      near(d.x, (after.x - before.x) / (2 * h), 2e-8, "root derivative X");
      near(d.y, (after.y - before.y) / (2 * h), 2e-8, "root derivative Y");
      check(spec.sign() * (p.norm() - root.norm()) > 0,
        'fillet leaves root: internal=${spec.internal}, shift=${spec.profileShift}, module=${spec.module}, t=$t, r=${p.norm()}, root=${root.norm()}');
    }
    for (p in rack.flankSamples()) {
      final expected = Math.PI * spec.module / 4 - p.y * Math.tan(spec.form.pressureAngle());
      rackError = Math.max(rackError, Math.abs(p.x - expected));
      near(p.x, expected, 1e-9, "numerical envelope is a straight basic rack");
    }
    // Recover the cutter-tip circle independently of the original profile's corner centre.
    final rho = spec.cutterTipRadius;
    final alpha = spec.form.pressureAngle();
    final cx = Math.PI
      * spec.module / 4 + 1.25 * spec.module * Math.tan(alpha) + rho * (1 / Math.cos(alpha) - Math.tan(alpha));
    final cy = -1.25 * spec.module + rho;
    for (p in rack.cornerSamples()) {
      near(Vec2(p.x - cx, p.y - cy).norm(),
        rho,
        1e-9,
        "recovered rounded cutter tip");
    }
    final points = rack.flankSamples();
    final ymin = points[0].y;
    final ymax = points[points.length - 1].y;
    // Heights between samples test interpolation and the independently derived closed-form oracle.
    for (i in 0...101) {
      final y = ymin + (ymax - ymin) * (i + 0.37) / 101;
      final p = rack.envelopeAt(spec, y);
      final r = p.norm();
      final alphaR = Math.acos(Involute.baseRadius(spec) / r);
      final expectedAngle = spec.pitchToothThickness()
        / spec.pitchDiameter() + spec.sign() * (Math.tan(alpha) - alpha - Math.tan(alphaR) + alphaR);
      final oracle = Vec2(r * Math.sin(expectedAngle), r * Math.cos(expectedAngle));
      envelopeError = Math.max(envelopeError, p.distanceTo(oracle));
      near(p.distanceTo(oracle), 0, 1e-6, "rack re-envelope against independent involute");
    }
    final rootSamples = rack.rootSamples();
    near(rootSamples[rootSamples.length - 1].y,
      spec.module,
      1e-10,
      'recovered rack root height: internal=${spec.internal}, shift=${spec.profileShift}, m=${spec.module}');
    for (p in rootSamples) check(p.x > 0, "rack root blend leaves a gear tip land");
    final outline = profile.outline(64);
    check(outline.length > 100, "complete tooth outline includes lands and fillets");
    near(outline[0].distanceTo(outline[outline.length - 1]), 0, 0, "closed outline");
    for (p in outline) {
      check(Math.isFinite(p.x) && Math.isFinite(p.y), "finite outline point");
      check(Math.abs(Math.atan2(p.x, p.y)) <= Math.PI / spec.teeth + 1e-12, "outline stays within one pitch");
    }
    final range = spec.evaluationRange();
    near(range.radiusMin, Math.min(profile.rootJoinRadius(), profile.tipJoinRadius()), 1e-12, "default radial range");
    near(range.axialMax, spec.faceWidth, 0, "default axial range");
    rejects(() -> {
      profile.flankAtRadius(Involute.baseRadius(spec) * 0.99);
    }, "outside");
    rejects(() -> {
      profile.rootFillet(Math.NaN);
    }, "parameter");
    rejects(() -> {
      rack.flankAt(ymax + 1);
    }, "outside");
  }

  static function hobChecks():Void {
    final alpha = 20 * Math.PI / 180;
    final profile = (GearSpec(0.3, 200, 8, Involute(alpha))).profile();
    final rack = ConjugateRack.of(profile);
    for (starts in [1, 2, 3]) {
      for (rake in [0.0, 0.12, -0.12]) {
        final hob = HobDesign(rack, starts, 32, 12, rake);
        final dp = 32 - 2 * 1.25 * 0.3;
        near(hob.pitchDiameter, dp, 1e-10, "hob pitch diameter from cutter addendum");
        near(Math.sin(hob.leadAngle), 0.3 * starts / dp, 1e-13, "normal module lead angle");
        near(hob.axialPitch, Math.PI * 0.3 / Math.cos(hob.leadAngle), 1e-13, "axial pitch");
        near(Math.tan(hob.leadAngle), hob.lead / (Math.PI * dp), 1e-13, "lead helix cross-check");
        for (gash in 0...hob.gashes) {
          for (thread in 0...starts) {
            final region = hob.rakeFaceRegion(gash, thread);
            final nextTurn = hob.rakeFaceRegion(gash, thread, 1);
            final phase = 2 * Math.PI * gash / hob.gashes;
            final cs = Math.cos(phase);
            final sn = Math.sin(phase);
            var maxRadius = 0.0;
            for (i in 0...region.length) {
              final p = region[i];
              final x = cs * p.x + sn * p.y;
              final y = -sn * p.x + cs * p.y;
              final radius = Math.sqrt(p.x * p.x + p.y * p.y);
              maxRadius = Math.max(maxRadius, radius);
              near(Math.sin(rake) * x + Math.cos(rake) * y, 16 * Math.sin(rake), 1e-11, "edge lies in rake plane");
              check(radius <= 16 + 1e-11, "hob edge stays inside OD");
              near(nextTurn[i].z - p.z, hob.lead, 1e-12, "thread turn spacing");
            }
            near(maxRadius, 16, 1e-11, "cutting edge reaches outside circle");
            final behind = 0.1;
            final back = hob.relievedFaceRegion(gash, thread, 0, behind, 0.05);
            for (i in 0...region.length) {
              final before = region[i];
              final after = back[i];
              final radius = Math.sqrt(after.x * after.x + after.y * after.y);
              final rotated = phase - behind;
              final x = Math.cos(rotated) * after.x + Math.sin(rotated) * after.y;
              final y = -Math.sin(rotated) * after.x + Math.cos(rotated) * after.y;
              near(Math.sin(rake) * x + Math.cos(rake) * y,
                16 * Math.sin(rake),
                1e-11,
                "relieved section stays planar at rake offset");
              check(radius <= Math.sqrt(before.x * before.x + before.y * before.y) + 1e-12
                && radius >= dp / 2 - hob.rootHeight - 1e-12,
                "relief stays behind edge and above root");
              final a0 = Math.atan2(-sn * before.x + cs * before.y, cs * before.x + sn * before.y);
              final a1 = Math.atan2(-sn * after.x + cs * after.y, cs * after.x + sn * after.y);
              near(after.z - before.z, hob.lead * (a1 - a0) / (2 * Math.PI), 1e-12,
                "backing follows the generating helix");
            }
            near(region[0].x, region[region.length - 1].x, 0, "closed rake region X");
            near(region[0].z, region[region.length - 1].z, 0, "closed rake region Z");
          }
        }
        final first = hob.rakeFaceRegion(0);
        final second = hob.rakeFaceRegion(1);
        near(second[0].z - first[0].z, hob.lead / hob.gashes, 1e-12, "gash helical phasing");
        if (starts > 1) {
          final thread1 = hob.rakeFaceRegion(0, 1);
          near(thread1[0].z - first[0].z, hob.axialPitch, 1e-12, "start spacing");
        }
      }
    }
    rejects(() -> {
      HobDesign(rack, 0, 32, 12);
    }, "positive starts");
    rejects(() -> {
      HobDesign(rack, 1, 0.8, 12);
    }, "pitch diameter");
    rejects(() -> {
      HobDesign(rack, 1, 32, 12, Math.NaN);
    }, "rake");
    rejects(() -> {
      HobDesign(rack, 1, 32, 12, 0, 10);
    }, "outside");
    rejects(() -> {
      HobDesign(rack, 1, 32, 12).rakeFaceRegion(12);
    }, "index");
  }

  public static function run():Void {
    final alpha = 20 * Math.PI / 180;
    for (internal in [false, true]) {
      for (shift in [-0.2, 0.0, 0.3]) {
        profileChecks(GearSpec(0.3, internal ? 240 : 200, 8, Involute(alpha), internal, shift));
        profileChecks(GearSpec(1, internal ? 240 : 40, 10, Involute(alpha), internal, shift));
      }
    }
    profileChecks(GearSpec(0.5, 100, 15, Involute(alpha)));
    profileChecks(GearSpec(0.3, 200, 8, Involute(25 * Math.PI / 180), false, 0, {cutterTipRadius: 0.075}));
    profileChecks(GearSpec(0.3, 202, 8, Involute(alpha), true));
    rejects(() -> {
      (GearSpec(1, 40, 10, Involute(alpha), true)).profile();
    }, "internal rack-limit root");
    // The same recovered rack must generate a different tooth count and profile shift.
    final source = GearSpec(0.3, 200, 8, Involute(alpha));
    final common = ConjugateRack.of(source.profile());
    for (internal in [false, true]) {
      final target = GearSpec(0.3, 240, 8, Involute(alpha), internal, 0.1);
      final tooth = target.profile();
      final points = common.flankSamples();
      for (i in 1...50) {
        final y = points[0].y + (points[points.length - 1].y - points[0].y) * i / 50;
        final p = common.envelopeAt(target, y);
        near(p.distanceTo(tooth.flankAtRadius(p.norm())), 0, 1e-6, "common rack generates another gear");
      }
    }
    final sharp = (GearSpec(0.3, 200, 8, Involute(alpha), false, 0, {tipFilletRadius: 0})).profile();
    final sharpRack = ConjugateRack.of(sharp);
    final sharpRoot = sharpRack.rootSamples();
    near(sharpRoot[sharpRoot.length - 1].y, 0.3, 1e-10, "sharp tip normal cone gives full rack height");
    near(HobDesign(sharpRack, 1, 32, 12).rootHeight, 0.3, 1e-10, "sharp tip hob root height");
    final folded = ConjugateRack.of((GearSpec(0.3, 202, 8, Involute(alpha), true)).profile());
    check(folded.hasRootFold, "internal tip rounding exposes a folded conjugate cutter root");
    rejects(() -> {
      HobDesign(folded, 1, 32, 12);
    }, "cutter root folds");
    hobChecks();
    rejects(() -> {
      (GearSpec(1, 8, 8, Involute(alpha))).profile();
    }, "undercut");
    rejects(() -> {
      GearSpec(1, 40, 10, Involute(alpha), false, Math.NaN);
    }, "shift");
    rejects(() -> {
      GearSpec(1, 40, 10, Involute(alpha), false, 0, {cutterTipRadius: -1});
    }, "cutter tip");
    rejects(() -> {
      GearSpec(1, 40, 10, Involute(alpha), false, 0, {tipFilletRadius: -1});
    }, "tip fillet");
    final range = GearEvaluationRange(29.9, 30.1, 0.4, 7.6);
    final spec = GearSpec(0.3, 200, 8, Involute(alpha), false, 0, {evaluation: range});
    near(spec.evaluationRange().axialMin, 0.4, 0, "explicit evaluation range");
    rejects(() -> {
      GearSpec(0.3,
        200, 8, Involute(alpha), false, 0, {evaluation: GearEvaluationRange(29.9, 30.1, 0, 9)}).evaluationRange();
    }, "evaluation window");
    println('GeometryTests: $assertions assertions passed; rack error $rackError mm; re-envelope error $envelopeError mm');
  }
}
