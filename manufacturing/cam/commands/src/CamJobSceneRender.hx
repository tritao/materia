package materia.cam.commands;

import materia.cad.Mesh;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartHxonExtension;
import materia.cam.CamJobCompiler;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.material.MaterialLibrary;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.ToolpathOp;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.Path;

/**
 * Pure-data + OCCT converter turning a declarative `machiningJob` `.job.hxon` into shaded
 * `ShadedMeshItem`s (stock block/bar, fixtures, optional referenced CAD part, and compiled 3D
 * toolpaths) for headless GPU/CPU PNG rendering.
 */
class CamJobSceneRender {
  static inline final LINEAR_DEFLECTION_MM:Float = 0.25;
  static inline final ANGULAR_DEFLECTION_RAD:Float = 0.5;

  public static function buildItems(path:String, source:String,
      ?partExtensions:Array<PartHxonExtension>, includeRapids:Bool = false):Result<{
        label:String,
        items:Array<ShadedMeshItem>,
        operationCount:Int,
        moveCount:Int
      }, String> {
    final absPath = Path.of(path).isAbsolute() ? path : Path.of(path).toString();
    final job = try CamJobVerifier.parseJob(absPath, source);
    final items:Array<ShadedMeshItem> = [];

    // 1. Stock blank: subtle base plate + full-height wireframe cage so interior 3D toolpaths stay visible.
    for (stockItem in buildStockItems(job)) items.push(stockItem);

    // 2. Fixtures / clamps across declared setups.
    for (setup in job.setups) {
      for (fixture in setup.fixtures) {
        final cx = (fixture.minX + fixture.maxX) * 0.5;
        final cy = (fixture.minY + fixture.maxY) * 0.5;
        final cz = (fixture.minZ + fixture.maxZ) * 0.5;
        final hx = Math.max(0.5, (fixture.maxX - fixture.minX) * 0.5);
        final hy = Math.max(0.5, (fixture.maxY - fixture.minY) * 0.5);
        final hz = Math.max(0.5, (fixture.maxZ - fixture.minZ) * 0.5);
        items.push(buildBoxItem('fixture:${fixture.name}',
          {cx: cx, cy: cy, cz: cz, hx: hx, hy: hy, hz: hz},
          {r: 0.72, g: 0.22, b: 0.20, metallic: 0.25, roughness: 0.55}));
      }
    }

    // 3. Optional referenced CAD part (`.part.hxon`).
    final partRef = job.part;
    if (partRef != null && partRef.trim() != "") {
      final baseDir = Path.of(absPath).parent();
      final resolvedPart = if (Path.of(partRef).isAbsolute()) {
        partRef;
      } else if (baseDir != null) {
        baseDir.join(partRef).toString();
      } else {
        partRef;
      };
      if (Files.readText(resolvedPart) is Ok(partSrc)) {
        if (buildPartItem(resolvedPart, partSrc, partExtensions ?? []) is Ok(partItem)) {
          items.push(partItem);
        }
      }
    }

    // 4. Compiled 3D toolpath overlay (falling back gracefully when a job has no part/program).
    var moveCount = 0;
    final stockDiag = Math.max(10.0,
      Math.sqrt(job.stock.x * job.stock.x + job.stock.y * job.stock.y + job.stock.z * job.stock.z));
    final tubeRadius = Math.max(0.35, stockDiag * 0.0045);

    switch CamJobCompiler.compile(job, {extensions: partExtensions ?? []}) {
      case Ok(compiled):
        final cutSegs:Array<Segment3> = [];
        final plungeSegs:Array<Segment3> = [];
        final rapidSegs:Array<Segment3> = [];
        final origin = compiled.setup.workOrigin;
        for (op in compiled.program.ops) {
          if (op is Move(kind, geom, _, _, _)) {
            moveCount++;
            final target = switch kind {
              case Cut: cutSegs;
              case Plunge, Ramp: plungeSegs;
              case Rapid, Link, Retract: includeRapids ? rapidSegs : null;
            };
            if (target == null) continue;
            samplePathGeometry(geom, origin.x, origin.y, origin.z, target);
          }
        }
        final cutItem = buildTubeItem("toolpath:cut", cutSegs, tubeRadius,
          {r: 0.06, g: 0.72, b: 0.94, metallic: 0.1, roughness: 0.45});
        if (cutItem != null) items.push(cutItem);
        final plungeItem = buildTubeItem("toolpath:plunge", plungeSegs, tubeRadius * 0.9,
          {r: 0.96, g: 0.60, b: 0.12, metallic: 0.1, roughness: 0.45});
        if (plungeItem != null) items.push(plungeItem);
        final rapidItem = buildTubeItem("toolpath:rapid", rapidSegs, tubeRadius * 0.6,
          {r: 0.55, g: 0.60, b: 0.68, metallic: 0.0, roughness: 0.85});
        if (rapidItem != null) items.push(rapidItem);
      case Err(_):
        // Synthesize operation cut-region outlines on top of the stock when compilation isn't possible.
        final previewSegs = synthesizeOperationOutlines(job);
        final previewItem = buildTubeItem("toolpath:preview", previewSegs, tubeRadius,
          {r: 0.06, g: 0.72, b: 0.94, metallic: 0.1, roughness: 0.45});
        if (previewItem != null) items.push(previewItem);
    }

    return Ok({
      label: job.label,
      items: items,
      operationCount: job.operations.length,
      moveCount: moveCount
    });
  }

