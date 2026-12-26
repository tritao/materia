package aec.web;

import archkit.Plan;
import archkit.ServiceLayout.ServiceRoutes;
import bimkit.core.Building;
import bimkit.core.Opening;
import bimkit.core.Roof;
import bimkit.core.Roof.ProfilePoint;
import bimkit.core.RoofPenetration.RoofSleeve;
import bimkit.core.RoofSurface.RoofVertex;
import bimkit.core.RoofTrim;
import bimkit.core.RoofTrim.RoofPrism;
import bimkit.core.Stair;
import bimkit.core.StairPiece;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallHead;
import framingkit.OrientedBox as FramingBoxes;
import framingkit.ResolvedFraming;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.Format;

private class SceneBounds {
  public var initialized = false;
  public var minX = 0.0;
  public var minY = 0.0;
  public var minZ = 0.0;
  public var maxX = 0.0;
  public var maxY = 0.0;
  public var maxZ = 0.0;

  public function new() {}

  public function include(x:Float, y:Float, z:Float):Void {
    if (!x.isFinite() || !y.isFinite() || !z.isFinite()) return;
    if (!initialized) {
      initialized = true;
      minX = x;
      minY = y;
      minZ = z;
      maxX = x;
      maxY = y;
      maxZ = z;
      return;
    }
    if (x < minX) minX = x;
    if (y < minY) minY = y;
    if (z < minZ) minZ = z;
    if (x > maxX) maxX = x;
    if (y > maxY) maxY = y;
    if (z > maxZ) maxZ = z;
  }

  public function includeBox(cx:Float, cy:Float, cz:Float, hx:Float, hy:Float, hz:Float):Void {
    include(cx - hx, cy - hy, cz - hz);
    include(cx + hx, cy + hy, cz + hz);
  }
}

private struct HostTag {
  public final storey:String;
  public final kind:String;
  public final isRoof:Bool;
}

/**
 * Pure-Haxeon 3D scene builder converting a resolved `archkit.Plan`, `ResolvedFraming`, and
 * `ServiceRoutes` into lightweight WebGL-ready box/mesh/pipe geometry JSON in millimetres (Z-up).
 *
 * Elements are tagged by `layer` (`architecture`, `openings`, `interiors`, `framing`, `mep`),
 * `storey` ID, and `isRoof` so the browser WebGL viewport can filter storeys, cut roofs, and
 * toggle layers smoothly at 60 fps with zero C++/OCCT dependency.
 */
class AecWebSceneBuilder {
  public static function build(plan:Plan, framing:ResolvedFraming, routes:ServiceRoutes):JsonValue {
    final building = plan.building;
    final boxes:Array<JsonValue> = [];
    final meshes:Array<JsonValue> = [];
    final pipes:Array<JsonValue> = [];
    final bounds = new SceneBounds();

    emitFoundations(building, boxes, bounds);
    for (storey in building.storeys) {
      emitStoreyFloors(building, storey, boxes, bounds);
      emitStoreyWallsAndOpenings(building, storey, boxes, meshes, bounds);
      emitStoreyDecks(storey, boxes, bounds);
      emitStoreyInteriors(storey, boxes, bounds);
    }
    emitServiceHardware(building, boxes, bounds);
    emitStairs(building, meshes, bounds);
    emitRoofs(building, meshes, bounds);
    emitFraming(framing, boxes, bounds);
    emitServices(routes, boxes, pipes, bounds);

    if (!bounds.initialized) {
      bounds.include(0, 0, 0);
      bounds.include(5000, 5000, 3000);
    }

    return Object(JsonObject.of([
      new JsonField("bounds", Object(JsonObject.of([
        new JsonField("min", List([mm(bounds.minX), mm(bounds.minY), mm(bounds.minZ)])),
        new JsonField("max", List([mm(bounds.maxX), mm(bounds.maxY), mm(bounds.maxZ)]))
      ]))),
      new JsonField("counts", Object(JsonObject.of([
        new JsonField("boxes", Integer(boxes.length)),
        new JsonField("meshes", Integer(meshes.length)),
        new JsonField("pipes", Integer(pipes.length))
      ]))),
      new JsonField("boxes", List(boxes)),
      new JsonField("meshes", List(meshes)),
      new JsonField("pipes", List(pipes))
    ]));
  }

