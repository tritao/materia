package materia.image;

import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedPanelFrame;
import materia.image.ShadedMeshRenderer.ShadedPanelPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderPlan;
import materia.image.ShadedRenderCompositor.RenderCanvas;
import materia.image.ShadedRenderCompositor.RgbColor;
import materia.image.ShadedRenderPlanner.CameraBasis;
import materia.image.ShadedRenderPlanner.PanelRect;
import materia.image.ShadedRenderPlanner.SceneBounds;
import materia.image.ShadedRenderPlanner.SectionPlane;
import std.bytes.Bytes;

private struct ClipVertex {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;
}

private struct ScreenTri {
  public final x0:Float;
  public final y0:Float;
  public final z0:Float;
  public final x1:Float;
  public final y1:Float;
  public final z1:Float;
  public final x2:Float;
  public final y2:Float;
  public final z2:Float;
  public final n0x:Float;
  public final n0y:Float;
  public final n0z:Float;
  public final n1x:Float;
  public final n1y:Float;
  public final n1z:Float;
  public final n2x:Float;
  public final n2y:Float;
  public final n2z:Float;
  public final backface:Bool;
}

private struct ScreenSegment {
  public final x0:Float;
  public final y0:Float;
  public final z0:Float;
  public final x1:Float;
  public final y1:Float;
  public final z1:Float;
}

/**
 * Pure-Haxe, zero-GPU CPU z-buffered triangle and feature-edge software rasterizer fallback.
 *
 * Implements analytical section-plane clipping with cut-interior shading, three-point studio CAD
 * lighting, and depth-tested edge segments for headless inspection sheets.
 */
class SoftwareMeshRasterizer {
  /** Rasterize `items` according to `plan` and return the composited raw RGBA8 pixel buffer. */
  public static function renderSoftwareRgba(items:Array<ShadedMeshItem>, plan:ShadedRenderPlan):Bytes {
    final pixelCount = plan.width * plan.height;
    final pixels = Bytes.alloc(pixelCount * 4);
    final depth = [for (_ in 0...pixelCount) Math.NEGATIVE_INFINITY];
    final canvas = RenderCanvas(plan.width, plan.height, pixels, depth, plan.dark);
    ShadedRenderCompositor.fillStudioBackground(canvas);

    final bounds = SceneBounds(plan.minX, plan.minY, plan.minZ, plan.maxX, plan.maxY, plan.maxZ);
    final sec = plan.section;
    final section = sec == null ? null : SectionPlane(sec.axis, sec.offset, sec.keepGreater, sec.tag);
    final edgeColor = plan.dark ? RgbColor(215, 224, 236) : RgbColor(30, 38, 48);

    for (panelPlan in plan.panels) {
      rasterizePanel(canvas, panelPlan, bounds, items, section, plan, edgeColor);
    }

    ShadedRenderCompositor.drawGridDividers(canvas, plan.cols, plan.rows, plan.cellW, plan.cellH);
    return pixels;
  }

  /** Rasterize per-frame mesh lists into their corresponding panel rectangles and return raw RGBA8 pixels. */
  public static function renderFramesSoftwareRgba(frames:Array<ShadedPanelFrame>, plan:ShadedRenderPlan):Bytes {
    final pixelCount = plan.width * plan.height;
    final pixels = Bytes.alloc(pixelCount * 4);
    final depth = [for (_ in 0...pixelCount) Math.NEGATIVE_INFINITY];
    final canvas = RenderCanvas(plan.width, plan.height, pixels, depth, plan.dark);
    ShadedRenderCompositor.fillStudioBackground(canvas);

    final bounds = SceneBounds(plan.minX, plan.minY, plan.minZ, plan.maxX, plan.maxY, plan.maxZ);
    final sec = plan.section;
    final section = sec == null ? null : SectionPlane(sec.axis, sec.offset, sec.keepGreater, sec.tag);
    final edgeColor = plan.dark ? RgbColor(215, 224, 236) : RgbColor(30, 38, 48);

    for (idx in 0...plan.panels.length) {
      if (idx >= frames.length) break;
      rasterizePanel(canvas, plan.panels[idx], bounds, frames[idx].items, section, plan, edgeColor);
    }

    ShadedRenderCompositor.drawGridDividers(canvas, plan.cols, plan.rows, plan.cellW, plan.cellH);
    return pixels;
  }

  /** Rasterize `items` according to `plan` and encode the composited RGBA PNG image. */
  public static function renderSoftware(items:Array<ShadedMeshItem>, plan:ShadedRenderPlan):Bytes
    return Png.rgba(plan.width, plan.height, renderSoftwareRgba(items, plan));

