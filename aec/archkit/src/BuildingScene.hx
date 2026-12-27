package archkit;

import archkit.BuildingSceneMesh.IndexedTriangleMesh;
import archkit.BuildingSceneStyle.BuildingAppearanceKind;
import archkit.ServiceLayout.ServiceRoutes;
import bimkit.core.Building;
import bimkit.core.Opening;
import bimkit.core.OrientedBox.TaggedOrientedBox;
import bimkit.core.Roof;
import bimkit.core.Roof.ProfilePoint;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallHead;

/** World-space 3D axis-aligned bounding box in millimetres (Z-up). */
class BuildingSceneBounds {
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

  public function includePositions(positions:Array<Float>):Void {
    var i = 0;
    while (i + 2 < positions.length) {
      include(positions[i], positions[i + 1], positions[i + 2]);
      i += 3;
    }
  }
}

/** Pure-data axis-aligned or oriented 3D box in model millimetres (Z-up). */
struct BuildingSceneBox {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final layer:String;
  public final storey:String;
  public final isRoof:Bool;
  public final color:Int;
  public final opacity:Float;
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final hx:Float;
  public final hy:Float;
  public final hz:Float;
  /** Optional 9-element flattened `[ax, ay, az]` unit axes for oriented boxes, or `null` when axis-aligned. */
  public final axes:Null<Array<Float>> = null;

  public function colorHex():String return BuildingSceneStyle.rgbToHex(color);
}

/** Pure-data indexed triangle mesh in model millimetres (Z-up). */
struct BuildingSceneMeshItem {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final layer:String;
  public final storey:String;
  public final isRoof:Bool;
  public final color:Int;
  public final opacity:Float;
  public final positions:Array<Float>;
  public final indices:Array<Int>;

  public function colorHex():String return BuildingSceneStyle.rgbToHex(color);
}

/** Pure-data 3D MEP pipe or conduit segment in model millimetres (Z-up). */
struct BuildingScenePipe {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final system:String;
  public final layer:String;
  public final storey:String;
  public final isRoof:Bool;
  public final color:Int;
  public final diameter:Int;
  public final ax:Float;
  public final ay:Float;
  public final az:Float;
  public final bx:Float;
  public final by:Float;
  public final bz:Float;

  public function colorHex():String return BuildingSceneStyle.rgbToHex(color);
}

private typedef SceneItemMeta = {
  id:String,
  label:String,
  kind:String,
  layer:String,
  storey:String,
  isRoof:Bool,
  color:Int,
  opacity:Float
}

private typedef SceneAabb = {
  x0:Float,
  y0:Float,
  z0:Float,
  x1:Float,
  y1:Float,
  z1:Float
}

/**
 * Unified pure-data 3D architectural building scene in millimetres (Z-up).
 *
 * Wasm-safe (`host` + `wasm32` + `wasm-gc`) with zero native/UI/CAD kernel dependencies.
 * Emits foundations, slabs, floor finishes, columns, beams, walls (segmented around openings),
 * sloped/gable wall heads, polygon room shells, openings (frames, glazing/leaves, shade fins),
 * decks, interiors, service hardware, stairs, roofs (surfaces, dormers, penetrations), plus
 * optional steel framing (`TaggedOrientedBox`) and MEP service routes (`ServiceRoutes`).
 */
class BuildingScene {
  public final bounds:BuildingSceneBounds;
  public final boxes:Array<BuildingSceneBox>;
  public final meshes:Array<BuildingSceneMeshItem>;
  public final pipes:Array<BuildingScenePipe>;

  public function new() {
    bounds = BuildingSceneBounds();
    boxes = [];
    meshes = [];
    pipes = [];
  }

  /** Build a complete pure-data 3D scene from a `Plan`, optional MEP routes, and optional tagged steel framing. */
  public static function fromPlan(plan:Plan, ?routes:ServiceRoutes,
      ?steel:Array<TaggedOrientedBox>):BuildingScene {
    return build(plan.building, routes, steel);
  }

