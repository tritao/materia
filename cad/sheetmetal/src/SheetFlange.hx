package materia.cad.sheetmetal;

import materia.cad.sheetmetal.FlangeGeometry.FlangeBoundary;
import materia.material.sheetmetal.SheetDiagnosis;

/** Target wall edge and ledger IDs for adding a flange or hem. */
typedef FlangeTarget = {
  wall:Int,
  edge:WallEdge,
  wallId:Int,
  bendId:Int
}

/** Optional setback, trim/extension, relief, and saved-ID settings for sheet-metal edge flanges. */
typedef FlangeOptions = {
  ?lengthSpec:LengthSpec,
  ?position:FlangePosition,
  ?offset:Float,
  ?gap1:Float,
  ?gap2:Float,
  ?extend1:Float,
  ?extend2:Float,
  ?reliefType:ReliefType,
  ?reliefSizing:ReliefSizing,
  ?reliefWidth:Float,
  ?reliefDepth:Float,
  ?savedWallIds:Array<Int>,
  ?savedBendIds:Array<Int>
}

/** Exact edge flange construction; all dimensions edit a fresh graph, never the source solid. */
class SheetFlange {
  /** `target.wallId` and `target.bendId` name the new flange wall and its bend; they come from the chain's ledger. */
  public static function add(source:Sheet,
      target:FlangeTarget,
      length:Float,
      angle:Float,
      radius:Float,
      ?options:FlangeOptions):Sheet {
    final wall = target.wall;
    final edge = target.edge;
    final wallId = target.wallId;
    final bendId = target.bendId;
    final lengthSpec = options?.lengthSpec ?? Leg;
    final position = options?.position ?? BendOutside;
    final offset = options?.offset ?? 0.0;
    final gap1 = options?.gap1 ?? 0.0;
    final gap2 = options?.gap2 ?? 0.0;
    final extend1 = options?.extend1 ?? 0.0;
    final extend2 = options?.extend2 ?? 0.0;
    final reliefType = options?.reliefType ?? None;
    final reliefWidth = options?.reliefWidth ?? 0.0;
    final reliefDepth = options?.reliefDepth ?? 0.0;
    final leg = BendDimensions.leg(length, lengthSpec, source.thickness(), radius, angle);
    if (angle == 0) throw SheetDiagnosis("sheet.invalid-angle", "An edge flange requires a nonzero bend angle");
    final shift = switch (position) {
      case MaterialInside:
        -BendDimensions.outsideSetback(source.thickness(), radius, angle);
      case MaterialOutside:
        -BendDimensions.insideSetback(source.thickness(), radius, angle);
      case BendOutside:
        0.0;
      case Offset:
        offset;
    };
    final original = source.wall(wall).outline;
    final boundary = original.segment(edge.loop, edge.segment);
    if (!boundary.isLine()) {
      throw SheetDiagnosis("sheet.bend-edge-mismatch",
        "An edge flange requires a straight wall edge",
        ["wall:" + wall]);
    }
    final outline = WallOutlineEditor.offset(original, edge, shift);
    ReliefGeometry.validate(outline.segment(edge.loop, edge.segment), gap1, gap2, reliefType, reliefWidth, reliefDepth);
    final relief = reliefType == None ? 0.0 : reliefWidth;
    var span = FlangeGeometry.span(outline, edge, gap1 + relief, gap2 + relief);
    final relieved = ReliefGeometry.cut(span.outline,
      outline.segment(edge.loop, edge.segment),
      {
        type: reliefType,
        width: reliefWidth,
        depth: reliefDepth,
        gap1: gap1,
        gap2: gap2
      },
      "bend:" + bendId + ":wall:" + wall + ":edge:" + original.identity(edge.loop, edge.segment));
    final identity = span.outline.identity(span.edge.loop, span.edge.segment);
    var attachment:Null<WallEdge> = null;
    final names = relieved.identities();
    for (i in 0...names.length) {
      for (j in 0...names[i].length) {
        if (names[i][j] == identity) {
          attachment = WallEdge(j,
            i);
        }
      }
    }
    if (attachment == null) {
      throw SheetDiagnosis("sheet.invalid-relief",
        "Relief removes the bend attachment",
        [identity]);
    }
    span = FlangeBoundary(relieved, attachment);
    final flange = FlangeGeometry.wall(leg,
      span.outline.segment(span.edge.loop, span.edge.segment).length(),
      extend1 + relief,
      extend2 + relief);
    final result = source.copy();
    result.updateWall(wall, span.outline);
    final child = result.addWall(wallId, flange.outline);
    result.addBend(bendId, wall, span.edge, child.id, flange.edge, angle, radius);
    return result;
  }
}
