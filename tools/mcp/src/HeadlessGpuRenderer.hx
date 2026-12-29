import NativeKitScene.NksceneVertexFormat;
import NativeKitScene.NksceneVertexSemantic;
import haxeon.gpu.Renderer;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedPanelPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.image.ShadedMeshRenderer.ShadedRenderPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderResult;
import nativekit.scene.GeometryData;
import nativekit.scene.MaterialData;
import nativekit.scene.Scene;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import std.bytes.Bytes;

/**
 * Headless GPU shaded renderer backed by Materia's real `SceneRenderer.captureRgba8` over
 * `Renderer.createHeadless()` (surfaceless EGL on Linux, Metal on macOS, D3D11 on Windows).
 *
 * Uses the exact same desktop studio PBR lighting, contact AO, B-Rep stroke overlay, MSAA,
 * and GPU section caps/contours as the interactive viewport — without opening an OS window.
 */
class HeadlessGpuRenderer implements ShadedMeshRenderBackend {
  public function new() {}

  public function renderPng(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    final plan = try ShadedMeshRenderer.resolvePlan(items, options);
    final gpu = switch Renderer.createHeadless() {
      case Ok(r): r;
      case Err(err): return Err('Headless GPU renderer unavailable: $err');
    };
    defer gpu.dispose();

    final sceneRenderer = SceneRenderer.create(gpu.nativeHandle());
    defer sceneRenderer.dispose();

    final scene = Scene.create();
    defer scene.dispose();

    final createdGeoms:Array<nativekit.scene.Geometry> = [];
    final createdMats:Array<nativekit.scene.Material> = [];
    defer {
      for (g in createdGeoms) g.dispose();
      for (m in createdMats) m.dispose();
    }

    try {
      final tx = scene.beginTransaction();
      for (item in items) {
        final geomData = buildGeometryData(item, plan.showEdges);
        if (geomData == null) continue;
        final geom = scene.createGeometry();
        createdGeoms.push(geom);
        scene.setGeometryData(geom, geomData);

        final mat = scene.createMaterial();
        createdMats.push(mat);
        scene.setMaterialData(mat, MaterialData.opaque(item.r, item.g, item.b)
          .setMetallic(item.metallic)
          .setRoughness(item.roughness));

        final node = tx.createNode();
        tx.setGeometry(node, geom);
        tx.setMaterial(node, mat);
      }
      tx.commit();

      final snapshot = scene.snapshot();
      defer snapshot.dispose();

      final dx = plan.maxX - plan.minX;
      final dy = plan.maxY - plan.minY;
      final dz = plan.maxZ - plan.minZ;
      final sceneDiag = Math.max(1.0, Math.sqrt(dx * dx + dy * dy + dz * dz));

      final tiles:Array<Bytes> = [];
      for (panel in plan.panels) {
        final view = buildSceneView(plan, panel, sceneDiag);
        final rgba = sceneRenderer.captureRgba8(snapshot, view, panel.w, panel.h, {
          red: 0.0,
          green: 0.0,
          blue: 0.0,
          alpha: 0.0
        });
        tiles.push(rgba);
      }

      final png = ShadedMeshRenderer.compositePanelTiles(plan, tiles);
      return Ok({
        png: png,
        width: plan.width,
        height: plan.height,
        views: plan.views,
        triangleCount: plan.triangleCount,
        bodyCount: plan.bodyCount
      });
    } catch (error:Exception) {
      return Err('Headless GPU render failed: ${error.message}');
    }
  }

