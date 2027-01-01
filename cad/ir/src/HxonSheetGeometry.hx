package materia.cad.ir;

import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetBend;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetModel;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetWall;
import materia.cad.ir.PartFeatureSemantics.SheetReliefKind;

/** Folded-frame kinematics and 2D polygon geometry for sheet-metal lowering. */
internal class HxonSheetGeometry {
  /** BFS evaluation of all folded wall and bend 3D frames, mirroring `materia.cad.sheetmetal.Sheet.evaluate`. */
  public static function evaluateFoldedFrames(model:LoweredSheetModel):Null<{
    wallFrames:Map<Int, LoweredPlane3D>,
    bendFrames:Map<Int, LoweredPlane3D>
  }> {
    if (model.walls.length == 0) return null;
    final wallFrames = Map<Int, LoweredPlane3D>();
    final rootId = model.walls[0].id;
    wallFrames.set(rootId, model.placement);

    final queue:Array<Int> = [rootId];
    var cursor = 0;
    while (cursor < queue.length) {
      final id = queue[cursor++];
      final parent = wallFrames.get(id);
      if (parent == null) return null;
      for (b in model.bends) {
        if (b.wallA != id && b.wallB != id) continue;
        final other = b.wallA == id ? b.wallB : b.wallA;
        if (wallFrames.exists(other)) continue;
        final step = bendRelativeFrame(b, model.thickness);
        if (step == null) return null;
        final nextFrame = composePlanes(parent, b.wallA == id ? step : invertPlane(step));
        wallFrames.set(other, nextFrame);
        queue.push(other);
      }
    }

    final bendFrames = Map<Int, LoweredPlane3D>();
    for (b in model.bends) {
      final wfA = wallFrames.get(b.wallA);
      if (wfA == null) return null;
      final localEdge = edgeLocalFrame(b.edgeAStart, b.edgeAEnd, false);
      if (localEdge == null) return null;
      bendFrames.set(b.id, composePlanes(wfA, localEdge));
    }
    return {wallFrames: wallFrames, bendFrames: bendFrames};
  }

  static function bendRelativeFrame(b:LoweredSheetBend, thickness:Float):Null<LoweredPlane3D> {
    final kin = switch PartFeatureSemantics.computeSheetBendKinematics(thickness, b.innerRadius, b.angleRad,
      b.kFactor) {
        case Ok(k): k;
        case Err(_): return null;
      };
    final frameA = edgeLocalFrame(b.edgeAStart, b.edgeAEnd, false);
    final frameB = edgeLocalFrame(b.edgeBStart, b.edgeBEnd, true);
    if (frameA == null || frameB == null) return null;
    final endLocal = LoweredPlane3D.fromOriginXNormal({x: kin.endLocalX, y: 0.0, z: kin.endLocalZ},
      {x: kin.endXAxisX, y: 0.0, z: kin.endXAxisZ},
      {x: kin.endZAxisX, y: 0.0, z: kin.endZAxisZ});
    return composePlanes(composePlanes(frameA, endLocal), invertPlane(frameB));
  }

  /** Outward X, edge tangent Y, Side-A normal Z (exact match with `Sheet.edgeFrame`). */
  public static function edgeLocalFrame(start:LoweredPoint2D, end:LoweredPoint2D, isChild:Bool):Null<LoweredPlane3D> {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (!Math.isFinite(len) || len <= 1e-12) return null;
    final tx = dx / len;
    final ty = dy / len;
    final ox = isChild ? end.x : start.x;
    final oy = isChild ? end.y : start.y;
    // outward = tangent × Z = (ty, -tx, 0)
    final xx = isChild ? -ty : ty;
    final xy = isChild ? tx : -tx;
    return LoweredPlane3D.fromOriginXNormal({x: ox, y: oy, z: 0.0}, {x: xx, y: xy, z: 0.0},
      {x: 0.0, y: 0.0, z: 1.0});
  }

  static function composePlanes(parent:LoweredPlane3D, local:LoweredPlane3D):LoweredPlane3D {
    final ox = parent.ox + parent.xx * local.ox + parent.yx * local.oy + parent.nx * local.oz;
    final oy = parent.oy + parent.xy * local.ox + parent.yy * local.oy + parent.ny * local.oz;
    final oz = parent.oz + parent.xz * local.ox + parent.yz * local.oy + parent.nz * local.oz;
    final xx = parent.xx * local.xx + parent.yx * local.xy + parent.nx * local.xz;
    final xy = parent.xy * local.xx + parent.yy * local.xy + parent.ny * local.xz;
    final xz = parent.xz * local.xx + parent.yz * local.xy + parent.nz * local.xz;
    final nx = parent.xx * local.nx + parent.yx * local.ny + parent.nx * local.nz;
    final ny = parent.xy * local.nx + parent.yy * local.ny + parent.ny * local.nz;
    final nz = parent.xz * local.nx + parent.yz * local.ny + parent.nz * local.nz;
    return LoweredPlane3D.fromOriginXNormal({x: ox, y: oy, z: oz}, {x: xx, y: xy, z: xz}, {x: nx, y: ny, z: nz});
  }

  static function invertPlane(p:LoweredPlane3D):LoweredPlane3D {
    // R^T columns are rows of R; origin' = -R^T * origin.
    final ox = -(p.xx * p.ox + p.xy * p.oy + p.xz * p.oz);
    final oy = -(p.yx * p.ox + p.yy * p.oy + p.yz * p.oz);
    final oz = -(p.nx * p.ox + p.ny * p.oy + p.nz * p.oz);
    return LoweredPlane3D.fromOriginXNormal({x: ox, y: oy, z: oz}, {x: p.xx, y: p.yx, z: p.nx},
      {x: p.xz, y: p.yz, z: p.nz});
  }

