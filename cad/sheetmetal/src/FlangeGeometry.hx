package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;
import materia.spatial.Vec2;

/** Exact parent attachment and child outline; end gaps and extensions do not alter bend width implicitly. */
class FlangeGeometry {
  public static function span(outline:WallOutline, selected:WallEdge, gap1:Float, gap2:Float):FlangeBoundary {
    nonnegative(gap1, "gap1");
    nonnegative(gap2, "gap2");
    final edge = outline.segment(selected.loop, selected.segment);
    if (!edge.isLine()) throw SheetDiagnosis("sheet.bend-edge-mismatch", "A flange span requires a straight edge");
    final length = edge.length();
    if (gap1 + gap2 >= length - 1e-9) {
      throw SheetDiagnosis("sheet.invalid-flange-gap",
        "End gaps consume the entire bend edge");
    }
    if (gap1 == 0 && gap2 == 0) return FlangeBoundary(outline, selected);
    final loops = outline.loops();
    final identities = outline.identities();
    final origins = outline.origins();
    final id = outline.identity(selected.loop, selected.segment);
    final first = edge.point(gap1 / length);
    final last = edge.point(1 - gap2 / length);
    final replacement:Array<Segment> = [];
    final replacementIds:Array<String> = [];
    if (gap1 > 0) {
      replacement.push(Segment.line(edge.start, first));
      replacementIds.push("fragment:" + id.byteLength() + ":" + id + ":gap:1");
    }
    final attachment = selected.segment + replacement.length;
    replacement.push(Segment.line(first, last));
    replacementIds.push(id);
    if (gap2 > 0) {
      replacement.push(Segment.line(last, edge.end));
      replacementIds.push("fragment:" + id.byteLength() + ":" + id + ":gap:2");
    }
    final boundary:Array<Segment> = [];
    final boundaryIds:Array<String> = [];
    final boundaryOrigins:Array<BoundaryOrigin> = [];
    for (i in 0...loops[selected.loop].length) {
      if (i == selected.segment) {
        for (segment in replacement) {
          boundary.push(segment);
          boundaryOrigins.push(outline.origin(selected.loop, selected.segment));
        }
        for (identity in replacementIds) boundaryIds.push(identity);
      } else {
        boundary.push(loops[selected.loop][i]);
        boundaryIds.push(identities[selected.loop][i]);
        boundaryOrigins.push(origins[selected.loop][i]);
      }
    }
    loops[selected.loop] = boundary;
    identities[selected.loop] = boundaryIds;
    origins[selected.loop] = boundaryOrigins;
    return FlangeBoundary(WallOutline(loops[0], loops.slice(1), identities, origins),
      WallEdge(attachment, selected.loop));
  }
  public static function wall(leg:Float, width:Float, extend1:Float, extend2:Float):FlangeBoundary {
    nonnegative(extend1, "extend1");
    nonnegative(extend2, "extend2");
    final points = [
      Vec2(0, -extend1),
      Vec2(leg, -extend1),
      Vec2(leg, width + extend2),
      Vec2(0, width + extend2)
    ];
    final ids = ["flange:start", "flange:tip", "flange:end"];
    if (extend2 > 0) {
      points.push(Vec2(0, width));
      ids.push("flange:extend:2");
    }
    final attachment = ids.length;
    ids.push("flange:join");
    if (extend1 > 0) {
      points.push(Vec2(0, 0));
      ids.push("flange:extend:1");
    }
    final segments:Array<Segment> = [];
    for (i in 0...points.length) segments.push(Segment.line(points[i], points[(i + 1) % points.length]));
    return FlangeBoundary(WallOutline(segments, [], [ids]), WallEdge(attachment));
  }
  static function nonnegative(value:Float, name:String):Void {
    if (!Math.isFinite(value) || value < 0) {
      throw SheetDiagnosis("sheet.invalid-flange-dimension",
        name + " must be finite and nonnegative");
    }
  }
}

/** An exact wall outline and its directed connection segment. */
class FlangeBoundary {
  public function new(public final outline:WallOutline, public final edge:WallEdge) {}
}