  static function emitFoundations(building:Building, boxes:Array<JsonValue>, bounds:SceneBounds):Void {
    final raft = building.raft;
    if (raft != null) {
      final levelId = raft.spec.level;
      for (i in 0...raft.parts.length) {
        final p = raft.parts[i];
        addAabb(boxes, bounds, '${raft.id}:$i', "Concrete raft foundation", "raft", "architecture", levelId, false,
          "#94a3b8", 1.0, p.west, p.south, p.bottom, p.east, p.north, p.top);
      }
    }
    final strip = building.foundation;
    if (strip != null) {
      final levelId = strip.spec.level;
      for (i in 0...strip.boxes.length) {
        final p = strip.boxes[i];
        addAabb(boxes, bounds, '${strip.id}:$i', "Strip foundation", "foundation", "architecture", levelId, false,
          "#94a3b8", 1.0, p.west, p.south, p.bottom, p.east, p.north, p.top);
      }
    }
    for (pad in building.pads) {
      final levelId = pad.column.base;
      for (i in 0...pad.parts.length) {
        final p = pad.parts[i];
        addAabb(boxes, bounds, 'pad:${pad.column.id}:$i', "Pad footing", "foundation", "architecture", levelId, false,
          "#94a3b8", 1.0, p.west, p.south, p.bottom, p.east, p.north, p.top);
      }
    }
  }

  static function emitStoreyFloors(building:Building, storey:Storey, boxes:Array<JsonValue>,
      bounds:SceneBounds):Void {
    final baseZ = storey.elevation * 1.0;
    // Render structural upper slabs (or framed floor decks) below storey datum.
    for (slab in storey.slabs) {
      final p = slab.part;
      final z0 = slab.base(storey.elevation) * 1.0;
      final z1 = z0 + slab.thickness;
      final isGroundRaft = storey.elevation == 0 && building.raft != null && slab.floorProfile == "";
      if (!isGroundRaft) {
        final color = slab.floorProfile != "" ? "#cbd5e1" : "#94a3b8";
        addAabb(boxes, bounds, slab.id, '${storey.label} floor slab', "slab", "architecture", storey.id, false,
          color, 1.0, p.x, p.y, z0, p.east(), p.north(), z1);
      }
    }
    // Render subtle room floor finishes at storey datum so spaces read cleanly in plan/cutaway.
    for (space in storey.spaces) {
      final floorColor = colorForRoomUse(space.use);
      for (i in 0...space.parts.length) {
        final p = space.parts[i];
        addAabb(boxes, bounds, 'floor:${space.id}:$i', '${space.label} (${space.use})', "floor", "architecture",
          storey.id, false, floorColor, 1.0, p.x, p.y, baseZ, p.east(), p.north(), baseZ + 18.0);
      }
    }
    for (c in building.columns) {
      if (!c.crosses(storey)) continue;
      addAabb(boxes, bounds, c.id, c.label, "column", "architecture", storey.id, false, "#64748b", 1.0,
        c.left(), c.south(), c.bottom, c.left() + c.width, c.south() + c.depth, c.bottom + c.height);
    }
    for (b in building.beams) {
      if (b.spec.level != storey.id) continue;
      addAabb(boxes, bounds, b.spec.id, b.spec.label, "beam", "architecture", storey.id, false, "#64748b", 1.0,
        b.left, b.south, b.bottom, b.left + b.sizeX(), b.south + b.sizeY(), b.bottom + b.spec.depth);
    }
  }

  static function emitStoreyWallsAndOpenings(building:Building, storey:Storey, boxes:Array<JsonValue>,
      meshes:Array<JsonValue>, bounds:SceneBounds):Void {
    final baseZ = storey.elevation * 1.0;
    final clearH = storey.clearHeight * 1.0;
    final topZ = baseZ + clearH;

    for (wall in storey.walls) {
      final isExt = wall.neighbor == "";
      final wallColor = colorForWall(wall, isExt);
      final left = wall.left();
      final right = wall.right();
      final bottom = wall.bottom();
      final top = wall.top();
      final spanStart = wall.startTrim;
      final spanEnd = wall.length - wall.endTrim;

      final sorted = wall.openings.copy();
      sorted.sort((a, b) -> a.along - b.along);

      var cursor = spanStart;
      var segIdx = 0;

      function emitWallPiece(u0:Float, u1:Float, z0:Float, z1:Float):Void {
        if (u1 - u0 <= 1.0 || z1 - z0 <= 1.0) return;
        final x0 = wall.vertical ? left : wall.x + u0;
        final x1 = wall.vertical ? right : wall.x + u1;
        final y0 = wall.vertical ? wall.y + u0 : bottom;
        final y1 = wall.vertical ? wall.y + u1 : top;
        final kind = isExt ? "exterior_wall" : "interior_wall";
        addAabb(boxes, bounds, '${wall.id}:seg${segIdx++}', wall.label, kind, "architecture", storey.id, false,
          wallColor, 1.0, x0, y0, z0, x1, y1, z1);
      }

      for (o in sorted) {
        final oStart = Math.max(spanStart, o.along * 1.0);
        final oEnd = Math.min(spanEnd, (o.along + o.width) * 1.0);
        if (oStart > cursor) emitWallPiece(cursor, oStart, baseZ, topZ);
        // Sill piece below opening
        final oBot = baseZ + Math.max(0.0, o.sill * 1.0);
        final oTop = Math.min(topZ, baseZ + o.sill * 1.0 + o.height * 1.0);
        if (oBot > baseZ + 1.0) emitWallPiece(oStart, oEnd, baseZ, oBot);
        // Header piece above opening
        if (topZ > oTop + 1.0) emitWallPiece(oStart, oEnd, oTop, topZ);
        if (oEnd > cursor) cursor = oEnd;

        emitOpening(wall, o, storey, boxes, bounds);
      }
      if (spanEnd > cursor) emitWallPiece(cursor, spanEnd, baseZ, topZ);

      // Gable / sloped wall head under pitched roof.
      final head = Roof.headFor(building, wall);
      if (head != null && head.volume > 1.0) {
        emitWallHead(wall, head, storey.id, wallColor, meshes, bounds);
      }
    }
  }

