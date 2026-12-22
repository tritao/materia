import machinekit.process.pressbrake.PressRamStandstill;
import std.Int64;

class PressRamStandstillTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function sample(measured:PressRamStandstill, sequence:Int, seconds:Float, position:Float = 82.0,
      velocity:Float = 0.0, neutral:Bool = true):Bool
    return measured.update(Int64.ofInt(sequence), seconds, position, velocity, neutral);

  static function rejects(work:Void->Void, message:String):Void {
    var rejected = false;
    try work() catch (_:Exception) rejected = true;
    check(rejected, message);
  }

  public static function main():Void run();

  public static function run():Void {
    assertions = 0;
    var measured = new PressRamStandstill(0.1, 0.02, 0.05);
    check(!sample(measured, 1, 0, 82, 0, false), "a non-neutral command cannot establish hold readiness");
    check(!sample(measured, 2, 0.01), "the first neutral sample starts the dwell");
    check(!sample(measured, 3, 0.02), "one stationary interval is shorter than the dwell");
    check(sample(measured, 4, 0.04), "fresh neutral measurements establish standstill after the dwell");
    check(!sample(measured, 4, 0.05), "re-reading one measurement removes readiness");
    check(!sample(measured, 5, 0.06), "freshness loss restarts the dwell");
    check(sample(measured, 6, 0.09), "a complete new dwell can establish readiness again");
    check(!sample(measured, 3, 0.10), "a regressed sequence cannot establish standstill");
    check(!sample(measured, 4, 0.13), "replayed sequences stay below the high-water mark");
    check(!sample(measured, 7, 0.14), "a genuinely new observation starts a new dwell");
    check(sample(measured, 8, 0.17), "new observations can recover after rejected replay");
    check(!sample(measured, 9, 0.18, 82.06), "position drift invalidates zero reported speed");
    check(sample(measured, 10, 0.21, 82.06), "position must settle around its new anchor");
    check(!sample(measured, 11, 0.22, 82.06, 0.2), "nonstationary speed removes readiness");
    check(!sample(measured, 12, 0.23, 82.06), "speed recovery starts a new dwell");
    check(sample(measured, 13, 0.26, 82.06), "a complete fresh dwell acknowledges speed recovery");
    check(!sample(measured, 14, 0.27, 82.06, 0, false), "opening the valve invalidates standstill");
    check(!sample(measured, 15, 0.20), "time regression cannot establish standstill");
    measured.reset();
    check(!sample(measured, 0, 0), "reset accepts a new measurement epoch with a fresh dwell");
    check(sample(measured, 1, 0.03), "a new measurement epoch establishes its own standstill");
    rejects(() -> {
      new PressRamStandstill(0, 0.02, 0.05);
    }, "zero speed band is invalid");
    rejects(() -> {
      new PressRamStandstill(0.1, -1, 0.05);
    }, "negative dwell is invalid");
    rejects(() -> {
      new PressRamStandstill(0.1, 0.02, Math.NaN);
    }, "invalid position band is rejected");
    rejects(() -> {
      sample(measured, 2, Math.NaN);
    }, "invalid measurement time is rejected");
    rejects(() -> {
      sample(measured, 2, 0.04, 82, Math.NaN);
    }, "invalid measured velocity is rejected");
    println('Press ram standstill tests passed ($assertions assertions)');
  }
}
