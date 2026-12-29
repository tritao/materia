package materia.stock.hobbing;

/** An exact master-phase crossing and its engagement window (seconds).
    A window may straddle many controller ticks. center may lie outside the
    requested run when an already engaged edge crosses a run boundary. */
class GashPass {
  public function new(public final gash:Int, public final pass:Int, public final start:Float, public final center:Float,
      public final end:Float) {
    if (gash < 0 || pass < 0 || !Math.isFinite(start)
      || !Math.isFinite(center) || !Math.isFinite(end) || start >= end) {
      throw "invalid gash pass";
    }
  }
  /** Constant-speed events come from integer phase indices, never tick accumulation. */
  public static function constantSpeed(gashes:Int, rpm:Float, duration:Float, halfAngle:Float):Array<GashPass> {
    if (gashes < 2
      || !Math.isFinite(rpm) || rpm <= 0 || !Math.isFinite(duration) || duration <= 0 || !Math.isFinite(halfAngle)
      || halfAngle <= 0 || halfAngle >= Math.PI) {
      throw "invalid constant-speed gash schedule";
    }
    final omega = rpm * 2 * Math.PI / 60;
    final step = 2 * Math.PI / gashes;
    if (!Math.isFinite(omega) || !Math.isFinite(duration * omega)
      || duration * omega / step > 1999000) {
      throw "gash schedule exceeds finite phase limit";
    }
    final first = Math.floor(-halfAngle / step);
    final last = Math.ceil((duration * omega + halfAngle) / step);
    if (last - first > 2000000) throw "gash schedule exceeds two million passes";
    final result:Array<GashPass> = [];
    for (k in first...last + 1) {
      final center = k * step / omega;
      final start = Math.max(0, (k * step - halfAngle) / omega);
      final end = Math.min(duration,
        (k * step + halfAngle) / omega);
      if (start >= end) continue;
      var gash = (-k) % gashes;
      if (gash < 0) gash += gashes;
      result.push(GashPass(gash, k - first, start, center, end));
    }
    return result;
  }
  /** Exact phase crossings under piecewise-linear master interpolation. */
  public static function fromMotion(motion:HobbingMotion, gashes:Int, halfAngle:Float):Array<GashPass> {
    if (gashes < 2
      || !Math.isFinite(halfAngle) || halfAngle <= 0 || halfAngle >= Math.PI) {
      throw "invalid gash schedule";
    }
    final frames = motion.samples();
    final start = frames[0];
    final end = frames[frames.length - 1];
    final step = 2 * Math.PI / gashes;
    if (Math.abs(start.axes.b / step) > 1000000000 || Math.abs(end.axes.b / step) > 1000000000
      || (end.axes.b - start.axes.b) / step > 1999000) {
      throw "master phase outside scheduling limits";
    }
    motion.timeAtMaster(start.axes.b);
    final first = Math.floor((start.axes.b - halfAngle) / step);
    final last = Math.ceil((end.axes.b + halfAngle) / step);
    final result:Array<GashPass> = [];
    for (k in first...last + 1) {
      final t0 = Math.max(start.time, motion.timeAtMaster(k * step - halfAngle));
      final t1 = Math.min(end.time, motion.timeAtMaster(k * step + halfAngle));
      if (t0 >= t1) continue;
      var gash = (-k) % gashes;
      if (gash < 0) gash += gashes;
      result.push(GashPass(gash, k - first, t0, motion.timeAtMaster(k * step), t1));
    }
    return result;
  }
}