  /** Build a complete pure-data 3D scene from a `Building`, optional MEP routes, and optional tagged steel framing. */
  public static function build(building:Building, ?routes:ServiceRoutes,
      ?steel:Array<TaggedOrientedBox>):BuildingScene {
    final scene = BuildingScene();
    scene.emitFoundations(building);
    for (storey in building.storeys) {
      scene.emitStoreyFloors(building, storey);
      scene.emitStoreyWallsAndOpenings(building, storey);
      scene.emitStoreyDecks(storey);
      scene.emitStoreyPolygonRooms(building, storey);
      scene.emitStoreyInteriors(storey);
    }
    scene.emitServiceHardware(building);
    scene.emitStairs(building);
    scene.emitRoofs(building);
    if (steel != null) scene.appendFraming(steel);
    if (routes != null) scene.appendServices(routes);
    scene.ensureDefaultBounds();
    return scene;
  }

  /** Append tagged steel framing oriented boxes (e.g. from `framingkit.OrientedBox.taggedSteel`). */
  public function appendFraming(steel:Array<TaggedOrientedBox>):Void {
    for (entry in steel) {
      final box = entry.box;
      final reach = box.reach();
      bounds.includeBox(box.centre.x, box.centre.y, box.centre.z, reach.x, reach.y, reach.z);
      final a0 = box.axes[0];
      final a1 = box.axes[1];
      final a2 = box.axes[2];
      boxes.push(BuildingSceneBox(box.id,
        'Steel member ${box.id}',
        entry.kind,
        "framing",
        entry.storey,
        entry.isRoof,
        BuildingSceneStyle.steelMemberColorRgb(entry.kind),
        1.0,
        box.centre.x,
        box.centre.y,
        box.centre.z,
        box.half[0],
        box.half[1],
        box.half[2],
        [a0.x, a0.y, a0.z, a1.x, a1.y, a1.z, a2.x, a2.y, a2.z]));
    }
  }

  /** Append MEP service route pipes and device boxes. */
  public function appendServices(routes:ServiceRoutes):Void {
    for (seg in routes.segments) {
      bounds.include(seg.a.x, seg.a.y, seg.a.z);
      bounds.include(seg.b.x, seg.b.y, seg.b.z);
      pipes.push(BuildingScenePipe('${seg.id}:${seg.index}',
        '${seg.label} (${seg.system} Ø${seg.diameter}mm)',
        'mep_${seg.system}',
        seg.system,
        "mep",
        seg.a.level,
        false,
        seg.color(),
        seg.diameter,
        seg.a.x,
        seg.a.y,
        seg.a.z,
        seg.b.x,
        seg.b.y,
        seg.b.z));
    }
    for (pt in routes.points) {
      if (pt.device == "") continue;
      final seg = routes.at(pt);
      final color = seg != null ? seg.color() : 0xf59e0b;
      final half = pt.device == "board" || pt.device == "cabinet" ? 95.0 : 55.0;
      addAabb({
        id: 'sp:${pt.id}',
        label: '${pt.label} (${pt.device})',
        kind: "mep_device",
        layer: "mep",
        storey: pt.level,
        isRoof: false,
        color: color,
        opacity: 1.0
      }, {
        x0: pt.x - half,
        y0: pt.y - half,
        z0: pt.z - half,
        x1: pt.x + half,
        y1: pt.y + half,
        z1: pt.z + half
      });
    }
  }

  public function ensureDefaultBounds():Void {
    if (!bounds.initialized) {
      bounds.include(0.0, 0.0, 0.0);
      bounds.include(5000.0, 5000.0, 3000.0);
    }
  }

  function addAabb(meta:SceneItemMeta, box:SceneAabb):Void {
    final loX = box.x0.min(box.x1);
    final hiX = box.x0.max(box.x1);
    final loY = box.y0.min(box.y1);
    final hiY = box.y0.max(box.y1);
    final loZ = box.z0.min(box.z1);
    final hiZ = box.z0.max(box.z1);
    final hx = (hiX - loX) * 0.5;
    final hy = (hiY - loY) * 0.5;
    final hz = (hiZ - loZ) * 0.5;
    if (hx <= 0.1 || hy <= 0.1 || hz <= 0.1) return;
    final cx = (loX + hiX) * 0.5;
    final cy = (loY + hiY) * 0.5;
    final cz = (loZ + hiZ) * 0.5;
    bounds.includeBox(cx, cy, cz, hx, hy, hz);
    boxes.push(BuildingSceneBox(meta.id, meta.label, meta.kind, meta.layer, meta.storey, meta.isRoof, meta.color,
      meta.opacity, cx, cy, cz, hx, hy, hz));
  }

