package materia.scene;

import NativeKitScene.NksceneVertexFormat;
import NativeKitScene.NksceneVertexSemantic;
import haxeon.gpu.Renderer;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedPanelFrame;
import materia.image.ShadedMeshRenderer.ShadedPanelPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.image.ShadedMeshRenderer.ShadedRenderPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderResult;
import std.bytes.Bytes;

/** World-space axis-aligned bounding box used to frame headless `SceneSnapshot` renders. */
typedef HeadlessSceneBounds = {
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
}

/**
 * Headless GPU renderer backed by Materia's real `SceneRenderer.captureRgba8` over
 * `Renderer.createHeadless()` (surfaceless EGL on Linux, Metal on macOS, D3D11 on Windows).
 *
 * Each instance lazily owns and reuses its own `SceneRenderer` across renders (safe across
 * unrelated `Scene` snapshots thanks to C++ `scene_id` tracking and per-scene GPU cache reset)
 * over one refcounted `Renderer` matching `nativekit`'s singleton `sokol_gfx` runtime.
 *
 * Supports both mesh lists (`renderPng`, implementing `ShadedMeshRenderBackend`) and live
 * `SceneSnapshot`s (`renderSceneSnapshot`) with desktop studio PBR lighting, contact AO (SSAO),
 * analytic GPU B-Rep strokes, MSAA, GPU section caps/contours, orthographic or perspective
 * cameras, and optional z=0 workplane grids — with zero OS window or display server required.
 */
class HeadlessSceneRenderer implements ShadedMeshRenderBackend implements std.Disposable {
  static inline final PERSPECTIVE_FOV_DEG:Float = 35.0;

  @:processWide("shared headless GPU renderer device; nativekit EGL creates unshared contexts over one global sokol_gfx runtime")
  static final shared:SharedHeadlessGpu = SharedHeadlessGpu();

  var sceneRenderer:Null<SceneRenderer> = null;
  var borrowedRendererIdProvider:Null<() -> Int> = null;
  var borrowedRendererId:Int = 0;
  var usesSharedGpu:Bool = false;
  var disposed:Bool = false;

  public function new(?borrowedRendererIdProvider:() -> Int) {
    this.borrowedRendererIdProvider = borrowedRendererIdProvider;
  }

  /**
   * Configures an optional provider supplying a caller-owned host GPU renderer ID (such as the
   * desktop window's `UiHostContext.gpuRendererId`). Pass `null` to use standalone headless GPU
   * ownership. Disposes any active `SceneRenderer` and releases prior shared ownership cleanly.
   */
  public function setBorrowedRendererIdProvider(provider:Null<() -> Int>):Void {
    borrowedRendererIdProvider = provider;
    final sr = sceneRenderer;
    sceneRenderer = null;
    borrowedRendererId = 0;
    sr?.dispose();
    releaseSharedOwnership();
  }

  /** Returns `true` in standalone headless mode or when the borrowed host provider returns a non-zero ID. */
  public function isBorrowedHostReady():Bool {
    final provider = borrowedRendererIdProvider;
    return provider == null || provider() != 0;
  }

