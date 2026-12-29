package materia.building.commands;

import materia.arch.BuildingScene;
import materia.arch.BuildingScene.BuildingSceneBox;
import materia.arch.BuildingScene.BuildingSceneMeshItem;
import materia.arch.BuildingScene.BuildingScenePipe;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.bim.core.Site.PlacedBuilding;
import materia.building.SiteDocument;
import materia.framing.OrientedBox as FramingBoxes;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import std.bytes.Bytes;

/**
 * Pure-data, Wasm-safe converter turning AEC `Plan`s (`BuildingScene`) and multi-building
 * `SiteDocument`s into `Array<ShadedMeshItem>` for headless GPU/CPU shaded PNG rendering.
 */
class AecSceneRender {
  /** Load a building `.hxon` or multi-building `Site` `.hxon` from `path` into shaded mesh items. */
  public static function itemsForPath(path:String, includeFraming:Bool = false,
      includeServices:Bool = false):Result<Array<ShadedMeshItem>, String> {
    return if (AecDocumentLoader.isSiteInput(path, null)) {
      switch AecDocumentLoader.site(path, null, null) {
        case Ok(doc): Ok(siteToShadedItems(doc, includeFraming, includeServices));
        case Err(err): Err(err.message);
      }
    } else {
      switch AecDocumentLoader.plan(path, null, null) {
        case Ok(plan): Ok(planToShadedItems(plan, includeFraming, includeServices));
        case Err(err): Err(err.message);
      }
    };
  }

  public static function planToShadedItems(plan:Plan, includeFraming:Bool = true,
      includeServices:Bool = true):Array<ShadedMeshItem> {
    final pipeRes = FramingPipeline.run(plan);
    var framing:Null<ResolvedFraming> = null;
    if (includeFraming) {
      switch pipeRes {
        case Ok(r):
          framing = r.framing;
        case Err(_):
          try {
            framing = ResolvedFraming(plan.building);
          } catch (_:Exception) {
            framing = null;
          }
      }
    }
    var routes:Null<ServiceRoutes> = null;
    if (includeServices) {
      switch pipeRes {
        case Ok(r):
          routes = r.routes;
        case Err(_):
          switch ServiceLayout.routes(plan) {
            case Ok(rt): routes = rt;
            case Err(_): routes = null;
          }
      }
    }
    final steel = framing == null ? null : FramingBoxes.taggedSteel(framing);
    final scene = BuildingScene.fromPlan(plan, routes, steel);
    return buildingSceneToItems(scene, null);
  }

