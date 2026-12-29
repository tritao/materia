package materia.machine.process.pressbrake;

import std.Int64;

/** Fresh measured speed and position must remain inside their bands during a neutral hold. */
class PressRamStandstill {
  var sequence:Null<Int64> = null;
  var stamp:Null<Float> = null;
  var since:Null<Float> = null;
  var anchor:Float = 0;

  public function new(final speedMmPerSecond:Float, final seconds:Float, final positionMm:Float) {
    for (value in [speedMmPerSecond, seconds, positionMm]) {
      if (!Math.isFinite(value) || value <= 0) throw "Ram standstill needs positive finite measured limits";
    }
  }

  public function update(nextSequence:Int64, time:Float, position:Float, velocity:Float, neutral:Bool):Bool {
    for (value in [time, position, velocity]) {
      if (!Math.isFinite(value))
        throw "Ram standstill needs finite measurements";
    }
    final prevSeq = sequence;
    final prevStamp = stamp;
    final fresh = (prevSeq == null || Int64.compare(nextSequence, prevSeq) > 0) && (prevStamp == null
      || time > prevStamp);
    if (fresh) {
      sequence = nextSequence;
      stamp = time;
    }
    if (!fresh || !neutral || Math.abs(velocity) > speedMmPerSecond) {
      since = null;
      return false;
    }
    final started = since;
    if (started == null || Math.abs(position - anchor) > positionMm) {
      since = time;
      anchor = position;
      return false;
    }
    return time - started >= seconds;
  }

  public function reset():Void {
    sequence = null;
    stamp = null;
    since = null;
  }
}