  /** Rasterize per-frame mesh lists according to `plan` and encode the composited RGBA PNG image. */
  public static function renderFramesSoftware(frames:Array<ShadedPanelFrame>, plan:ShadedRenderPlan):Bytes
    return Png.rgba(plan.width, plan.height, renderFramesSoftwareRgba(frames, plan));

  static function rasterizePanel(canvas:RenderCanvas, panelPlan:ShadedPanelPlan, bounds:SceneBounds,
      items:Array<ShadedMeshItem>, section:Null<SectionPlane>, plan:ShadedRenderPlan, edgeColor:RgbColor):Void {
    final cam = CameraBasis(panelPlan.label, panelPlan.ux, panelPlan.uy, panelPlan.uz, panelPlan.vx, panelPlan.vy,
      panelPlan.vz, panelPlan.wx, panelPlan.wy, panelPlan.wz);
    final panel = ShadedRenderPlanner.fitPanel({
      x: panelPlan.x,
      y: panelPlan.y,
      w: panelPlan.w,
      h: panelPlan.h
    }, bounds, cam);

    for (item in items) {
      rasterizeItem(canvas, panel, cam, item, section);
    }
    if (plan.showEdges) {
      for (item in items) {
        drawItemEdges(canvas, panel, cam, item, section, edgeColor);
      }
    }
    ShadedRenderCompositor.drawPanelDecorations(canvas, panel, cam, section, plan.showAxes, plan.showLabels);
  }

