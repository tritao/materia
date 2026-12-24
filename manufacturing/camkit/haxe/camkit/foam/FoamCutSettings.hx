package camkit.foam;

/** SI cutting settings. Power is watts per wire. Null kerfs compensate the
    physical wire diameter; explicit zero traces nominal geometry. Calibrated
    thermal kerfs can be supplied independently at the two material faces. */
class FoamCutSettings {
  public final feed:Float;
  public final power:Float;
  public final wireDiameter:Float;

  /** Sensorless preheat after voltage settles, supplied from a thermal model
      or measurement. Output settling itself does not establish temperature. */
  public final warmupSeconds:Float;

  public final kerfA:Float;
  public final kerfB:Float;
  public final clearance:Float;
  public final tolerance:Float;
  /** How far the wire may round a cut's corners to keep moving, metres. A stopped hot wire melts a pocket
      as wide as the material's largest kerf. Zero stops at every corner. */
  public final blend:Float;
  public final maxSegments:Int;
  public final maxCalculations:Int;

  /** Explicit effective cutting-power model. Null retains uniform kerfs. */
  public final kerfField:Null<FoamKerfField>;

  public function new(feed:Float, power:Float, wireDiameter:Float, warmupSeconds:Float, ?kerfA:Float, ?kerfB:Float,
      clearance:Float = 0.01, tolerance:Float = 0.00001, maxSegments:Int = 100000, ?kerfField:FoamKerfField,
      maxCalculations:Int = 1000000, blend:Float = 0) {
    if (!Math.isFinite(feed) || feed <= 0 || !Math.isFinite(power) || power <= 0 || !Math.isFinite(wireDiameter)
      || wireDiameter <= 0 || !Math.isFinite(warmupSeconds) || warmupSeconds <= 0 || !Math.isFinite(clearance)
      || !Math.isFinite(tolerance) || tolerance <= 0 || clearance <= wireDiameter / 2 + tolerance || maxSegments < 1
      || maxCalculations < 1 || !Math.isFinite(blend) || blend < 0) {
      throw "Foam cutting needs positive feed, power, wire diameter, preheat time and tolerance, a nonnegative corner blend, and clearance beyond the wire radius";
    }
    this.feed = feed;
    this.power = power;
    this.wireDiameter = wireDiameter;
    if (kerfField != null
      && (kerfA != null || kerfB != null || Math.abs(kerfField.wireDiameter - wireDiameter) > 1e-12)) {
      throw "A material kerf field needs the same physical wire and replaces explicit uniform kerfs";
    }
    this.kerfField = kerfField;
    this.warmupSeconds = warmupSeconds;
    this.kerfA = kerfA == null ? wireDiameter : kerfA;
    this.kerfB = kerfB == null ? this.kerfA : kerfB;
    for (kerf in [this.kerfA, this.kerfB]) {
      if (!Math.isFinite(kerf) || kerf < 0 || (kerf > 0 && kerf < wireDiameter)) {
        throw "A thermal kerf must cover the physical wire, or be explicitly zero for nominal geometry";
      }
    }
    this.clearance = clearance;
    this.tolerance = tolerance;
    this.blend = blend;
    this.maxSegments = maxSegments;
    this.maxCalculations = maxCalculations;
    if (clearance <= radius() + tolerance) {
      throw "Foam lead clearance must exceed the thermal kerf radius and tolerance";
    }
  }

  public function radius():Float {
    var field = kerfField;
    return Math.max(wireDiameter, field == null ? Math.max(kerfA, kerfB) : field.material.maxKerf) / 2;
  }

  /** Horizontal, parallel-wire slicing has no tilt or along-wire speed. */
  public function parallelKerf():Float {
    var field = kerfField;
    if (field != null) return Math.max(wireDiameter, field.material.kerf(field.powerPerLength, feed));
    if (kerfA <= 0 || Math.abs(kerfA - kerfB) > 1e-12) {
      throw "Board slicing needs a positive uniform kerf at both faces";
    }
    return kerfA;
  }

  public static function forMaterial(feed:Float, power:Float, warmupSeconds:Float, field:FoamKerfField,
      clearance:Float = 0.01, tolerance:Float = 0.00001, maxSegments:Int = 100000,
      maxCalculations:Int = 1000000, blend:Float = 0):FoamCutSettings {
    return new FoamCutSettings(feed, power, field.wireDiameter, warmupSeconds, null, null, clearance, tolerance,
      maxSegments, field, maxCalculations, blend);
  }
}
