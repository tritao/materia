package materia.cabinetry;

import materia.cabinetry.CabinetUnits.PanelDado;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelNesting.NestedSheet;
import std.Comparison;

private struct Box3Bounds {
  public final minX:Float;
  public final minY:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final minZ:Float;
  public final maxZ:Float;
}

private struct BlindBoreCollar {
  public final x0:Float;
  public final y0:Float;
  public final x1:Float;
  public final y1:Float;
  public final cx:Float;
  public final cy:Float;
  public final radius:Float;
  public final floorZ:Float;
  public final topZ:Float;
}

/** Closed outward-CCW triangle mesh in metres (stock-centred frame) representing expected finished panels. */
struct TargetTriangleMesh {
  public final positions:Array<Float>;
  public final indices:Array<Int>;
}

private typedef ActiveTargetBore = {
  final xMm:Float;
  final yMm:Float;
  final radiusMm:Float;
  final depthMm:Float;
  final x0:Float;
  final y0:Float;
  final x1:Float;
  final y1:Float;
}

/**
 * Pure-data closed triangle mesh builder for nested cabinetry sheets (metres, stock-centred frame).
 *
 * Subtracts internal rectangular `cutouts` plus active blind dados and circular bores (System-32 pins
 * and 35 mm hinge cups) matching `RouterProfile` so `materia.stock.Stock.fromTriangles` can verify
 * cut accuracy and gouge depth with zero OCCT/CAD dependency.
 */
class PanelTargetMesh {
  static inline final EPS = 1e-6;

