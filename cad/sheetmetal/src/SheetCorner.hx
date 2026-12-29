package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;

/** Closure and relief geometry parameters for a sheet-metal corner. */
typedef SheetCornerSpec = {
  join:CornerJoin,
  gap:Float,
  overlap:Float,
  relief:CornerRelief,
  reliefSize:Float
}

/** Close two selected flange ends and cut their relief as one verified material transaction. */
class SheetCorner {
  public static function apply(source:Sheet,
      first:SheetEdgeReference,
      second:SheetEdgeReference,
      spec:SheetCornerSpec,
      owner:String):Sheet {
    if (first.wall == second.wall) {
      throw SheetDiagnosis("sheet.corner-adjacency",
        "Corner closure requires different flange walls",
        ["wall:" + first.wall]);
    }
    final firstBend = flangeBend(source, first.wall);
    final secondBend = flangeBend(source, second.wall);
    final cut = CornerReliefGeometry.cut(source, firstBend.id, secondBend.id, spec.relief, spec.reliefSize, owner);
    final a = source.wall(first.wall).outline;
    final b = source.wall(second.wall).outline;
    final firstEdge = first.resolve(source);
    final secondEdge = second.resolve(source);
    final folded = source.evaluate(source.folded());
    final offsets = CornerGeometry.of({outline: a, edge: firstEdge, plane: folded.wall(first.wall).plane},
      {outline: b, edge: secondEdge, plane: folded.wall(second.wall).plane},
      source.thickness(),
      spec.join,
      spec.gap,
      spec.overlap);
    return SheetCutGeometry.applyEdits(source,
      [
        SheetContourEdit(first.wall, WallOutlineEditor.offset(a, firstEdge, offsets.first)),
        SheetContourEdit(second.wall, WallOutlineEditor.offset(b, secondEdge, offsets.second))
      ],
      [cut]);
  }
  static function flangeBend(source:Sheet, wall:Int):Bend {
    var selected:Null<Bend> = null;
    for (bend in source.bends()) {
      if (bend.wallB == wall && !source.isRipped(bend.id)) {
        if (selected != null) {
          throw SheetDiagnosis("sheet.corner-adjacency",
            "Corner flange has more than one incoming bend",
            ["wall:" + wall]);
        }
        selected = bend;
      }
    }
    if (selected == null) {
      throw SheetDiagnosis("sheet.corner-adjacency",
        "Corner selection is not an active flange wall",
        ["wall:" + wall]);
    }
    return selected;
  }
}
