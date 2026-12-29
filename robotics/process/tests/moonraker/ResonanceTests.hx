import materia.process.moonraker.KlipperResonance;
import materia.process.testing.ResonanceFixture.decay;
import materia.process.testing.ResonanceFixture.measurement;
import materia.process.testing.ResonanceFixture.spectrum;

/** Natural frequency and damping recovered from synthetic Klipper captures. */
class ResonanceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function run():Void {
    final m = measurement();
    check(Math.abs(m.frequencyHz / 57 - 1) < 1e-5 && Math.abs(m.dampingRatio / 0.085 - 1) < 1e-4,
      "recover continuous natural frequency and damping, not PSD/shaper peak");
    check(m.fitError < 1e-5 && m.decaySource.contains("#sha256=") && !m.decaySource.startsWith("#sha256="),
      "verified free waveform and content-addressed provenance");
    final y = KlipperResonance.measure("y", spectrum(37), decay(57, 0.085), 0, 0.2, "spectrum", "two-channel decay");
    check(Math.abs(y.frequencyHz / 37 - 1) < 1e-5 && Math.abs(y.dampingRatio / 0.11 - 1) < 1e-4,
      "the selected sensor channel, not the sum or the other axis, identifies the mode");
    final noisy = KlipperResonance.measure("x",
      spectrum(57),
      decay(57, 0.085, false, 0.05),
      0,
      0.2,
      "spectrum",
      "noisy decay");
    check(Math.abs(noisy.frequencyHz / 57 - 1) < 0.001 && Math.abs(noisy.dampingRatio / 0.085 - 1) < 0.02,
      "continuous waveform fit tolerates sensor noise without recurrence bias");
    for (kind in 0...7) {
      var refused = false;
      try KlipperResonance.measure("x",
        spectrum(kind == 1 ? 100 : 57),
        if (kind == 2) spectrum(57) else if (kind == 5) decay(57, -0.085) else if (kind == 6) decay(57,
        0.085).replace("9810",
        "nan") else decay(57,
        0.085,
        kind == 0),
        0,
        if (kind == 3) 0.04 else if (kind == 4) 0.3 else 0.2,
        "spectrum",
        "decay") catch (_:Exception) refused = true;
      check(refused,
        'refuse mixed modes, mismatched artifacts, PSD as damping evidence, too few cycles or out-of-capture interval ($kind)');
    }
    println("Klipper resonance checks passed");
  }
  public static function main():Void run();
}