  static function emitWallHead(wall:Wall, head:WallHead, storeyId:String, color:String,
      meshes:Array<JsonValue>, bounds:SceneBounds):Void {
    final horizontal = !wall.vertical;
    final midCross = wall.vertical ? (wall.left() + wall.right()) / 2.0 : (wall.bottom() + wall.top()) / 2.0;
    final profile = head.section(horizontal, midCross);
    if (profile.length < 2) return;
    final poly:Array<ProfilePoint> = [];
    for (p in profile) poly.push({u: p.u, z: Math.max(head.base, p.z)});
    poly.push({u: profile[profile.length - 1].u, z: head.base});
    poly.push({u: profile[0].u, z: head.base});
    final low = wall.vertical ? wall.left() : wall.bottom();
    final high = wall.vertical ? wall.right() : wall.top();
    emitProfilePrism(meshes, bounds, '${wall.id}:head', '${wall.label} gable', "gable_wall", "architecture",
      storeyId, false, color, 1.0, wall.vertical, low, high, poly);
  }

  static function emitOpening(wall:Wall, o:Opening, storey:Storey, boxes:Array<JsonValue>,
      bounds:SceneBounds):Void {
    final baseZ = storey.elevation * 1.0 + o.sill;
    final topZ = baseZ + o.height;
    final wallThick = wall.assembly.thickness;
    final depth = o.depthIn(wallThick);
    final frameMid = o.frameCentre(wallThick);
    final crossCentre = wall.vertical ? wall.x - frameMid : wall.y + frameMid;
    final cross0 = crossCentre - depth / 2.0;
    final cross1 = crossCentre + depth / 2.0;
    final u0 = (wall.vertical ? wall.y : wall.x) * 1.0 + o.along;
    final u1 = u0 + o.width;
    final f = Math.min(o.frame(), Math.min(o.width * 0.2, o.height * 0.2));
    final frameColor = colorForFrameFinish(o.frameFinish);
    final kind = o.kind == "window" ? "window" : "door";

    function addOpeningBox(suffix:String, subKind:String, color:String, opacity:Float, a0:Float, a1:Float,
        c0:Float, c1:Float, z0:Float, z1:Float):Void {
      if (a1 - a0 <= 0.5 || c1 - c0 <= 0.5 || z1 - z0 <= 0.5) return;
      final x0 = wall.vertical ? c0 : a0;
      final x1 = wall.vertical ? c1 : a1;
      final y0 = wall.vertical ? a0 : c0;
      final y1 = wall.vertical ? a1 : c1;
      addAabb(boxes, bounds, '${o.id}:$suffix', '${o.label} (${o.width}×${o.height}mm)', subKind, "openings",
        storey.id, false, color, opacity, x0, y0, z0, x1, y1, z1);
    }

    // Perimeter jambs + head (+ sill for windows)
    addOpeningBox("jambL", '${kind}_frame', frameColor, 1.0, u0, u0 + f, cross0, cross1, baseZ, topZ);
    addOpeningBox("jambR", '${kind}_frame', frameColor, 1.0, u1 - f, u1, cross0, cross1, baseZ, topZ);
    addOpeningBox("head", '${kind}_frame', frameColor, 1.0, u0 + f, u1 - f, cross0, cross1, topZ - f, topZ);
    if (o.kind == "window") {
      addOpeningBox("sill", '${kind}_frame', frameColor, 1.0, u0 + f, u1 - f, cross0, cross1, baseZ, baseZ + f);
    }

    // Mullions / glazing or door leaf
    final glazed = o.kind == "window" || (o.sliding() && o.width < 3200);
    final innerBot = o.kind == "window" ? baseZ + f : baseZ + 6.0;
    final innerTop = topZ - f;
    if (glazed) {
      final glassThick = Math.max(16.0, Math.min(28.0, depth * 0.35));
      addOpeningBox("glass", "glazing", "#7dd3fc", 0.42, u0 + f, u1 - f, crossCentre - glassThick / 2.0,
        crossCentre + glassThick / 2.0, innerBot, innerTop);
      if (o.sliding()) {
        final mid = (u0 + u1) / 2.0;
        addOpeningBox("mullion", '${kind}_frame', frameColor, 1.0, mid - f * 0.5, mid + f * 0.5, cross0, cross1,
          innerBot, innerTop);
      }
    } else {
      final leafThick = Math.max(36.0, Math.min(50.0, depth * 0.6));
      final leafColor = o.width >= 2500 ? "#475569" : (wall.neighbor == "" ? "#9a6b43" : "#e7e5e4");
      addOpeningBox("leaf", "door_leaf", leafColor, 1.0, u0 + f, u1 - f, crossCentre - leafThick / 2.0,
        crossCentre + leafThick / 2.0, innerBot, innerTop);
    }

    // Exterior shading fin if present
    if (o.shadeProjection > 0 && wall.neighbor == "") {
      final outSign = wall.exteriorPositive ? 1.0 : -1.0;
      final outFace = wall.vertical
        ? (outSign > 0 ? wall.right() : wall.left())
        : (outSign > 0 ? wall.top() : wall.bottom());
      final s0 = outSign > 0 ? outFace : outFace - o.shadeProjection;
      final s1 = outSign > 0 ? outFace + o.shadeProjection : outFace;
      addOpeningBox("shade", "shade", "#334155", 1.0, u0 - 40.0, u1 + 40.0, s0, s1, topZ, topZ + 45.0);
    }
  }