  /**
   * Build a closed outward-CCW triangle mesh representing every placed panel on `sheet`, subtracting
   * internal rectangular `cutouts` plus active blind dados and bores matching `profile`.
   */
  public static function build(sheet:NestedSheet, ?profile:RouterProfile):TargetTriangleMesh {
    final cfg = profile ?? RouterProfile();
    final positions:Array<Float> = [];
    final indices:Array<Int> = [];
    final cx = sheet.boardLengthMm * 0.5;
    final cy = sheet.boardWidthMm * 0.5;
    final halfZ = sheet.thicknessMm * 0.5 / 1000.0;
    final minZ = -halfZ;
    final maxZ = halfZ;
    final maxDadoDepthMm = Math.max(1.0, sheet.thicknessMm - 2.0);
    final maxPinDepthMm = Math.max(1.0, sheet.thicknessMm - 3.0);
    final maxHingeDepthMm = Math.max(1.0, sheet.thicknessMm - 2.5);

    for (panel in sheet.placements) {
      final activeDados:Array<PanelDado> = [];
      if (cfg.includeDados) {
        for (d in panel.dados) {
          final grooveW = d.lengthMm >= d.widthMm ? d.widthMm : d.lengthMm;
          if (d.lengthMm > EPS && d.widthMm > EPS && d.depthMm > EPS && grooveW + EPS >= cfg.toolDiameterMm) {
            activeDados.push(d);
          }
        }
      }

      final activeBores:Array<ActiveTargetBore> = [];
      if (cfg.includeDrilling && sheet.thicknessMm >= 14.0) {
        final pinHoles = PanelCnc.collectShelfPinBores([panel], sheet.thicknessMm, cfg.shelfPinDepthMm);
        final rMm = cfg.drillDiameterMm * 0.5;
        for (h in pinHoles) {
          final lx = h.xMm - panel.x;
          final ly = h.yMm - panel.y;
          final pad = 1.0;
          final bx0 = Math.max(0.0, lx - rMm - pad);
          final by0 = Math.max(0.0, ly - rMm - pad);
          final bx1 = Math.min(panel.width, lx + rMm + pad);
          final by1 = Math.min(panel.height, ly + rMm + pad);
          if (bx1 - bx0 > EPS && by1 - by0 > EPS) {
            activeBores.push({
              xMm: lx,
              yMm: ly,
              radiusMm: rMm,
              depthMm: Math.min(h.depthMm, maxPinDepthMm),
              x0: bx0,
              y0: by0,
              x1: bx1,
              y1: by1
            });
          }
        }
      }
      if (cfg.includeHingeBores && sheet.thicknessMm >= 12.0) {
        final hingeHoles = PanelCnc.collectHingeCupBores([panel], sheet.thicknessMm, cfg.hingeBoreDepthMm);
        final rMm = cfg.hingeBoreDiameterMm * 0.5;
        for (h in hingeHoles) {
          final lx = h.xMm - panel.x;
          final ly = h.yMm - panel.y;
          final pad = 1.0;
          final bx0 = Math.max(0.0, lx - rMm - pad);
          final by0 = Math.max(0.0, ly - rMm - pad);
          final bx1 = Math.min(panel.width, lx + rMm + pad);
          final by1 = Math.min(panel.height, ly + rMm + pad);
          if (bx1 - bx0 > EPS && by1 - by0 > EPS) {
            activeBores.push({
              xMm: lx,
              yMm: ly,
              radiusMm: rMm,
              depthMm: Math.min(h.depthMm, maxHingeDepthMm),
              x0: bx0,
              y0: by0,
              x1: bx1,
              y1: by1
            });
          }
        }
      }

      if (panel.cutouts.length == 0 && activeDados.length == 0 && activeBores.length == 0) {
        appendOutwardBoxZ(positions, indices, Box3Bounds((panel.x - cx) / 1000.0, (panel.y - cy) / 1000.0,
          (panel.x + panel.width - cx) / 1000.0, (panel.y + panel.height - cy) / 1000.0, minZ, maxZ));
        continue;
      }

      final xs:Array<Float> = [0.0, panel.width];
      final ys:Array<Float> = [0.0, panel.height];
      for (c in panel.cutouts) {
        final ax = Math.max(0.0, Math.min(panel.width, c.xMm));
        final bx = Math.max(0.0, Math.min(panel.width, c.xMm + c.lengthMm));
        final ay = Math.max(0.0, Math.min(panel.height, c.yMm));
        final by = Math.max(0.0, Math.min(panel.height, c.yMm + c.widthMm));
        if (bx - ax > EPS && by - ay > EPS) {
          xs.push(ax);
          xs.push(bx);
          ys.push(ay);
          ys.push(by);
        }
      }
      for (d in activeDados) {
        final ax = Math.max(0.0, Math.min(panel.width, d.xMm));
        final bx = Math.max(0.0, Math.min(panel.width, d.xMm + d.lengthMm));
        final ay = Math.max(0.0, Math.min(panel.height, d.yMm));
        final by = Math.max(0.0, Math.min(panel.height, d.yMm + d.widthMm));
        if (bx - ax > EPS && by - ay > EPS) {
          xs.push(ax);
          xs.push(bx);
          ys.push(ay);
          ys.push(by);
        }
      }

      final ux = uniqueSorted(xs);
      final uy = uniqueSorted(ys);
      for (ix in 0...(ux.length - 1)) {
        final x0 = ux[ix];
        final x1 = ux[ix + 1];
        final midX = (x0 + x1) * 0.5;
        for (iy in 0...(uy.length - 1)) {
          final y0 = uy[iy];
          final y1 = uy[iy + 1];
          final midY = (y0 + y1) * 0.5;
          var insideCutout = false;
          for (c in panel.cutouts) {
            if (midX > c.xMm + EPS && midX < c.xMm + c.lengthMm - EPS && midY > c.yMm + EPS
              && midY < c.yMm + c.widthMm - EPS) {
              insideCutout = true;
              break;
            }
          }
          if (insideCutout) continue;

          var dadoDepthMm = 0.0;
          for (d in activeDados) {
            if (midX > d.xMm + EPS && midX < d.xMm + d.lengthMm - EPS && midY > d.yMm + EPS
              && midY < d.yMm + d.widthMm - EPS) {
              final clamped = Math.min(d.depthMm, maxDadoDepthMm);
              if (clamped > dadoDepthMm) dadoDepthMm = clamped;
            }
          }
          final topZ = maxZ - dadoDepthMm / 1000.0;

          // 1. Subtract each bore's local bounding box from the cell's exterior rectangles.
          var rects:Array<{x0:Float, y0:Float, x1:Float, y1:Float}> = [{x0: x0, y0: y0, x1: x1, y1: y1}];
          final cellBores:Array<ActiveTargetBore> = [];
          for (b in activeBores) {
            if (b.x1 <= x0 + EPS || b.x0 >= x1 - EPS || b.y1 <= y0 + EPS || b.y0 >= y1 - EPS) continue;
            cellBores.push(b);
            final nextRects:Array<{x0:Float, y0:Float, x1:Float, y1:Float}> = [];
            for (r in rects) {
              final ix0 = Math.max(r.x0, b.x0);
              final iy0 = Math.max(r.y0, b.y0);
              final ix1 = Math.min(r.x1, b.x1);
              final iy1 = Math.min(r.y1, b.y1);
              if (ix1 - ix0 <= EPS || iy1 - iy0 <= EPS) {
                nextRects.push(r);
                continue;
              }
              if (ix0 - r.x0 > EPS) nextRects.push({x0: r.x0, y0: r.y0, x1: ix0, y1: r.y1});
              if (r.x1 - ix1 > EPS) nextRects.push({x0: ix1, y0: r.y0, x1: r.x1, y1: r.y1});
              if (iy0 - r.y0 > EPS) nextRects.push({x0: ix0, y0: r.y0, x1: ix1, y1: iy0});
              if (r.y1 - iy1 > EPS) nextRects.push({x0: ix0, y0: iy1, x1: ix1, y1: r.y1});
            }
            rects = nextRects;
          }

          // 2. Emit all exterior rectangles at full cell height, then each bore's unsplit collar once.
          for (r in rects) {
            appendOutwardBoxZ(positions, indices, Box3Bounds((panel.x + r.x0 - cx) / 1000.0,
              (panel.y + r.y0 - cy) / 1000.0, (panel.x + r.x1 - cx) / 1000.0, (panel.y + r.y1 - cy) / 1000.0,
              minZ, topZ));
          }
          for (b in cellBores) {
            final ix0 = Math.max(x0, b.x0);
            final iy0 = Math.max(y0, b.y0);
            final ix1 = Math.min(x1, b.x1);
            final iy1 = Math.min(y1, b.y1);
            if (ix1 - ix0 <= EPS || iy1 - iy0 <= EPS) continue;
            final wx0 = (panel.x + ix0 - cx) / 1000.0;
            final wy0 = (panel.y + iy0 - cy) / 1000.0;
            final wx1 = (panel.x + ix1 - cx) / 1000.0;
            final wy1 = (panel.y + iy1 - cy) / 1000.0;
            final floorZ = Math.min(topZ, maxZ - b.depthMm / 1000.0);
            if (floorZ >= topZ - 1e-9) {
              appendOutwardBoxZ(positions, indices, Box3Bounds(wx0, wy0, wx1, wy1, minZ, topZ));
              continue;
            }
            final bcx = (panel.x + b.xMm - cx) / 1000.0;
            final bcy = (panel.y + b.yMm - cy) / 1000.0;
            final br = b.radiusMm / 1000.0;
            final fitsInsideCell = bcx - br > wx0 + 1e-6 && bcx + br < wx1 - 1e-6
              && bcy - br > wy0 + 1e-6 && bcy + br < wy1 - 1e-6;
            if (fitsInsideCell) {
              if (floorZ > minZ + 1e-9) {
                appendOutwardBoxZ(positions, indices, Box3Bounds(wx0, wy0, wx1, wy1, minZ, floorZ));
              }
              appendBlindBoreCollar(positions, indices,
                BlindBoreCollar(wx0, wy0, wx1, wy1, bcx, bcy, br, floorZ, topZ));
            } else {
              final cellMidX = (ix0 + ix1) * 0.5;
              final cellMidY = (iy0 + iy1) * 0.5;
              final dx = cellMidX - b.xMm;
              final dy = cellMidY - b.yMm;
              final cellTop = dx * dx + dy * dy < b.radiusMm * b.radiusMm ? floorZ : topZ;
              appendOutwardBoxZ(positions, indices, Box3Bounds(wx0, wy0, wx1, wy1, minZ, cellTop));
            }
          }
        }
      }
    }
    return TargetTriangleMesh(positions, indices);
  }