  static function rasterizeItem(canvas:RenderCanvas, panel:PanelRect, cam:CameraBasis, item:ShadedMeshItem,
      section:Null<SectionPlane>):Void {
    final verts = item.vertices;
    final norms = item.normals;
    final hasNormals = norms != null && norms.length >= item.vertexCount * 24;
    final indices = item.indices;
    final triCount = Math.trunc(item.indexCount / 3);
    final vertCount = item.vertexCount;
    for (t in 0...triCount) {
      final i0 = indices.getInt32(t * 12);
      final i1 = indices.getInt32(t * 12 + 4);
      final i2 = indices.getInt32(t * 12 + 8);
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= vertCount || i1 >= vertCount || i2 >= vertCount) continue;

      final v0 = readVertex(verts, norms, hasNormals, i0);
      final v1 = readVertex(verts, norms, hasNormals, i1);
      final v2 = readVertex(verts, norms, hasNormals, i2);

      if (section == null) {
        final tri = projectTriangle(panel, cam, v0, v1, v2);
        if (tri != null) rasterizeTriangle(canvas, panel, tri, item, false);
      } else {
        final clipped = clipTriangle(v0, v1, v2, section);
        if (clipped.length >= 3) {
          final triA = projectTriangle(panel, cam, clipped[0], clipped[1], clipped[2]);
          if (triA != null) rasterizeTriangle(canvas, panel, triA, item, true);
        }
        if (clipped.length == 4) {
          final triB = projectTriangle(panel, cam, clipped[0], clipped[2], clipped[3]);
          if (triB != null) rasterizeTriangle(canvas, panel, triB, item, true);
        }
      }
    }
  }

  static function readVertex(verts:Bytes, norms:Null<Bytes>, hasNormals:Bool, index:Int):ClipVertex {
    final base = index * 24;
    final x = verts.getDouble(base);
    final y = verts.getDouble(base + 8);
    final z = verts.getDouble(base + 16);
    if (hasNormals && norms != null) {
      return ClipVertex(x, y, z, norms.getDouble(base), norms.getDouble(base + 8), norms.getDouble(base + 16));
    }
    return ClipVertex(x, y, z, 0.0, 0.0, 0.0);
  }

  static function signedSectionDist(v:ClipVertex, section:SectionPlane):Float {
    final coord = switch section.axis {
      case 0: v.x;
      case 1: v.y;
      default: v.z;
    };
    return section.keepGreater ? coord - section.offset : section.offset - coord;
  }

  static function clipTriangle(v0:ClipVertex, v1:ClipVertex, v2:ClipVertex,
      section:SectionPlane):Array<ClipVertex> {
    final input = [v0, v1, v2];
    final out:Array<ClipVertex> = [];
    for (i in 0...3) {
      final a = input[i];
      final b = input[(i + 1) % 3];
      final da = signedSectionDist(a, section);
      final db = signedSectionDist(b, section);
      final inA = da >= 0.0;
      final inB = db >= 0.0;
      if (inA) out.push(a);
      if (inA != inB) {
        final denom = da - db;
        final t = Math.abs(denom) > 1e-12 ? da / denom : 0.5;
        out.push(ClipVertex(a.x + (b.x - a.x) * t,
          a.y + (b.y - a.y) * t,
          a.z + (b.z - a.z) * t,
          a.nx + (b.nx - a.nx) * t,
          a.ny + (b.ny - a.ny) * t,
          a.nz + (b.nz - a.nz) * t));
      }
    }
    return out;
  }

  static function projectTriangle(panel:PanelRect, cam:CameraBasis, v0:ClipVertex, v1:ClipVertex,
      v2:ClipVertex):Null<ScreenTri> {
    final ex1 = v1.x - v0.x;
    final ey1 = v1.y - v0.y;
    final ez1 = v1.z - v0.z;
    final ex2 = v2.x - v0.x;
    final ey2 = v2.y - v0.y;
    final ez2 = v2.z - v0.z;
    final fnx = ey1 * ez2 - ez1 * ey2;
    final fny = ez1 * ex2 - ex1 * ez2;
    final fnz = ex1 * ey2 - ey1 * ex2;
    final fLen = Math.sqrt(fnx * fnx + fny * fny + fnz * fnz);
    if (!Math.isFinite(fLen) || fLen <= 1e-12) return null;
    final ufnx = fnx / fLen;
    final ufny = fny / fLen;
    final ufnz = fnz / fLen;
    final faceCamZ = ufnx * cam.wx + ufny * cam.wy + ufnz * cam.wz;
    final backface = faceCamZ < 0.0;

    final midX = panel.x + panel.w * 0.5;
    final midY = panel.y + 18.0 + (panel.h - 22.0) * 0.5;

    final d0x = v0.x - panel.cx;
    final d0y = v0.y - panel.cy;
    final d0z = v0.z - panel.cz;
    final x0 = midX + (d0x * cam.ux + d0y * cam.uy + d0z * cam.uz) * panel.scale;
    final y0 = midY - (d0x * cam.vx + d0y * cam.vy + d0z * cam.vz) * panel.scale;
    final z0 = d0x * cam.wx + d0y * cam.wy + d0z * cam.wz;

    final d1x = v1.x - panel.cx;
    final d1y = v1.y - panel.cy;
    final d1z = v1.z - panel.cz;
    final x1 = midX + (d1x * cam.ux + d1y * cam.uy + d1z * cam.uz) * panel.scale;
    final y1 = midY - (d1x * cam.vx + d1y * cam.vy + d1z * cam.vz) * panel.scale;
    final z1 = d1x * cam.wx + d1y * cam.wy + d1z * cam.wz;

    final d2x = v2.x - panel.cx;
    final d2y = v2.y - panel.cy;
    final d2z = v2.z - panel.cz;
    final x2 = midX + (d2x * cam.ux + d2y * cam.uy + d2z * cam.uz) * panel.scale;
    final y2 = midY - (d2x * cam.vx + d2y * cam.vy + d2z * cam.vz) * panel.scale;
    final z2 = d2x * cam.wx + d2y * cam.wy + d2z * cam.wz;

    final n0 = camSpaceNormal(v0, ufnx, ufny, ufnz, cam);
    final n1 = camSpaceNormal(v1, ufnx, ufny, ufnz, cam);
    final n2 = camSpaceNormal(v2, ufnx, ufny, ufnz, cam);
    return ScreenTri(x0, y0, z0, x1, y1, z1, x2, y2, z2, n0.x, n0.y, n0.z, n1.x, n1.y, n1.z, n2.x, n2.y, n2.z,
      backface);
  }

  static function camSpaceNormal(v:ClipVertex, fnx:Float, fny:Float, fnz:Float,
      cam:CameraBasis):{
        x:Float,
        y:Float,
        z:Float
      } {
    final lenSq = v.nx * v.nx + v.ny * v.ny + v.nz * v.nz;
    var wx = fnx;
    var wy = fny;
    var wz = fnz;
    if (Math.isFinite(lenSq) && lenSq > 1e-10) {
      final inv = 1.0 / Math.sqrt(lenSq);
      wx = v.nx * inv;
      wy = v.ny * inv;
      wz = v.nz * inv;
    }
    var cx = wx * cam.ux + wy * cam.uy + wz * cam.uz;
    var cy = wx * cam.vx + wy * cam.vy + wz * cam.vz;
    var cz = wx * cam.wx + wy * cam.wy + wz * cam.wz;
    if (cz < 0.0) {
      cx = -cx;
      cy = -cy;
      cz = -cz;
    }
    return {x: cx, y: cy, z: cz};
  }

  static function rasterizeTriangle(canvas:RenderCanvas, panel:PanelRect, tri:ScreenTri, item:ShadedMeshItem,
      sectioned:Bool):Void {
    final area = (tri.x1 - tri.x0) * (tri.y2 - tri.y0) - (tri.y1 - tri.y0) * (tri.x2 - tri.x0);
    if (Math.abs(area) < 1e-5) return;
    final invArea = 1.0 / area;

    final minX = Math.max(panel.x, Math.floor(Math.min(tri.x0, Math.min(tri.x1, tri.x2)))).toInt();
    final maxX = Math.min(panel.x + panel.w - 1, Math.ceil(Math.max(tri.x0, Math.max(tri.x1, tri.x2)))).toInt();
    final minY = Math.max(panel.y, Math.floor(Math.min(tri.y0, Math.min(tri.y1, tri.y2)))).toInt();
    final maxY = Math.min(panel.y + panel.h - 1, Math.ceil(Math.max(tri.y0, Math.max(tri.y1, tri.y2)))).toInt();
    if (minX > maxX || minY > maxY) return;

    final cutInterior = sectioned && tri.backface;
    final baseR = cutInterior ? 0.84 : item.r;
    final baseG = cutInterior ? 0.42 : item.g;
    final baseB = cutInterior ? 0.30 : item.b;
    final metallic = cutInterior ? 0.05 : item.metallic;
    final roughness = cutInterior ? 0.72 : item.roughness;
    final shininess = 10.0 + (1.0 - Math.max(0.0, Math.min(1.0, roughness))) * 54.0;
    final specWeight = 0.14 + 0.40 * Math.max(0.0, Math.min(1.0, metallic));

    final width = canvas.width;
    final depth = canvas.depth;
    final pixels = canvas.pixels;

    for (py in minY...(maxY + 1)) {
      final fy = py + 0.5;
      final rowOffset = py * width;
      for (px in minX...(maxX + 1)) {
        final fx = px + 0.5;
        final w0 = ((tri.x1 - fx) * (tri.y2 - fy) - (tri.y1 - fy) * (tri.x2 - fx)) * invArea;
        if (w0 < -1e-6) continue;
        final w1 = ((tri.x2 - fx) * (tri.y0 - fy) - (tri.y2 - fy) * (tri.x0 - fx)) * invArea;
        if (w1 < -1e-6) continue;
        final w2 = 1.0 - w0 - w1;
        if (w2 < -1e-6) continue;

        final z = w0 * tri.z0 + w1 * tri.z1 + w2 * tri.z2;
        final pIdx = rowOffset + px;
        if (z <= depth[pIdx]) continue;
        depth[pIdx] = z;

        var nx = w0 * tri.n0x + w1 * tri.n1x + w2 * tri.n2x;
        var ny = w0 * tri.n0y + w1 * tri.n1y + w2 * tri.n2y;
        var nz = w0 * tri.n0z + w1 * tri.n1z + w2 * tri.n2z;
        final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
        if (nLen > 1e-12) {
          final invN = 1.0 / nLen;
          nx *= invN;
          ny *= invN;
          nz *= invN;
        }

        // Three-point studio CAD lighting (camera space: +X right, +Y up, +Z toward viewer).
        final keyDot = Math.max(0.0, nx * -0.45 + ny * 0.62 + nz * 0.64);
        final fillDot = Math.max(0.0, nx * 0.68 + ny * -0.22 + nz * 0.70);
        final rimDot = Math.max(0.0, nx * 0.12 + ny * -0.78 + nz * 0.30);
        final hemi = 0.25 + 0.11 * (ny * 0.5 + 0.5);

        // Halfway vector for key light + view (0, 0, 1).
        final hx = -0.45;
        final hy = 0.62;
        final hz = 1.64;
        final hLen = Math.sqrt(hx * hx + hy * hy + hz * hz);
        final ndh = Math.max(0.0, (nx * hx + ny * hy + nz * hz) / hLen);
        final spec = specWeight * Math.pow(ndh, shininess);

        final litR = baseR * (hemi + keyDot * 0.74 + fillDot * 0.22 + rimDot * 0.12) + spec * 0.96;
        final litG = baseG * (hemi + keyDot * 0.73 + fillDot * 0.25 + rimDot * 0.14) + spec * 0.97;
        final litB = baseB * (hemi + keyDot * 0.71 + fillDot * 0.29 + rimDot * 0.18) + spec;

        final byteIdx = pIdx * 4;
        pixels.set(byteIdx, toByte(litR));
        pixels.set(byteIdx + 1, toByte(litG));
        pixels.set(byteIdx + 2, toByte(litB));
        pixels.set(byteIdx + 3, 255);
      }
    }
  }

  static function drawItemEdges(canvas:RenderCanvas, panel:PanelRect, cam:CameraBasis, item:ShadedMeshItem,
      section:Null<SectionPlane>, color:RgbColor):Void {
    final segs = item.edgeSegments;
    if (segs == null || segs.length < 48) return;
    final segCount = Math.trunc(segs.length / 48);
    final midX = panel.x + panel.w * 0.5;
    final midY = panel.y + 18.0 + (panel.h - 22.0) * 0.5;
    final depthBias = 1.25 / Math.max(1e-4, panel.scale);

    for (s in 0...segCount) {
      final base = s * 48;
      var ax = segs.getDouble(base);
      var ay = segs.getDouble(base + 8);
      var az = segs.getDouble(base + 16);
      var bx = segs.getDouble(base + 24);
      var by = segs.getDouble(base + 32);
      var bz = segs.getDouble(base + 40);

      if (section != null) {
        final da = signedSectionDist(ClipVertex(ax, ay, az, 0, 0, 0), section);
        final db = signedSectionDist(ClipVertex(bx, by, bz, 0, 0, 0), section);
        if (da < 0.0 && db < 0.0) continue;
        if (da < 0.0 || db < 0.0) {
          final denom = da - db;
          final t = Math.abs(denom) > 1e-12 ? da / denom : 0.5;
          final ix = ax + (bx - ax) * t;
          final iy = ay + (by - ay) * t;
          final iz = az + (bz - az) * t;
          if (da < 0.0) {
            ax = ix;
            ay = iy;
            az = iz;
          } else {
            bx = ix;
            by = iy;
            bz = iz;
          }
        }
      }

      final dax = ax - panel.cx;
      final day = ay - panel.cy;
      final daz = az - panel.cz;
      final sx0 = midX + (dax * cam.ux + day * cam.uy + daz * cam.uz) * panel.scale;
      final sy0 = midY - (dax * cam.vx + day * cam.vy + daz * cam.vz) * panel.scale;
      final sz0 = dax * cam.wx + day * cam.wy + daz * cam.wz + depthBias;

      final dbx = bx - panel.cx;
      final dby = by - panel.cy;
      final dbz = bz - panel.cz;
      final sx1 = midX + (dbx * cam.ux + dby * cam.uy + dbz * cam.uz) * panel.scale;
      final sy1 = midY - (dbx * cam.vx + dby * cam.vy + dbz * cam.vz) * panel.scale;
      final sz1 = dbx * cam.wx + dby * cam.wy + dbz * cam.wz + depthBias;

      drawDepthLine(canvas, panel, ScreenSegment(sx0, sy0, sz0, sx1, sy1, sz1), color);
    }
  }

  static function drawDepthLine(canvas:RenderCanvas, panel:PanelRect, seg:ScreenSegment, color:RgbColor):Void {
    final dx = seg.x1 - seg.x0;
    final dy = seg.y1 - seg.y0;
    final steps = Math.ceil(Math.max(Math.abs(dx), Math.abs(dy)));
    if (steps <= 0) return;
    final minX = panel.x;
    final maxX = panel.x + panel.w - 1;
    final minY = panel.y;
    final maxY = panel.y + panel.h - 1;
    final invSteps = 1.0 / steps;
    final width = canvas.width;
    final depth = canvas.depth;
    final pixels = canvas.pixels;

    for (i in 0...(steps + 1)) {
      final t = i * invSteps;
      final px = Math.floor(seg.x0 + dx * t);
      final py = Math.floor(seg.y0 + dy * t);
      if (px < minX || px > maxX || py < minY || py > maxY) continue;
      final z = seg.z0 + (seg.z1 - seg.z0) * t;
      final pIdx = py * width + px;
      if (z < depth[pIdx]) continue;
      final byteIdx = pIdx * 4;
      final oldR = pixels.get(byteIdx);
      final oldG = pixels.get(byteIdx + 1);
      final oldB = pixels.get(byteIdx + 2);
      pixels.set(byteIdx, Math.trunc(oldR * 0.25 + color.r * 0.75));
      pixels.set(byteIdx + 1, Math.trunc(oldG * 0.25 + color.g * 0.75));
      pixels.set(byteIdx + 2, Math.trunc(oldB * 0.25 + color.b * 0.75));
      pixels.set(byteIdx + 3, 255);
    }
  }

  static function toByte(v:Float):Int {
    final scaled = Math.round(Math.max(0.0, Math.min(1.0, v)) * 255.0);
    if (scaled < 0) return 0;
    return scaled > 255 ? 255 : scaled;
  }
}
