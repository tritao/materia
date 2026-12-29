import materia.gear.GearInspection;
import materia.gear.GearMeasurement;
import materia.gear.GearRings;
import materia.gear.GearSpec;
import materia.gear.GearTrace;
import materia.gear.Involute;
import materia.gear.Iso1328;

class MetrologyTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float,
      b:Float, e:Float, message:String):Void check(Math.abs(a - b) <= e, '$message: $a vs $b');
  static function rejects(fn:() -> Void, message:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, message);
  }
  public static function main():Void run();
  public static function run():Void {
    final s = GearSpec(0.5, 100, 10, Involute(20 * Math.PI / 180));
    final p = s.profile();
    final control = p.rootJoinRadius() + 0.02 * (p.tipJoinRadius() - p.rootJoinRadius());
    final cfg = GearInspection(s, control);
    // Independently calculated decimal fixtures, ISO 2013 equations, NOT the 1995 tables.
    final expected = [
      5.25,
      16.339087296526,
      14.705178566873,
      6.774077427960,
      5.275,
      4.25,
      8.05221390317087129612066005718,
      5.91799969390635396648009314846,
      5.46035057165220652840003492160
    ];
    for (i in 0...expected.length) {
      near(Iso1328.tolerance(s, Iso1328.parameters[i], 5, false),
        expected[i],
        0.00001,
        'class 5 equation ${Iso1328.parameters[i]}');
    }
    near(Iso1328.tolerance(s, "fp", 1), 1.3, 1e-12, "class 1 rounding 0.1 um");
    near(Iso1328.tolerance(s, "fp", 5), 5.5, 1e-12, "class 5 rounding 0.5 um");
    near(Iso1328.tolerance(s, "Fp", 5), 16, 1e-12, "integer rounding");
    near(Iso1328.tolerance(s, "fp", 7, false), 10.5, 1e-12, "two classes double unrounded tolerance");
    check(Iso1328.grade(s, "fp", 1e6) == null, "beyond class 11 fails");
    rejects(() -> {
      Iso1328.tolerance(s, "thickness", 5);
    }, "thickness has no ISO flank class");
    rejects(() -> {
      Iso1328.grade(s, "fp", Math.NaN);
    }, "NaN cannot pass grading");
    final source = SyntheticGearRings(s, control);
    final perfect = GearMeasurement.fromRings(source, s, cfg);
    check(perfect.isoClass == 1, 'perfect gear class 1: ${perfect.warnings}');
    for (k in Iso1328.parameters) near(perfect.value(k), 0, 1e-6, 'perfect $k');
    for (w in perfect.thickness) near(w, s.pitchToothThickness(), 1e-10, "circular tooth thickness");
    final delta = Math.PI / (2 * s.teeth);
    final q = s.pitchRadius() * Math.sin(delta) / Math.cos(s.form.pressureAngle() + delta);
    final ballCentre = Math.sqrt(s.pitchRadius()
      * s.pitchRadius() + q * q + 2 * s.pitchRadius() * q * Math.sin(s.form.pressureAngle()));
    for (v in perfect.dimensionsOverBalls) {
      near(v,
        2 * ballCentre + 2 * q,
        1e-10,
        "over balls matches independent tangent-contact construction");
    }
    check(perfect.profiles.length == 200 && perfect.helices.length == 200, "every tooth and both flanks");
    final ecc = SyntheticGearRings(s, control, 0.005);
    final measured = GearMeasurement.fromRings(ecc, s, cfg);
    near(measured.value("Fr"), 10, 0.05, "actual translated involutes: Fr=2e");
    // First harmonic of index error from translation: amplitude e*rM/rb, phase flank dependent.
    for (f in 0...2) {
      final v = measured.cumulativePitch[f];
      var cs = 0.0;
      var sn = 0.0;
      var power = 0.0;
      var mean = 0.0;
      for (x in v) mean += x / v.length;
      for (t in 0...s.teeth) {
        final a = 2 * Math.PI * t / s.teeth;
        cs += (v[t] - mean) * Math.cos(a) * 2 / s.teeth;
        sn += (v[t] - mean) * Math.sin(a) * 2 / s.teeth;
      }
      for (t in 0...s.teeth) {
        power +=
          Math.pow(v[t] - mean - cs * Math.cos(2 * Math.PI * t / s.teeth) - sn * Math.sin(2 * Math.PI * t / s.teeth),
          2) / s.teeth;
      }
      near(Math.sqrt(cs * cs + sn * sn),
        5 * s.pitchRadius() / Involute.baseRadius(s),
        0.005,
        "eccentric pitch first-harmonic amplitude");
      check(Math.sqrt(power) < 0.005, "eccentric index error is once per revolution");
    }
    final sloped = SyntheticGearRings(s, control, 0, 4);
    final slope = GearMeasurement.fromRings(sloped, s, cfg);
    near(slope.value("fHalpha"), 4, 0.001, "profile slope extrapolates to tip diameter");
    near(slope.value("ffalpha"), 0, 1e-6, "linear profile has zero form");
    final twisted = SyntheticGearRings(s, control, 0, 0, 3);
    final helix = GearMeasurement.fromRings(twisted, s, cfg);
    near(helix.value("fHbeta"), 3, 1e-6, "helix slope extrapolates to full face width");
    near(helix.value("ffbeta"), 0, 1e-6, "linear helix has zero form");
    final xs = [for (i in 0...1001) i * 0.001];
    final ys = [for (x in xs) Math.cos(2 * Math.PI * x / 0.1)];
    final filtered = GearTrace.gaussian(xs, ys, 0.1);
    near(filtered[500], 0.5, 0.0002, "Gaussian passes 50% of cutoff sinusoid away from edges");
    final sparse = GearMeasurement.fromRings(SyntheticGearRings(s, control, 0, 0, 0, 10, 10), s, cfg);
    check(sparse.isoClass == null && sparse.warnings.length >= 2,
      "interpolating sparse data cannot qualify ISO assessment");
    final partial = GearMeasurement.fromRings(SliceRings(source), s, cfg);
    check(partial.overallGrade == null && partial.isoClass == null && !partial.values.exists("Fbeta"),
      "missing helix never passes as zero");
    final fine = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
    final fp = fine.profile();
    final fc = fp.rootJoinRadius() + 0.02 * (fp.tipJoinRadius() - fp.rootJoinRadius());
    final extrapolated = GearMeasurement.fromRings(SyntheticGearRings(fine, fc), fine, GearInspection(fine, fc));
    check(extrapolated.overallGrade == 1 && extrapolated.isoClass == null && extrapolated.extrapolation.length == 1,
      "fine module labelled extrapolated");
    rejects(() -> {
      GearInspection(s, s.rootRadius());
    }, "control radius below involute rejected");
    final internal = GearSpec(0.5, 240, 10, Involute(20 * Math.PI / 180), true);
    final ip = internal.profile();
    final ic = ip.rootJoinRadius() - 0.02 * (ip.rootJoinRadius() - ip.tipJoinRadius());
    final internalReport = GearMeasurement.fromRings(SyntheticGearRings(internal, ic),
      internal,
      GearInspection(internal, ic));
    check(internalReport.isoClass == 1, 'internal perfect gear class 1: ${internalReport.warnings}');
    final x = [for (i in 0...201) i / 200.0];
    final endExcess = [for (u in x) u > 0.95 ? 20.0 : 0.0];
    final excess = GearTrace(0, 0, x, endExcess, {cutoff: 0, start: 0.1, end: 0.9, slopeLength: 1});
    near(excess.total, 20, 1e-12, "end excess included outside evaluation window");
    final endRelief = [for (u in x) u > 0.95 ? -20.0 : 0.0];
    near(GearTrace(0, 0, x, endRelief, {cutoff: 0, start: 0.1, end: 0.9, slopeLength: 1}).total, 0, 1e-12,
      "end minus material may be ignored");
    rejects(() -> {
      GearMeasurement.fromRings(source, s, GearInspection(fine, fc));
    }, "wrong GearSpec settings rejected");
    rejects(() -> {
      GearTrace.gaussian([0.0, 0.0], [0.0, 0.0], 0.1);
    }, "invalid filter axis rejected");
    println('MetrologyTests: $assertions assertions passed');
  }
}

