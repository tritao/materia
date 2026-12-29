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
import materia.image.ShadedMeshPrimitives;
import materia.image.ShadedMeshPrimitives.ShadedMaterialStyle;
import materia.image.ShadedMeshPrimitives.ShadedVec3;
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
    final isSteel = box.layer == "framing" || box.kind == "steel";
    final col = unpackColor(box.color);
    final style:ShadedMaterialStyle = {
      r: col.r,
      g: col.g,
      b: col.b,
      metallic: isSteel ? 0.65 : 0.06,
      roughness: isSteel ? 0.38 : 0.72
    };
    final label = box.label != "" ? box.label : box.id;
    final center:ShadedVec3 = {x: box.cx, y: box.cy, z: box.cz};
    final halfExtents:ShadedVec3 = {x: box.hx, y: box.hy, z: box.hz};
    if (placed != null) {
      final site:PlacedBuilding = placed;
      return ShadedMeshPrimitives.orientedBox(label, center, halfExtents, box.axes, style,
        (lx:Float, ly:Float, lz:Float) -> {
          final v = site.toSite(lx, ly, lz);
          ({x: v.x, y: v.y, z: v.z}:ShadedVec3);
        });
    }
    return ShadedMeshPrimitives.orientedBox(label, center, halfExtents, box.axes, style);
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

    // Architectural crease threshold (~25 deg dihedral: cos(25 deg) ~= 0.906).
    final edgeSegments = ShadedMeshPrimitives.extractCreaseEdges(vertices, indices, Math.trunc(idxCount / 3),
      0.906);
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
    if (dx * dx + dy * dy + dz * dz < 1.0) return null;
    final a:ShadedVec3 = if (placed == null) {
      {x: pipe.ax, y: pipe.ay, z: pipe.az};
    } else {
      final v = placed.toSite(pipe.ax, pipe.ay, pipe.az);
      {x: v.x, y: v.y, z: v.z};
    };
    final b:ShadedVec3 = if (placed == null) {
      {x: pipe.bx, y: pipe.by, z: pipe.bz};
    } else {
      final v = placed.toSite(pipe.bx, pipe.by, pipe.bz);
      {x: v.x, y: v.y, z: v.z};
    };
    final halfD = Math.max(12.0, pipe.diameter * 0.5);
    final isSteel = pipe.layer == "framing" || pipe.kind == "steel";
    final col = unpackColor(pipe.color);
    final style:ShadedMaterialStyle = {
      r: col.r,
      g: col.g,
      b: col.b,
      metallic: isSteel ? 0.65 : 0.06,
      roughness: isSteel ? 0.38 : 0.72
    };
    return ShadedMeshPrimitives.cylinderBetween(pipe.label != "" ? pipe.label : pipe.id, a, b, halfD, style);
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
