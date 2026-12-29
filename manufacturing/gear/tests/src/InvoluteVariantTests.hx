import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobCheck;
import materia.gear.Involute;
import materia.gear.StrainWaveInput;
import materia.gear.StrainWavePair;
import materia.gear.TipRelief;

/** Involute variants: shortened addendum, profile shift beyond one module, tip relief. */
class InvoluteVariantTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, tolerance:Float,
      message:String):Void check(Math.isFinite(a) && Math.abs(a - b) <= tolerance, '$message: $a versus $b');
  static function rejects(f:() -> Void, fragment:String):Void {
    var error = "";
    try f() catch (e:Exception) error = '$e';
    check(error.contains(fragment), 'expected "$fragment", got "$error"');
  }

  public static function run():Void {
    final a = 20 * Math.PI / 180;
    final m = 0.3;
    final base = GearSpec(m, 200, 8, Involute(a));
    // Defaults are the full-depth form.
    near(Involute(a, 1.0).addendum(m), m, 0, "default addendum");
    // A shortened tooth lowers the tip circle only; the root, the rack and the flank are those of the full tooth.
    final short = GearSpec(m, 200, 8, Involute(a, 0.7));
    near(short.tipRadius(), 30 + 0.7 * m, 1e-12, "shortened tip radius");
    near(short.rootRadius(), base.rootRadius(), 0, "shortened root radius");
    final rb = base.profile();
    final rs = short.profile();
    near(rs.flankAtRadius(rb.rootJoinRadius() + 0.1).x, rb.flankAtRadius(rb.rootJoinRadius() + 0.1).x, 1e-12,
      "shortened flank is the full flank");
    check(HobCheck.problem(short) == null, "shortened tooth is hobbable");
    // Profile shift beyond one module (the old bound) builds, thickens the tooth and moves the circles out.
    final shifted = GearSpec(m, 200, 8, Involute(a, 0.7), false, 1.5);
    near(shifted.tipRadius(), 30 + 2.2 * m, 1e-12, "shifted tip radius");
    near(shifted.pitchToothThickness(), Math.PI * m / 2 + 2 * 1.5 * m * Math.tan(a), 1e-12, "shifted thickness");
    rejects(() -> GearSpec(m, 200, 8, Involute(a), false, 2.0), "profile shift");
    rejects(() -> Involute(a, 0), "addendum factor");
    rejects(() -> TipRelief(0, 0.1), "amount");
    rejects(() -> TipRelief(0.01, 0), "length");
    // Tip relief: no change below its start, `amount` at the tip circle, smooth tip rounding, derivative consistent.
    for (internal in [false, true]) {
      final teeth = internal ? 202 : 200;
      final sign = internal ? -1.0 : 1.0;
      final relief = TipRelief(0.02, 0.12, 1.0);
      final plain = GearSpec(m, teeth, 8, Involute(a), internal);
      final cut = GearSpec(m, teeth, 8, Involute(a, 1.0, relief), internal);
      final pp = plain.profile();
      final pc = cut.profile();
      final tip = plain.tipRadius();
      final start = tip - sign * 0.12;
      near(pc.flankAtRadius(start - sign * 0.01).x, pp.flankAtRadius(start - sign * 0.01).x, 1e-12,
        "no relief below the start");
      // Removal along the normal at radius r is (half-angle difference) * base radius.
      final rbase = Involute.baseRadius(plain);
      final r = tip - sign * 0.04;
      near((pp.halfAngleAt(r) - pc.halfAngleAt(r)) * rbase, relief.removal(0.12 - 0.04), 1e-12,
        "relief removed along the normal");
      near((pp.halfAngleAt(tip) - pc.halfAngleAt(tip)) * rbase, 0.02, 1e-12, "relief amount at the tip circle");
      // The flank derivative matches finite differences of the flank, and the tip rounding is tangent to the flank.
      for (t in [0.2, 0.6, 0.95]) {
        final h = 1e-6;
        final p0 = pc.flank(t);
        final d = pc.flankDerivative(t);
        final rr = p0.norm();
        final q1 = pc.flankAtRadius(rr + h);
        final q0 = pc.flankAtRadius(rr - h);
        near((q1.x - q0.x) / (2 * h), d.x, 1e-6, "relief flank derivative x");
        near((q1.y - q0.y) / (2 * h), d.y, 1e-6, "relief flank derivative y");
      }
      final end = pc.flank(1);
      final tf = pc.tipFillet(0);
      final td = pc.tipDerivative(0);
      final fd = pc.flankDerivative(1);
      near(end.x, tf.x, 1e-12, "tip rounding meets the relieved flank x");
      near(end.y, tf.y, 1e-12, "tip rounding meets the relieved flank y");
      final cross = (td.x * fd.y - td.y * fd.x) / (td.norm() * fd.norm());
      near(cross, 0, 1e-9, "tip rounding is tangent to the relieved flank");
    }
    // The relieved flank is hobbable, and its rack is the straight 20 degree flank below the relief.
    final relieved = GearSpec(m, 200, 8, Involute(a, 0.8, TipRelief(0.02, 0.12)));
    check(HobCheck.problem(relieved) == null, "relieved tooth is hobbable");
    final rack = ConjugateRack.of(relieved.profile(), 256);
    final flank = rack.flankSamples();
    final slope = -Math.tan(a);
    final first = flank[0];
    near(flank[(flank.length / 2).toInt()].x - first.x, slope * (flank[(flank.length / 2).toInt()].y - first.y), 1e-9,
      "rack flank straight 20 degrees below the relief");
    // Strain-wave inputs carry the variant; the default input builds the default tooth.
    final input = StrainWaveInput({
      name: "v",
      form: "involute",
      module: m,
      flexTeeth: 200,
      circularTeeth: 202,
      kappa: 1,
      cam: "cosine",
      pressureAngle: a,
      addendumFactor: 0.7,
      profileShift: 0.5,
      tipRelief: TipRelief(0.01, 0.1)
    });
    final pair = StrainWavePair(input);
    near(pair.flex.tipRadius(), 30 + 1.2 * m, 1e-12, "pair flexspline tip radius");
    near(pair.circularTipRadius(), 30.3 - m, 1e-12, "nominal circular-spline tip stays full depth for an involute");
    rejects(() -> StrainWaveInput({
      name: "x",
      form: "double-circular-arc",
      module: 0.5,
      flexTeeth: 100,
      circularTeeth: 102,
      kappa: 1,
      cam: "cosine",
      addendumFactor: 0.7
    }), "own tooth height");
    println('InvoluteVariantTests: $assertions assertions passed');
  }
}
