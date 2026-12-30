package materia.cam.commands;

import materia.cad.Mesh;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartHxonExtension;
import materia.cam.CamJobCompiler;
import materia.cam.CamJobCompiler.CamCompiledJob;
import materia.image.ShadedMeshPrimitives;
import materia.image.ShadedMeshPrimitives.ShadedMaterialStyle;
import materia.image.ShadedMeshPrimitives.ShadedSegment3;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.material.MaterialLibrary;
import materia.stock.Stock;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.ToolpathOp;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.Path;

/**
 * Pure-data + OCCT converter turning a declarative `machiningJob` `.job.hxon` into shaded
 * `ShadedMeshItem`s (stock block/bar or cut-stock simulation mesh, fixtures, optional referenced
 * CAD part, and compiled 3D toolpaths) for headless GPU/CPU PNG rendering.
 */
class CamJobSceneRender {
  static inline final LINEAR_DEFLECTION_MM:Float = 0.25;
  static inline final ANGULAR_DEFLECTION_RAD:Float = 0.5;

  public static function buildItems(path:String, source:String,
      ?partExtensions:Array<PartHxonExtension>, includeRapids:Bool = false,
      cutStock:Bool = false, resolutionMm:Float = 1.0):Result<{
        label:String,
        items:Array<ShadedMeshItem>,
        operationCount:Int,
        moveCount:Int,
        cutStock:Bool
      }, String> {
    final absPath = Path.of(path).isAbsolute() ? path : Path.of(path).toString();
    final job = try CamJobVerifier.parseJob(absPath, source);
    final items:Array<ShadedMeshItem> = [];
    final extensions = partExtensions ?? [];

    // 1. Cut-stock simulation mesh when requested, falling back cleanly to the stock base+cage.
    var precompiled:Null<CamCompiledJob> = null;
    var cutStockApplied = false;
    if (cutStock) {
      final res = (Math.isFinite(resolutionMm) && resolutionMm > 0.0) ? resolutionMm : 1.0;
      final cutBuilt = buildCutStockItem(job, extensions, res);
      if (cutBuilt != null) {
        items.push(cutBuilt.item);
        precompiled = cutBuilt.compiled;
        cutStockApplied = true;
      }
    }
    if (!cutStockApplied) {
      for (stockItem in buildStockItems(job)) items.push(stockItem);
    }

    // 2. Fixtures / clamps across declared setups.
    for (setup in job.setups) {
      for (fixture in setup.fixtures) {
        final cx = (fixture.minX + fixture.maxX) * 0.5;
        final cy = (fixture.minY + fixture.maxY) * 0.5;
        final cz = (fixture.minZ + fixture.maxZ) * 0.5;
        final hx = Math.max(0.5, (fixture.maxX - fixture.minX) * 0.5);
        final hy = Math.max(0.5, (fixture.maxY - fixture.minY) * 0.5);
        final hz = Math.max(0.5, (fixture.maxZ - fixture.minZ) * 0.5);
        items.push(ShadedMeshPrimitives.box('fixture:${fixture.name}',
          {cx: cx, cy: cy, cz: cz, hx: hx, hy: hy, hz: hz},
          {r: 0.72, g: 0.22, b: 0.20, metallic: 0.25, roughness: 0.55}));
      }
    }

    // 3. Optional referenced CAD part (`.part.hxon`); hidden when cut-stock replaces the blank.
    if (!cutStockApplied) {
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
          if (buildPartItem(resolvedPart, partSrc, extensions) is Ok(partItem)) {
            items.push(partItem);
          }
        }
      }
    }

    // 4. Compiled 3D toolpath overlay (falling back gracefully when a job has no part/program).
    var moveCount = 0;
    final stockDiag = Math.max(10.0,
      Math.sqrt(job.stock.x * job.stock.x + job.stock.y * job.stock.y + job.stock.z * job.stock.z));
    final tubeRadius = Math.max(0.35, stockDiag * 0.0045);

    final compiledResult = precompiled != null
      ? Ok(precompiled)
      : CamJobCompiler.compile(job, {extensions: extensions});
    switch compiledResult {
      case Ok(compiled):
        final cutSegs:Array<ShadedSegment3> = [];
        final plungeSegs:Array<ShadedSegment3> = [];
        final rapidSegs:Array<ShadedSegment3> = [];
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
        final cutItem = ShadedMeshPrimitives.tubeSegments("toolpath:cut", cutSegs, tubeRadius,
          {r: 0.06, g: 0.72, b: 0.94, metallic: 0.1, roughness: 0.45});
        if (cutItem != null) items.push(cutItem);
        final plungeItem = ShadedMeshPrimitives.tubeSegments("toolpath:plunge", plungeSegs, tubeRadius * 0.9,
          {r: 0.96, g: 0.60, b: 0.12, metallic: 0.1, roughness: 0.45});
        if (plungeItem != null) items.push(plungeItem);
        final rapidItem = ShadedMeshPrimitives.tubeSegments("toolpath:rapid", rapidSegs, tubeRadius * 0.6,
          {r: 0.55, g: 0.60, b: 0.68, metallic: 0.0, roughness: 0.85});
        if (rapidItem != null) items.push(rapidItem);
      case Err(_):
        // Synthesize operation cut-region outlines on top of the stock when compilation isn't possible.
        final previewSegs = synthesizeOperationOutlines(job);
        final previewItem = ShadedMeshPrimitives.tubeSegments("toolpath:preview", previewSegs, tubeRadius,
          {r: 0.06, g: 0.72, b: 0.94, metallic: 0.1, roughness: 0.45});
        if (previewItem != null) items.push(previewItem);
    }

    return Ok({
      label: job.label,
      items: items,
      operationCount: job.operations.length,
      moveCount: moveCount,
      cutStock: cutStockApplied
    });
  }

  static function stockStyle(job:MachiningJobAttachment):ShadedMaterialStyle {
    var r = 0.76;
    var g = 0.79;
    var b = 0.83;
    var metallic = 0.65;
    var roughness = 0.42;
    final mat = MaterialLibrary.resolve(job.stock.material);
    if (mat != null && mat.visual.baseColor.length >= 3) {
      r = mat.visual.baseColor[0];
      g = mat.visual.baseColor[1];
      b = mat.visual.baseColor[2];
      metallic = mat.visual.metallic;
      roughness = mat.visual.roughness;
    }
    return {r: r, g: g, b: b, metallic: metallic, roughness: roughness};
  }

  static function buildCutStockItem(job:MachiningJobAttachment, extensions:Array<PartHxonExtension>,
      resolutionMm:Float):Null<{
        item:ShadedMeshItem,
        compiled:CamCompiledJob
      }> {
    final plan = switch CamJobVerifier.plan(job, {extensions: extensions}) {
      case Ok(p): p;
      case Err(_): return null;
    };
    final cells = switch CamJobVerifier.lattice(plan, resolutionMm * 0.001) {
      case Ok(c): c;
      case Err(_): return null;
    };
    try {
      final stock = Stock.box(cells, plan.low.x, plan.low.y, plan.low.z, plan.high.x, plan.high.y, plan.high.z);
      defer stock.dispose();
      _ = stock.cut(plan.moves);
      final mesh = stock.contour(0, 0, stock.tilesX(), stock.tilesY());
      if (mesh.vertexCount <= 0 || mesh.triangleCount <= 0) return null;

      final origin = plan.compiled.setup.workOrigin;
      final verts = Bytes.alloc(mesh.vertexCount * 24);
      final norms = Bytes.alloc(mesh.vertexCount * 24);
      for (v in 0...mesh.vertexCount) {
        final sOff = v * 12;
        final dOff = v * 24;
        verts.setDouble(dOff, (origin.x + mesh.positions.getFloat(sOff)) * 1000.0);
        verts.setDouble(dOff + 8, (origin.y + mesh.positions.getFloat(sOff + 4)) * 1000.0);
        verts.setDouble(dOff + 16, (origin.z + mesh.positions.getFloat(sOff + 8)) * 1000.0);
        norms.setDouble(dOff, mesh.normals.getFloat(sOff));
        norms.setDouble(dOff + 8, mesh.normals.getFloat(sOff + 4));
        norms.setDouble(dOff + 16, mesh.normals.getFloat(sOff + 8));
      }
      final edgeSegments = ShadedMeshPrimitives.extractCreaseEdges(verts, mesh.indices, mesh.triangleCount);
      final style = stockStyle(job);
      final item:ShadedMeshItem = {
        label: 'cut-stock:${job.stock.label}',
        vertices: verts,
        normals: norms,
        indices: mesh.indices,
        edgeSegments: edgeSegments,
        vertexCount: mesh.vertexCount,
        indexCount: mesh.triangleCount * 3,
        r: style.r,
        g: style.g,
        b: style.b,
        metallic: style.metallic,
        roughness: style.roughness
      };
      return {item: item, compiled: plan.compiled};
    } catch (_:Exception) {
      return null;
    }
  }

  static function buildStockItems(job:MachiningJobAttachment):Array<ShadedMeshItem> {
    final s = job.stock;
    final ox = s.origin.length > 0 ? s.origin[0] : 0.0;
    final oy = s.origin.length > 1 ? s.origin[1] : 0.0;
    final oz = s.origin.length > 2 ? s.origin[2] : 0.0;
    final style = stockStyle(job);
    final dia = s.diameter;
    final barLen = s.length;
    if (dia != null && dia > 0.0 && barLen != null && barLen > 0.0) {
      return [ShadedMeshPrimitives.cylinder('stock:${s.label}',
        {cx: ox, cy: oy, z0: oz, radius: dia * 0.5, height: barLen}, style)];
    }
    final hx = Math.max(0.5, s.x * 0.5);
    final hy = Math.max(0.5, s.y * 0.5);
    final hz = Math.max(0.5, s.z * 0.5);
    final baseHz = Math.min(hz, Math.max(0.5, Math.min(1.5, s.z * 0.08)));
    final out:Array<ShadedMeshItem> = [
      ShadedMeshPrimitives.box('stock-base:${s.label}',
        {cx: ox, cy: oy, cz: oz + baseHz, hx: hx, hy: hy, hz: baseHz}, style)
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
    final cageSegs:Array<ShadedSegment3> = [for (pair in edgePairs) {
      final a = corners[pair[0]];
      final bp = corners[pair[1]];
      {ax: a[0], ay: a[1], az: a[2], bx: bp[0], by: bp[1], bz: bp[2]};
    }];
    final diag = Math.max(10.0, Math.sqrt(s.x * s.x + s.y * s.y + s.z * s.z));
    final cage = ShadedMeshPrimitives.tubeSegments('stock-cage:${s.label}', cageSegs,
      Math.max(0.25, diag * 0.0025), {r: 0.42, g: 0.48, b: 0.56, metallic: 0.15, roughness: 0.65});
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
      ox:Float, oy:Float, oz:Float, out:Array<ShadedSegment3>):Void {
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

  static function synthesizeOperationOutlines(job:MachiningJobAttachment):Array<ShadedSegment3> {
    final out:Array<ShadedSegment3> = [];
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
}
