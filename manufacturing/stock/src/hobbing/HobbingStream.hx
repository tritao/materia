package materia.stock.hobbing;

import materia.stock.ring.RingStock;

/** Bounded measured-motion window. Finishes each complete gash window exactly once,
    retaining the bracketing controller samples until all overlapping windows are cut. */
class HobbingStream {
  public private(set) var passes:Int = 0;
  public private(set) var poses:Int = 0;
  public private(set) var peakFrames:Int = 0;
  public private(set) var lastTime:Float = 0;
  final frames:Array<HobbingKeyframe> = [];
  public var onPass:Null<(GashPass, HobbingAxes, HobbingAxes) -> Void> = null;
  var next:Int = 0;
  var first:Int = 0;
  var initialized = false;
  var finished = false;
  public function new(public final stock:RingStock, public final sweep:HobbingSweep, public final halfAngle:Float) {
    if (!Math.isFinite(halfAngle) || halfAngle <= 0 || halfAngle >= Math.PI) throw "Invalid streaming gash window";
  }
  public function push(time:Float, axes:HobbingAxes):Void {
    if (finished) throw "Hobbing stream is finished";
    if (frames.length > 0) {
      final last = frames[frames.length - 1];
      if (time <= last.time) throw "Hobbing sample clock must increase";
      if (axes.b < last.axes.b - 1e-8) throw "Hob master reversed during the cut";
      if (axes.b <= last.axes.b + 1e-12) {
        // A stopped spindle has no phase crossings. Retain its latest pose before it starts.
        if (!initialized) {
          frames[frames.length - 1] = HobbingKeyframe(time, axes);
          lastTime = time;
          return;
        }
        return;
      }
    }
    frames.push(HobbingKeyframe(time, axes));
    lastTime = time;
    peakFrames = Math.max(peakFrames, frames.length).toInt();
    if (frames.length > 20000) throw "Hobbing measured window exceeds allocation budget";
    if (frames.length < 2) return;
    final step = 2 * Math.PI / sweep.hob.gashes;
    if (!initialized) {
      first = Math.floor((frames[0].axes.b - halfAngle) / step);
      next = first;
      initialized = true;
    }
    drain(false);
  }
  public function finish():Void {
    if (finished) return;
    if (frames.length >= 2 && initialized) drain(true);
    finished = true;
  }
  function drain(finalWindow:Bool):Void {
    final step = 2 * Math.PI / sweep.hob.gashes;
    final last = frames[frames.length - 1];
    final motion = HobbingMotion(frames);
    final endK = finalWindow
      ? Math.ceil((last.axes.b + halfAngle) / step) : Math.floor((last.axes.b - halfAngle) / step);
    while (next <= endK) {
      final phase = next * step;
      final start = Math.max(frames[0].time, motion.timeAtMaster(phase - halfAngle));
      final end = Math.min(last.time, motion.timeAtMaster(phase + halfAngle));
      if (start < end) {
        var gash = (-next) % sweep.hob.gashes;
        if (gash < 0) gash += sweep.hob.gashes;
        final pass = GashPass(gash, next - first, start, motion.timeAtMaster(phase), end);
        poses += sweep.cutPass(stock, motion.at, pass, sweep.tolerance / 16, 0.001, motion.times());
        passes++;
        if (onPass != null) onPass(pass, motion.at(start), motion.at(end));
      }
      next++;
    }
    final keep = next * step - halfAngle;
    while (frames.length > 2 && frames[1].axes.b < keep) frames.shift();
  }
}
