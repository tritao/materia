package materia.cad.commands;

import CadKit.CurveKind;
import CadKit.ShapeKind;
import materia.cad.Mesh;
import materia.cad.Shape;
import materia.cad.parametric.DocumentHxon;
import materia.cad.threads.Threads;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.image.ShadedMeshRenderer.ShadedRenderResult;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.ThreadRenderData;
import materia.material.MaterialLibrary;
import materia.project.drawing.DrawingProjection.DrawingAnalyticalCircle;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;

/** Headless STL binary export and 4-view orthographic SVG rendering helpers for `CadCommandHandler`. */
class CadExportHelpers {
  /** Encode a tessellated CadKit `Mesh` as a standard little-endian binary STL buffer. */
  public static function writeBinaryStl(mesh:Mesh, headerText:String = "Materia CadKit Binary STL"):Bytes {
    final triCount:Int = Math.trunc(mesh.indexCount / 3);
    final out = BytesBuffer();
    final headerBytes = Bytes.ofString(headerText);
    for (i in 0...80) out.addByte(i < headerBytes.length ? headerBytes.get(i) : 0);
    out.addInt32(triCount);

    final verts = mesh.vertices;
    final indices = mesh.indices;
    final vertexCount = mesh.vertexCount;
    for (t in 0...triCount) {
      final i0 = indices.getInt32((t * 3) * 4);
      final i1 = indices.getInt32((t * 3 + 1) * 4);
      final i2 = indices.getInt32((t * 3 + 2) * 4);
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= vertexCount || i1 >= vertexCount || i2 >= vertexCount) {
        throw Exception('STL mesh vertex index out of range ($i0, $i1, $i2 vs $vertexCount)');
      }
      final x0 = verts.getDouble(i0 * 24);
      final y0 = verts.getDouble(i0 * 24 + 8);
      final z0 = verts.getDouble(i0 * 24 + 16);
      final x1 = verts.getDouble(i1 * 24);
      final y1 = verts.getDouble(i1 * 24 + 8);
      final z1 = verts.getDouble(i1 * 24 + 16);
      final x2 = verts.getDouble(i2 * 24);
      final y2 = verts.getDouble(i2 * 24 + 8);
      final z2 = verts.getDouble(i2 * 24 + 16);

      final ex1 = x1 - x0;
      final ey1 = y1 - y0;
      final ez1 = z1 - z0;
      final ex2 = x2 - x0;
      final ey2 = y2 - y0;
      final ez2 = z2 - z0;
      var nx = ey1 * ez2 - ez1 * ey2;
      var ny = ez1 * ex2 - ex1 * ez2;
      var nz = ex1 * ey2 - ey1 * ex2;
      final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (Math.isFinite(len) && len > 1e-12) {
        nx /= len;
        ny /= len;
        nz /= len;
      } else {
        nx = 0.0;
        ny = 0.0;
        nz = 0.0;
      }

      out.addFloat(nx);
      out.addFloat(ny);
      out.addFloat(nz);
      out.addFloat(x0);
      out.addFloat(y0);
      out.addFloat(z0);
      out.addFloat(x1);
      out.addFloat(y1);
      out.addFloat(z1);
      out.addFloat(x2);
      out.addFloat(y2);
      out.addFloat(z2);
      out.addUInt16(0);
    }
    return out.getBytes();
  }

  /**
   * Render a headless 4-view technical orthographic SVG (`Front`, `Top`, `Right`, `Isometric`)
   * from a shape's tessellated B-Rep edges and bounding box (zero GPU required).
   */
  public static function renderOrthoViewsSvg(shape:Shape, width:Int = 800, height:Int = 600,
      lengthUnit:String = "mm"):{
        svg:String,
        views:Array<String>,
        edgeCount:Int
      } {
    final mesh = shape.tessellate(0.08, 0.4);
    final segBytes = mesh.edgeSegments;
    final segCount:Int = Math.trunc(segBytes.length / 48); // 2 endpoints * 3 doubles (24 bytes each)
    final box = shape.bounds();
    final lo = box.get_min(), hi = box.get_max();
    final cx = (lo.get_x() + hi.get_x()) * 0.5;
    final cy = (lo.get_y() + hi.get_y()) * 0.5;
    final cz = (lo.get_z() + hi.get_z()) * 0.5;
    final sx = hi.get_x() - lo.get_x();
    final sy = hi.get_y() - lo.get_y();
    final sz = hi.get_z() - lo.get_z();
    final diag = Math.max(1e-3, Math.sqrt(sx * sx + sy * sy + sz * sz));

    final halfW = width * 0.5;
    final halfH = height * 0.5;
    final pad = 28.0;
    final panelScale = Math.min(halfW - pad * 2.0, halfH - pad * 2.0) / diag;

    // 4 canonical projections: [label, panelX, panelY, u-axis (3), v-axis (3)]
    final views = [
      {name: "Front (XZ)", px: 0.0, py: 0.0, ux: 1.0, uy: 0.0, uz: 0.0, vx: 0.0, vy: 0.0, vz: 1.0},
      {name: "Top (XY)", px: halfW, py: 0.0, ux: 1.0, uy: 0.0, uz: 0.0, vx: 0.0, vy: 1.0, vz: 0.0},
      {name: "Right (YZ)", px: 0.0, py: halfH, ux: 0.0, uy: 1.0, uz: 0.0, vx: 0.0, vy: 0.0, vz: 1.0},
      {
        name: "Isometric",
        px: halfW,
        py: halfH,
        ux: 0.70710678,
        uy: 0.70710678,
        uz: 0.0,
        vx: -0.40824829,
        vy: 0.40824829,
        vz: 0.81649658
      }
    ];

    final parts:Array<String> = [];
    parts.push('<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$height" viewBox="0 0 $width $height">');
    parts.push('<rect width="100%" height="100%" fill="#0f172a"/>');
    parts.push('<line x1="${fmt(halfW)}" y1="0" x2="${fmt(halfW)}" y2="$height" stroke="#334155" stroke-width="1"/>');
    parts.push('<line x1="0" y1="${fmt(halfH)}" x2="$width" y2="${fmt(halfH)}" stroke="#334155" stroke-width="1"/>');

    for (v in views) {
      final ox = v.px + halfW * 0.5;
      final oy = v.py + halfH * 0.5 + 6.0;
      parts.push('<text x="${fmt(v.px + 12.0)}" y="${fmt(v.py + 20.0)}" fill="#94a3b8" '
        + 'font-family="monospace" font-size="12">${v.name}</text>');
      parts.push('<path fill="none" stroke="#38bdf8" stroke-width="1.25" stroke-linecap="round" d="');
      for (s in 0...segCount) {
        final base = s * 48;
        final ax = segBytes.getDouble(base) - cx;
        final ay = segBytes.getDouble(base + 8) - cy;
        final az = segBytes.getDouble(base + 16) - cz;
        final bx = segBytes.getDouble(base + 24) - cx;
        final by = segBytes.getDouble(base + 32) - cy;
        final bz = segBytes.getDouble(base + 40) - cz;
        final x0 = ox + (ax * v.ux + ay * v.uy + az * v.uz) * panelScale;
        final y0 = oy - (ax * v.vx + ay * v.vy + az * v.vz) * panelScale;
        final x1 = ox + (bx * v.ux + by * v.uy + bz * v.uz) * panelScale;
        final y1 = oy - (bx * v.vx + by * v.vy + bz * v.vz) * panelScale;
        parts.push('M${fmt(x0)} ${fmt(y0)}L${fmt(x1)} ${fmt(y1)}');
      }
      parts.push('"/>');
    }

    parts.push('<text x="12" y="${height - 10}" fill="#cbd5e1" font-family="monospace" font-size="11">'
      + 'Bounds: ${fmt(sx)} × ${fmt(sy)} × ${fmt(sz)} $lengthUnit</text>');
    parts.push('</svg>');
    return {
      svg: parts.join(""),
      views: [for (v in views) v.name],
      edgeCount: segCount
    };
  }

  /** Wrap an already-tessellated CadKit `Mesh` as a portable `SceneArtifactPart` for 2D projection. */
  public static function meshToSceneArtifactPart(id:String, label:String, mesh:Mesh,
      ?threads:Array<ThreadRenderData>):SceneArtifactPart {
    return {
      id: id,
      name: label,
      red: 0.55,
      green: 0.62,
      blue: 0.70,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [],
      threads: (threads != null && threads.length > 0) ? threads : null
    };
  }

  /**
   * Tessellate an exact OCCT `Shape` into a portable `SceneArtifactPart` (with ISO thread packets)
   * and return its bounding-box center for 2D engineering drawing projection.
   */
  public static function shapeToSceneArtifactPart(id:String, label:String, shape:Shape,
      linearDeflection:Float = 0.08, angularDeflection:Float = 0.4):{
        part:SceneArtifactPart,
        boundsCenter:Array<Float>
      } {
    final bounds = shape.bounds();
    final lo = bounds.get_min(), hi = bounds.get_max();
    final center = [
      (lo.get_x() + hi.get_x()) * 0.5,
      (lo.get_y() + hi.get_y()) * 0.5,
      (lo.get_z() + hi.get_z()) * 0.5
    ];
    final mesh = shape.tessellate(linearDeflection, angularDeflection);
    final threads = Threads.renderData(shape);
    return {part: meshToSceneArtifactPart(id, label, mesh, threads), boundsCenter: center};
  }

  /**
   * Extract exact B-Rep analytical circular/arc edges from an OCCT `Shape` for true-curve 2D
   * engineering drawing projection (zero polygonal chord fallback for end-on circles/arcs).
   */
  public static function extractAnalyticalCircles(shape:Shape, edgeIdOffset:Int = 0):Array<DrawingAnalyticalCircle> {
    final out:Array<DrawingAnalyticalCircle> = [];
    final edgeCount = try shape.subshapeCount(ShapeKind.Edge) catch (_:Exception) 0;
    for (edgeIndex in 0...edgeCount) {
      final edge:Null<Shape> = try shape.subshape(ShapeKind.Edge, edgeIndex) catch (_:Exception) null;
      if (edge == null) continue;
      defer edge.close();
      try {
        if (edge.curveKind() != CurveKind.Circle) continue;
        final axis = edge.edgeAxis();
        final radius = axis.get_radius();
        if (!Math.isFinite(radius) || radius <= 1e-4) continue;
        final orig = axis.get_origin();
        final dir = axis.get_direction();
        final nLen = Math.sqrt(dir.get_x() * dir.get_x() + dir.get_y() * dir.get_y() + dir.get_z() * dir.get_z());
        if (!Math.isFinite(nLen) || nLen <= 1e-9) continue;
        final lnx = dir.get_x() / nLen;
        final lny = dir.get_y() / nLen;
        final lnz = dir.get_z() / nLen;
        final len = edge.edgeLength();
        if (!Math.isFinite(len) || len <= 1e-4) continue;

        final fullByLength = len >= 2.0 * Math.PI * radius * 0.999;
        var isFull = fullByLength;
        var lsx = 0.0;
        var lsy = 0.0;
        var lsz = 0.0;
        var lmx = 0.0;
        var lmy = 0.0;
        var lmz = 0.0;
        var lex = 0.0;
        var ley = 0.0;
        var lez = 0.0;
        if (!isFull) {
          final p0 = edge.positionAt(0.0);
          final pm = edge.positionAt(0.5);
          final p1 = edge.positionAt(1.0);
          lsx = p0.get_x();
          lsy = p0.get_y();
          lsz = p0.get_z();
          lmx = pm.get_x();
          lmy = pm.get_y();
          lmz = pm.get_z();
          lex = p1.get_x();
          ley = p1.get_y();
          lez = p1.get_z();
          final dse = Math.sqrt((lex - lsx) * (lex - lsx) + (ley - lsy) * (ley - lsy) + (lez - lsz) * (lez - lsz));
          if (dse <= 1e-4 * radius && len > Math.PI * radius) isFull = true;
        }

        final circle:DrawingAnalyticalCircle = if (isFull) {
          {
            edgeId: edgeIndex + edgeIdOffset,
            cx: orig.get_x(),
            cy: orig.get_y(),
            cz: orig.get_z(),
            nx: lnx,
            ny: lny,
            nz: lnz,
            radius: radius,
            full: true
          };
        } else {
          {
            edgeId: edgeIndex + edgeIdOffset,
            cx: orig.get_x(),
            cy: orig.get_y(),
            cz: orig.get_z(),
            nx: lnx,
            ny: lny,
            nz: lnz,
            radius: radius,
            full: false,
            sx: lsx,
            sy: lsy,
            sz: lsz,
            mx: lmx,
            my: lmy,
            mz: lmz,
            ex: lex,
            ey: ley,
            ez: lez
          };
        };
        out.push(circle);
      } catch (_:Exception) {
        // Gracefully skip degenerate/non-analytical edges; tessellated HLR still covers them.
      }
    }
    return out;
  }

  /** Build a `ShadedMeshItem` from a tessellated `Mesh` with optional `MaterialLibrary` visual lookup. */
  public static function meshToShadedItem(label:String, mesh:Mesh, ?materialId:String,
      colorIndex:Int = 0):ShadedMeshItem {
    final mat = materialId == null || materialId.trim() == "" ? null : MaterialLibrary.resolve(materialId);
    final base = mat != null && mat.visual.baseColor.length >= 3
      ? mat.visual.baseColor
      : ShadedMeshRenderer.paletteColor(colorIndex);
    final metallic = mat == null ? 0.25 : mat.visual.metallic;
    final roughness = mat == null ? 0.45 : mat.visual.roughness;
    return {
      label: label,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      r: base[0],
      g: base[1],
      b: base[2],
      metallic: metallic,
      roughness: roughness
    };
  }

  /** Tessellate an OCCT `Shape` into a `ShadedMeshItem` for zero-GPU CPU shaded PNG rendering. */
  public static function shapeToShadedItem(label:String, shape:Shape, ?materialId:String,
      colorIndex:Int = 0):ShadedMeshItem {
    final mesh = shape.tessellate(0.12, 0.45);
    return meshToShadedItem(label, mesh, materialId, colorIndex);
  }

  /**
   * Collect shaded mesh items for a `DocumentHxon` (all exported multi-bodies with their authored
   * `materials.hxon` colors, or a single named `bodyName` when supplied).
   */
  public static function documentToShadedItems(doc:DocumentHxon,
      ?bodyName:String):Result<Array<ShadedMeshItem>, String> {
    var fallbackMat:Null<String> = null;
    for (ext in doc.extensions) {
      final matId = ext.materialId(doc);
      if (matId != null && matId.trim() != "") {
        fallbackMat = matId;
        break;
      }
    }
    if (bodyName != null) {
      final named = doc.bodies.find(item -> item.name == bodyName);
      if (named == null) return Err('No body is named "$bodyName"');
      final shape = named.output.currentShape();
      if (shape == null) return Err('Body "$bodyName" has no evaluated shape');
      return Ok([shapeToShadedItem(named.name, shape, named.metadata.material ?? fallbackMat, 0)]);
    }
    final items:Array<ShadedMeshItem> = [];
    if (doc.bodies.length > 0) {
      var colorIdx = 0;
      for (body in doc.bodies) {
        if (!body.metadata.export) continue;
        final shape = body.output.currentShape();
        if (shape == null) continue;
        items.push(shapeToShadedItem(body.name, shape, body.metadata.material ?? fallbackMat, colorIdx));
        colorIdx++;
      }
    }
    if (items.length == 0) {
      final shape = doc.document.outputFeatureOrNull()?.currentShape();
      if (shape == null) return Err("The document has no evaluated shape");
      items.push(shapeToShadedItem("main", shape, fallbackMat, 0));
    }
    return Ok(items);
  }

  /** Render shaded multi-angle PNG views from one or more `ShadedMeshItem`s (GPU if registered, else CPU). */
  public static function renderShadedViewsPng(items:Array<ShadedMeshItem>, ?options:ShadedRenderOptions,
      ?backend:ShadedMeshRenderBackend):Result<ShadedRenderResult, String> {
    return ShadedMeshRenderer.renderWithBackend(items, options, backend);
  }

  static function fmt(v:Float):String {
    final r = v.roundTo(2);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