  function addIndexedMesh(meta:SceneItemMeta, mesh:Null<IndexedTriangleMesh>):Void {
    if (mesh == null) return;
    bounds.includePositions(mesh.positions);
    meshes.push(BuildingSceneMeshItem(meta.id, meta.label, meta.kind, meta.layer, meta.storey, meta.isRoof,
      meta.color, meta.opacity, mesh.positions, mesh.indices));
  }

  function emitFoundations(building:Building):Void {
    final raft = building.raft;
    if (raft != null) {
      final levelId = raft.spec.level;
      for (i in 0...raft.parts.length) {
        final p = raft.parts[i];
        addAabb({
          id: '${raft.id}:$i',
          label: "Concrete raft foundation",
          kind: "raft",
          layer: "architecture",
          storey: levelId,
          isRoof: false,
          color: 0x94a3b8,
          opacity: 1.0
        }, {
          x0: p.west,
          y0: p.south,
          z0: p.bottom,
          x1: p.east,
          y1: p.north,
          z1: p.top
        });
      }
    }
    final strip = building.foundation;
    if (strip != null) {
      final levelId = strip.spec.level;
      for (i in 0...strip.boxes.length) {
        final p = strip.boxes[i];
        addAabb({
          id: '${strip.id}:$i',
          label: "Strip foundation",
          kind: "foundation",
          layer: "architecture",
          storey: levelId,
          isRoof: false,
          color: 0x94a3b8,
          opacity: 1.0
        }, {
          x0: p.west,
          y0: p.south,
          z0: p.bottom,
          x1: p.east,
          y1: p.north,
          z1: p.top
        });
      }
    }
    for (pad in building.pads) {
      final levelId = pad.column.base;
      for (i in 0...pad.parts.length) {
        final p = pad.parts[i];
        addAabb({
          id: 'pad:${pad.column.id}:$i',
          label: "Pad footing",
          kind: "foundation",
          layer: "architecture",
          storey: levelId,
          isRoof: false,
          color: 0x94a3b8,
          opacity: 1.0
        }, {
          x0: p.west,
          y0: p.south,
          z0: p.bottom,
          x1: p.east,
          y1: p.north,
          z1: p.top
        });
      }
    }
  }

  function emitStoreyFloors(building:Building, storey:Storey):Void {
    final baseZ = storey.elevation * 1.0;
    for (slab in storey.slabs) {
      final p = slab.part;
      final z0 = slab.base(storey.elevation) * 1.0;
      final z1 = z0 + slab.thickness;
      final isGroundRaft = storey.elevation == 0 && building.raft != null && slab.floorProfile == "";
      if (!isGroundRaft) {
        final color = slab.floorProfile != "" ? 0xcbd5e1 : 0x94a3b8;
        addAabb({
          id: slab.id,
          label: '${storey.label} floor slab',
          kind: "slab",
          layer: "architecture",
          storey: storey.id,
          isRoof: false,
          color: color,
          opacity: 1.0
        }, {
          x0: p.x,
          y0: p.y,
          z0: z0,
          x1: p.east(),
          y1: p.north(),
          z1: z1
        });
      }
    }
    for (space in storey.spaces) {
      final floorColor = BuildingSceneStyle.roomFloorColorRgb(space.use);
      for (i in 0...space.parts.length) {
        final p = space.parts[i];
        addAabb({
          id: 'floor:${space.id}:$i',
          label: '${space.label} (${space.use})',
          kind: "floor",
          layer: "architecture",
          storey: storey.id,
          isRoof: false,
          color: floorColor,
          opacity: 1.0
        }, {
          x0: p.x,
          y0: p.y,
          z0: baseZ,
          x1: p.east(),
          y1: p.north(),
          z1: baseZ + 18.0
        });
      }
    }
    for (c in building.columns) {
      if (!c.crosses(storey)) continue;
      addAabb({
        id: c.id,
        label: c.label,
        kind: "column",
        layer: "architecture",
        storey: storey.id,
        isRoof: false,
        color: 0x64748b,
        opacity: 1.0
      }, {
        x0: c.left(),
        y0: c.south(),
        z0: c.bottom,
        x1: c.left() + c.width,
        y1: c.south() + c.depth,
        z1: c.bottom + c.height
      });
    }
    for (b in building.beams) {
      if (b.spec.level != storey.id) continue;
      addAabb({
        id: b.spec.id,
        label: b.spec.label,
        kind: "beam",
        layer: "architecture",
        storey: storey.id,
        isRoof: false,
        color: 0x64748b,
        opacity: 1.0
      }, {
        x0: b.left,
        y0: b.south,
        z0: b.bottom,
        x1: b.left + b.sizeX(),
        y1: b.south + b.sizeY(),
        z1: b.bottom + b.spec.depth
      });
    }
  }

