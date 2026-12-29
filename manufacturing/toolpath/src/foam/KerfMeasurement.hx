package materia.toolpath.foam;

/** A measured full kerf width. SI units: m/s, W/m, m; tilt in radians. */
class KerfMeasurement {

  public function new(public final normalSpeed:Float, public final powerPerLength:Float, public final width:Float,
      public final tilt:Float = 0) {
    for (value in [normalSpeed, powerPerLength, width]) {
      if (!Math.isFinite(value) || value <= 0) throw "Kerf calibration needs positive finite speed, power and width";
    }
    HotWireMaterial.checkTilt(tilt);
  }
}
