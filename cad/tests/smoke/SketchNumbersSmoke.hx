import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchNumbers;
import materia.cad.sketch.edit.SketchEditor;

/** `SketchNumbers`: rounding that does not wrap past 2^31 as `Math.round` (an Int) does, and the places it is used. */
class SketchNumbersSmoke {
  public static function run():Void {
    check(SketchNumbers.round(2.4) == 2 && SketchNumbers.round(2.5) == 3 && SketchNumbers.round(-2.4) == -2
      && SketchNumbers.round(-2.5) == -3, "ordinary values");
    check(SketchNumbers.round(5.2e9) == 5.2e9 && SketchNumbers.round(-7.6e12 + 0.25) == -7.6e12,
      "values past 2^31 do not wrap");
    check(SketchNumbers.round(5.2e9 + 0.75) == 5.2e9 + 1, "and still round");
    final placed = SketchNumbers.toPlaces(5.2000000004e9, 3);
    check(Math.abs(placed - 5200000000.4) < 1e-6, "to places, past 2^31: " + placed);
    check(SketchNumbers.toPlaces(1.23456, 2) == 1.23 && SketchNumbers.toPlaces(-1.23556, 2) == -1.24, "to places");
    // Grid snapping a long way from the origin.
    final editor = SketchEditor(ConstrainedSketch());
    editor.gridStep = 0.001;
    final snap = editor.snap(5000000.0004, 3000000.0006, 0.05, null, false);
    check(Math.abs(snap.x - 5000000.0) < 1e-6 && Math.abs(snap.y - 3000000.001) < 1e-6,
      "grid snap far from the origin: " + snap.x + ", " + snap.y);
    // SketchSolver.trySolve returns Ok on a valid sketch and Err(Cancelled) when cancelled.
    if (materia.cad.sketch.SketchSolver.trySolve(ConstrainedSketch()) is Err(error)) {
      throw "SketchNumbersSmoke: unexpected trySolve error: " + error;
    }
    switch materia.cad.sketch.SketchSolver.trySolve(ConstrainedSketch(), null, () -> true) {
      case Err(Cancelled(_)):
      case other: throw "SketchNumbersSmoke: expected Cancelled from trySolve, got " + other;
    }
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchNumbersSmoke: " + message;
  }
}