  function emitStoreyWallsAndOpenings(building:Building, storey:Storey):Void {
    final baseZ = storey.elevation * 1.0;
    final clearH = storey.clearHeight * 1.0;
    final topZ = baseZ + clearH;

    for (wall in storey.walls) {
      final isExt = wall.neighbor == "";
      final wallColor = BuildingSceneStyle.wallColorRgb(wall, isExt);
      final left = wall.left();
      final right = wall.right();
      final bottom = wall.bottom();
      final top = wall.top();
      final spanStart = wall.startTrim;
      final spanEnd = wall.length - wall.endTrim;

      final sorted = wall.openings.copy();
      sorted.sort((a, b) -> std.Comparison.compare(a.along, b.along));

      var cursor = spanStart;
      var segIdx = 0;

      function emitWallPiece(u0:Float, u1:Float, z0:Float, z1:Float):Void {
        if (u1 - u0 <= 1.0 || z1 - z0 <= 1.0) return;
        final x0 = wall.vertical ? left : wall.x + u0;
        final x1 = wall.vertical ? right : wall.x + u1;
        final y0 = wall.vertical ? wall.y + u0 : bottom;
        final y1 = wall.vertical ? wall.y + u1 : top;
        final kind = isExt ? "exterior_wall" : "interior_wall";
        addAabb({
          id: '${wall.id}:seg${segIdx++}',
          label: wall.label,
          kind: kind,
          layer: "architecture",
          storey: storey.id,
          isRoof: false,
          color: wallColor,
          opacity: 1.0
        }, {
          x0: x0,
          y0: y0,
          z0: z0,
          x1: x1,
          y1: y1,
          z1: z1
        });
      }

      for (o in sorted) {
        final oStart = spanStart.max(o.along * 1.0);
        final oEnd = spanEnd.min((o.along + o.width) * 1.0);
        if (oStart > cursor) emitWallPiece(cursor, oStart, baseZ, topZ);
        final oBot = baseZ + (o.sill * 1.0).max(0.0);
        final oTop = topZ.min(baseZ + o.sill * 1.0 + o.height * 1.0);
        if (oBot > baseZ + 1.0) emitWallPiece(oStart, oEnd, baseZ, oBot);
        if (topZ > oTop + 1.0) emitWallPiece(oStart, oEnd, oTop, topZ);
        if (oEnd > cursor) cursor = oEnd;

        emitOpening(wall, o, storey);
      }
      if (spanEnd > cursor) emitWallPiece(cursor, spanEnd, baseZ, topZ);

      final head = Roof.headFor(building, wall);
      if (head != null && head.volume > 1.0) {
        emitWallHead(wall, head, storey.id, wallColor);
      }
    }
  }

  function emitWallHead(wall:Wall, head:WallHead, storeyId:String, color:Int):Void {
    final horizontal = !wall.vertical;
    final midCross = wall.vertical ? (wall.left() + wall.right()) * 0.5 : (wall.bottom() + wall.top()) * 0.5;
    final profile = head.section(horizontal, midCross);
    if (profile.length < 2) return;
    final poly:Array<ProfilePoint> = [];
    for (p in profile) poly.push({u: p.u, z: head.base.max(p.z)});
    poly.push({u: profile[profile.length - 1].u, z: head.base});
    poly.push({u: profile[0].u, z: head.base});
    final low = wall.vertical ? wall.left() : wall.bottom();
    final high = wall.vertical ? wall.right() : wall.top();
    addIndexedMesh({
      id: '${wall.id}:head',
      label: '${wall.label} gable',
      kind: "gable_wall",
      layer: "architecture",
      storey: storeyId,
      isRoof: false,
      color: color,
      opacity: 1.0
    }, BuildingSceneMesh.profilePrism(wall.vertical, low, high, poly));
  }