  static function buildGeometryData(item:ShadedMeshItem, includeEdges:Bool):Null<GeometryData> {
    if (item.vertexCount <= 0 || item.indexCount < 3) return null;
    final positions = Bytes.alloc(item.vertexCount * 12);
    final normals = Bytes.alloc(item.vertexCount * 12);
    final srcVerts = item.vertices;
    final srcNorms = item.normals;
    final hasNorms = srcNorms != null && srcNorms.length >= item.vertexCount * 24;

    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;

    for (i in 0...item.vertexCount) {
      final sOff = i * 24;
      final dOff = i * 12;
      final x = srcVerts.getDouble(sOff);
      final y = srcVerts.getDouble(sOff + 8);
      final z = srcVerts.getDouble(sOff + 16);
      positions.setFloat(dOff, x);
      positions.setFloat(dOff + 4, y);
      positions.setFloat(dOff + 8, z);
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (z < minZ) minZ = z;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
      if (z > maxZ) maxZ = z;
      if (hasNorms && srcNorms != null) {
        normals.setFloat(dOff, srcNorms.getDouble(sOff));
        normals.setFloat(dOff + 4, srcNorms.getDouble(sOff + 8));
        normals.setFloat(dOff + 8, srcNorms.getDouble(sOff + 16));
      }
    }

    if (!Math.isFinite(minX)) return null;
    if (!hasNorms) computeVertexNormals(item, normals);

    final geom = GeometryData();
    geom.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, item.vertexCount, 12);
    geom.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, item.vertexCount, 12);
    geom.setIndexBuffer(item.indices, item.indexCount);
    geom.setBounds(minX, minY, minZ, maxX, maxY, maxZ);
    geom.setClosed(true);

    if (includeEdges && item.edgeSegments != null && item.edgeSegments.length >= 48) {
      final segs = item.edgeSegments;
      final segCount = Math.trunc(segs.length / 48);
      for (s in 0...segCount) {
        final off = s * 48;
        geom.addStrokeSegment({
          startX: segs.getDouble(off),
          startY: segs.getDouble(off + 8),
          startZ: segs.getDouble(off + 16),
          endX: segs.getDouble(off + 24),
          endY: segs.getDouble(off + 32),
          endZ: segs.getDouble(off + 40),
          edgeIndex: s
        });
      }
    }
    return geom;
  }

  static function computeVertexNormals(item:ShadedMeshItem, outNormals:Bytes):Void {
    final accX = [for (_ in 0...item.vertexCount) 0.0];
    final accY = [for (_ in 0...item.vertexCount) 0.0];
    final accZ = [for (_ in 0...item.vertexCount) 0.0];
    final verts = item.vertices;
    final indices = item.indices;
    final triCount = Math.trunc(item.indexCount / 3);
    for (t in 0...triCount) {
      final i0 = indices.getInt32(t * 12);
      final i1 = indices.getInt32(t * 12 + 4);
      final i2 = indices.getInt32(t * 12 + 8);
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= item.vertexCount || i1 >= item.vertexCount
        || i2 >= item.vertexCount) {
        continue;
      }
      final x0 = verts.getDouble(i0 * 24);
      final y0 = verts.getDouble(i0 * 24 + 8);
      final z0 = verts.getDouble(i0 * 24 + 16);
      final ex1 = verts.getDouble(i1 * 24) - x0;
      final ey1 = verts.getDouble(i1 * 24 + 8) - y0;
      final ez1 = verts.getDouble(i1 * 24 + 16) - z0;
      final ex2 = verts.getDouble(i2 * 24) - x0;
      final ey2 = verts.getDouble(i2 * 24 + 8) - y0;
      final ez2 = verts.getDouble(i2 * 24 + 16) - z0;
      final nx = ey1 * ez2 - ez1 * ey2;
      final ny = ez1 * ex2 - ex1 * ez2;
      final nz = ex1 * ey2 - ey1 * ex2;
      accX[i0] += nx;
      accY[i0] += ny;
      accZ[i0] += nz;
      accX[i1] += nx;
      accY[i1] += ny;
      accZ[i1] += nz;
      accX[i2] += nx;
      accY[i2] += ny;
      accZ[i2] += nz;
    }
    for (i in 0...item.vertexCount) {
      final nx = accX[i];
      final ny = accY[i];
      final nz = accZ[i];
      final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
      final inv = len > 1e-12 ? 1.0 / len : 0.0;
      final off = i * 12;
      outNormals.setFloat(off, len > 1e-12 ? nx * inv : 0.0);
      outNormals.setFloat(off + 4, len > 1e-12 ? ny * inv : 0.0);
      outNormals.setFloat(off + 8, len > 1e-12 ? nz * inv : 1.0);
    }
  }

  static function buildSceneView(plan:ShadedRenderPlan, panel:ShadedPanelPlan, sceneDiag:Float):SceneView {
    final spanU = Math.max(1e-3, panel.halfU * 2.0);
    final spanV = Math.max(1e-3, panel.halfV * 2.0);
    final usableW = Math.max(16.0, panel.w * 0.80);
    final usableH = Math.max(16.0, (panel.h - 26) * 0.80);
    final scale = Math.min(usableW / spanU, usableH / spanV);
    final orthoHalfW = (panel.w * 0.5) / scale;
    final orthoHalfH = (panel.h * 0.5) / scale;
    // Slight vertical shift to leave room for the top header bar.
    final vShift = (9.0 / panel.h) * (orthoHalfH * 2.0);

    final depthHalf = Math.max(1.0, panel.halfW) + sceneDiag * 0.5;
    final eyeDist = depthHalf * 2.5;
    final near = Math.max(0.1, eyeDist - depthHalf * 1.6);
    final far = eyeDist + depthHalf * 1.6;

    final cx = plan.cx + panel.vx * vShift;
    final cy = plan.cy + panel.vy * vShift;
    final cz = plan.cz + panel.vz * vShift;
    final eyeX = cx + panel.wx * eyeDist;
    final eyeY = cy + panel.wy * eyeDist;
    final eyeZ = cz + panel.wz * eyeDist;

    final viewMat = [
      panel.ux, panel.vx, panel.wx, 0.0,
      panel.uy, panel.vy, panel.wy, 0.0,
      panel.uz, panel.vz, panel.wz, 0.0,
      -(panel.ux * eyeX + panel.uy * eyeY + panel.uz * eyeZ),
      -(panel.vx * eyeX + panel.vy * eyeY + panel.vz * eyeZ),
      -(panel.wx * eyeX + panel.wy * eyeY + panel.wz * eyeZ),
      1.0
    ];
    final projMat = [
      1.0 / orthoHalfW, 0.0, 0.0, 0.0,
      0.0, 1.0 / orthoHalfH, 0.0, 0.0,
      0.0, 0.0, 2.0 / (near - far), 0.0,
      0.0, 0.0, (far + near) / (near - far), 1.0
    ];

    final vp = Transform.identity();
    for (col in 0...4) {
      for (row in 0...4) {
        var sum = 0.0;
        for (k in 0...4) sum += projMat[k * 4 + row] * viewMat[col * 4 + k];
        vp.set(col * 4 + row, sum);
      }
    }

    final view = SceneView();
    view.setViewProjection(vp);
    view.setCameraViewPose([eyeX, eyeY, eyeZ], [-panel.wx, -panel.wy, -panel.wz], true);
    view.setFullDetail(true);

    // Match desktop `ViewportLook.Studio` lighting rig in world space.
    final directions:Array<Float> = [];
    final colors:Array<Float> = [];
    final rigLights = [
      {dx: 0.60, dy: -0.60, dz: -0.53, intensity: 0.95},
      {dx: -0.65, dy: -0.15, dz: -0.74, intensity: 0.16},
      {dx: -0.45, dy: 0.75, dz: 0.48, intensity: 0.30}
    ];
    for (light in rigLights) {
      // ViewportLook directions point from light into scene; SceneView shader expects toward light.
      final lx = -light.dx;
      final ly = -light.dy;
      final lz = -light.dz;
      final wx = panel.ux * lx + panel.vx * ly + panel.wx * lz;
      final wy = panel.uy * lx + panel.vy * ly + panel.wy * lz;
      final wz = panel.uz * lx + panel.vz * ly + panel.wz * lz;
      final len = Math.sqrt(wx * wx + wy * wy + wz * wz);
      final inv = len > 1e-12 ? 1.0 / len : 1.0;
      directions.push(wx * inv);
      directions.push(wy * inv);
      directions.push(wz * inv);
      directions.push(light.intensity);
      colors.push(1.0);
      colors.push(1.0);
      colors.push(1.0);
      colors.push(0.0);
    }
    view.setStudioLighting(directions, [0.50, 0.53, 0.58], [0.22, 0.23, 0.26], colors);
    view.setStudioEnvironment([0.45, 0.70, 0.35], 1.0, 1.0);
    view.setStudioEdges([0.035, 0.045, 0.055], [0.60, 0.63, 0.68], 0.04);
    final aoRadius = Math.max(2.0, sceneDiag * 0.035);
    view.setStudioDetail(aoRadius, 0.75, 0.08, 0.40);

    final sec = plan.section;
    if (sec != null) {
      final sign = sec.keepGreater ? 1.0 : -1.0;
      final nx = sec.axis == 0 ? sign : 0.0;
      final ny = sec.axis == 1 ? sign : 0.0;
      final nz = sec.axis == 2 ? sign : 0.0;
      final dist = sec.keepGreater ? -sec.offset : sec.offset;
      view.addClipPlane(nx, ny, nz, dist, true);
    }
    return view;
  }
}