  static function uniqueSorted(values:Array<Float>):Array<Float> {
    final sorted = values.copy();
    sorted.sort((a, b) -> Comparison.compare(a, b));
    final out:Array<Float> = [];
    for (v in sorted) {
      if (out.length == 0 || Math.abs(v - out[out.length - 1]) > 1e-4) out.push(v);
    }
    return out;
  }

  static function appendOutwardBoxZ(positions:Array<Float>, indices:Array<Int>, bounds:Box3Bounds):Void {
    final minX = bounds.minX;
    final minY = bounds.minY;
    final maxX = bounds.maxX;
    final maxY = bounds.maxY;
    final minZ = bounds.minZ;
    final maxZ = bounds.maxZ;
    if (maxX - minX <= 1e-9 || maxY - minY <= 1e-9 || maxZ - minZ <= 1e-9) return;
    final base = (positions.length / 3).toInt();
    final verts = [
      minX, minY, minZ,
      maxX, minY, minZ,
      maxX, maxY, minZ,
      minX, maxY, minZ,
      minX, minY, maxZ,
      maxX, minY, maxZ,
      maxX, maxY, maxZ,
      minX, maxY, maxZ
    ];
    for (v in verts) positions.push(v);
    // Outward counter-clockwise faces: bottom (-Z), top (+Z), south (-Y), north (+Y), west (-X), east (+X).
    final tris = [
      0, 3, 2, 0, 2, 1,
      4, 5, 6, 4, 6, 7,
      0, 1, 5, 0, 5, 4,
      3, 7, 6, 3, 6, 2,
      0, 4, 7, 0, 7, 3,
      1, 2, 6, 1, 6, 5
    ];
    for (t in tris) indices.push(base + t);
  }