  static function buildStockItems(job:MachiningJobAttachment):Array<ShadedMeshItem> {
    final s = job.stock;
    final ox = s.origin.length > 0 ? s.origin[0] : 0.0;
    final oy = s.origin.length > 1 ? s.origin[1] : 0.0;
    final oz = s.origin.length > 2 ? s.origin[2] : 0.0;
    var r = 0.76;
    var g = 0.79;
    var b = 0.83;
    var metallic = 0.65;
    var roughness = 0.42;
    final mat = MaterialLibrary.resolve(s.material);
    if (mat != null && mat.visual.baseColor.length >= 3) {
      r = mat.visual.baseColor[0];
      g = mat.visual.baseColor[1];
      b = mat.visual.baseColor[2];
      metallic = mat.visual.metallic;
      roughness = mat.visual.roughness;
    }
    final style:ShadedMaterialStyle = {r: r, g: g, b: b, metallic: metallic, roughness: roughness};
    final dia = s.diameter;
    final barLen = s.length;
    if (dia != null && dia > 0.0 && barLen != null && barLen > 0.0) {
      return [buildCylinderItem('stock:${s.label}', ox, oy, oz, dia * 0.5, barLen, style)];
    }
    final hx = Math.max(0.5, s.x * 0.5);
    final hy = Math.max(0.5, s.y * 0.5);
    final hz = Math.max(0.5, s.z * 0.5);
    final baseHz = Math.min(hz, Math.max(0.5, Math.min(1.5, s.z * 0.08)));
    final out:Array<ShadedMeshItem> = [
      buildBoxItem('stock-base:${s.label}', {cx: ox, cy: oy, cz: oz + baseHz, hx: hx, hy: hy, hz: baseHz}, style)
    ];
    final z0 = oz;
    final z1 = oz + s.z;
    final corners = [
      [ox - hx, oy - hy, z0],
      [ox + hx, oy - hy, z0],
      [ox + hx, oy + hy, z0],
      [ox - hx, oy + hy, z0],
      [ox - hx, oy - hy, z1],
      [ox + hx, oy - hy, z1],
      [ox + hx, oy + hy, z1],
      [ox - hx, oy + hy, z1]
    ];
    final edgePairs = [
      [0, 1], [1, 2], [2, 3], [3, 0],
      [4, 5], [5, 6], [6, 7], [7, 4],
      [0, 4], [1, 5], [2, 6], [3, 7]
    ];
    final cageSegs:Array<Segment3> = [for (pair in edgePairs) {
      final a = corners[pair[0]];
      final bp = corners[pair[1]];
      {ax: a[0], ay: a[1], az: a[2], bx: bp[0], by: bp[1], bz: bp[2]};
    }];
    final diag = Math.max(10.0, Math.sqrt(s.x * s.x + s.y * s.y + s.z * s.z));
    final cage = buildTubeItem('stock-cage:${s.label}', cageSegs, Math.max(0.25, diag * 0.0025),
      {r: 0.42, g: 0.48, b: 0.56, metallic: 0.15, roughness: 0.65});
    if (cage != null) out.push(cage);
    return out;
  }