/** Independent analytic fixture: actual translated involutes, not a runout error formula. */
class SyntheticGearRings implements GearRings {
  final rr:Array<Float>;
  final zz:Array<Float>;
  final byRadius:Map<Int, Array<Float>> = [];
  public function new(final s:GearSpec,
      final control:Float,
      final eccentricity:Float = 0,
      final slope:Float = 0,
      final twist:Float = 0,
      nr:Int = 181,
      nz:Int = 181) {
    final p = s.profile();
    final lo = Math.min(p.rootJoinRadius(), p.tipJoinRadius()) + 0.00001 * s.module;
    final hi = Math.max(p.rootJoinRadius(),
      p.tipJoinRadius()) - 0.00001 * s.module;
    rr = [for (i in 0...nr) lo + (hi - lo) * i / (nr - 1)];
    zz = [for (i in 0...nz) s.faceWidth * i / (nz - 1)];
  }
  public function radii():Array<Float> return rr.copy();
  public function axialPositions():Array<Float> return zz.copy();
  public function boundaries(r:Int, z:Int):Array<Float> {
    final tau = 2 * Math.PI;
    final rb = Involute.baseRadius(s);
    if (!byRadius.exists(r)) {
      final ends:Array<Float> = [];
      for (t in 0...s.teeth) {
        for (f in 0...2) {
          final side = f == 0 ? -1 : 1;
          function point(rho:Float):Array<Float> {
            final alpha = Math.acos(rb / rho);
            final h = s.pitchToothThickness() / (2
              * s.pitchRadius()) + s.sign()
              * (Math.tan(s.form.pressureAngle()) - s.form.pressureAngle() - Math.tan(alpha) + alpha);
            // Independent of the profile interface: involute roll length from the base circle.
            function roll(radius:Float):Float return Math.sqrt(Math.max(0, radius * radius - rb * rb));
            final u = roll(rho);
            final start = roll(control);
            final tip = roll(s.tipRadius());
            final angle = Math.PI / 2 + t * tau / s.teeth
              + side * (h + slope * (u - start) / (tip - start) / 1000 / rb);
            return [rho * Math.cos(angle) + eccentricity, rho * Math.sin(angle)];
          }
          var lo = rr[r] - 2 * Math.abs(eccentricity) - 1e-10;
          var hi = rr[r] + 2 * Math.abs(eccentricity) + 1e-10;
          final iterations = eccentricity == 0 ? 0 : 42;
          for (_ in 0...iterations) {
            final mid = (lo + hi) / 2;
            final p = point(mid);
            if (Math.sqrt(p[0] * p[0] + p[1] * p[1]) < rr[r]) lo = mid;
            else hi = mid;
          }
          final p = point((lo + hi) / 2);
          var a = Math.atan2(p[1], p[0]);
          if (a < 0) a += tau;
          ends.push(a);
        }
      }
      // Pair material intervals by winding, including seam teeth.
      final spans:Array<Array<Float>> = [];
      for (t in 0...s.teeth) {
        final lo = ends[2 * t];
        final hi = ends[2 * t + 1];
        if (hi < lo) {
          spans.push([0, hi]);
          spans.push([lo, tau]);
        } else {
          spans.push([lo, hi]);
        }
      }
      spans.sort((a, b) -> a[0] < b[0] ? -1 : 1);
      final result:Array<Float> = [];
      for (a in spans) {
        result.push(a[0]);
        result.push(a[1]);
      }
      byRadius.set(r, result);
    }
    if (twist == 0) return byRadius.get(r).copy();
    final shift = twist / 1000 / rb * zz[z] / s.faceWidth;
    final spans:Array<Array<Float>> = [];
    // Reassemble seam interval before rotating.
    final v = byRadius.get(r).copy();
    if (v[0] == 0 && v[v.length - 1] == tau) {
      v.shift();
      v.pop();
      final first = v.shift();
      if (first != null) v.push(first + tau);
    }
    for (i in 0...(v.length / 2).toInt()) {
      final lo = (v[2 * i] + shift) % tau;
      final hi = (v[2 * i + 1] + shift) % tau;
      if (hi < lo) {
        spans.push([0, hi]);
        spans.push([lo, tau]);
      } else {
        spans.push([lo, hi]);
      }
    }
    spans.sort((a, b) -> a[0] < b[0] ? -1 : 1);
    final result:Array<Float> = [];
    for (a in spans) {
      result.push(a[0]);
      result.push(a[1]);
    }
    return result;
  }
}
class SliceRings implements GearRings {
  final src:GearRings;
  public function new(src:GearRings) this.src = src;
  public function radii():Array<Float> return src.radii();
  public function axialPositions():Array<Float> return [5.0];
  public function boundaries(r:Int, z:Int):Array<Float> return src.boundaries(r, 0);
}
