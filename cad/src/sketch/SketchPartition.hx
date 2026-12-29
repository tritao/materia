package materia.cad.sketch;

import materia.kinematics.solve.EnvelopeCholesky;
import materia.kinematics.solve.SparseRow;

/**
  A sketch's parts: constraints grouped by what they reference (points, line
  ends, centres, radii), not by Jacobian entries, which can be zero by
  accident. Variables no constraint references belong to no part: they are
  free. Keeps each variable's part and local index.
 */
class SketchPartition {
  public final parts:Array<SketchPart> = [];
  /** The variables each constraint references (a superset of any pose's nonzeros). */
  public final references:Array<Array<Int>>;
  final variablePart:Array<Int>;
  final variableLocal:Array<Int>;

  public function new(layout:SketchLayout) {
    final count = layout.variableCount;
    final parent = [for (i in 0...count) i];
    references = [for (c in layout.constraintList) referencedVariables(layout, c)];
    for (list in references) {
      for (k in 1...list.length)
        union(parent, list[0], list[k]);
    }
    final slot = [for (_ in 0...count) -1];
    for (index in 0...layout.constraintList.length) {
      if (references[index].length == 0) continue;
      final root = find(parent, references[index][0]);
      if (slot[root] < 0) {
        slot[root] = parts.length;
        parts.push(SketchPart(parts.length));
      }
      parts[slot[root]].constraints.push(index);
    }
    variablePart = [for (_ in 0...count) -1];
    variableLocal = [for (_ in 0...count) -1];
    for (variable in 0...count) {
      final id = slot[find(parent, variable)];
      if (id < 0) continue;
      variablePart[variable] = id;
      variableLocal[variable] = parts[id].variables.length;
      parts[id].variables.push(variable);
    }
  }

  public inline function partOf(variable:Int):Int return variablePart[variable];
  public inline function localIndex(variable:Int):Int return variableLocal[variable];

  /**
    Reverse Cuthill-McKee over the part's variable graph (two variables are
    adjacent when one constraint references both), then the envelope of its
    normal matrix in that order. Chains and grids keep a narrow band.
   */
  public function order(part:SketchPart):Void {
    if (part.ordered) return;
    final k = part.variables.length;
    final neighbours:Array<Array<Int>> = [for (_ in 0...k) []];
    for (index in part.constraints) {
      final list = [for (v in references[index]) variableLocal[v]];
      for (a in list) {
        for (b in list) {
          if (a != b && !neighbours[a].contains(b)) neighbours[a].push(b);
        }
      }
    }
    final ordering = EnvelopeCholesky.order(neighbours);
    part.position = ordering.position;
    part.first = ordering.first;
    part.ordered = true;
  }

  /** A row's entries in the part's local numbering, repeated variables added together. */
  public function localEntries(row:SparseRow, part:SketchPart):SparseRow {
    final index:Array<Int> = [];
    final value:Array<Float> = [];
    final cap = row.index.length;
    if (cap > 0) {
      index.reserve(cap);
      value.reserve(cap);
    }
    localEntriesInto(row, part, index, value);
    return SparseRow(index:, value:);
  }

  /** Writes a row's entries in the part's local numbering into reused `outIndex`/`outValue` arrays. */
  public function localEntriesInto(row:SparseRow, part:SketchPart, outIndex:Array<Int>,
      outValue:Array<Float>):Void {
    outIndex.truncate(0);
    outValue.truncate(0);
    for (e in 0...row.index.length) {
      final variable = row.index[e];
      if (variablePart[variable] != part.id) continue;
      final local = variableLocal[variable];
      final at = outIndex.indexOf(local);
      if (at < 0) {
        outIndex.push(local);
        outValue.push(row.value[e]);
      } else {
        outValue[at] += row.value[e];
      }
    }
  }

  static inline function addReferenced(layout:SketchLayout, result:Array<Int>, id:Null<String>):Void {
    if (id == null) return;
    final p = layout.pointIndex.get(id);
    if (p != null) {
      result.push(p);
      result.push(p + 1);
      return;
    }
    final e = layout.entities.get(id);
    if (e == null) return;
    if (e.kind == "spline") {
      for (control in e.controls) {
        final v = layout.pointIndex.get(control);
        if (v != null) {
          result.push(v);
          result.push(v + 1);
        }
      }
      return;
    }
    final first = layout.pointIndex.get(e.first);
    if (first != null) {
      result.push(first);
      result.push(first + 1);
    }
    final secondId = e.second;
    if (secondId != null) {
      final second = layout.pointIndex.get(secondId);
      if (second != null) {
        result.push(second);
        result.push(second + 1);
      }
    }
    final thirdId = e.third;
    if (thirdId != null) {
      final third = layout.pointIndex.get(thirdId);
      if (third != null) {
        result.push(third);
        result.push(third + 1);
      }
    }
    final fourthId = e.fourth;
    if (fourthId != null) {
      final fourth = layout.pointIndex.get(fourthId);
      if (fourth != null) {
        result.push(fourth);
        result.push(fourth + 1);
      }
    }
    final r = layout.radiusIndex.get(id);
    if (r != null) result.push(r);
  }

  static function referencedVariables(layout:SketchLayout, c:SketchConstraint):Array<Int> {
    final result:Array<Int> = [];
    result.reserve(4);
    addReferenced(layout, result, c.first);
    addReferenced(layout, result, c.second);
    addReferenced(layout, result, c.third);
    return result;
  }

  static function find(parent:Array<Int>, i:Int):Int {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  static function union(parent:Array<Int>, a:Int, b:Int):Void {
    final ra = find(parent, a);
    final rb = find(parent, b);
    if (ra < rb) parent[rb] = ra;
    else if (rb < ra) parent[ra] = rb;
  }
}