  /**
   * Append a watertight outward-CCW 24-segment collar forming rectangle `[x0, x1] x [y0, y1]` minus circular bore
   * `(cx, cy, radius)` over `[floorZ, topZ]`.
   */
  static function appendBlindBoreCollar(positions:Array<Float>, indices:Array<Int>, collar:BlindBoreCollar):Void {
    final x0 = collar.x0;
    final y0 = collar.y0;
    final x1 = collar.x1;
    final y1 = collar.y1;
    final cx = collar.cx;
    final cy = collar.cy;
    final radius = collar.radius;
    final floorZ = collar.floorZ;
    final topZ = collar.topZ;
    final segsPerEdge = 6;
    final total = segsPerEdge * 4;
    final bx:Array<Float> = [];
    final by:Array<Float> = [];
    final ix:Array<Float> = [];
    final iy:Array<Float> = [];

    for (s in 0...segsPerEdge) {
      final f = s / segsPerEdge;
      bx.push(x0 + (x1 - x0) * f);
      by.push(y0);
    }
    for (s in 0...segsPerEdge) {
      final f = s / segsPerEdge;
      bx.push(x1);
      by.push(y0 + (y1 - y0) * f);
    }
    for (s in 0...segsPerEdge) {
      final f = s / segsPerEdge;
      bx.push(x1 - (x1 - x0) * f);
      by.push(y1);
    }
    for (s in 0...segsPerEdge) {
      final f = s / segsPerEdge;
      bx.push(x0);
      by.push(y1 - (y1 - y0) * f);
    }
    final angles:Array<Float> = [for (k in 0...total) Math.atan2(by[k] - cy, bx[k] - cx)];
    var maxStep = 0.0;
    for (k in 0...total) {
      var diff = angles[(k + 1) % total] - angles[k];
      if (diff <= 0.0) diff += 2.0 * Math.PI;
      if (diff > maxStep) maxStep = diff;
    }
    // Circumscribe the circular bore so every point swept by the round bit lies strictly inside the target hole
    // (avoiding chord slivers that would register as false Z-gouges on tri-dexel verification).
    final maxAllowedR = Math.min(Math.min(cx - x0, x1 - cx), Math.min(cy - y0, y1 - cy)) - 0.00005;
    final circumR = Math.min(maxAllowedR, radius / Math.cos(maxStep * 0.5) + 0.00002);
    for (k in 0...total) {
      final angle = angles[k];
      ix.push(cx + circumR * Math.cos(angle));
      iy.push(cy + circumR * Math.sin(angle));
    }

    // Vertex layout per ring index k (4 vertices per k):
    // 0: outer bottom, 1: outer top, 2: inner bottom, 3: inner top.
    final base = (positions.length / 3).toInt();
    for (k in 0...total) {
      positions.push(bx[k]);
      positions.push(by[k]);
      positions.push(floorZ);
      positions.push(bx[k]);
      positions.push(by[k]);
      positions.push(topZ);
      positions.push(ix[k]);
      positions.push(iy[k]);
      positions.push(floorZ);
      positions.push(ix[k]);
      positions.push(iy[k]);
      positions.push(topZ);
    }

    for (k in 0...total) {
      final next = (k + 1) % total;
      final ob0 = base + k * 4;
      final ot0 = ob0 + 1;
      final ib0 = ob0 + 2;
      final it0 = ob0 + 3;
      final ob1 = base + next * 4;
      final ot1 = ob1 + 1;
      final ib1 = ob1 + 2;
      final it1 = ob1 + 3;

      // Top face (+Z)
      indices.push(ot0);
      indices.push(ot1);
      indices.push(it1);
      indices.push(ot0);
      indices.push(it1);
      indices.push(it0);

      // Bottom face (-Z)
      indices.push(ob0);
      indices.push(ib1);
      indices.push(ob1);
      indices.push(ob0);
      indices.push(ib0);
      indices.push(ib1);

      // Outer vertical wall (outward)
      indices.push(ob0);
      indices.push(ob1);
      indices.push(ot1);
      indices.push(ob0);
      indices.push(ot1);
      indices.push(ot0);

      // Inner bore wall (toward bore centre = outward from solid)
      indices.push(ib1);
      indices.push(ib0);
      indices.push(it0);
      indices.push(ib1);
      indices.push(it0);
      indices.push(it1);
    }
  }
}
