package processkit.foam;

/** Lumped, quasi-steady wire/foam boundary, with explicit calibration basis.
    Conductance is W/(m K) of immersed wire. Foam is a reservoir at ambient;
    heat below the cutting-onset temperature is assigned to preheating, and
    the excess supplies the calibrated kerf law. This does not resolve foam
    diffusion, axial wire temperature, dwell duration or phase-change fronts.
    A coefficient inferred from electrical input alone is not a calibration. */
class WireFoamThermalModel {
  public final conductancePerLength:Float;
  public final cuttingOnsetCelsius:Float;
  public final assumed:Bool;

  public function new(conductancePerLength:Float, cuttingOnsetCelsius:Float, assumed:Bool = true) {
    if (!Math.isFinite(conductancePerLength) || conductancePerLength <= 0 || !Math.isFinite(cuttingOnsetCelsius))
      throw "Foam heat transfer needs positive finite conductance and a cutting onset";
    this.conductancePerLength = conductancePerLength;
    this.cuttingOnsetCelsius = cuttingOnsetCelsius;
    this.assumed = assumed;
  }

  /** Total heat delivered to the foam reservoir, W/m, including preheating. */
  public function heatPerLength(wireCelsius:Float, ambient:Float):Float {
    if (!Math.isFinite(wireCelsius) || !Math.isFinite(ambient) || cuttingOnsetCelsius <= ambient)
      throw "Foam heat transfer needs finite temperatures and onset above ambient";
    return checked(conductancePerLength * Math.max(0, wireCelsius - ambient));
  }

  /** Available effective cutting W/m, above the declared onset. It is also
      queryable outside foam for a prospective entry at the current temperature. */
  public function cuttingPowerPerLength(wireCelsius:Float):Float {
    if (!Math.isFinite(wireCelsius)) throw "Foam cutting flux needs a finite wire temperature";
    return checked(conductancePerLength * Math.max(0, wireCelsius - cuttingOnsetCelsius));
  }

  /** The independently measured heat into foam excludes wire storage and
      heat lost elsewhere. A total supply-power reading is not this quantity. */
  public static function calibrate(wireCelsius:Float,
      ambient:Float,
      immersedLength:Float,
      foamWatts:Float,
      cuttingOnsetCelsius:Float):WireFoamThermalModel {
    for (value in [wireCelsius, ambient, immersedLength, foamWatts, cuttingOnsetCelsius]) {
      if (!Math.isFinite(value)) throw "Foam heat calibration needs finite measurements";
    }
    if (wireCelsius <= ambient || immersedLength <= 0 || foamWatts <= 0 || cuttingOnsetCelsius <= ambient)
      throw "Foam heat calibration needs positive independently measured heat and contact length";
    return new WireFoamThermalModel(foamWatts / immersedLength / (wireCelsius - ambient), cuttingOnsetCelsius, false);
  }

  static function checked(value:Float):Float {
    if (!Math.isFinite(value)) throw "Foam heat-transfer arithmetic overflow";
    return value;
  }
}