  static function buildPartItem(partPath:String, partSrc:String,
      extensions:Array<PartHxonExtension>):Result<ShadedMeshItem, String> {
    final loaded = try DocumentHxon.parse(partSrc, null, null, null, extensions);
    final doc = loaded.document;
    defer doc.close();
    final shape = doc.outputFeatureOrNull()?.currentShape();
    if (shape == null) return Err('Part "$partPath" has no evaluated solid');
    final mesh:Mesh = shape.tessellate(LINEAR_DEFLECTION_MM, ANGULAR_DEFLECTION_RAD);
    if (mesh.vertexCount <= 0 || mesh.indexCount < 3) return Err('Part "$partPath" produced an empty mesh');
    return Ok({
      label: Path.of(partPath).name(),
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      r: 0.24,
      g: 0.52,
      b: 0.84,
      metallic: 0.55,
      roughness: 0.35
    });
  }

  static function samplePathGeometry(geom:materia.toolpath.geometry.PathGeometry,
      ox:Float, oy:Float, oz:Float, out:Array<Segment3>):Void {
    final len = GeometryTools.length(geom);
    if (!Math.isFinite(len) || len <= 1e-7) return;
    final steps = switch geom {
      case Line(_, _): 1;
      case Arc(_, _, _, sweep), Circular(_, _, _, sweep, _, _):
        Math.max(4, Math.min(48, Math.ceil(Math.abs(sweep) / (Math.PI / 12.0)))).toInt();
      case Ruled(_, _): 1;
    };
    var prev = GeometryTools.pointAt(geom, 0.0);
    for (i in 1...(steps + 1)) {
      final cur = GeometryTools.pointAt(geom, len * (i / steps));
      final ax = (ox + prev.x) * 1000.0;
      final ay = (oy + prev.y) * 1000.0;
      final az = (oz + prev.z) * 1000.0;
      final bx = (ox + cur.x) * 1000.0;
      final by = (oy + cur.y) * 1000.0;
      final bz = (oz + cur.z) * 1000.0;
      out.push({ax: ax, ay: ay, az: az, bx: bx, by: by, bz: bz});
      prev = cur;
    }
  }

  static function synthesizeOperationOutlines(job:MachiningJobAttachment):Array<Segment3> {
    final out:Array<Segment3> = [];
    final ox = job.stock.origin.length > 0 ? job.stock.origin[0] : 0.0;
    final oy = job.stock.origin.length > 1 ? job.stock.origin[1] : 0.0;
    final topZ = (job.stock.origin.length > 2 ? job.stock.origin[2] : 0.0) + job.stock.z + 0.5;
    for (op in job.operations) {
      final bx = op.boundsX ?? job.stock.x * 0.8;
      final by = op.boundsY ?? job.stock.y * 0.8;
      final hx = Math.max(1.0, bx * 0.5);
      final hy = Math.max(1.0, by * 0.5);
      final z = topZ - Math.min(job.stock.z * 0.5, (op.depth ?? 0.0) * 0.25);
      final c = [
        [ox - hx, oy - hy],
        [ox + hx, oy - hy],
        [ox + hx, oy + hy],
        [ox - hx, oy + hy]
      ];
      for (k in 0...4) {
        final next = (k + 1) % 4;
        out.push({ax: c[k][0], ay: c[k][1], az: z, bx: c[next][0], by: c[next][1], bz: z});
      }
    }
    return out;
  }

