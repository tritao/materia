package materia.process.testing;

import materia.assembly.BeltCalibration.ResonanceMeasurement;
import materia.process.moonraker.KlipperResonance;
import std.text.StringBuilder;

/** Synthetic fixtures use the published Klipper column layout and a known continuous-time oscillator. */
class ResonanceFixture {
  public static function spectrum(frequency:Float):String {
    final out = StringBuilder();
    out.append("freq,psd_x,psd_y,psd_z,psd_xyz,mzv(50.0)\n");
    for (i in 0...201) {
      final power = 1.0 / (1 + Math.pow((i - frequency) / 4, 2));
      out.append('$i,$power,$power,0,${2*power},0.1\n');
    }
    return out.toString();
  }
  public static function decay(frequency:Float, damping:Float, secondMode:Bool = false, noise:Float = 0):String {
    final out = StringBuilder();
    out.append("#time,accel_x,accel_y,accel_z\n");
    for (i in 0...641) {
      final t = i / 3200.0;
      final omega = 2 * Math.PI * frequency;
      var value = 120 * Math.exp(-damping * omega * t) * Math.cos(omega * Math.sqrt(1 - damping * damping) * t + 0.43);
      value += noise * (Math.sin(2 * Math.PI * 381 * t) + Math.cos(2 * Math.PI * 877 * t));
      if (secondMode) value += 80 * Math.exp(-0.03 * 2 * Math.PI * 83 * t) * Math.cos(2 * Math.PI * 83 * t);
      final otherOmega = 2 * Math.PI * 37;
      final other =
        90 * Math.exp(-0.11 * otherOmega * t) * Math.cos(otherOmega * Math.sqrt(1 - 0.11 * 0.11) * t + 0.83);
      out.append('$t,${value+3.2},${other-8.1},9810\n');
    }
    return out.toString();
  }
  public static function measurement(frequency:Float = 57,
      damping:Float = 0.085):ResonanceMeasurement return KlipperResonance.measure("x",
    spectrum(frequency),
    decay(frequency, damping),
    0,
    0.2,
    "config/resonances/x.csv",
    "config/resonances/ring x.csv");
}