  static function emitStoreyDecks(storey:Storey, boxes:Array<JsonValue>, bounds:SceneBounds):Void {
    for (deck in storey.decks) {
      addAabb(boxes, bounds, deck.id, deck.label, "deck", "architecture", storey.id, false, "#c2b8a8", 1.0,
        deck.west, deck.south, deck.top - 140.0, deck.east, deck.north, deck.top);
    }
  }

  static function emitStoreyInteriors(storey:Storey, boxes:Array<JsonValue>, bounds:SceneBounds):Void {
    final baseZ = storey.elevation * 1.0;
    for (space in storey.spaces) {
      for (item in space.furniture) {
        final b = item.bounds;
        final spec = furnitureStyle(item.role, item.label);
        addAabb(boxes, bounds, b.id, '${item.label} (${space.label})',
          'furniture_${item.role == "" ? "casework" : item.role}',
          "interiors", storey.id, false, spec.color, spec.opacity,
          b.x, b.y, baseZ, b.east(), b.north(), baseZ + spec.height);
        // Add crisp worktop cap on kitchen counters
        if (spec.worktop) {
          addAabb(boxes, bounds, '${b.id}:top', '${item.label} worktop', "countertop", "interiors", storey.id, false,
            "#475569", 1.0, b.x - 4.0, b.y - 4.0, baseZ + spec.height, b.east() + 4.0, b.north() + 4.0,
            baseZ + spec.height + 36.0);
        }
      }
    }
  }

  static function emitServiceHardware(building:Building, boxes:Array<JsonValue>, bounds:SceneBounds):Void {
    for (box in building.serviceBoxes) {
      final isBoard = box.spaces > 0;
      addAabb(boxes, bounds, box.id, box.label, isBoard ? "electrical_board" : "telecom_cabinet", "mep",
        box.level, false, isBoard ? "#7c3aed" : "#ca8a04", 0.92,
        box.x, box.y, box.z, box.x + box.width, box.y + box.depth, box.z + box.height);
    }
    for (frame in building.serviceFrames) {
      addAabb(boxes, bounds, frame.id, frame.label, "service_frame", "interiors", frame.level, false,
        "#64748b", 0.85, frame.x, frame.y, frame.elevation, frame.x + frame.width, frame.y + frame.depth,
        frame.elevation + frame.height);
    }
  }

  static function emitStairs(building:Building, meshes:Array<JsonValue>, bounds:SceneBounds):Void {
    for (stair in building.stairs) {
      for (i in 0...stair.pieces.length) {
        final piece = stair.pieces[i];
        final color = switch piece.role {
          case "glass": "#7dd3fc";
          case "rail", "post", "infill": "#334155";
          case "stringer": "#475569";
          default: "#c49a6c";
        };
        final opacity = piece.role == "glass" ? 0.45 : 1.0;
        if (piece.horizontal) {
          final poly = [for (p in piece.path) {x: p.u, y: p.z, z: stair.bottom + piece.low}];
          emitVerticalExtrusion(meshes, bounds, '${stair.spec.id}:p$i', '${stair.spec.label} (${piece.role})',
            "stair", "architecture", stair.spec.base, false, color, opacity, poly, piece.high - piece.low);
        } else {
          final shifted = [for (p in piece.path) {u: p.u, z: stair.bottom + p.z}];
          emitProfilePrism(meshes, bounds, '${stair.spec.id}:p$i', '${stair.spec.label} (${piece.role})',
            "stair", "architecture", stair.spec.base, false, color, opacity, piece.vertical, piece.low, piece.high,
            shifted);
        }
      }
    }
  }