  function emitOpening(wall:Wall, o:Opening, storey:Storey):Void {
    final baseZ = storey.elevation * 1.0 + o.sill;
    final topZ = baseZ + o.height;
    final wallThick = wall.assembly.thickness;
    final depth = o.depthIn(wallThick);
    final frameMid = o.frameCentre(wallThick);
    final crossCentre = wall.vertical ? wall.x - frameMid : wall.y + frameMid;
    final cross0 = crossCentre - depth * 0.5;
    final cross1 = crossCentre + depth * 0.5;
    final u0 = (wall.vertical ? wall.y : wall.x) * 1.0 + o.along;
    final u1 = u0 + o.width;
    final f = o.frame().min((o.width * 0.2).min(o.height * 0.2));
    final frameColor = BuildingSceneStyle.frameFinishColorRgb(o.frameFinish);
    final kind = o.kind == "window" ? "window" : "door";

    function addOpeningBox(suffix:String, subKind:String, color:Int, opacity:Float, a0:Float, a1:Float,
        c0:Float, c1:Float, z0:Float, z1:Float):Void {
      if (a1 - a0 <= 0.5 || c1 - c0 <= 0.5 || z1 - z0 <= 0.5) return;
      final x0 = wall.vertical ? c0 : a0;
      final x1 = wall.vertical ? c1 : a1;
      final y0 = wall.vertical ? a0 : c0;
      final y1 = wall.vertical ? a1 : c1;
      addAabb({
        id: '${o.id}:$suffix',
        label: '${o.label} (${o.width}×${o.height}mm)',
        kind: subKind,
        layer: "openings",
        storey: storey.id,
        isRoof: false,
        color: color,
        opacity: opacity
      }, {
        x0: x0,
        y0: y0,
        z0: z0,
        x1: x1,
        y1: y1,
        z1: z1
      });
    }

    addOpeningBox("jambL", '${kind}_frame', frameColor, 1.0, u0, u0 + f, cross0, cross1, baseZ, topZ);
    addOpeningBox("jambR", '${kind}_frame', frameColor, 1.0, u1 - f, u1, cross0, cross1, baseZ, topZ);
    addOpeningBox("head", '${kind}_frame', frameColor, 1.0, u0 + f, u1 - f, cross0, cross1, topZ - f, topZ);
    if (o.kind == "window") {
      addOpeningBox("sill", '${kind}_frame', frameColor, 1.0, u0 + f, u1 - f, cross0, cross1, baseZ, baseZ + f);
    }

    final glazed = o.kind == "window" || (o.sliding() && o.width < 3200);
    final innerBot = o.kind == "window" ? baseZ + f : baseZ + 6.0;
    final innerTop = topZ - f;
    if (glazed) {
      final glassThick = (depth * 0.35).min(28.0).max(16.0);
      addOpeningBox("glass", "glazing", 0x7dd3fc, 0.42, u0 + f, u1 - f, crossCentre - glassThick * 0.5,
        crossCentre + glassThick * 0.5, innerBot, innerTop);
      if (o.sliding()) {
        final mid = (u0 + u1) * 0.5;
        addOpeningBox("mullion", '${kind}_frame', frameColor, 1.0, mid - f * 0.5, mid + f * 0.5, cross0, cross1,
          innerBot, innerTop);
      }
    } else {
      final leafThick = (depth * 0.6).min(50.0).max(36.0);
      final leafColor = if (o.width >= 2500) 0x475569 else if (wall.neighbor == "") 0x9a6b43 else 0xe7e5e4;
      addOpeningBox("leaf", "door_leaf", leafColor, 1.0, u0 + f, u1 - f, crossCentre - leafThick * 0.5,
        crossCentre + leafThick * 0.5, innerBot, innerTop);
    }

    if (o.shadeProjection > 0 && wall.neighbor == "") {
      final outSign = wall.exteriorPositive ? 1.0 : -1.0;
      final outFace = if (wall.vertical)(if (outSign > 0) wall.right() else wall.left()) else if (outSign > 0)
        wall.top() else wall.bottom();
      final s0 = outSign > 0 ? outFace : outFace - o.shadeProjection;
      final s1 = outSign > 0 ? outFace + o.shadeProjection : outFace;
      addOpeningBox("shade", "shade", 0x334155, 1.0, u0 - 40.0, u1 + 40.0, s0, s1, topZ, topZ + 45.0);
    }
  }

