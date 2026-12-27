package cadkit.sheetmetal.process;

import materialkit.sheetmetal.SheetDiagnosis;

/** Measured final radius and additive depth correction for one lot and half-open angle band. */
class CalibrationEntry {

  public function new(public final lot:String,
      public final thickness:Float,
      public final punchId:String,
      public final dieId:String,
      public final firstAngle:Float,
      public final lastAngle:Float,
      public final depthOffset:Float,
      public final innerRadius:Float) {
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