  static function emitRoofs(building:Building, meshes:Array<JsonValue>, bounds:SceneBounds):Void {
    for (roof in building.roofs) {
      final levelId = roof.spec.level;
      final roofColor = colorForRoof(roof);
      final thickness = roof.spec.finishedDepth();
      final pts = roof.surface.vertices;

      for (fi in 0...roof.surface.faces.length) {
        final faceIdx = roof.surface.faces[fi];
        final poly = [for (idx in faceIdx) pts[idx]];
        emitVerticalExtrusion(meshes, bounds, '${roof.spec.id}:face$fi', '${roof.spec.label} (${roof.spec.form})',
          "roof_plane", "architecture", levelId, true, roofColor, 0.96, poly, thickness);
      }

      // Emit dormers & penetrations (skip covering/fascia/soffit duplicates already covered by roof shell).
      for (ti in 0...roof.trim.length) {
        final trim = roof.trim[ti];
        if (trim.covering || trim.id.endsWith(":derived:fascia") || trim.id.endsWith(":derived:soffit")
          || trim.id.contains(":derived:rim-")) continue;
        final isGlass = trim.id.endsWith(":derived:glass");
        final trimColor = isGlass ? "#7dd3fc"
          : trim.id.endsWith(":derived:frame") ? "#334155"
          : trim.id.endsWith(":derived:roof") ? roofColor
          : trim.sleeves.length > 0 ? "#475569"
          : "#e5e0d5";
        final trimOpacity = isGlass ? 0.48 : 1.0;

        for (pi in 0...trim.prisms.length) {
          final pr = trim.prisms[pi];
          emitProfilePrism(meshes, bounds, '${trim.id}:pr$pi', trim.label, "roof_feature", "architecture",
            levelId, true, trimColor, trimOpacity, pr.vertical, pr.start, pr.end, pr.path);
        }
        for (wi in 0...trim.wedges.length) {
          final w = trim.wedges[wi];
          for (fj in 0...w.bottom.faces.length) {
            if (fj >= w.top.faces.length) break;
            emitWedge(meshes, bounds, '${trim.id}:w${wi}_$fj', trim.label, "roof_feature", "architecture",
              levelId, true, trimColor, trimOpacity, w.bottom.faces[fj], w.top.faces[fj]);
          }
        }
        for (si in 0...trim.sleeves.length) {
          final sl = trim.sleeves[si];
          emitSleeve(meshes, bounds, '${trim.id}:sl$si', trim.label, "roof_penetration", "architecture",
            levelId, true, trimColor, trimOpacity, sl);
        }
      }
    }
  }

  static function emitFraming(framing:ResolvedFraming, boxes:Array<JsonValue>, bounds:SceneBounds):Void {
    final hostMeta = new Map<String, HostTag>();
    for (host in framing.hosts()) {
      final isRoof = host.isRoof();
      final kind = host.isWall() ? "steel_wall" : host.isFloor() ? "steel_floor" : "steel_roof";
      hostMeta.set(host.id, new HostTag(host.level, kind, isRoof));
    }
    for (p in framing.purlins) {
      for (part in p.parts) {
        hostMeta.set(part.id, new HostTag(p.roof.spec.level, "steel_roof", true));
      }
    }

    final steelBoxes = FramingBoxes.steel(framing);
    for (box in steelBoxes) {
      final slash = box.id.find("/");
      final hostId = slash == null ? box.id : box.id.slice(box.id.startIndex(), slash);
      final tag = hostMeta.get(hostId) ?? hostMeta.get(box.id) ?? new HostTag("", "steel_member", false);
      final color = switch tag.kind {
        case "steel_wall": "#38bdf8";
        case "steel_floor": "#2dd4bf";
        case "steel_roof": "#818cf8";
        default: "#60a5fa";
      };
      final reach = box.reach();
      bounds.includeBox(box.centre.x, box.centre.y, box.centre.z, reach.x, reach.y, reach.z);

      final a0 = box.axes[0];
      final a1 = box.axes[1];
      final a2 = box.axes[2];
      boxes.push(Object(JsonObject.of([
        new JsonField("id", Text(box.id)),
        new JsonField("label", Text('Steel member ${box.id}')),
        new JsonField("kind", Text(tag.kind)),
        new JsonField("layer", Text("framing")),
        new JsonField("storey", Text(tag.storey)),
        new JsonField("isRoof", Bool(tag.isRoof)),
        new JsonField("color", Text(color)),
        new JsonField("opacity", Number(1.0)),
        new JsonField("c", List([mm(box.centre.x), mm(box.centre.y), mm(box.centre.z)])),
        new JsonField("h", List([mm(box.half[0]), mm(box.half[1]), mm(box.half[2])])),
        new JsonField("a", List([
          axisVal(a0.x), axisVal(a0.y), axisVal(a0.z),
          axisVal(a1.x), axisVal(a1.y), axisVal(a1.z),
          axisVal(a2.x), axisVal(a2.y), axisVal(a2.z)
        ]))
      ])));
    }
  }