  public static function siteToShadedItems(doc:SiteDocument, includeFraming:Bool = false,
      includeServices:Bool = false):Array<ShadedMeshItem> {
    final items:Array<ShadedMeshItem> = [];

    // 1. Site terrain ground pad from authored survey points.
    if (doc.input.terrain.length > 0) {
      final tInput = doc.input.terrain[0];
      var hasTerrain = false;
      var minX = 0.0;
      var maxX = 0.0;
      var minY = 0.0;
      var maxY = 0.0;
      var minZ = 0.0;
      for (pt in tInput.surveyPoint) {
        final px = pt.easting.amount;
        final py = pt.northing.amount;
        final pz = pt.elevation.amount;
        if (!hasTerrain) {
          hasTerrain = true;
          minX = px;
          maxX = px;
          minY = py;
          maxY = py;
          minZ = pz;
        } else {
          if (px < minX) minX = px;
          if (px > maxX) maxX = px;
          if (py < minY) minY = py;
          if (py > maxY) maxY = py;
          if (pz < minZ) minZ = pz;
        }
      }
      if (hasTerrain) {
        final cx = (minX + maxX) * 0.5;
        final cy = (minY + maxY) * 0.5;
        final hx = Math.max(500.0, (maxX - minX) * 0.5);
        final hy = Math.max(500.0, (maxY - minY) * 0.5);
        final hz = 120.0;
        items.push(boxToItem(BuildingSceneBox('site:terrain:${doc.site.terrain.id}', doc.site.label, "slab",
          "architecture", "site", false, 0x7A8F72, 1.0, cx, cy, minZ - hz, hx, hy, hz), null));
      }

      // Grading pads.
      for (i => plat in tInput.platform) {
        final pw = plat.width.amount;
        final pd = plat.depth.amount;
        if (pw <= 0.0 || pd <= 0.0) continue;
        final hx = pw * 0.5;
        final hy = pd * 0.5;
        final hz = 150.0;
        final cx = plat.x.amount + hx;
        final cy = plat.y.amount + hy;
        final cz = plat.elevation.amount - hz;
        items.push(boxToItem(BuildingSceneBox('site:platform:${i + 1}', 'Pad ${i + 1}', "slab", "architecture",
          "site", false, 0x94A3B8, 1.0, cx, cy, cz, hx, hy, hz), null));
      }
    }

    // 2. Access routes as low road strips.
    for (route in doc.accessRoutes) {
      final halfW = route.widthMm * 0.5;
      for (i in 1...route.points.length) {
        final a = route.points[i - 1];
        final b = route.points[i];
        final dx = b.x - a.x;
        final dy = b.y - a.y;
        final segLen = Math.sqrt(dx * dx + dy * dy);
        if (segLen < 1.0) continue;
        final ux = dx / segLen;
        final uy = dy / segLen;
        final axes = [ux, uy, 0.0, -uy, ux, 0.0, 0.0, 0.0, 1.0];
        items.push(boxToItem(BuildingSceneBox('site:access:${route.id}:$i', route.label, "slab", "interiors",
          "site", false, 0x475569, 1.0, (a.x + b.x) * 0.5, (a.y + b.y) * 0.5, 40.0, segLen * 0.5, halfW, 40.0,
          axes), null));
      }
    }

    // 3. Placed buildings transformed into world site mm.
    for (placed in doc.site.buildings) {
      final plan = doc.plans.get(placed.id);
      if (plan == null) continue;
      final pipeRes = includeFraming || includeServices ? FramingPipeline.run(plan) : null;
      var framing:Null<ResolvedFraming> = null;
      if (includeFraming) {
        switch pipeRes {
          case Ok(r):
            framing = r.framing;
          default:
            try {
              framing = ResolvedFraming(plan.building);
            } catch (_:Exception) {
              framing = null;
            }
        }
      }
      var routes:Null<ServiceRoutes> = null;
      if (includeServices) {
        switch pipeRes {
          case Ok(r): routes = r.routes;
          default: routes = null;
        }
      }
      final steel = framing == null ? null : FramingBoxes.taggedSteel(framing);
      final localScene = BuildingScene.fromPlan(plan, routes, steel);
      for (item in buildingSceneToItems(localScene, placed)) items.push(item);
    }

    return items;
  }

  static function buildingSceneToItems(scene:BuildingScene,
      placed:Null<PlacedBuilding>):Array<ShadedMeshItem> {
    final items:Array<ShadedMeshItem> = [];
    for (box in scene.boxes) {
      if (box.hx <= 0.0 || box.hy <= 0.0 || box.hz <= 0.0) continue;
      items.push(boxToItem(box, placed));
    }
    for (mesh in scene.meshes) {
      final converted = meshToItem(mesh, placed);
      if (converted != null) items.push(converted);
    }
    for (pipe in scene.pipes) {
      final converted = pipeToItem(pipe, placed);
      if (converted != null) items.push(converted);
    }
    return items;
  }