  static function buildBoxItem(label:String, box:ShadedBoxSpec,
      style:ShadedMaterialStyle):ShadedMeshItem {
    final cx = box.cx;
    final cy = box.cy;
    final cz = box.cz;
    final hx = box.hx;
    final hy = box.hy;
    final hz = box.hz;
    final verts = Bytes.alloc(24 * 24);
    final norms = Bytes.alloc(24 * 24);
    final idxs = Bytes.alloc(36 * 4);
    final faces = [
      // +Z
      {n: [0.0, 0.0, 1.0], p: [[-hx, -hy, hz], [hx, -hy, hz], [hx, hy, hz], [-hx, hy, hz]]},
      // -Z
      {n: [0.0, 0.0, -1.0], p: [[-hx, hy, -hz], [hx, hy, -hz], [hx, -hy, -hz], [-hx, -hy, -hz]]},
      // +X
      {n: [1.0, 0.0, 0.0], p: [[hx, -hy, -hz], [hx, hy, -hz], [hx, hy, hz], [hx, -hy, hz]]},
      // -X
      {n: [-1.0, 0.0, 0.0], p: [[-hx, hy, -hz], [-hx, -hy, -hz], [-hx, -hy, hz], [-hx, hy, hz]]},
      // +Y
      {n: [0.0, 1.0, 0.0], p: [[hx, hy, -hz], [-hx, hy, -hz], [-hx, hy, hz], [hx, hy, hz]]},
      // -Y
      {n: [0.0, -1.0, 0.0], p: [[-hx, -hy, -hz], [hx, -hy, -hz], [hx, -hy, hz], [-hx, -hy, hz]]}
    ];
    for (f in 0...6) {
      final face = faces[f];
      for (k in 0...4) {
        final v = f * 4 + k;
        verts.setDouble(v * 24, cx + face.p[k][0]);
        verts.setDouble(v * 24 + 8, cy + face.p[k][1]);
        verts.setDouble(v * 24 + 16, cz + face.p[k][2]);
        norms.setDouble(v * 24, face.n[0]);
        norms.setDouble(v * 24 + 8, face.n[1]);
        norms.setDouble(v * 24 + 16, face.n[2]);
      }
      final base = f * 4;
      final io = f * 6;
      idxs.setInt32(io * 4, base);
      idxs.setInt32((io + 1) * 4, base + 1);
      idxs.setInt32((io + 2) * 4, base + 2);
      idxs.setInt32((io + 3) * 4, base);
      idxs.setInt32((io + 4) * 4, base + 2);
      idxs.setInt32((io + 5) * 4, base + 3);
    }
    final corners = [
      [cx - hx, cy - hy, cz - hz],
      [cx + hx, cy - hy, cz - hz],
      [cx + hx, cy + hy, cz - hz],
      [cx - hx, cy + hy, cz - hz],
      [cx - hx, cy - hy, cz + hz],
      [cx + hx, cy - hy, cz + hz],
      [cx + hx, cy + hy, cz + hz],
      [cx - hx, cy + hy, cz + hz]
    ];
    final edgePairs = [
      [0, 1], [1, 2], [2, 3], [3, 0],
      [4, 5], [5, 6], [6, 7], [7, 4],
      [0, 4], [1, 5], [2, 6], [3, 7]
    ];
    final edges = Bytes.alloc(12 * 48);
    for (e in 0...12) {
      final a = corners[edgePairs[e][0]];
      final bp = corners[edgePairs[e][1]];
      edges.setDouble(e * 48, a[0]);
      edges.setDouble(e * 48 + 8, a[1]);
      edges.setDouble(e * 48 + 16, a[2]);
      edges.setDouble(e * 48 + 24, bp[0]);
      edges.setDouble(e * 48 + 32, bp[1]);
      edges.setDouble(e * 48 + 40, bp[2]);
    }
    return {
      label: label,
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: edges,
      vertexCount: 24,
      indexCount: 36,
      r: style.r,
      g: style.g,
      b: style.b,
      metallic: style.metallic,
      roughness: style.roughness
    };
  }

