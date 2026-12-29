package materia.machine.pressbrake.planning;

import materia.material.sheetmetal.SheetDiagnosis;

/** Nominal action seconds are separate from simulation wall time. */
class BendTimeBreakdown {
  public var total:Float {
    get return handling + flip + regrip + station + backgauge + bend;
  }
  public function new(public final handling:Float, public final flip:Float, public final regrip:Float,
      public final station:Float, public final backgauge:Float, public final bend:Float) {
    for (value in [handling,
      flip, regrip, station, backgauge, bend]) {
      if (!Math.isFinite(value)
        || value < 0) {
        throw SheetDiagnosis("press.time-model-range",
          "Action times must be finite nonnegative seconds");
      }
    }
    if (!Math.isFinite(handling + flip + regrip + station + backgauge + bend)) {
      throw SheetDiagnosis("press.time-model-range",
        "Total action time exceeds the finite range");
    }
  }
}
