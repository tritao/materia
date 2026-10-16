package machinekit.pressbrake;

import haxe.Int64;

/** Fresh measured speed and position must remain inside their bands during a neutral hold. */
class PressRamStandstill {
	final speedMmPerSecond:Float;
	final seconds:Float;
	final positionMm:Float;
	var sequence:Null<Int64>;
	var stamp:Null<Float>;
	var since:Null<Float>;
	var anchor:Float = 0;

	public function new(speedMmPerSecond:Float, seconds:Float, positionMm:Float) {
		for (value in [speedMmPerSecond, seconds, positionMm])
			if (!Math.isFinite(value) || value <= 0) throw "Ram standstill needs positive finite measured limits";
		this.speedMmPerSecond = speedMmPerSecond; this.seconds = seconds; this.positionMm = positionMm;
	}

	public function update(nextSequence:Int64, time:Float, position:Float, velocity:Float, neutral:Bool):Bool {
		for (value in [time, position, velocity]) if (!Math.isFinite(value)) throw "Ram standstill needs finite measurements";
		var fresh = (sequence == null || Int64.compare(nextSequence, sequence) > 0) && (stamp == null || time > stamp);
		if (fresh) { sequence = nextSequence; stamp = time; }
		if (!fresh || !neutral || Math.abs(velocity) > speedMmPerSecond) { since = null; return false; }
		if (since == null || Math.abs(position - anchor) > positionMm) { since = time; anchor = position; return false; }
		return time - since >= seconds;
	}

	public function reset():Void { sequence = null; stamp = null; since = null; }
}
