package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;

/** Authored asymmetric dimensional acceptance, in millimetres. */
struct SheetTolerance implements Hashable {
  public function new(public final minus:Float, public final plus:Float) {
    if (!Math.isFinite(minus) || !Math.isFinite(plus) || minus < 0
      || plus < 0) {
      throw SheetDiagnosis("sheet.blank-tolerance",
        "Blank tolerances must be finite nonnegative millimetres");
    }
  }
  public function validate(nominal:Float, name:String):Void {
    if (!Math.isFinite(nominal) || nominal <= 0) {
      throw SheetDiagnosis("sheet.blank-size",
        "Blank " + name + " must be finite positive millimetres");
    }
    if (minus >= nominal) {
      throw SheetDiagnosis("sheet.blank-tolerance",
        "Lower tolerance consumes the nominal " + name);
    }
  }
}