  static function buildCylinderItem(label:String, cx:Float, cy:Float, z0:Float, radius:Float, height:Float,
      style:ShadedMaterialStyle):ShadedMeshItem {
    final segs = 28;
    final vertCount = segs * 4 + 2;
    final idxCount = segs * 12;
    final verts = Bytes.alloc(vertCount * 24);
    final norms = Bytes.alloc(vertCount * 24);
    final idxs = Bytes.alloc(idxCount * 4);
    final edges = Bytes.alloc(segs * 2 * 48);
    final z1 = z0 + height;
    for (i in 0...segs) {
      final a = 2.0 * Math.PI * i / segs;
      final ca = Math.cos(a);
      final sa = Math.sin(a);
      final px = cx + ca * radius;
      final py = cy + sa * radius;
      final vBot = i * 2;
      final vTop = i * 2 + 1;
      verts.setDouble(vBot * 24, px);
      verts.setDouble(vBot * 24 + 8, py);
      verts.setDouble(vBot * 24 + 16, z0);
      norms.setDouble(vBot * 24, ca);
      norms.setDouble(vBot * 24 + 8, sa);
      norms.setDouble(vBot * 24 + 16, 0.0);
      verts.setDouble(vTop * 24, px);
      verts.setDouble(vTop * 24 + 8, py);
      verts.setDouble(vTop * 24 + 16, z1);
      norms.setDouble(vTop * 24, ca);
      norms.setDouble(vTop * 24 + 8, sa);
      norms.setDouble(vTop * 24 + 16, 0.0);

      final cBot = segs * 2 + i;
      final cTop = segs * 3 + i;
      verts.setDouble(cBot * 24, px);
      verts.setDouble(cBot * 24 + 8, py);
      verts.setDouble(cBot * 24 + 16, z0);
      norms.setDouble(cBot * 24, 0.0);
      norms.setDouble(cBot * 24 + 8, 0.0);
      norms.setDouble(cBot * 24 + 16, -1.0);
      verts.setDouble(cTop * 24, px);
      verts.setDouble(cTop * 24 + 8, py);
      verts.setDouble(cTop * 24 + 16, z1);
      norms.setDouble(cTop * 24, 0.0);
      norms.setDouble(cTop * 24 + 8, 0.0);
      norms.setDouble(cTop * 24 + 16, 1.0);
    }
    final centerBot = segs * 4;
    final centerTop = segs * 4 + 1;
    verts.setDouble(centerBot * 24, cx);
    verts.setDouble(centerBot * 24 + 8, cy);
    verts.setDouble(centerBot * 24 + 16, z0);
    norms.setDouble(centerBot * 24 + 16, -1.0);
    verts.setDouble(centerTop * 24, cx);
    verts.setDouble(centerTop * 24 + 8, cy);
    verts.setDouble(centerTop * 24 + 16, z1);
    norms.setDouble(centerTop * 24 + 16, 1.0);

    var io = 0;
    for (i in 0...segs) {
      final next = (i + 1) % segs;
      final b0 = i * 2;
      final t0 = i * 2 + 1;
      final b1 = next * 2;
      final t1 = next * 2 + 1;
      idxs.setInt32(io * 4, b0);
      idxs.setInt32((io + 1) * 4, b1);
      idxs.setInt32((io + 2) * 4, t1);
      idxs.setInt32((io + 3) * 4, b0);
      idxs.setInt32((io + 4) * 4, t1);
      idxs.setInt32((io + 5) * 4, t0);
      idxs.setInt32((io + 6) * 4, centerBot);
      idxs.setInt32((io + 7) * 4, segs * 2 + next);
      idxs.setInt32((io + 8) * 4, segs * 2 + i);
      idxs.setInt32((io + 9) * 4, centerTop);
      idxs.setInt32((io + 10) * 4, segs * 3 + i);
      idxs.setInt32((io + 11) * 4, segs * 3 + next);
      io += 12;

      final e0 = i * 2;
      final e1 = i * 2 + 1;
      final a0 = 2.0 * Math.PI * i / segs;
      final a1 = 2.0 * Math.PI * next / segs;
      final x0 = cx + Math.cos(a0) * radius;
      final y0 = cy + Math.sin(a0) * radius;
      final x1 = cx + Math.cos(a1) * radius;
      final y1 = cy + Math.sin(a1) * radius;
      edges.setDouble(e0 * 48, x0);
      edges.setDouble(e0 * 48 + 8, y0);
      edges.setDouble(e0 * 48 + 16, z0);
      edges.setDouble(e0 * 48 + 24, x1);
      edges.setDouble(e0 * 48 + 32, y1);
      edges.setDouble(e0 * 48 + 40, z0);
      edges.setDouble(e1 * 48, x0);
      edges.setDouble(e1 * 48 + 8, y0);
      edges.setDouble(e1 * 48 + 16, z1);
      edges.setDouble(e1 * 48 + 24, x1);
      edges.setDouble(e1 * 48 + 32, y1);
      edges.setDouble(e1 * 48 + 40, z1);
    }
    return {
      label: label,
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: edges,
      vertexCount: vertCount,
      indexCount: idxCount,
      r: style.r,
      g: style.g,
      b: style.b,
      metallic: style.metallic,
      roughness: style.roughness
    };
  }