  static function boxToItem(box:BuildingSceneBox, placed:Null<PlacedBuilding>):ShadedMeshItem {
    final a = box.axes;
    final ux = a == null || a.length < 9 ? 1.0 : a[0];
    final uy = a == null || a.length < 9 ? 0.0 : a[1];
    final uz = a == null || a.length < 9 ? 0.0 : a[2];
    final vx = a == null || a.length < 9 ? 0.0 : a[3];
    final vy = a == null || a.length < 9 ? 1.0 : a[4];
    final vz = a == null || a.length < 9 ? 0.0 : a[5];
    final wx = a == null || a.length < 9 ? 0.0 : a[6];
    final wy = a == null || a.length < 9 ? 0.0 : a[7];
    final wz = a == null || a.length < 9 ? 1.0 : a[8];

    final signs = [
      [-1.0, -1.0, -1.0],
      [1.0, -1.0, -1.0],
      [1.0, 1.0, -1.0],
      [-1.0, 1.0, -1.0],
      [-1.0, -1.0, 1.0],
      [1.0, -1.0, 1.0],
      [1.0, 1.0, 1.0],
      [-1.0, 1.0, 1.0]
    ];
    final pts:Array<Array<Float>> = [];
    final vertices = Bytes.alloc(8 * 24);
    for (i in 0...8) {
      final sx = signs[i][0] * box.hx;
      final sy = signs[i][1] * box.hy;
      final sz = signs[i][2] * box.hz;
      final lx = box.cx + ux * sx + vx * sy + wx * sz;
      final ly = box.cy + uy * sx + vy * sy + wy * sz;
      final lz = box.cz + uz * sx + vz * sy + wz * sz;
      final p = placed == null ? [lx, ly, lz] : toSiteCoords(placed, lx, ly, lz);
      pts.push(p);
      vertices.setDouble(i * 24, p[0]);
      vertices.setDouble(i * 24 + 8, p[1]);
      vertices.setDouble(i * 24 + 16, p[2]);
    }

    final tris = [
      4, 5, 6, 4, 6, 7,
      0, 2, 1, 0, 3, 2,
      0, 1, 5, 0, 5, 4,
      1, 2, 6, 1, 6, 5,
      0, 4, 7, 0, 7, 3,
      3, 7, 6, 3, 6, 2
    ];
    final indices = Bytes.alloc(tris.length * 4);
    for (i in 0...tris.length) indices.setInt32(i * 4, tris[i]);

    final edgePairs = [
      [0, 1], [1, 2], [2, 3], [3, 0],
      [4, 5], [5, 6], [6, 7], [7, 4],
      [0, 4], [1, 5], [2, 6], [3, 7]
    ];
    final edgeSegments = Bytes.alloc(edgePairs.length * 48);
    for (i in 0...edgePairs.length) {
      final pa = pts[edgePairs[i][0]];
      final pb = pts[edgePairs[i][1]];
      final off = i * 48;
      edgeSegments.setDouble(off, pa[0]);
      edgeSegments.setDouble(off + 8, pa[1]);
      edgeSegments.setDouble(off + 16, pa[2]);
      edgeSegments.setDouble(off + 24, pb[0]);
      edgeSegments.setDouble(off + 32, pb[1]);
      edgeSegments.setDouble(off + 40, pb[2]);
    }

    final isSteel = box.layer == "framing" || box.kind == "steel";
    final col = unpackColor(box.color);
    return {
      label: box.label != "" ? box.label : box.id,
      vertices: vertices,
      normals: null,
      indices: indices,
      edgeSegments: edgeSegments,
      vertexCount: 8,
      indexCount: tris.length,
      r: col.r,
      g: col.g,
      b: col.b,
      metallic: isSteel ? 0.65 : 0.06,
      roughness: isSteel ? 0.38 : 0.72
    };
  }

  static function meshToItem(mesh:BuildingSceneMeshItem, placed:Null<PlacedBuilding>):Null<ShadedMeshItem> {
    final vertCount = Math.trunc(mesh.positions.length / 3);
    final idxCount = mesh.indices.length;
    if (vertCount < 3 || idxCount < 3 || idxCount % 3 != 0) return null;

    final vertices = Bytes.alloc(vertCount * 24);
    for (i in 0...vertCount) {
      final lx = mesh.positions[i * 3];
      final ly = mesh.positions[i * 3 + 1];
      final lz = mesh.positions[i * 3 + 2];
      final p = placed == null ? [lx, ly, lz] : toSiteCoords(placed, lx, ly, lz);
      vertices.setDouble(i * 24, p[0]);
      vertices.setDouble(i * 24 + 8, p[1]);
      vertices.setDouble(i * 24 + 16, p[2]);
    }
    final indices = Bytes.alloc(idxCount * 4);
    for (i in 0...idxCount) indices.setInt32(i * 4, mesh.indices[i]);

    final edgeSegments = extractCreaseEdges(vertices, indices, vertCount, idxCount);
    final col = unpackColor(mesh.color);
    return {
      label: mesh.label != "" ? mesh.label : mesh.id,
      vertices: vertices,
      normals: null,
      indices: indices,
      edgeSegments: edgeSegments,
      vertexCount: vertCount,
      indexCount: idxCount,
      r: col.r,
      g: col.g,
      b: col.b,
      metallic: mesh.isRoof ? 0.15 : 0.05,
      roughness: mesh.isRoof ? 0.60 : 0.75
    };
  }