  static function emitServices(routes:ServiceRoutes, boxes:Array<JsonValue>, pipes:Array<JsonValue>,
      bounds:SceneBounds):Void {
    for (seg in routes.segments) {
      bounds.include(seg.a.x, seg.a.y, seg.a.z);
      bounds.include(seg.b.x, seg.b.y, seg.b.z);
      pipes.push(Object(JsonObject.of([
        new JsonField("id", Text('${seg.id}:${seg.index}')),
        new JsonField("label", Text('${seg.label} (${seg.system} Ø${seg.diameter}mm)')),
        new JsonField("kind", Text('mep_${seg.system}')),
        new JsonField("system", Text(seg.system)),
        new JsonField("layer", Text("mep")),
        new JsonField("storey", Text(seg.a.level)),
        new JsonField("isRoof", Bool(false)),
        new JsonField("color", Text(seg.ink())),
        new JsonField("diameter", Integer(seg.diameter)),
        new JsonField("a", List([mm(seg.a.x), mm(seg.a.y), mm(seg.a.z)])),
        new JsonField("b", List([mm(seg.b.x), mm(seg.b.y), mm(seg.b.z)]))
      ])));
    }
    for (pt in routes.points) {
      if (pt.device == "") continue;
      final seg = routes.at(pt);
      final color = seg != null ? seg.ink() : "#f59e0b";
      final half = pt.device == "board" || pt.device == "cabinet" ? 95.0 : 55.0;
      addAabb(boxes, bounds, 'sp:${pt.id}', '${pt.label} (${pt.device})', 'mep_device', "mep", pt.level, false,
        color, 1.0, pt.x - half, pt.y - half, pt.z - half, pt.x + half, pt.y + half, pt.z + half);
    }
  }

  static function addAabb(boxes:Array<JsonValue>, bounds:SceneBounds, id:String, label:String, kind:String,
      layer:String, storey:String, isRoof:Bool, color:String, opacity:Float,
      x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float):Void {
    final loX = Math.min(x0, x1), hiX = Math.max(x0, x1);
    final loY = Math.min(y0, y1), hiY = Math.max(y0, y1);
    final loZ = Math.min(z0, z1), hiZ = Math.max(z0, z1);
    final hx = (hiX - loX) / 2.0;
    final hy = (hiY - loY) / 2.0;
    final hz = (hiZ - loZ) / 2.0;
    if (hx <= 0.1 || hy <= 0.1 || hz <= 0.1) return;
    final cx = (loX + hiX) / 2.0;
    final cy = (loY + hiY) / 2.0;
    final cz = (loZ + hiZ) / 2.0;
    bounds.includeBox(cx, cy, cz, hx, hy, hz);
    boxes.push(Object(JsonObject.of([
      new JsonField("id", Text(id)),
      new JsonField("label", Text(label)),
      new JsonField("kind", Text(kind)),
      new JsonField("layer", Text(layer)),
      new JsonField("storey", Text(storey)),
      new JsonField("isRoof", Bool(isRoof)),
      new JsonField("color", Text(color)),
      new JsonField("opacity", Number(opacity)),
      new JsonField("c", List([mm(cx), mm(cy), mm(cz)])),
      new JsonField("h", List([mm(hx), mm(hy), mm(hz)]))
    ])));
  }

  /** Extrude a 3D bottom polygon straight upward by `height` into a closed indexed mesh. */
  static function emitVerticalExtrusion(meshes:Array<JsonValue>, bounds:SceneBounds, id:String, label:String,
      kind:String, layer:String, storey:String, isRoof:Bool, color:String, opacity:Float,
      bottomPoly:Array<RoofVertex>, height:Float):Void {
    final n = bottomPoly.length;
    if (n < 3 || height <= 0.1) return;
    final positions:Array<JsonValue> = [];
    final indices:Array<JsonValue> = [];

    // 0..n-1: bottom ring, n..2n-1: top ring
    for (p in bottomPoly) {
      bounds.include(p.x, p.y, p.z);
      positions.push(mm(p.x));
      positions.push(mm(p.y));
      positions.push(mm(p.z));
    }
    for (p in bottomPoly) {
      bounds.include(p.x, p.y, p.z + height);
      positions.push(mm(p.x));
      positions.push(mm(p.y));
      positions.push(mm(p.z + height));
    }

    // Fan-triangulate bottom (reversed) and top faces.
    for (i in 1...(n - 1)) {
      indices.push(Integer(0));
      indices.push(Integer(i + 1));
      indices.push(Integer(i));

      indices.push(Integer(n));
      indices.push(Integer(n + i));
      indices.push(Integer(n + i + 1));
    }
    // Side quads
    for (i in 0...n) {
      final next = (i + 1) % n;
      indices.push(Integer(i));
      indices.push(Integer(next));
      indices.push(Integer(n + next));

      indices.push(Integer(i));
      indices.push(Integer(n + next));
      indices.push(Integer(n + i));
    }
    pushMesh(meshes, id, label, kind, layer, storey, isRoof, color, opacity, positions, indices);
  }