  static function buildTubeItem(label:String, segs:Array<Segment3>, radius:Float,
      style:ShadedMaterialStyle):Null<ShadedMeshItem> {
    final valid:Array<Segment3> = [];
    for (s in segs) {
      final dx = s.bx - s.ax;
      final dy = s.by - s.ay;
      final dz = s.bz - s.az;
      if (dx * dx + dy * dy + dz * dz > 1e-4) valid.push(s);
    }
    if (valid.length == 0) return null;
    final vertCount = valid.length * 8;
    final idxCount = valid.length * 24;
    final verts = Bytes.alloc(vertCount * 24);
    final norms = Bytes.alloc(vertCount * 24);
    final idxs = Bytes.alloc(idxCount * 4);
    var vCursor = 0;
    var iCursor = 0;
    for (seg in valid) {
      final dx = seg.bx - seg.ax;
      final dy = seg.by - seg.ay;
      final dz = seg.bz - seg.az;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      final ux = dx / len;
      final uy = dy / len;
      final uz = dz / len;
      final rx = Math.abs(uz) < 0.9 ? 0.0 : 1.0;
      final ry = 0.0;
      final rz = Math.abs(uz) < 0.9 ? 1.0 : 0.0;
      var px = uy * rz - uz * ry;
      var py = uz * rx - ux * rz;
      var pz = ux * ry - uy * rx;
      final pLen = Math.sqrt(px * px + py * py + pz * pz);
      px /= pLen;
      py /= pLen;
      pz /= pLen;
      final qx = uy * pz - uz * py;
      final qy = uz * px - ux * pz;
      final qz = ux * py - uy * px;
      final dirs = [
        [px, py, pz],
        [qx, qy, qz],
        [-px, -py, -pz],
        [-qx, -qy, -qz]
      ];
      final base = vCursor;
      for (k in 0...4) {
        final nx = dirs[k][0];
        final ny = dirs[k][1];
        final nz = dirs[k][2];
        final offA = (base + k) * 24;
        verts.setDouble(offA, seg.ax + nx * radius);
        verts.setDouble(offA + 8, seg.ay + ny * radius);
        verts.setDouble(offA + 16, seg.az + nz * radius);
        norms.setDouble(offA, nx);
        norms.setDouble(offA + 8, ny);
        norms.setDouble(offA + 16, nz);
        final offB = (base + 4 + k) * 24;
        verts.setDouble(offB, seg.bx + nx * radius);
        verts.setDouble(offB + 8, seg.by + ny * radius);
        verts.setDouble(offB + 16, seg.bz + nz * radius);
        norms.setDouble(offB, nx);
        norms.setDouble(offB + 8, ny);
        norms.setDouble(offB + 16, nz);
      }
      vCursor += 8;
      for (k in 0...4) {
        final next = (k + 1) % 4;
        final a0 = base + k;
        final a1 = base + next;
        final b0 = base + 4 + k;
        final b1 = base + 4 + next;
        idxs.setInt32(iCursor * 4, a0);
        idxs.setInt32((iCursor + 1) * 4, b0);
        idxs.setInt32((iCursor + 2) * 4, b1);
        idxs.setInt32((iCursor + 3) * 4, a0);
        idxs.setInt32((iCursor + 4) * 4, b1);
        idxs.setInt32((iCursor + 5) * 4, a1);
        iCursor += 6;
      }
    }
    return {
      label: label,
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: null,
      vertexCount: vertCount,
      indexCount: idxCount,
      r: style.r,
      g: style.g,
      b: style.b,
      metallic: style.metallic,
      roughness: style.roughness
    };
  }
}

private typedef ShadedBoxSpec = {
  final cx:Float;
  final cy:Float;
  final cz:Float;
  final hx:Float;
  final hy:Float;
  final hz:Float;
}

private typedef ShadedMaterialStyle = {
  final r:Float;
  final g:Float;
  final b:Float;
  final metallic:Float;
  final roughness:Float;
}

private typedef Segment3 = {
  final ax:Float;
  final ay:Float;
  final az:Float;
  final bx:Float;
  final by:Float;
  final bz:Float;
}