  static function pipeToItem(pipe:BuildingScenePipe, placed:Null<PlacedBuilding>):Null<ShadedMeshItem> {
    final dx = pipe.bx - pipe.ax;
    final dy = pipe.by - pipe.ay;
    final dz = pipe.bz - pipe.az;
    final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 1.0) return null;
    final ux = dx / len;
    final uy = dy / len;
    final uz = dz / len;
    var rx = 0.0;
    final ry = 0.0;
    var rz = 1.0;
    if (Math.abs(uz) > 0.9) {
      rx = 1.0;
      rz = 0.0;
    }
    var vx = uy * rz - uz * ry;
    var vy = uz * rx - ux * rz;
    var vz = ux * ry - uy * rx;
    final vLen = Math.sqrt(vx * vx + vy * vy + vz * vz);
    if (vLen < 1e-9) return null;
    vx /= vLen;
    vy /= vLen;
    vz /= vLen;
    final wx = uy * vz - uz * vy;
    final wy = uz * vx - ux * vz;
    final wz = ux * vy - uy * vx;
    final halfD = Math.max(12.0, pipe.diameter * 0.5);
    final box = BuildingSceneBox(pipe.id, pipe.label, pipe.kind, pipe.layer, pipe.storey, pipe.isRoof, pipe.color,
      1.0, (pipe.ax + pipe.bx) * 0.5, (pipe.ay + pipe.by) * 0.5, (pipe.az + pipe.bz) * 0.5, len * 0.5, halfD,
      halfD, [ux, uy, uz, vx, vy, vz, wx, wy, wz]);
    return boxToItem(box, placed);
  }

  /** Extract boundary edges and sharp crease edges (> 25 deg dihedral) for crisp architectural linework. */
  static function extractCreaseEdges(vertices:Bytes, indices:Bytes, vertCount:Int, idxCount:Int):Null<Bytes> {
    final triCount = Math.trunc(idxCount / 3);
    final edgeMap = Map<String, {a:Int, b:Int, nx:Float, ny:Float, nz:Float, count:Int, sharp:Bool}>();
    for (t in 0...triCount) {
      final i0 = indices.getInt32(t * 12);
      final i1 = indices.getInt32(t * 12 + 4);
      final i2 = indices.getInt32(t * 12 + 8);
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= vertCount || i1 >= vertCount || i2 >= vertCount) continue;
      final x0 = vertices.getDouble(i0 * 24);
      final y0 = vertices.getDouble(i0 * 24 + 8);
      final z0 = vertices.getDouble(i0 * 24 + 16);
      final ex1 = vertices.getDouble(i1 * 24) - x0;
      final ey1 = vertices.getDouble(i1 * 24 + 8) - y0;
      final ez1 = vertices.getDouble(i1 * 24 + 16) - z0;
      final ex2 = vertices.getDouble(i2 * 24) - x0;
      final ey2 = vertices.getDouble(i2 * 24 + 8) - y0;
      final ez2 = vertices.getDouble(i2 * 24 + 16) - z0;
      var nx = ey1 * ez2 - ez1 * ey2;
      var ny = ez1 * ex2 - ex1 * ez2;
      var nz = ex1 * ey2 - ey1 * ex2;
      final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen <= 1e-9) continue;
      nx /= nLen;
      ny /= nLen;
      nz /= nLen;

      final pairs = [[i0, i1], [i1, i2], [i2, i0]];
      for (pair in pairs) {
        final lo = pair[0] < pair[1] ? pair[0] : pair[1];
        final hi = pair[0] < pair[1] ? pair[1] : pair[0];
        final key = '$lo:$hi';
        final existing = edgeMap.get(key);
        if (existing == null) {
          edgeMap.set(key, {a: lo, b: hi, nx: nx, ny: ny, nz: nz, count: 1, sharp: false});
        } else {
          final dot = existing.nx * nx + existing.ny * ny + existing.nz * nz;
          edgeMap.set(key, {
            a: existing.a,
            b: existing.b,
            nx: existing.nx,
            ny: existing.ny,
            nz: existing.nz,
            count: existing.count + 1,
            sharp: existing.sharp || dot < 0.906
          });
        }
      }
    }

    final kept:Array<{a:Int, b:Int}> = [];
    for (entry in edgeMap) {
      if (entry.count == 1 || entry.sharp) kept.push({a: entry.a, b: entry.b});
    }
    if (kept.length == 0) return null;
    final segs = Bytes.alloc(kept.length * 48);
    for (i in 0...kept.length) {
      final a = kept[i].a;
      final b = kept[i].b;
      final off = i * 48;
      segs.setDouble(off, vertices.getDouble(a * 24));
      segs.setDouble(off + 8, vertices.getDouble(a * 24 + 8));
      segs.setDouble(off + 16, vertices.getDouble(a * 24 + 16));
      segs.setDouble(off + 24, vertices.getDouble(b * 24));
      segs.setDouble(off + 32, vertices.getDouble(b * 24 + 8));
      segs.setDouble(off + 40, vertices.getDouble(b * 24 + 16));
    }
    return segs;
  }

  static function toSiteCoords(placed:PlacedBuilding, lx:Float, ly:Float, lz:Float):Array<Float> {
    final v = placed.toSite(lx, ly, lz);
    return [v.x, v.y, v.z];
  }

  static function unpackColor(hex:Int):{r:Float, g:Float, b:Float} {
    return {
      r: ((hex >> 16) & 0xFF) / 255.0,
      g: ((hex >> 8) & 0xFF) / 255.0,
      b: (hex & 0xFF) / 255.0
    };
  }
}
