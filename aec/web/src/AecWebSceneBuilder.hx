package aec.web;

import materia.arch.BuildingScene;
import materia.arch.BuildingScene.BuildingSceneBounds;
import materia.arch.BuildingScene.BuildingSceneBox;
import materia.arch.BuildingScene.BuildingSceneMeshItem;
import materia.arch.BuildingScene.BuildingScenePipe;
import materia.arch.Plan;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.building.SiteDocument;
import materia.framing.OrientedBox as FramingBoxes;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Thin WebGL JSON serializer over the shared pure-data `materia.arch.BuildingScene` model.
 *
 * Emits lightweight box, indexed mesh, and MEP pipe JSON in millimetres (Z-up), preserving the
 * exact schema consumed by `aec/web/site/viewport.js` (layers, storey tags, `isRoof`, pick IDs).
 */
class AecWebSceneBuilder {
  public static function build(plan:Plan, framing:ResolvedFraming, routes:ServiceRoutes):JsonValue {
    final scene = BuildingScene.fromPlan(plan, routes, FramingBoxes.taggedSteel(framing));
    return toJson(scene);
  }

  /** Build a combined pure-data 3D scene for a multi-building `SiteDocument`. */
  public static function buildSite(doc:SiteDocument):JsonValue {
    final boxes:Array<BuildingSceneBox> = [];
    final meshes:Array<BuildingSceneMeshItem> = [];
    final pipes:Array<BuildingScenePipe> = [];
    final bounds = BuildingSceneBounds();

    // Add ground parcel slab & bounds computed directly from authored survey points / parcel corners.
    final tInput = doc.input.terrain[0];
    var hasTerrain = false;
    var tMinX = 0.0;
    var tMaxX = 0.0;
    var tMinY = 0.0;
    var tMaxY = 0.0;
    var tMinZ = 0.0;
    for (pt in tInput.surveyPoint) {
      final px = pt.easting.amount;
      final py = pt.northing.amount;
      final pz = pt.elevation.amount;
      if (!hasTerrain) {
        hasTerrain = true;
        tMinX = px;
        tMaxX = px;
        tMinY = py;
        tMaxY = py;
        tMinZ = pz;
      } else {
        if (px < tMinX) tMinX = px;
        if (px > tMaxX) tMaxX = px;
        if (py < tMinY) tMinY = py;
        if (py > tMaxY) tMaxY = py;
        if (pz < tMinZ) tMinZ = pz;
      }
    }
    if (hasTerrain) {
      final cx = (tMinX + tMaxX) * 0.5;
      final cy = (tMinY + tMaxY) * 0.5;
      final hx = Math.max(500.0, (tMaxX - tMinX) * 0.5);
      final hy = Math.max(500.0, (tMaxY - tMinY) * 0.5);
      final hz = 120.0;
      boxes.push(BuildingSceneBox('site:terrain:${doc.site.terrain.id}', 'Site terrain (${doc.site.label})', "slab",
        "architecture", "site-terrain", false, 0x3D5A3D, 0.85, cx, cy, tMinZ - hz, hx, hy, hz));
      bounds.includeBox(cx, cy, tMinZ - hz, hx, hy, hz);
    }

    // Visualize authored grading platforms as subtle concrete pads.
    for (i => plat in doc.input.terrain[0].platform) {
      final px = plat.x.amount;
      final py = plat.y.amount;
      final pw = plat.width.amount;
      final pd = plat.depth.amount;
      final pz = plat.elevation.amount;
      if (pw <= 0 || pd <= 0) continue;
      final hx = pw * 0.5;
      final hy = pd * 0.5;
      final hz = 150.0;
      final cx = px + hx;
      final cy = py + hy;
      final cz = pz - hz;
      boxes.push(BuildingSceneBox('site:platform:${i + 1}', 'Grading pad: ${plat.header.labels[0]}', "slab",
        "architecture", "site-terrain", false, 0x64748B, 0.9, cx, cy, cz, hx, hy, hz));
      bounds.includeBox(cx, cy, cz, hx, hy, hz);
    }

    // Visualize authored truck access corridors & turning aprons.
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
        final cx = (a.x + b.x) * 0.5;
        final cy = (a.y + b.y) * 0.5;
        final cz = 1000.0;
        final axes = [ux, uy, 0.0, -uy, ux, 0.0, 0.0, 0.0, 1.0];
        boxes.push(BuildingSceneBox('site:access:${route.id}:$i', 'Truck access: ${route.label}', "slab",
          "interiors", "site-terrain", false, 0x334155, 0.65, cx, cy, cz, segLen * 0.5, halfW, 40.0, axes));
        bounds.includeBox(cx, cy, cz, Math.max(segLen * 0.5, halfW), Math.max(segLen * 0.5, halfW), 40.0);
      }
      if (route.turningRadiusMm > 0) {
        final r = route.turningRadiusMm;
        final cz = 1020.0;
        pipes.push(BuildingScenePipe('site:apron:${route.id}', 'Turning apron: ${route.label}', "pipe", "access",
          "interiors", "site-terrain", false, 0x38BDF8, 120, route.apronX - r, route.apronY, cz,
          route.apronX + r, route.apronY, cz));
        pipes.push(BuildingScenePipe('site:apron:${route.id}:cross', 'Turning apron: ${route.label}', "pipe",
          "access", "interiors", "site-terrain", false, 0x38BDF8, 120, route.apronX, route.apronY - r, cz,
          route.apronX, route.apronY + r, cz));
      }
    }

    // Transform and append every placed building's geometry (tagged with `storey = placed.id`).
    for (placed in doc.site.buildings) {
      final plan = doc.plans.get(placed.id);
      if (plan == null) continue;
      final pipeRes = FramingPipeline.run(plan);
      final framing = switch pipeRes {
        case Ok(r): r.framing;
        case Err(_): ResolvedFraming(plan.building);
      };
      final routes = switch pipeRes {
        case Ok(r): r.routes;
        case Err(_): null;
      };
      final localScene = BuildingScene.fromPlan(plan, routes, FramingBoxes.taggedSteel(framing));

      final rad = placed.rotationDeg * Math.PI / 180.0;
      final cosR = Math.cos(rad);
      final sinR = Math.sin(rad);
      final tx = placed.x;
      final ty = placed.y;
      final tz = placed.elevation;
      final tag = placed.id;
      final prefix = placed.displayLabel();

      for (b in localScene.boxes) {
        final ncx = b.cx * cosR - b.cy * sinR + tx;
        final ncy = b.cx * sinR + b.cy * cosR + ty;
        final ncz = b.cz + tz;
        final nAxes:Null<Array<Float>> = if (b.axes != null) {
          final a = b.axes;
          [
            a[0] * cosR - a[1] * sinR, a[0] * sinR + a[1] * cosR, a[2],
            a[3] * cosR - a[4] * sinR, a[3] * sinR + a[4] * cosR, a[5],
            a[6] * cosR - a[7] * sinR, a[6] * sinR + a[7] * cosR, a[8]
          ];
        } else if (Math.abs(placed.rotationDeg) > 1e-6) {
          [cosR, sinR, 0.0, -sinR, cosR, 0.0, 0.0, 0.0, 1.0];
        } else {
          null;
        };
        boxes.push(BuildingSceneBox('$tag:${b.id}', '$prefix · ${b.label}', b.kind, b.layer, tag, b.isRoof,
          b.color, b.opacity, ncx, ncy, ncz, b.hx, b.hy, b.hz, nAxes));
        bounds.includeBox(ncx, ncy, ncz, b.hx, b.hy, b.hz);
      }

      for (m in localScene.meshes) {
        final pos:Array<Float> = [];
        var i = 0;
        while (i + 2 < m.positions.length) {
          final x = m.positions[i];
          final y = m.positions[i + 1];
          final z = m.positions[i + 2];
          final nx = x * cosR - y * sinR + tx;
          final ny = x * sinR + y * cosR + ty;
          final nz = z + tz;
          pos.push(nx);
          pos.push(ny);
          pos.push(nz);
          bounds.include(nx, ny, nz);
          i += 3;
        }
        meshes.push(BuildingSceneMeshItem('$tag:${m.id}', '$prefix · ${m.label}', m.kind, m.layer, tag, m.isRoof,
          m.color, m.opacity, pos, m.indices));
      }

      for (p in localScene.pipes) {
        final nax = p.ax * cosR - p.ay * sinR + tx;
        final nay = p.ax * sinR + p.ay * cosR + ty;
        final naz = p.az + tz;
        final nbx = p.bx * cosR - p.by * sinR + tx;
        final nby = p.bx * sinR + p.by * cosR + ty;
        final nbz = p.bz + tz;
        pipes.push(BuildingScenePipe('$tag:${p.id}', '$prefix · ${p.label}', p.kind, p.system, p.layer, tag,
          p.isRoof, p.color, p.diameter, nax, nay, naz, nbx, nby, nbz));
        bounds.include(nax, nay, naz);
        bounds.include(nbx, nby, nbz);
      }
    }

    return toJsonParts(boxes, meshes, pipes, bounds);
  }

  public static function toJson(scene:BuildingScene):JsonValue
    return toJsonParts(scene.boxes, scene.meshes, scene.pipes, scene.bounds);

  static function toJsonParts(rawBoxes:Array<BuildingSceneBox>, rawMeshes:Array<BuildingSceneMeshItem>,
      rawPipes:Array<BuildingScenePipe>, bounds:BuildingSceneBounds):JsonValue {
    final boxes:Array<JsonValue> = [];
    for (b in rawBoxes) {
      final fields:Array<JsonField> = [
        JsonField("id", Text(b.id)),
        JsonField("label", Text(b.label)),
        JsonField("kind", Text(b.kind)),
        JsonField("layer", Text(b.layer)),
        JsonField("storey", Text(b.storey)),
        JsonField("isRoof", Bool(b.isRoof)),
        JsonField("color", Text(b.colorHex())),
        JsonField("opacity", Number(b.opacity)),
        JsonField("c", List([mm(b.cx), mm(b.cy), mm(b.cz)])),
        JsonField("h", List([mm(b.hx), mm(b.hy), mm(b.hz)]))
      ];
      final axes = b.axes;
      if (axes != null) {
        fields.push(JsonField("a", List([for (v in axes) axisVal(v)])));
      }
      boxes.push(Object(JsonObject.of(fields)));
    }

    final meshes:Array<JsonValue> = [];
    for (m in rawMeshes) {
      meshes.push(Object(JsonObject.of([
        JsonField("id", Text(m.id)),
        JsonField("label", Text(m.label)),
        JsonField("kind", Text(m.kind)),
        JsonField("layer", Text(m.layer)),
        JsonField("storey", Text(m.storey)),
        JsonField("isRoof", Bool(m.isRoof)),
        JsonField("color", Text(m.colorHex())),
        JsonField("opacity", Number(m.opacity)),
        JsonField("positions", List([for (p in m.positions) mm(p)])),
        JsonField("indices", List([for (i in m.indices) Integer(i)]))
      ])));
    }

    final pipes:Array<JsonValue> = [];
    for (p in rawPipes) {
      pipes.push(Object(JsonObject.of([
        JsonField("id", Text(p.id)),
        JsonField("label", Text(p.label)),
        JsonField("kind", Text(p.kind)),
        JsonField("system", Text(p.system)),
        JsonField("layer", Text(p.layer)),
        JsonField("storey", Text(p.storey)),
        JsonField("isRoof", Bool(p.isRoof)),
        JsonField("color", Text(p.colorHex())),
        JsonField("diameter", Integer(p.diameter)),
        JsonField("a", List([mm(p.ax), mm(p.ay), mm(p.az)])),
        JsonField("b", List([mm(p.bx), mm(p.by), mm(p.bz)]))
      ])));
    }

    return Object(JsonObject.of([
      JsonField("bounds", Object(JsonObject.of([
        JsonField("min", List([mm(bounds.minX), mm(bounds.minY), mm(bounds.minZ)])),
        JsonField("max", List([mm(bounds.maxX), mm(bounds.maxY), mm(bounds.maxZ)]))
      ]))),
      JsonField("counts", Object(JsonObject.of([
        JsonField("boxes", Integer(boxes.length)),
        JsonField("meshes", Integer(meshes.length)),
        JsonField("pipes", Integer(pipes.length))
      ]))),
      JsonField("boxes", List(boxes)),
      JsonField("meshes", List(meshes)),
      JsonField("pipes", List(pipes))
    ]));
  }

  static function mm(v:Float):JsonValue return Number(v.roundTo(1));

  static function axisVal(v:Float):JsonValue return Number(v.roundTo(4));
}
