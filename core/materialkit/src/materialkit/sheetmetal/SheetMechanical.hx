package materialkit.sheetmetal;

/** Validated sheet strengths and elastic modulus, in MPa. */
class SheetMechanical {
  public final uts:Float;
  public final yield:Float;
  public final youngs:Float;

  public function new(uts:Float, yield:Float, youngs:Float) {
    if (!Math.isFinite(uts) || !Math.isFinite(yield) || !Math.isFinite(youngs) || uts <= 0 || yield <= 0
      || youngs <= yield || yield > uts) {
      throw new SheetDiagnosis("sheet.invalid-mechanical-data",
        "Strengths must be positive MPa, with yield no greater than UTS and elastic modulus above yield");
    }
    this.uts = uts;
    this.yield = yield;
    this.youngs = youngs;
  }
}