  /** Release this renderer's SceneRenderer and any reference to the shared headless GPU context (idempotent). */
  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    final sr = sceneRenderer;
    sceneRenderer = null;
    borrowedRendererId = 0;
    sr?.dispose();
    releaseSharedOwnership();
  }

  function releaseSharedOwnership():Void {
    if (!usesSharedGpu) return;
    usesSharedGpu = false;
    shared.owners--;
    if (shared.owners <= 0) {
      shared.owners = 0;
      shared.reset();
    }
  }

  function ensureRenderer():Result<SceneRenderer, String> {
    if (disposed) return Err("HeadlessSceneRenderer has been disposed");
    final provider = borrowedRendererIdProvider;
    if (provider != null) {
      final hostId = provider();
      if (hostId == 0) return Err("Host GPU renderer is not ready yet");
      final existing = sceneRenderer;
      if (existing != null && borrowedRendererId == hostId) return Ok(existing);
      sceneRenderer = null;
      borrowedRendererId = 0;
      existing?.dispose();
      try {
        final created = SceneRenderer.createBorrowedId(hostId);
        sceneRenderer = created;
        borrowedRendererId = hostId;
        return Ok(created);
      } catch (error:Exception) {
        return Err('Borrowed GPU renderer unavailable: ${error.message}');
      }
    }
    final existing = sceneRenderer;
    if (existing != null) return Ok(existing);
    final device = try shared.ensureDevice();
    if (!usesSharedGpu) {
      shared.owners++;
      usesSharedGpu = true;
    }
    try {
      final created = SceneRenderer.create(device.nativeHandle());
      sceneRenderer = created;
      return Ok(created);
    } catch (error:Exception) {
      resetRenderer();
      return Err('Headless GPU renderer unavailable: ${error.message}');
    }
  }

  function resetRenderer():Void {
    final sr = sceneRenderer;
    sceneRenderer = null;
    borrowedRendererId = 0;
    sr?.dispose();
    // Reset the shared Renderer only when this instance owns it and no sibling instance holds it.
    if (usesSharedGpu && shared.owners <= 1) shared.reset();
  }

  public function renderPng(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    final plan = try ShadedMeshRenderer.resolvePlan(items, options);
    final scene = Scene.create();
    defer scene.dispose();

    final createdGeoms:Array<Geometry> = [];
    final createdMats:Array<Material> = [];
    defer {
      for (g in createdGeoms) g.dispose();
      for (m in createdMats) m.dispose();
    }

    try {
      populateScene(scene, items, plan.showEdges, createdGeoms, createdMats);
      final snapshot = scene.snapshot();
      defer snapshot.dispose();
      return renderSnapshotWithPlan(snapshot, plan);
    } catch (error:Exception) {
      return Err('Headless GPU scene preparation failed: ${error.message}');
    }
  }

  /** Render distinct labeled frames into a locked-scale panel-tiled PNG reusing one `SceneRenderer`. */
  public function renderPanelFrames(frames:Array<ShadedPanelFrame>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    final plan = try ShadedMeshRenderer.resolveFrameGridPlan(frames, options);
    final sr = try ensureRenderer();

    try {
      final dx = plan.maxX - plan.minX;
      final dy = plan.maxY - plan.minY;
      final dz = plan.maxZ - plan.minZ;
      final sceneDiag = Math.max(1.0, Math.sqrt(dx * dx + dy * dy + dz * dz));

      final tiles:Array<Bytes> = [];
      for (idx in 0...plan.panels.length) {
        if (idx >= frames.length) break;
        tiles.push(captureFrameTile(sr, frames[idx].items, plan, plan.panels[idx], sceneDiag));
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
      resetRenderer();
      return Err('Headless GPU frame render failed: ${error.message}');
    }
  }

  static function populateScene(scene:Scene, items:Array<ShadedMeshItem>, showEdges:Bool,
      createdGeoms:Array<Geometry>, createdMats:Array<Material>):Void {
    final tx = scene.beginTransaction();
    defer tx.dispose();
    for (item in items) {
      final geomData = buildGeometryData(item, showEdges);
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
  }

  static function captureFrameTile(sr:SceneRenderer, items:Array<ShadedMeshItem>, plan:ShadedRenderPlan,
      panel:ShadedPanelPlan, sceneDiag:Float):Bytes {
    final scene = Scene.create();
    defer scene.dispose();

    final createdGeoms:Array<Geometry> = [];
    final createdMats:Array<Material> = [];
    defer {
      for (g in createdGeoms) g.dispose();
      for (m in createdMats) m.dispose();
    }

    populateScene(scene, items, plan.showEdges, createdGeoms, createdMats);
    final snapshot = scene.snapshot();
    defer snapshot.dispose();

    final view = buildSceneView(plan, panel, sceneDiag);
    return sr.captureRgba8(snapshot, view, panel.w, panel.h, {
      red: 0.0,
      green: 0.0,
      blue: 0.0,
      alpha: 0.0
    });
  }

  /** Render an existing `SceneSnapshot` headlessly into a multi-view or custom-orbit shaded PNG. */
  public function renderSceneSnapshot(snapshot:SceneSnapshot, bounds:HeadlessSceneBounds,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    final plan = try ShadedMeshRenderer.resolvePlanForBounds(bounds, options);
    return renderSnapshotWithPlan(snapshot, plan);
  }

  function renderSnapshotWithPlan(snapshot:SceneSnapshot,
      plan:ShadedRenderPlan):Result<ShadedRenderResult, String> {
    final sr = try ensureRenderer();

    try {
      final dx = plan.maxX - plan.minX;
      final dy = plan.maxY - plan.minY;
      final dz = plan.maxZ - plan.minZ;
      final sceneDiag = Math.max(1.0, Math.sqrt(dx * dx + dy * dy + dz * dz));

      final tiles:Array<Bytes> = [];
      for (panel in plan.panels) {
        final view = buildSceneView(plan, panel, sceneDiag);
        final rgba = sr.captureRgba8(snapshot, view, panel.w, panel.h, {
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
      resetRenderer();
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
    final aspect = Math.max(0.01, panel.w / Math.max(1.0, panel.h));
    final usePerspective = plan.perspective || plan.showGrid;

    var eyeX = 0.0;
    var eyeY = 0.0;
    var eyeZ = 0.0;
    var eyeDist = 0.0;
    var projMat:Array<Float> = [];

    if (usePerspective) {
      final tanHalf = Math.tan(PERSPECTIVE_FOV_DEG * Math.PI / 360.0);
      final fitV = (spanV * 0.62) / tanHalf;
      final fitU = (spanU * 0.62) / (tanHalf * aspect);
      final radius = Math.max(1.0, sceneDiag * 0.5);
      eyeDist = Math.max(fitV, fitU) + panel.halfW + radius * 0.25;
      final near = Math.max(0.05, eyeDist - radius * 2.2);
      final far = eyeDist + radius * 4.0;
      final f = 1.0 / tanHalf;
      eyeX = plan.cx + panel.wx * eyeDist;
      eyeY = plan.cy + panel.wy * eyeDist;
      eyeZ = plan.cz + panel.wz * eyeDist;
      projMat = [
        f / aspect, 0.0, 0.0, 0.0,
        0.0, f, 0.0, 0.0,
        0.0, 0.0, (far + near) / (near - far), -1.0,
        0.0, 0.0, (2.0 * far * near) / (near - far), 0.0
      ];
    } else {
      final usableW = Math.max(16.0, panel.w * 0.80);
      final usableH = Math.max(16.0, (panel.h - 26) * 0.80);
      final scale = Math.min(usableW / spanU, usableH / spanV);
      final orthoHalfW = (panel.w * 0.5) / scale;
      final orthoHalfH = (panel.h * 0.5) / scale;
      final vShift = (9.0 / panel.h) * (orthoHalfH * 2.0);
      final depthHalf = Math.max(1.0, panel.halfW) + sceneDiag * 0.5;
      eyeDist = depthHalf * 2.5;
      final near = Math.max(0.1, eyeDist - depthHalf * 1.6);
      final far = eyeDist + depthHalf * 1.6;
      final cx = plan.cx + panel.vx * vShift;
      final cy = plan.cy + panel.vy * vShift;
      final cz = plan.cz + panel.vz * vShift;
      eyeX = cx + panel.wx * eyeDist;
      eyeY = cy + panel.wy * eyeDist;
      eyeZ = cz + panel.wz * eyeDist;
      projMat = [
        1.0 / orthoHalfW, 0.0, 0.0, 0.0,
        0.0, 1.0 / orthoHalfH, 0.0, 0.0,
        0.0, 0.0, 2.0 / (near - far), 0.0,
        0.0, 0.0, (far + near) / (near - far), 1.0
      ];
    }

    final viewMat = [
      panel.ux, panel.vx, panel.wx, 0.0,
      panel.uy, panel.vy, panel.wy, 0.0,
      panel.uz, panel.vz, panel.wz, 0.0,
      -(panel.ux * eyeX + panel.uy * eyeY + panel.uz * eyeZ),
      -(panel.vx * eyeX + panel.vy * eyeY + panel.vz * eyeZ),
      -(panel.wx * eyeX + panel.wy * eyeY + panel.wz * eyeZ),
      1.0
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
    view.setCameraViewPose([eyeX, eyeY, eyeZ], [-panel.wx, -panel.wy, -panel.wz], !usePerspective);
    view.setFullDetail(true);

    if (plan.showGrid && usePerspective) {
      final tanHalf = Math.tan(PERSPECTIVE_FOV_DEG * Math.PI / 360.0);
      final gridSpacing = niceGridSpacing(sceneDiag);
      view.setWorkplaneGrid([eyeX, eyeY, eyeZ], [-panel.wx, -panel.wy, -panel.wz],
        [panel.ux * tanHalf * aspect, panel.uy * tanHalf * aspect, panel.uz * tanHalf * aspect],
        [panel.vx * tanHalf, panel.vy * tanHalf, panel.vz * tanHalf], gridSpacing, eyeDist, plan.dark);
    }

    // Match desktop `ViewportLook.Studio` lighting rig in world space.
    final camDirections = [
      -0.60, 0.60, 0.53, 0.95,
      0.65, 0.15, 0.74, 0.16,
      0.45, -0.75, -0.48, 0.30
    ];
    view.applyCameraSpaceStudioLighting(camDirections, {
      right: [panel.ux, panel.uy, panel.uz],
      up: [panel.vx, panel.vy, panel.vz],
      back: [panel.wx, panel.wy, panel.wz]
    }, [
      0.50,
      0.53,
      0.58
    ], [
      0.22,
      0.23,
      0.26
    ]);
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

  static function niceGridSpacing(sceneDiag:Float):Float {
    final target = Math.max(1.0, sceneDiag * 0.08);
    final exp = Math.floor(Math.log(target) / Math.log(10.0));
    final base = Math.pow(10.0, exp);
    final norm = target / base;
    if (norm <= 1.5) return base;
    if (norm <= 3.5) return base * 2.0;
    if (norm <= 7.5) return base * 5.0;
    return base * 10.0;
  }
}

private class SharedHeadlessGpu {
  public var gpu:Null<Renderer> = null;
  public var owners:Int = 0;

  public function new() {}

  public function ensureDevice():Result<Renderer, String> {
    final existing = gpu;
    if (existing != null) return Ok(existing);
    final r = switch Renderer.createHeadless() {
      case Ok(created): created;
      case Err(err): return Err('Headless GPU renderer unavailable: $err');
    };
    gpu = r;
    return Ok(r);
  }

  public function reset():Void {
    final r = gpu;
    gpu = null;
    r?.dispose();
  }
}
