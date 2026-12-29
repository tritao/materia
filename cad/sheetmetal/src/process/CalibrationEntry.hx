package materia.cad.sheetmetal.process;

import materia.material.sheetmetal.SheetDiagnosis;

/** Measured calibration record for one lot, tooling pair, and half-open angle band. */
typedef CalibrationEntrySpec = {
  lot:String,
  thickness:Float,
  punchId:String,
  dieId:String,
  firstAngle:Float,
  lastAngle:Float,
  depthOffset:Float,
  innerRadius:Float
}

/** Measured final radius and additive depth correction for one lot and half-open angle band. */
class CalibrationEntry {
  public final lot:String;
  public final thickness:Float;
  public final punchId:String;
  public final dieId:String;
  public final firstAngle:Float;
  public final lastAngle:Float;
  public final depthOffset:Float;
  public final innerRadius:Float;

  public function new(spec:CalibrationEntrySpec) {
    this.lot = spec.lot;
    this.thickness = spec.thickness;
    this.punchId = spec.punchId;
    this.dieId = spec.dieId;
    this.firstAngle = spec.firstAngle;
    this.lastAngle = spec.lastAngle;
    this.depthOffset = spec.depthOffset;
    this.innerRadius = spec.innerRadius;
    if (lot == null || lot == "" || punchId == null || punchId == "" || dieId == null
      || dieId == "" || !Math.isFinite(thickness) || thickness <= 0 || !Math.isFinite(depthOffset)
      || !Math.isFinite(innerRadius) || innerRadius <= 0 || !Math.isFinite(firstAngle) || !Math.isFinite(lastAngle)
      || firstAngle < 0 || lastAngle > Math.PI
      || firstAngle >= lastAngle) {
      throw SheetDiagnosis("sheet.invalid-calibration",
        "Calibration needs explicit lot and tools, positive mm dimensions and a valid angle band");
    }
  }
}
