package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;

/** Explicit per-bend angles. Missing, unknown or physically impossible entries are diagnosed by evaluation. */
class SheetState {
  final angles:Map<Int, Float>;
  public function new() {
    angles = Map();
  }
  public function set(bend:Int, angle:Float):SheetState {
    if (!Math.isFinite(angle)) {
      throw SheetDiagnosis("sheet.invalid-state",
        "State angles must be finite",
        ["bend:" + bend]);
    }
    angles.set(bend, angle);
    return this;
  }
  public function angle(bend:Int):Float {
    final value = angles.get(bend);
    if (value == null) throw SheetDiagnosis("sheet.invalid-state", "State omits a bend", ["bend:" + bend]);
    return value;
  }
  public function ids():Array<Int> {
    return [for (id in angles.keys()) id];
  }
  public function copy():SheetState {
    final result = SheetState();
    for (id in angles.keys()) result.set(id, angle(id));
    return result;
  }
}