  /** Extrude a 2D cross-section (`ProfilePoint`: u, z) along the perpendicular axis `[low, high]`. */
  static function emitProfilePrism(meshes:Array<JsonValue>, bounds:SceneBounds, id:String, label:String,
      kind:String, layer:String, storey:String, isRoof:Bool, color:String, opacity:Float,
      vertical:Bool, low:Float, high:Float, path:Array<ProfilePoint>):Void {
    final n = path.length;
    if (n < 3 || Math.abs(high - low) <= 0.1) return;
    final lo = Math.min(low, high);
    final hi = Math.max(low, high);
    final positions:Array<JsonValue> = [];
    final indices:Array<JsonValue> = [];

    function pushPoint(cross:Float, p:ProfilePoint):Void {
      final x = vertical ? cross : p.u;
      final y = vertical ? p.u : cross;
      final z = p.z;
      bounds.include(x, y, z);
      positions.push(mm(x));
      positions.push(mm(y));
      positions.push(mm(z));
    }

    for (p in path) pushPoint(lo, p);
    for (p in path) pushPoint(hi, p);

    for (i in 1...(n - 1)) {
      indices.push(Integer(0));
      indices.push(Integer(i));
      indices.push(Integer(i + 1));

      indices.push(Integer(n));
      indices.push(Integer(n + i + 1));
      indices.push(Integer(n + i));
    }
    for (i in 0...n) {
      final next = (i + 1) % n;
      indices.push(Integer(i));
      indices.push(Integer(n + i));
      indices.push(Integer(n + next));

      indices.push(Integer(i));
      indices.push(Integer(n + next));
      indices.push(Integer(next));
    }
    pushMesh(meshes, id, label, kind, layer, storey, isRoof, color, opacity, positions, indices);
  }

  static function emitWedge(meshes:Array<JsonValue>, bounds:SceneBounds, id:String, label:String,
      kind:String, layer:String, storey:String, isRoof:Bool, color:String, opacity:Float,
      bot:Array<RoofVertex>, top:Array<RoofVertex>):Void {
    final n = bot.length;
    if (n < 3 || top.length != n) return;
    final positions:Array<JsonValue> = [];
    final indices:Array<JsonValue> = [];
    for (p in bot) {
      bounds.include(p.x, p.y, p.z);
      positions.push(mm(p.x));
      positions.push(mm(p.y));
      positions.push(mm(p.z));
    }
    for (p in top) {
      bounds.include(p.x, p.y, p.z);
      positions.push(mm(p.x));
      positions.push(mm(p.y));
      positions.push(mm(p.z));
    }
    for (i in 1...(n - 1)) {
      indices.push(Integer(0));
      indices.push(Integer(i + 1));
      indices.push(Integer(i));
      indices.push(Integer(n));
      indices.push(Integer(n + i));
      indices.push(Integer(n + i + 1));
    }
    for (i in 0...n) {
      final next = (i + 1) % n;
      indices.push(Integer(i));
      indices.push(Integer(next));
      indices.push(Integer(n + next));
      indices.push(Integer(i));
      indices.push(Integer(n + next));
      indices.push(Integer(n + i));
    }
    pushMesh(meshes, id, label, kind, layer, storey, isRoof, color, opacity, positions, indices);
  }

  static function emitSleeve(meshes:Array<JsonValue>, bounds:SceneBounds, id:String, label:String,
      kind:String, layer:String, storey:String, isRoof:Bool, color:String, opacity:Float,
      sl:RoofSleeve):Void {
    final poly:Array<RoofVertex> = [];
    if (sl.round) {
      final segs = 12;
      final rx = sl.width / 2.0;
      final ry = sl.depth / 2.0;
      for (i in 0...segs) {
        final angle = i * 2.0 * Math.PI / segs;
        final px = sl.x + rx * Math.cos(angle);
        final py = sl.y + ry * Math.sin(angle);
        poly.push({x: px, y: py, z: sl.z(px, py)});
      }
    } else {
      final hw = sl.width / 2.0;
      final hd = sl.depth / 2.0;
      for (c in [
        {x: sl.x - hw, y: sl.y - hd},
        {x: sl.x + hw, y: sl.y - hd},
        {x: sl.x + hw, y: sl.y + hd},
        {x: sl.x - hw, y: sl.y + hd}
      ]) poly.push({
        x: c.x,
        y: c.y,
        z: sl.z(c.x, c.y)
      });
    }
    emitVerticalExtrusion(meshes, bounds, id, label, kind, layer, storey, isRoof, color, opacity, poly, sl.height);
  }