  public static function projectPointBetweenPlanes(pt:LoweredPoint2D, src:LoweredPlane3D,
      dst:LoweredPlane3D):LoweredPoint2D {
    final wx = src.ox + src.xx * pt.x + src.yx * pt.y;
    final wy = src.oy + src.xy * pt.x + src.yy * pt.y;
    final wz = src.oz + src.xz * pt.x + src.yz * pt.y;
    final rx = wx - dst.ox;
    final ry = wy - dst.oy;
    final rz = wz - dst.oz;
    return {
      x: rx * dst.xx + ry * dst.xy + rz * dst.xz,
      y: rx * dst.yx + ry * dst.yy + rz * dst.yz
    };
  }

  public static function findWallIndex(walls:Array<LoweredSheetWall>, wallId:Int):Int {
    for (i in 0...walls.length) {
      if (walls[i].id == wallId) return i;
    }
    return -1;
  }

  public static function findEdgeIndex(edgeIds:Array<String>, edgeId:String):Int {
    for (i in 0...edgeIds.length) {
      if (edgeIds[i] == edgeId) return i;
    }
    final prefixed = "sketch:" + edgeId;
    for (i in 0...edgeIds.length) {
      if (edgeIds[i] == prefixed) return i;
    }
    return -1;
  }

  /** Offset a single straight edge `edgeIdx` of a CCW polygon outward by `shift` and re-intersect neighbors. */
  public static function offsetPolygonEdge(pts:Array<LoweredPoint2D>, edgeIdx:Int,
      shift:Float):Null<Array<LoweredPoint2D>> {
    final n = pts.length;
    if (n < 3) return null;
    final prevIdx = (edgeIdx - 1 + n) % n;
    final nextIdx = (edgeIdx + 1) % n;
    final next2Idx = (edgeIdx + 2) % n;

    final p0 = pts[edgeIdx];
    final p1 = pts[nextIdx];
    final dx = p1.x - p0.x;
    final dy = p1.y - p0.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len <= 1e-12) return null;
    // Outward normal for CCW edge: (dy/len, -dx/len).
    final nx = dy / len;
    final ny = -dx / len;
    final s0:LoweredPoint2D = {x: p0.x + nx * shift, y: p0.y + ny * shift};
    final s1:LoweredPoint2D = {x: p1.x + nx * shift, y: p1.y + ny * shift};

    final newStart = intersectLines2D(pts[prevIdx], p0, s0, s1);
    final newEnd = intersectLines2D(s0, s1, p1, pts[next2Idx]);
    if (newStart == null || newEnd == null) return null;

    final out = pts.copy();
    out[edgeIdx] = newStart;
    out[nextIdx] = newEnd;
    return HxonSketchLowerer.isValidSimpleLoop(out) ? out : null;
  }

  static function intersectLines2D(a0:LoweredPoint2D, a1:LoweredPoint2D, b0:LoweredPoint2D,
      b1:LoweredPoint2D):Null<LoweredPoint2D> {
    final dax = a1.x - a0.x;
    final day = a1.y - a0.y;
    final dbx = b1.x - b0.x;
    final dby = b1.y - b0.y;
    final denom = dax * dby - day * dbx;
    if (Math.abs(denom) <= 1e-12) return null;
    final t = ((b0.x - a0.x) * dby - (b0.y - a0.y) * dbx) / denom;
    final ix = a0.x + t * dax;
    final iy = a0.y + t * day;
    return (Math.isFinite(ix) && Math.isFinite(iy)) ? {x: ix, y: iy} : null;
  }

  public static function buildCornerReliefLoop(center:LoweredPoint2D, kind:SheetReliefKind,
      size:Float):Array<LoweredPoint2D> {
    final r = size * 0.5;
    return switch kind {
      case SheetReliefRectangular:
        [
          {x: center.x - r, y: center.y - r},
          {x: center.x + r, y: center.y - r},
          {x: center.x + r, y: center.y + r},
          {x: center.x - r, y: center.y + r}
        ];
      case SheetReliefObround:
        final segs = 12;
        final pts:Array<LoweredPoint2D> = [];
        for (i in 0...segs + 1) {
          final a = -Math.PI * 0.5 + Math.PI * (i / segs);
          pts.push({x: center.x + r * 0.5 + Math.cos(a) * r, y: center.y + Math.sin(a) * r});
        }
        for (i in 0...segs + 1) {
          final a = Math.PI * 0.5 + Math.PI * (i / segs);
          pts.push({x: center.x - r * 0.5 + Math.cos(a) * r, y: center.y + Math.sin(a) * r});
        }
        pts;
      case SheetReliefCircular, SheetReliefNone:
        final segs = 24;
        [for (i in 0...segs) {
          final a = 2.0 * Math.PI * (i / segs);
          {x: center.x + Math.cos(a) * r, y: center.y + Math.sin(a) * r};
        }];
    };
  }

  /** The profile's edge ids in the order of its normalized loop of `count` points, or generated ones. */
  public static function orientedEdgeIds(rawEdgeIds:Null<Array<String>>, count:Int, wasCw:Bool):Array<String> {
    return if (rawEdgeIds != null && rawEdgeIds.length == count) {
      if (wasCw) {
        final rev:Array<String> = [];
        var idx = rawEdgeIds.length - 1;
        while (idx >= 0) {
          final orig = idx == 0 ? (rawEdgeIds.length - 1) : (idx - 1);
          rev.push(rawEdgeIds[orig]);
          idx--;
        }
        rev;
      } else {
        rawEdgeIds.copy();
      }
    } else {
      [for (k in 0...count) 'sketch:e$k'];
    };
  }
}