  function emitStoreyDecks(storey:Storey):Void {
    for (deck in storey.decks) {
      addAabb({
        id: deck.id,
        label: deck.label,
        kind: "deck",
        layer: "architecture",
        storey: storey.id,
        isRoof: false,
        color: 0xc2b8a8,
        opacity: 1.0
      }, {
        x0: deck.west,
        y0: deck.south,
        z0: deck.top - 140.0,
        x1: deck.east,
        y1: deck.north,
        z1: deck.top
      });
    }
  }

  function emitStoreyPolygonRooms(building:Building, storey:Storey):Void {
    if (storey.polygons.length == 0) return;
    for (part in building.polygonParts(storey)) {
      if (storey.decks.exists(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"))) continue;
      final spec = BuildingSceneStyle.polygonPartSpec(storey, part);
      final poly = [for (c in part.path) {x: c.x, y: c.y, z: part.bottom + part.rise(c.x, c.y)}];
      final kind = part.floor ? "polygon_floor" : "polygon_wall";
      addIndexedMesh({
        id: part.id,
        label: spec.label,
        kind: kind,
        layer: "architecture",
        storey: storey.id,
        isRoof: false,
        color: spec.color,
        opacity: spec.appearance == BuildingAppearanceKind.WindowGlass ? 0.45 : 1.0
      }, BuildingSceneMesh.verticalExtrusion(poly, part.height));
    }
  }

  function emitStoreyInteriors(storey:Storey):Void {
    final baseZ = storey.elevation * 1.0;
    for (space in storey.spaces) {
      for (item in space.furniture) {
        final b = item.bounds;
        final spec = BuildingSceneStyle.furnitureStyle(item.role, item.label);
        addAabb({
          id: b.id,
          label: '${item.label} (${space.label})',
          kind: 'furniture_${item.role == "" ? "casework" : item.role}',
          layer: "interiors",
          storey: storey.id,
          isRoof: false,
          color: spec.color,
          opacity: spec.opacity
        }, {
          x0: b.x,
          y0: b.y,
          z0: baseZ,
          x1: b.east(),
          y1: b.north(),
          z1: baseZ + spec.height
        });
        if (spec.worktop) {
          addAabb({
            id: '${b.id}:top',
            label: '${item.label} worktop',
            kind: "countertop",
            layer: "interiors",
            storey: storey.id,
            isRoof: false,
            color: 0x475569,
            opacity: 1.0
          }, {
            x0: b.x - 4.0,
            y0: b.y - 4.0,
            z0: baseZ + spec.height,
            x1: b.east() + 4.0,
            y1: b.north() + 4.0,
            z1: baseZ + spec.height + 36.0
          });
        }
      }
    }
  }

  function emitServiceHardware(building:Building):Void {
    for (box in building.serviceBoxes) {
      final isBoard = box.spaces > 0;
      addAabb({
        id: box.id,
        label: box.label,
        kind: isBoard ? "electrical_board" : "telecom_cabinet",
        layer: "mep",
        storey: box.level,
        isRoof: false,
        color: isBoard ? 0x7c3aed : 0xca8a04,
        opacity: 0.92
      }, {
        x0: box.x,
        y0: box.y,
        z0: box.z,
        x1: box.x + box.width,
        y1: box.y + box.depth,
        z1: box.z + box.height
      });
    }
    for (frame in building.serviceFrames) {
      addAabb({
        id: frame.id,
        label: frame.label,
        kind: "service_frame",
        layer: "interiors",
        storey: frame.level,
        isRoof: false,
        color: 0x64748b,
        opacity: 0.85
      }, {
        x0: frame.x,
        y0: frame.y,
        z0: frame.elevation,
        x1: frame.x + frame.width,
        y1: frame.y + frame.depth,
        z1: frame.elevation + frame.height
      });
    }
  }

  function emitStairs(building:Building):Void {
    for (stair in building.stairs) {
      for (i in 0...stair.pieces.length) {
        final piece = stair.pieces[i];
        final color = switch piece.role {
          case "glass": 0x7dd3fc;
          case "rail", "post", "infill": 0x334155;
          case "stringer": 0x475569;
          default: 0xc49a6c;
        };
        final opacity = piece.role == "glass" ? 0.45 : 1.0;
        final meta:SceneItemMeta = {
          id: '${stair.spec.id}:p$i',
          label: '${stair.spec.label} (${piece.role})',
          kind: "stair",
          layer: "architecture",
          storey: stair.spec.base,
          isRoof: false,
          color: color,
          opacity: opacity
        };
        if (piece.horizontal) {
          final poly = [for (p in piece.path) {x: p.u, y: p.z, z: stair.bottom + piece.low}];
          addIndexedMesh(meta, BuildingSceneMesh.verticalExtrusion(poly, piece.high - piece.low));
        } else {
          final shifted = [for (p in piece.path) {u: p.u, z: stair.bottom + p.z}];
          addIndexedMesh(meta, BuildingSceneMesh.profilePrism(piece.vertical, piece.low, piece.high, shifted));
        }
      }
    }
  }

  function emitRoofs(building:Building):Void {
    for (roof in building.roofs) {
      final levelId = roof.spec.level;
      final roofColor = BuildingSceneStyle.roofColorRgb(roof);
      final thickness = roof.spec.finishedDepth();
      final pts = roof.surface.vertices;

      for (fi in 0...roof.surface.faces.length) {
        final faceIdx = roof.surface.faces[fi];
        final poly = [for (idx in faceIdx) pts[idx]];
        addIndexedMesh({
          id: '${roof.spec.id}:face$fi',
          label: '${roof.spec.label} (${roof.spec.form})',
          kind: "roof_plane",
          layer: "architecture",
          storey: levelId,
          isRoof: true,
          color: roofColor,
          opacity: 0.96
        }, BuildingSceneMesh.verticalExtrusion(poly, thickness));
      }

      for (trim in roof.trim) {
        if (trim.covering || trim.id.endsWith(":derived:fascia") || trim.id.endsWith(":derived:soffit")
          || trim.id.contains(":derived:rim-")) {
          continue;
        }
        final isGlass = trim.id.endsWith(":derived:glass");
        final trimColor = if (isGlass) 0x7dd3fc else if (trim.id.endsWith(":derived:frame")) 0x334155 else if (trim.id
          .endsWith(":derived:roof")) roofColor else if (trim.sleeves.length > 0) 0x475569 else 0xe5e0d5;
        final trimOpacity = isGlass ? 0.48 : 1.0;

        for (pi in 0...trim.prisms.length) {
          final pr = trim.prisms[pi];
          addIndexedMesh({
            id: '${trim.id}:pr$pi',
            label: trim.label,
            kind: "roof_feature",
            layer: "architecture",
            storey: levelId,
            isRoof: true,
            color: trimColor,
            opacity: trimOpacity
          }, BuildingSceneMesh.profilePrism(pr.vertical, pr.start, pr.end, pr.path));
        }
        for (wi in 0...trim.wedges.length) {
          final w = trim.wedges[wi];
          for (fj in 0...w.bottom.faces.length) {
            if (fj >= w.top.faces.length) break;
            addIndexedMesh({
              id: '${trim.id}:w${wi}_$fj',
              label: trim.label,
              kind: "roof_feature",
              layer: "architecture",
              storey: levelId,
              isRoof: true,
              color: trimColor,
              opacity: trimOpacity
            }, BuildingSceneMesh.wedge(w.bottom.faces[fj], w.top.faces[fj]));
          }
        }
        for (si in 0...trim.sleeves.length) {
          final sl = trim.sleeves[si];
          addIndexedMesh({
            id: '${trim.id}:sl$si',
            label: trim.label,
            kind: "roof_penetration",
            layer: "architecture",
            storey: levelId,
            isRoof: true,
            color: trimColor,
            opacity: trimOpacity
          }, BuildingSceneMesh.sleeve(sl));
        }
      }
    }
  }
}