  static function pushMesh(meshes:Array<JsonValue>, id:String, label:String, kind:String, layer:String,
      storey:String, isRoof:Bool, color:String, opacity:Float, positions:Array<JsonValue>,
      indices:Array<JsonValue>):Void {
    meshes.push(Object(JsonObject.of([
      new JsonField("id", Text(id)),
      new JsonField("label", Text(label)),
      new JsonField("kind", Text(kind)),
      new JsonField("layer", Text(layer)),
      new JsonField("storey", Text(storey)),
      new JsonField("isRoof", Bool(isRoof)),
      new JsonField("color", Text(color)),
      new JsonField("opacity", Number(opacity)),
      new JsonField("positions", List(positions)),
      new JsonField("indices", List(indices))
    ])));
  }

  static function defHex(def:Null<materialkit.MaterialDef>):Null<String> {
    if (def == null) return null;
    final c = def.visual.baseColor;
    if (c.length < 3) return null;
    final r = Math.round(Math.max(0.0, Math.min(1.0, c[0])) * 255.0);
    final g = Math.round(Math.max(0.0, Math.min(1.0, c[1])) * 255.0);
    final b = Math.round(Math.max(0.0, Math.min(1.0, c[2])) * 255.0);
    final rgb = (r << 16) | (g << 8) | b;
    return "#" + Format.hex(rgb, 6).toLowerCase();
  }

  static function colorForWall(wall:Wall, isExt:Bool):String {
    if (isExt) {
      for (l in wall.assembly.layers) {
        if (l.face == "exterior") {
          final col = defHex(l.definition);
          if (col != null) return col;
        }
      }
      return "#e8e3d9";
    }
    return "#dedbd4";
  }

  static function colorForRoof(roof:Roof):String {
    final cover = roof.spec.cassetteCover ?? roof.spec.assembly;
    if (cover != null && cover.layers.length > 0) {
      final topLayer = cover.layers[cover.layers.length - 1];
      final col = defHex(topLayer.definition);
      if (col != null) return col;
    }
    return "#525b63";
  }

  static function colorForFrameFinish(finish:String):String return switch finish {
    case "black": "#2b3036";
    case "white": "#f1f5f9";
    case "timber": "#9a6b43";
    default: "#64748b";
  };

  static function colorForRoomUse(use:String):String return switch use {
    case "living", "bedroom": "#d6c5ad";
    case "kitchen": "#d2d6d0";
    case "bath": "#cad8dc";
    case "hall", "work", "office": "#d5cec2";
    case "industrial": "#9ca3af";
    default: "#cbc6be";
  };

  static function furnitureStyle(role:String, label:String):{color:String, height:Float, opacity:Float, worktop:Bool} {
    final lower = label.toLowerCase();
    return switch role {
      case "sink", "hob", "dishwasher", "corner": {color: "#d6cec2", height: 864.0, opacity: 1.0, worktop: true};
      case "storage":
        lower.contains("wardrobe")
          ? {color: "#b8a895", height: 2150.0, opacity: 1.0, worktop: false}
          : {color: "#d6cec2", height: 864.0, opacity: 1.0, worktop: true};
      case "pantry": {color: "#c8bfb2", height: 2100.0, opacity: 1.0, worktop: false};
      case "fridge": {color: "#cbd5e1", height: 1950.0, opacity: 1.0, worktop: false};
      case "shower": {color: "#a5f3fc", height: 1950.0, opacity: 0.45, worktop: false};
      case "wc": {color: "#f1f5f9", height: 420.0, opacity: 1.0, worktop: false};
      case "basin": {color: "#e2e8f0", height: 840.0, opacity: 1.0, worktop: false};
      case "washer": {color: "#e2e8f0", height: 850.0, opacity: 1.0, worktop: false};
      case "water-heater": {color: "#cbd5e1", height: 1550.0, opacity: 1.0, worktop: false};
      default:
        lower.contains("wardrobe")
          ? {color: "#b8a895", height: 2150.0, opacity: 1.0, worktop: false}
          : {color: "#c7bdb0", height: 900.0, opacity: 1.0, worktop: false};
    };
  }

  static function mm(v:Float):JsonValue return Number(Math.floor(v * 10.0 + 0.5) / 10.0);

  static function axisVal(v:Float):JsonValue return Number(Math.floor(v * 10000.0 + 0.5) / 10000.0);
}
