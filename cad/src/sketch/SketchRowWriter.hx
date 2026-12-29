package materia.cad.sketch;

import materia.kinematics.solve.SparseRow;

/**
  Where `SketchEquations` writes Jacobian rows: reusable row storage, the
  first row of the constraint being written, and that constraint's scale.
  Owned by one solve; callers consume the rows before writing again.
 */
class SketchRowWriter {
  public private(set) var rows:Array<SparseRow> = [];
  public private(set) var rowCount:Int = 0;
  var storage:Array<SparseRow> = [];
  var base:Int = 0;
  var scale:Float = 1;

  public function new() {}

  /** Starts `count` empty rows, reusing storage without slicing. */
  public function reset(count:Int):Void {
    if (storage.length < count) {
      storage.reserve(count);
      while (storage.length < count) {
        final idx:Array<Int> = [];
        final val:Array<Float> = [];
        idx.reserve(4);
        val.reserve(4);
        storage.push(SparseRow(index: idx, value: val));
      }
    }
    for (r in 0...count) {
      storage[r].index.truncate(0);
      storage[r].value.truncate(0);
    }
    rowCount = count;
    if (rows.length != count) {
      rows.truncate(0);
      rows.reserve(count);
      for (r in 0...count) rows.push(storage[r]);
    }
  }

  /** The next constraint's rows start at `row` and its entries are multiplied by `scale`. */
  public inline function begin(row:Int, scale:Float):Void {
    base = row;
    this.scale = scale;
  }

  public inline function entry(r:Int, index:Int, value:Float):Void {
    final target = rows[base + r];
    target.index.push(index);
    target.value.push(value * scale);
  }
}
