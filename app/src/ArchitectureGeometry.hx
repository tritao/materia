package app;

import NativeKitScene;
import app.workbench.ArchitectureWorkbenchAdapter;
import app.workbench.WorkbenchRegistry;
import bimkit.core.Building;
import bimkit.core.WallContribution;
import bimkit.geometry.FastPreviewModel;
import bimkit.geometry.FastPreviewModel.FastPreviewCache;
import bimkit.geometry.FastPreviewModel.FastPreviewStats;
import bimkit.geometry.FastPreviewModel.PreviewMeshEntry;
import bimkit.geometry.GeometryIndex;
import bimkit.geometry.LiveModel;
import cabinetrykit.BaseCabinets;
import cadkit.modeling.Plane;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.SteelFraming;
import framingkit.WallSheathing;
import framingkit.geometry.AnchorGeometry;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.JointGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.PurlinGeometry;
import nativekit.scene.GeometryData;

private typedef CachedMesh = {
  final key:String;
  final mesh:GeometryData;
  final center:Array<Float>;
  final size:Array<Float>;
}

class ArchitectureGeometry {
  static final wallContributions:Map<String, WallContribution> = [SteelFraming.ID => new SteelFraming()];
  static final additiveWallContributions:Array<WallContribution> = [new BaseCabinets()];
  var cache = new Map<String, CachedMesh>();
  final previewCache = new FastPreviewCache();
  var previewMeshes = new Map<String, {final contentKey:String;
  final cached:CachedMesh;
  }>();
  var previewRevision = 0;
  public private(set) var lastPreviewStats:Null<FastPreviewStats> = null;
  public var detailedWall:Null<String>;
  final workbenches:WorkbenchRegistry;
  public private(set) var framing:Null<framingkit.ResolvedFraming>;
  var sectionCache = new Map<String, GeometryData>();
  var previous:Null<GeometryIndex>;
  var revision = 0;
  public private(set) var tessellations:Int = 0;

  public function new(workbenches:WorkbenchRegistry) this.workbenches = workbenches;

  public static function roofSteelId(steel:framingkit.PurlinRoof, part:framingkit.PurlinRoof.RoofSteelPart):String
    return "hxon:" + steel.roof.spec.id + ":derived:steel/" + part.id;

  public static function serviceSteelId(frame:framingkit.ServiceFrameSteel,
      part:framingkit.PurlinRoof.RoofSteelPart):String return "hxon:" + frame.spec.id + ":derived:steel/" + part.id;

  public static function sourceId(sceneId:String):String {
    final id = sceneId.removePrefix("hxon:");
    return id.splitOnce(":derived:")?.before ?? id;
  }

  static function afterHost(id:String, host:String):String {
    final rest = id.removePrefix(host);
    return rest == "" ? "" : rest.slice(rest.indexAfter(rest.startIndex()));
  }

  function placed(live:LiveModel, id:String, shared:Null<CachedMesh>, opening:Null<bimkit.core.Opening>,
      casingCount:Int):CachedMesh {
    if (opening == null) return meshOf(live.element(id).shape(), id, shared);
    // OpeningDefinition orders BlueprintCompiler solids as [frame..., casing..., threshold..., trim..., infill...].
    final element = live.element(opening.id);
    final whole = element.shape();
    final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
    final inst = element as? cadkit.parametric.InstanceElement;
    final def = inst == null ? null : live.cad.definition(inst.definitionId);
    function countProp(key:String, fallback:Int):Int {
      final p = def?.property(key);
      return p == null ? fallback : p.value.asInt();
    }
    final infillCount = countProp("ifc.ArchKit.InfillCount", opening.paneCount());
    final trimCount = countProp("ifc.ArchKit.TrimCount",
      (opening.lintelHeight > 0 ? 1 : 0) + (opening.sillThickness > 0 ? 1 : 0));
    final thresholdCount = countProp("ifc.ArchKit.ThresholdCount",
      opening.trim != null && opening.trim.threshold != "none" ? 1 : 0);
    final actualCasingCount = countProp("ifc.ArchKit.CasingCount", casingCount);
    final split = Math.max(0, count - infillCount).toInt();
    final trim = Math.max(0, split - trimCount).toInt();
    final threshold = Math.max(0, trim - thresholdCount).toInt();
    final casing = Math.max(0, threshold - actualCasingCount).toInt();
    var first = 0, last = casing;
    if (id == opening.id) {
      first = split;
      last = count;
    } else if (id.endsWith(":derived:trim")) {
      first = trim;
      last = split;
    } else if (id.endsWith(":derived:threshold")) {
      first = threshold;
      last = trim;
    } else if (id.endsWith(":derived:casing")) {
      first = casing;
      last = threshold;
    }
    if (last <= first) return meshOf(whole, id, shared);
    final solids:Array<cadkit.Shape> = [];
    defer {
      for (solid in solids) solid.close();
    }
    for (i in first...last)
      solids.push(whole.subshape(CadKit.ShapeKind.Solid, i));
    final group = cadkit.Shape.compound(solids);
    defer group.close();
    return meshOf(group, id, shared);
  }

  function meshOf(shape:cadkit.Shape, id:String, shared:Null<CachedMesh>):CachedMesh {
    final bounds = shape.bounds();
    final low = bounds.get_min(), high = bounds.get_max();
    final center = [
      (low.get_x() + high.get_x()) / 2,
      (low.get_y() + high.get_y()) / 2,
      (low.get_z() + high.get_z()) / 2
    ];
    // Geometry is centered in local coordinates. Each instance retains its own world placement.
    if (shared != null) return {key: shared.key, mesh: shared.mesh, center: center, size: shared.size};
    final key = "archkit:" + revision + ":" + id;
    final mesh = shape.tessellate(0.5, 0.75);
    return {
      key: key,
      mesh: CadSceneGeometry.fromMesh(mesh, shape, center),
      center: center,
      size: [
        (high.get_x() - low.get_x()) / 1000,
        (high.get_y() - low.get_y()) / 1000,
        (high.get_z() - low.get_z()) / 1000
      ]
    };
  }

  // The scene has one tint per selectable host. Use its outermost finish.
  static function finish(assembly:Null<bimkit.core.Assembly>, top:Bool, fallback:Int):Int {
    if (assembly == null || assembly.layers.length == 0) return fallback;
    final layer = assembly.layers[top ? assembly.layers.length - 1 : 0];
    final material = layer.definition;
    return material == null ? fallback : materialkit.MaterialProperties.rgb(material);
  }

  public static function buildTerrainMesh(key:String, site:terrainkit.Terrain, work:Null<terrainkit.Earthworks>,
      walls:Bool = false):{final key:String;
  final mesh:GeometryData;
  final center:Array<Float>;
  final size:Array<Float>;
  } {
    final soil = walls ? null : work?.soil;
    final faces = work == null ? site.faces : walls ? work.wallFaces : soil == null ? work.faces : soil.faces;
    final vertices = work == null ? site.vertices : walls ? work.wallVertices : soil == null
      ? work.vertices : soil.vertices;
    final bottom = work == null ? site.low.z : work.low;
    final top = work == null ? site.high.z : work.high;
    final lo = site.low, hi = site.high;
    final center = [(lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (bottom + top) / 2];
    final size = [(hi.x - lo.x) / 1000, (hi.y - lo.y) / 1000, Math.max(0.001, (top - bottom) / 1000)];
    final mesh = new GeometryData();
    final count = faces.length * 3;
    final positions = std.bytes.Bytes.alloc(count * 12), normals = std.bytes.Bytes.alloc(count * 12);
    final indices = std.bytes.Bytes.alloc(count * 4);
    var index = 0;
    for (f in faces) {
      final a = vertices[f.a], b = vertices[f.b], c = vertices[f.c];
      final x = (b.y - a.y) * (c.z - a.z) - (b.z - a.z) * (c.y - a.y);
      final y = (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z);
      final z = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      final length = Math.sqrt(x * x + y * y + z * z);
      final inv = length > 1e-12 ? 1.0 / length : 0.0;
      for (p in [a, b, c]) {
        final k = index * 12;
        positions.setFloat(k, (p.x - center[0]) / 1000);
        positions.setFloat(k + 4, (p.y - center[1]) / 1000);
        positions.setFloat(k + 8, (p.z - center[2]) / 1000);
        normals.setFloat(k, x * inv);
        normals.setFloat(k + 4, y * inv);
        normals.setFloat(k + 8, z * inv);
        indices.setInt32(index * 4, index);
        index++;
      }
    }
    mesh.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, count, 12);
    mesh.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, count, 12);
    mesh.setIndexBuffer(indices, count);
    mesh.setBounds(-size[0] / 2, -size[1] / 2, -size[2] / 2, size[0] / 2, size[1] / 2, size[2] / 2);
    return {key: key, mesh: mesh, center: center, size: size};
  }

  function terrainMesh(site:terrainkit.Terrain, work:Null<terrainkit.Earthworks>, walls:Bool = false):CachedMesh
    return buildTerrainMesh("archkit:" + revision + (walls ? ":retaining" : ":site"), site, work, walls);

  /** `services` are the routes to show with the building, if any. */
  public function prepare(live:LiveModel, building:Building, ?scene:EditorScene,
      ?services:archkit.ServiceLayout.ServiceRoutes):{
        records:Array<SceneObjectData>,
        meshes:Map<String, GeometryData>
      } {
    final records:Array<SceneObjectData>= [];
    final meshes = new Map<String, GeometryData>();
    final nextSections = new Map<String, GeometryData>();
    final keys = new GeometryIndex(building);
    final next = new Map<String, CachedMesh>();
    final prototypes = new Map<String, CachedMesh>();
    // Seed from surviving instances so source order and deletion of the first
    // occurrence cannot change the resource used by the rest of the group.
    final prior = previous;
    if (prior != null) for (id => old in cache) {
      final key = keys.prototype(id);
      if (key != null && keys.same(prior, id)) prototypes.set(key, old);
    }
    var rebuilt = 0;
    revision++;
    function add(id:String, label:String, color:Int, visible:Bool = true, ?opening:bimkit.core.Opening,
        casingCount:Int = 0):Void {
      final old = cache.get(id);
      final item = if (old != null && previous != null && keys.same(previous, id)) old else {
        final key = keys.prototype(id);
        final shared = key == null ? null : prototypes.get(key);
        final instance = placed(live, id, shared, opening, casingCount);
        if (shared == null) {
          rebuilt++;
          if (key != null) prototypes.set(key, instance);
        }
        instance;
      };
      next.set(id, item);
      meshes.set(item.key, item.mesh);
      records.push(new SceneObjectData {
        id = "hxon:" + id,
        label,
        type = "cad-preview",
        meshSnapshot = item.key,
        x = item.center[0] / 1000,
        y = item.center[1] / 1000,
        z = item.center[2] / 1000,
        width = item.size[0],
        height = item.size[1],
        depth = item.size[2],
        red = ((color >> 16) & 255) / 255,
        green = ((color >> 8) & 255) / 255,
        blue = (color & 255) / 255,
        visible,
        mass = 0.0,
        dynamicBody = false,
        collisionEnabled = false
      });
    }
    final site = building.terrain;
    if (site != null) {
      final soil = building.earthworks?.soil;
      if (soil == null || soil.faces.length > 0) {
        final item = terrainMesh(site, building.earthworks);
        meshes.set(item.key, item.mesh);
        records.push(new SceneObjectData {
          id = "hxon:" + site.id,
          label = building.earthworks?.label() ?? "Existing terrain",
          type = "cad-preview",
          meshSnapshot = item.key,
          x = item.center[0] / 1000,
          y = item.center[1] / 1000,
          z = item.center[2] / 1000,
          width = item.size[0],
          height = item.size[1],
          depth = item.size[2],
          red = 0.51,
          green = 0.64,
          blue = 0.39,
          visible = true,
          mass = 0.0,
          dynamicBody = false,
          collisionEnabled = false
        });
      }
      final formation = building.earthworks;
      if (formation != null && formation.wallFaces.length > 0) {
        final wall = terrainMesh(site, formation, true);
        meshes.set(wall.key, wall.mesh);
        records.push(new SceneObjectData {
          id = "hxon:" + site.id + ":derived:retaining",
          label = "Retaining walls",
          type = "cad-preview",
          meshSnapshot = wall.key,
          x = wall.center[0] / 1000,
          y = wall.center[1] / 1000,
          z = wall.center[2] / 1000,
          width = wall.size[0],
          height = wall.size[1],
          depth = wall.size[2],
          red = 0.41,
          green = 0.46,
          blue = 0.53,
          visible = true,
          mass = 0.0,
          dynamicBody = false,
          collisionEnabled = false
        });
      }
    }
    for (s in building.stairs) for (group in s.groups) {
      final finish = s.spec.railing.railMaterial;
      final label = group == "" ? "stair" : group == ":derived:glass" ? "glass panels"
        : group == ":derived:timber" ? "timber balusters" : finish + " railing";
      final color = group == "" ? 0xbb8651 : group == ":derived:glass" ? 0x9bcfd9
        : group == ":derived:timber" || finish == "timber" ? 0x905738 : finish == "steel" ? 0x455664 : 0xbec9d1;
      add(s.spec.id + group, s.spec.label + " / " + label, color);
      if (group == ":derived:rail" && (finish == "steel" || finish == "aluminium"))
        records[records.length - 1].appearance = materia.project.Appearance.Appearances.preset(finish == "steel"
          ? "machined-steel" : finish);
    }
    function sectionKey(item:bimkit.core.WallContribution.WallComponent, detail:Null<MemberSchedule>,
        vertical:Bool, floor:Bool):Null<String> {
      final section = item.section;
      final featureKey = detail == null ? ""
        : ':machining:${detail.member.strap?.dz}/${detail.member.length}/${detail.member.trackSlope}/${detail.member.headSlope}:'
        + [for (op in detail.operations)
        [
          '${op.kind}',
          '${op.station}',
          '${op.length}',
          '${op.diameter}',
          '${op.step}',
          '${op.lead}',
          '${op.reversed}',
          op.bore?.key() ?? ""
        ].join("/")].join(";");
      return section == null ? null : (floor ? "floor-section:" : "wall-section:") + [
        item.width, item.height, item.depth, section.thickness, section.lip,
        section.horizontal ? 1 : 0, section.flipped ? 1 : 0, vertical ? 1 : 0
      ].join("/") + featureKey;
    }
    final connected = framingkit.ResolvedFraming.connected(building)
      ? new framingkit.ResolvedFraming(building) : null;
    for (r in building.roofs) {
      add(r.spec.id, r.spec.label + " / roof", finish(r.spec.assembly, true, 0x526b80), !r.spec.framed());
      for (part in r.trim) {
        final material = part.layer.definition;
        final glass = part.id.endsWith(":derived:glass");
        final fallback = if (glass) 0x8acde2 else if (part.id.endsWith(":derived:roof")) finish(r.spec.assembly, true,
          0x526b80)
          else if (part.id.endsWith(":derived:flashing")) 0x92a2ad
          else if (r.spec.penetrations.exists(p -> p.kind == "chimney"
          && (part.id == p.id || part.id == p.id + ":derived:cap")))
          (part.id.endsWith(":derived:cap") ? 0xbeb9af : 0xb47458)
          else if (r.spec.dormers.exists(d -> d.id == part.id)) 0xd5c8b3
          else if (part.label == "Parapet") 0xd4c9b8
          else if (part.label == "Fascia") 0x855539 else if (part.label == "Soffit") 0xe9dfca else 0x536675;
        final tint = material == null ? fallback : materialkit.MaterialProperties.rgb(material);
        add(part.id, r.spec.label + " / " + part.label, tint);
        if (glass) records[records.length - 1].appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
      }
      if (connected != null) for (unit in connected.cassettes) if (unit.roof.spec.id == r.spec.id) {
        final prefix = "cassette/" + unit.index + "/";
        final orientation = prefix + r.spec.ridge + "/" + r.spec.pitch + "/";
        function show(id:String, label:String, key:String, center:bimkit.core.RoofSurface.RoofVertex,
            size:cadkit.modeling.Vector, plane:Plane, build:() -> cadkit.modeling.Part, eps:Bool):Void {
          if (!nextSections.exists(key)) {
            var mesh = sectionCache.get(key);
            if (mesh == null) {
              final part = build();
              defer part.close();
              final placed = part.placed(CassetteGeometry.orient(unit, plane).location());
              defer placed.close();
              final shape = placed.shape;
              mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape, [0.0, 0.0, 0.0]);
            }
            nextSections.set(key, mesh);
            meshes.set(key, mesh);
          }
          records.push(new SceneObjectData {
            id = "hxon:" + r.spec.id + ":derived:" + prefix + id,
            label = r.spec.label + " / Cassette " + unit.index + " / " + label,
            type = "cad-preview", meshSnapshot = key,
            x = center.x / 1000, y = center.y / 1000, z = center.z / 1000,
            width = size.x / 1000, height = size.y / 1000, depth = size.z / 1000,
            red = eps ? 0.90 : 0.53, green = eps ? 0.87 : 0.62, blue = eps ? 0.79 : 0.67,
            visible = true, mass = 0, dynamicBody = false, collisionEnabled = false
          });
        }
        for (entry in unit.schedule) {
          final m = entry.member, item = m.component;
          final key = sectionKey(item, entry, false, false) ?? throw new Exception("Missing cassette section");
          show(item.id, item.label, orientation + m.role + "/" + key + "/" + m.braceRise,
            unit.point(m.centerX(), item.offset, m.centerZ() - r.spec.thickness),
            CassetteGeometry.size(unit, m.extentX(), item.depth, m.extentZ()), MachinedProfile.placementFor(m, false),
            () -> MachinedProfile.forMember(entry), false);
        }
        for (pin in unit.rivets) {
          final name = afterHost(pin.id, unit.id);
          show(name, "Rivet " + name, orientation + pin.key() + "/" + pin.dy + "/" + pin.dz,
            unit.point(pin.x, pin.y, pin.z - r.spec.thickness), new cadkit.modeling.Vector(9, 12, 12),
            CassetteGeometry.rivetAxes(pin), () -> CassetteGeometry.rivet(pin), false);
        }
        for (p in unit.panels)
          show("eps/" + p.index, "EPS " + p.index, orientation + "eps/" + [p.length, p.width, p.low, p.high].join("/"),
            unit.point(p.x + p.length / 2, p.y + p.width / 2, p.high / 2),
            CassetteGeometry.size(unit, p.length, p.width, p.high), Plane.XY(), () -> CassetteGeometry.insulation(p),
            true);
      }
    }
    function showSteel(id:String, owner:String, p:framingkit.PurlinRoof.RoofSteelPart):Void {
      final o = p.origin, along = p.along;
      final key = "steel/" + [
        p.section.profile,
        '${p.length}',
        '${o.x}',
        '${o.y}',
        '${o.z}',
        '${along.x}',
        '${along.y}',
        '${along.z}'
      ].join("/");
      final solid = PurlinGeometry.solid(p);
      defer solid.close();
      final shape = solid.shape, bounds = shape.bounds();
      final low = bounds.get_min(), high = bounds.get_max();
      final center = [
        (low.get_x() + high.get_x()) / 2,
        (low.get_y() + high.get_y()) / 2,
        (low.get_z() + high.get_z()) / 2
      ];
      final mesh = sectionCache.get(key) ?? CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape, center);
      nextSections.set(key, mesh);
      meshes.set(key, mesh);
      records.push(new SceneObjectData {
        id,
        label = owner + " / " + p.label + " / " + p.section.profile,
        type = "cad-preview", meshSnapshot = key,
        x = center[0] / 1000, y = center[1] / 1000, z = center[2] / 1000,
        width = (high.get_x() - low.get_x()) / 1000,
        height = (high.get_y() - low.get_y()) / 1000,
        depth = (high.get_z() - low.get_z()) / 1000,
        red = 0.53, green = 0.62, blue = 0.67,
        visible = true, mass = 0, dynamicBody = false, collisionEnabled = false
      });
    }
    if (connected != null) {
      for (steel in connected.purlins) for (p in steel.parts)
        showSteel(roofSteelId(steel, p), steel.roof.spec.label, p);
      for (frame in connected.serviceFrames) for (p in frame.parts)
        showSteel(serviceSteelId(frame, p), frame.spec.label, p);
    }
    for (pad in building.pads) add(pad.id, pad.column.label + " / pad footing", 0x969da4,
      connected == null || !connected.dowels.exists(p -> p.target == pad.id));
    final raft = building.raft;
    if (raft != null) add(raft.id, "Raft foundation", 0x969da4);
    final strip = building.foundation;
    if (strip != null) add(strip.id, "Strip foundation", 0x969da4);
    final direct = connected?.foundationSupport;
    if (connected != null && direct != null) {
      final supportId = direct.id;
      final holes = connected.anchors.filter(a -> a.supportId == supportId);
      if (holes.length > 0) {
        final host = records.find(r -> r.id == "hxon:" + supportId) ?? throw new Exception("Missing concrete host");
        final key = "drilled/" + direct.key + "/" + [for (a in holes) a.x + "/" + a.y].join(";");
        var mesh = sectionCache.get(key);
        if (mesh == null) {
          final stock = AnchorGeometry.drilledSupport(direct, holes);
          defer stock.close();
          final shape = stock.shape;
          mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.25, 0.5), shape,
            [host.x * 1000, host.y * 1000, host.z * 1000 - direct.bottom]);
        }
        nextSections.set(key, mesh);
        meshes.set(key, mesh);
        host.meshSnapshot = key;
      }
    }
    for (b in building.beams) add(b.spec.id, b.spec.label + " / beam", 0x55798b,
      connected == null || !connected.bearings.exists(a -> a.beam() && a.spec.target == b.spec.id));
    for (c in building.columns) add(c.id, c.label + " / column", 0xb47c50,
      connected == null || !connected.dowels.exists(p -> p.touches(c.id)));
    for (l in building.storeys) {
      function addOpenings(openings:Array<bimkit.core.Opening>, depth:Float):Void {
        for (o in openings) {
          final label = l.label + " / " + o.label + " " + o.kind;
          if (o.kind == "window") {
            add(o.id, label, OpeningFields.tint(o.materials?.panel, 0x93c6dc), true, o);
            records[records.length - 1].appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
          } else add(o.id, label, OpeningFields.tint(o.materials?.panel, 0xb06c39), true, o);
          if (o.lintelHeight > 0 || o.sillThickness > 0) {
            final trim = o.lintelHeight == 0 ? "sill" : o.sillThickness == 0 ? "lintel" : "sill and lintel";
            add(o.id + ":derived:trim", label + " / " + trim, OpeningFields.tint(o.materials?.trim, 0xaaa79f), true, o);
          }
          final joinery = o.trim;
          final count = joinery == null ? 0 : joinery.casing(o, depth).length;
          function finished(part:String, finish:String, material:Null<materialkit.MaterialDef>):Void {
            final tint = OpeningFields.finish(material, finish);
            add(o.id + ":derived:" + part, label + " / " + part, tint, true, o, count);
            if (material == null && finish != "timber") records[records.length - 1].appearance =
              materia.project.Appearance.Appearances.preset(finish == "aluminium" ? "aluminium" : "painted");
          }
          finished("frame", o.frameFinish, o.materials?.frame);
          if (joinery != null && count > 0) finished("casing", joinery.finish, o.materials?.casing);
          if (joinery != null && joinery.threshold != "none") finished("threshold", joinery.thresholdFinish,
            o.materials?.threshold);
        }
      }
      for (part in building.polygonParts(l)) {
        final deck = l.decks.find(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"));
        if (deck != null) {
          final glass = part.id.contains(":derived:guard-glass-");
          final frame = deck.framed() && part.id.contains(":derived:guard-");
          add(part.id, l.label + " / " + part.label, glass ? 0x9bcfd9 : frame ? 0x455664
            : finish(part.assembly, true, part.id == deck.id ? 0xb6b8b8 : 0xd4d0c8));
          if (glass) records[records.length - 1].appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
          continue;
        }
        final ceiling = part.id.contains(":derived:ceiling-");
        add(part.id, l.label + " / " + part.label,
          part.floor ? finish(part.assembly, !ceiling, ceiling ? 0xeeeae0 : 0x91a7ac) : 0xdacdb9);
        addOpenings(part.openings, part.depth);
      }
      final names = new archkit.RoomNames(l);
      function baseMesh(id:String, label:String, key:String, part:() -> cadkit.modeling.Part, x:Float, y:Float, z:Float,
          width:Float, depth:Float, height:Float):Void {
        if (!nextSections.exists(key)) {
          var mesh = sectionCache.get(key);
          if (mesh == null) {
            final stock = part();
            defer stock.close();
            final shape = stock.shape;
            mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.25, 0.5), shape, [0.0, 0.0, 0.0]);
          }
          nextSections.set(key, mesh);
          meshes.set(key, mesh);
        }
        records.push(new SceneObjectData {
          id,
          label,
          type = "cad-preview",
          meshSnapshot = key,
          x = x / 1000,
          y = y / 1000,
          z = z / 1000,
          width = width / 1000,
          height = depth / 1000,
          depth = height / 1000,
          red = 0.54,
          green = 0.62,
          blue = 0.67,
          visible = true,
          mass = 0,
          dynamicBody = false,
          collisionEnabled = false
        });
      }
      for (b in building.serviceBoxes) if (b.level == l.id)
        baseMesh("hxon:" + b.id, b.label, "service-box/" + [b.width, b.depth, b.height].join("/"),
        () -> JointGeometry.drilled(new bimkit.core.PadFooting.ConcreteBox(0, 0, 0, b.width, b.depth, b.height), []),
        b.x, b.y, b.z, b.width, b.depth, b.height);
      if (connected != null) for (a in connected.anchors) if (a.run.storey.id == l.id) {
        final size = a.concrete() ? 24 : 9;
        baseMesh("hxon:" + a.run.wall.id + ":derived:" + afterHost(a.id, a.run.wall.id), a.description(),
          a.key(),
          () -> AnchorGeometry.hardware(a), a.x, a.y, l.elevation, size, size, a.grip() + (a.concrete() ? 10 : 3));
      }
      if (connected != null && connected.dowels.length > 0) {
        final dowels = connected.dowels;
        function body(id:String, label:String, box:bimkit.core.PadFooting.ConcreteBox, index:Int):Void {
          final pins = dowels.filter(p -> p.touches(id));
          if (pins.length == 0) return;
          final key = "joint/" + [box.west, box.south, box.bottom, box.east, box.north,
            box.top].join("/") + "/" + [for (p in pins) p.key()].join(";");
          baseMesh("hxon:" + id + ":derived:drilled/" + index, label, key, () -> JointGeometry.drilled(box, pins),
            box.west, box.south, box.bottom, box.east - box.west, box.north - box.south, box.top - box.bottom);
        }
        for (c in building.columns) if (c.base == l.id) body(c.id, "Drilled column", JointGeometry.column(c), 0);
        for (pad in building.pads) if (pad.column.base == l.id)
          for (i in 0...pad.parts.length) body(pad.id, "Drilled footing", pad.parts[i], i);
        for (p in connected.dowels) if (building.columns.exists(c -> c.id == p.host && c.base == l.id)
          || building.beams.exists(b -> b.spec.id == p.host && b.spec.level == l.id))
          baseMesh("hxon:" + p.host + ":derived:" + afterHost(p.id, p.host), framingkit.ConcreteJoint.label,
          "dowel/" + p.axis, () -> JointGeometry.dowel(p), p.x, p.y, p.z,
          p.axis == "x" ? 200 : 16, p.axis == "y" ? 200 : 16, p.axis == "z" ? 200 : 16);
      }
      if (connected != null) for (b in building.beams) if (b.spec.level == l.id) {
        final fixings = connected.bearings.filter(a -> a.beam() && a.spec.target == b.spec.id);
        if (fixings.length == 0) continue;
        final joints = connected.dowels.filter(p -> p.host == b.spec.id);
        final key = "bearing-beam/" + [for (p in joints) p.key()].join(";") + "/" + [b.sizeX(), b.sizeY(),
          b.spec.depth].join("/") + "/" + [for (a in fixings)(a.x - b.left) + "/" + (a.y - b.south)].join(";");
        baseMesh("hxon:" + b.spec.id + ":derived:drilled", "Drilled beam", key,
          () -> JointGeometry.drilled(JointGeometry.bounds(b), joints, b, fixings),
          b.left, b.south, b.bottom, b.sizeX(), b.sizeY(), b.spec.depth);
      }
      for (panel in l.horizontalPanels()) {
        final suffix = panel.space.parts.length > 1 ? " #" + panel.part.id : "";
        final anchors = connected == null ? [] : connected.anchors.filter(a -> a.supportId == panel.id);
        final concrete = anchors.length > 0 && anchors[0].concrete();
        if (panel.ceiling == null) add(panel.id, l.label + " / " + names.label(panel.space) + " floor" + suffix,
          finish(panel.assembly, true, 0x91a7ac), panel.floorProfile == "" && !concrete);
        final p = panel.part;
        if (concrete) {
          final key = "foundation/" + [p.width, p.depth,
            panel.thickness].join("/") + "/" + [for (a in anchors)(a.x - p.x) + "/" + (a.y - p.y)].join(";");
          baseMesh("hxon:" + panel.id + ":derived:foundation", "Drilled slab", key,
            () -> AnchorGeometry.drilled(panel, anchors),
            p.x, p.y, panel.base(l.elevation), p.width, p.depth, panel.thickness);
        }
        final resolvedFloor = connected == null ? null : connected.floors.find(f -> f.panel.id == panel.id);
        if (resolvedFloor != null && resolvedFloor.foundations.length > 0) {
          final foundationFloor = resolvedFloor;
          final bolts = foundationFloor.foundations;
          final bearing = panel.base(l.elevation);
          final depth = panel.floorFoundation;
          final key = "floor-concrete/" + [p.width, p.depth,
            depth].join("/") + "/" + [for (a in bolts) a.x + "/" + a.y].join(";");
          baseMesh("hxon:" + panel.id + ":derived:concrete", "Floor foundation", key,
            () -> AnchorGeometry.floorBase(foundationFloor), p.x, p.y, bearing - bolts[0].gap - depth, p.width, p.depth,
            depth);
          for (a in bolts) baseMesh("hxon:" + panel.id + ":derived:" + afterHost(a.id, panel.id),
            a.description(),
            a.key(),
            () -> AnchorGeometry.floorBolt(a), p.x + a.x, p.y + a.y, bearing, 30, 30, a.grip() + 10);
        }
        if (connected != null) for (a in connected.bearings) if (a.spec.frame == panel.id)
          baseMesh("hxon:" + panel.id + ":derived:" + afterHost(a.id, panel.id), a.description(), a.key(),
          () -> AnchorGeometry.bearing(a), a.x, a.y, a.z, 24, 24, a.grip() + 24);
        if (resolvedFloor != null) for (pin in resolvedFloor.rivets) {
          baseMesh("hxon:" + panel.id + ":derived:" + afterHost(pin.id, panel.id),
            pin.secondHost != "" ? "Bay rivet" : pin.recessed ? "Flange rivet" : "Lattice rivet",
            "floor/" + panel.turned + "/" + pin.dx + "/" + pin.key() + "/" + pin.dy + "/" + pin.dz, () -> {
              final stock = CassetteGeometry.rivet(pin);
              defer stock.close();
              final axes = CassetteGeometry.rivetAxes(pin);
              return stock.placed((panel.turned
                ? framingkit.geometry.HorizontalPlacement.axes(axes) : axes).location());
            }, p.x + panel.planX(pin.x, pin.y), p.y + panel.planY(pin.x, pin.y), panel.base(l.elevation) + pin.z, 9,
              pin.grip() + 3, 9);
        }
        if (resolvedFloor != null) for (piece in resolvedFloor.finishes) {
          final c = piece.component;
          final wool = piece.face == "insulation";
          records.push(new SceneObjectData {
            id = "hxon:" + panel.id + ":derived:" + c.id, label = panel.space.label + " / " + piece.material,
            type = "rectangle",
            x = (p.x + panel.planX(c.along + c.width / 2, c.base + c.height / 2)) / 1000,
            y = (p.y + panel.planY(c.along + c.width / 2, c.base + c.height / 2)) / 1000,
            z = (panel.base(l.elevation) + c.offset) / 1000,
            width = (panel.turned ? c.height : c.width) / 1000, height = (panel.turned ? c.width : c.height) / 1000,
            depth = c.depth / 1000,
            red = wool ? 0.79 : 0.91, green = wool ? 0.69 : 0.88, blue = wool ? 0.43 : 0.82,
            visible = true, mass = 0, dynamicBody = false, collisionEnabled = false
          });
        }
        final floorSchedule = resolvedFloor == null ? framingkit.FloorFraming.machining(panel) : resolvedFloor.schedule;
        for (entry in floorSchedule) {
          final item = entry.member.component;
          final member = entry.member;
          final lattice = member.lattice;
          final key = (sectionKey(item, entry, false, true) ?? throw new Exception("Missing floor section"))
            + (lattice ? ":lattice:" + member.braceRise : "") + (panel.turned ? ":x-span" : "");
          if (!nextSections.exists(key)) {
            final mesh = sectionCache.get(key) ?? WallSectionMesh.machined(entry, false, panel.turned);
            nextSections.set(key, mesh);
            meshes.set(key, mesh);
          }
          records.push(new SceneObjectData {
            id = "hxon:" + panel.id + ":derived:" + item.id,
            label = panel.space.label + " / " + item.label,
            type = "cad-preview", meshSnapshot = key,
            x = (panel.part.x + panel.planX(member.centerX(), lattice ? item.offset : item.base + item.height / 2))
              / 1000,
            y = (panel.part.y + panel.planY(member.centerX(), lattice ? item.offset : item.base + item.height / 2))
              / 1000,
            z = (panel.base(l.elevation) + (lattice ? member.centerZ() : item.depth / 2)) / 1000,
            width = (panel.turned ? item.height : member.extentX()) / 1000,
            height = (panel.turned ? member.extentX() : lattice ? item.depth : item.height) / 1000,
            depth = (lattice ? member.extentZ() : item.depth) / 1000,
            red = 0.53, green = 0.62, blue = 0.67, visible = true,
            mass = 0, dynamicBody = false, collisionEnabled = false
          });
        }
      }
      var sheathingNetwork:Null<bimkit.core.WallNetwork> = null;
      for (w in l.walls) {
        final contribution = wallContributions.get(w.assembly.wallContribution);
        add(w.id, l.label + " / " + w.label, finish(w.assembly, false, w.neighbor == "" ? 0xeadcc5 : 0xb9cbbb),
          contribution == null);
        final showDetails = detailedWall == w.id && w.assembly.wallContribution == SteelFraming.ID;
        final run = connected == null ? null : connected.walls.find(row -> row.wall.id == w.id);
        if (run != null) for (pin in run.rivets) {
          final axes = CassetteGeometry.rivetAxes(pin);
          function rotate(v:cadkit.modeling.Vector):cadkit.modeling.Vector
            return w.vertical ? new cadkit.modeling.Vector(-v.y, v.x, v.z) : v;
          baseMesh("hxon:" + w.id + ":derived:" + afterHost(pin.id, w.id),
            pin.id.contains("/fastener/opening/") ? "Opening rivet" : pin.first.startsWith("block/")
            ? "Blocking rivet" : pin.first.startsWith("wall-strap/") ? "Strap rivet" : pin.secondHost != ""
            ? "Wall junction rivet" : pin.dx == 0 ? "Flange rivet" : "Panel rivet",
            "wall/" + w.vertical + "/" + pin.dx + "/" + pin.dy + "/" + pin.dz + "/" + pin.key(), () -> {
              final stock = CassetteGeometry.rivet(pin);
              defer stock.close();
              return stock.placed(new Plane(axes.origin, rotate(axes.xDirection), rotate(axes.normal)).location());
            }, w.vertical ? w.x - pin.y : w.left() + pin.x, w.vertical ? w.bottom() + pin.x : w.y + pin.y,
              l.elevation + pin.z, 9, 9, 9);
        }
        final schedule = run != null ? run.schedule : showDetails || w.machining != null || w.steelPreset != ""
          || w.steelRoofHead
          ? SteelFraming.machining(w, l, head: framingkit.SteelRoofHead.resolve(building, w, l)) : null;
        final components = if (schedule != null)[for (entry in schedule) entry.member.component]
          else contribution == null ? [] : contribution.resolve(w, l);
        final panelMeshes = new Map<String, String>();
        final skinColors = new Map<String, Int>();
        if (!showDetails && w.assembly.coreThickness > 0) {
          final network = sheathingNetwork ?? l.wallNetwork();
          sheathingNetwork = network;
          final skin = run != null ? run.sheathing : WallSheathing.pieces(w, l, network,
            framingkit.SteelRoofHead.resolve(building, w, l));
          for (piece in skin) {
            final item = piece.component;
            components.push(item);
            if (piece.rise != 0) {
              final key = 'wall-panel/${w.vertical}/${item.width}/${item.height}/${item.depth}/${piece.rise}';
              panelMeshes.set(item.id, key);
              if (!nextSections.exists(key)) {
                final mesh = sectionCache.get(key) ?? WallSectionMesh.panel(piece, w.vertical);
                nextSections.set(key, mesh);
                meshes.set(key, mesh);
              }
            }
            final material = piece.source?.definition;
            skinColors.set(item.id,
              material != null ? materialkit.MaterialProperties.rgb(material) : switch piece.material {
                case "Rock wool": 0xcbb16d;
                case "Polyethylene": 0x8ab4c8;
                case "EPS": 0xd5dfe6;
                case "MGO": 0x9ca6a2;
                default: 0xe9e0cf;
              });
          }
        }
        for (provider in additiveWallContributions)
          for (item in provider.resolve(w, l)) components.push(item);
        final details = new Map<String, MemberSchedule>();
        if (schedule != null) for (entry in schedule) {
          final id = entry.member.component.id;
          // Nominal walls still need the seats and clearance for installed flange rivets.
          if (!showDetails && entry.member.trackSlope == 0 && entry.member.headSlope == 0
            && entry.operations.exists(op -> op.bore != null)
            && !entry.operations.exists(op -> op.kind == ConnectionHole)) {
            details.set(id, new MemberSchedule(entry.member,
              entry.operations.filter(op -> op.bore != null || op.kind == Swage || op.kind == LipNotch)));
            continue;
          }
          if (entry.operations.exists(op -> op.bore != null) || entry.member.trackSlope != 0
            || entry.member.headSlope != 0
            || showDetails && (entry.operations.exists(op -> op.kind == Chamfer || op.kind == ServiceHole)
            || w.openings.exists(o -> o.sill > 0 && (id == o.id + "/jamb-start" || id == o.id + "/jamb-end"
            || id == o.id + "/header" || id == o.id + "/sill")))) details.set(id, entry);
        }
        for (item in components) {
          final section = item.section;
          final detail = details.get(item.id);
          final meshKey = panelMeshes.get(item.id) ?? sectionKey(item, detail, w.vertical, false);
          if (meshKey != null && section != null && !nextSections.exists(meshKey)) {
            final mesh = sectionCache.get(meshKey) ?? (detail == null ? WallSectionMesh.build(item, section, w.vertical)
              : WallSectionMesh.machined(detail, w.vertical));
            nextSections.set(meshKey, mesh);
            meshes.set(meshKey, mesh);
          }
          final along = item.along + item.width / 2;
          final color = skinColors.get(item.id);
          records.push(new SceneObjectData {
            id = "hxon:" + w.id + ":derived:" + item.id,
            label = w.label + " / " + item.label,
            type = meshKey == null ? "rectangle" : "cad-preview",
            meshSnapshot = meshKey,
            x = (w.vertical ? w.x - item.offset : w.left() + along) / 1000,
            y = (w.vertical ? w.bottom() + along : w.y + item.offset) / 1000,
            z = (l.elevation + item.base + item.height / 2) / 1000,
            width = (w.vertical ? item.depth : item.width) / 1000,
            height = (w.vertical ? item.width : item.depth) / 1000,
            depth = item.height / 1000,
            red = color != null ? (color >> 16 & 255) / 255 : section == null ? 0.78 : 0.53,
            green = color != null ? (color >> 8 & 255) / 255 : section == null ? 0.66 : 0.62,
            blue = color != null ? (color & 255) / 255 : section == null ? 0.50 : 0.67,
            visible = true,
            mass = 0,
            dynamicBody = false,
            collisionEnabled = false
          });
        }
        addOpenings(w.openings, w.assembly.thickness);
      }
    }
    if (services != null) ServiceRouteGeometry.add(services, records, (key, build) -> {
      final mesh = nextSections.get(key) ?? sectionCache.get(key) ?? build();
      nextSections.set(key, mesh);
      meshes.set(key, mesh);
    });
    // Publish the cache only after the scene transaction has succeeded.
    final priorFrame = framing;
    framing = connected;
    try {
      for (bench in workbenches.all()) if (bench is ArchitectureWorkbenchAdapter)
        bench.workbench.project(this, records);
      if (scene != null) scene.replaceGeneratedGeometry(records, meshes);
    } catch (error:Exception) {
      framing = priorFrame;
      throw error;
    }
    previous = keys;
    cache = next;
    sectionCache = nextSections;
    tessellations = rebuilt;
    return {records: records, meshes: meshes};
  }

  /** Clear retained Manifold fast-preview caches (e.g. on document reload or close). */
  public function clearFastPreviewCache():Void {
    previewCache.clear();
    previewMeshes.clear();
    lastPreviewStats = null;
  }

  function fastPreviewMeshOf(entry:PreviewMeshEntry, id:String):CachedMesh {
    final existing = previewMeshes.get(id);
    if (existing != null && existing.contentKey == entry.contentKey) return existing.cached;
    final low = entry.bounds.get_min();
    final high = entry.bounds.get_max();
    final center = [
      (low.get_x() + high.get_x()) * 0.5,
      (low.get_y() + high.get_y()) * 0.5,
      (low.get_z() + high.get_z()) * 0.5
    ];
    final key = 'archkit:preview:$previewRevision:$id';
    final cached:CachedMesh = {
      key: key,
      mesh: CadSceneGeometry.fromFastPreviewMesh(entry.mesh, entry.bounds, entry.watertight, center),
      center: center,
      size: [
        Math.max(CadSceneGeometry.MIN_SCENE_SIZE,
          (high.get_x() - low.get_x()) * CadSceneGeometry.METRES_PER_MILLIMETRE),
        Math.max(CadSceneGeometry.MIN_SCENE_SIZE,
          (high.get_y() - low.get_y()) * CadSceneGeometry.METRES_PER_MILLIMETRE),
        Math.max(CadSceneGeometry.MIN_SCENE_SIZE, (high.get_z() - low.get_z()) * CadSceneGeometry.METRES_PER_MILLIMETRE)
      ]
    };
    previewMeshes.set(id, {contentKey: entry.contentKey, cached: cached});
    return cached;
  }

  /**
   * Project a candidate `Building` directly into `EditorScene` using Manifold fast-preview meshes
   * (zero OCCT `LiveModel.apply` or OCCT tessellation during interactive drags). Call `prepare(...)`
   * on drag release or commit to swap back to authoritative exact OCCT B-Rep geometry.
   */
  public function prepareFastPreview(building:Building, ?scene:EditorScene,
      ?services:archkit.ServiceLayout.ServiceRoutes, ?fallbackLive:LiveModel,
      circularSegments:Int = 0):{
        records:Array<SceneObjectData>,
        meshes:Map<String, GeometryData>,
        stats:FastPreviewStats
      } {
    final model = FastPreviewModel.build(building, previewCache, fallbackLive, circularSegments, true);
    final records:Array<SceneObjectData> = [];
    final meshes = new Map<String, GeometryData>();
    final nextSections = new Map<String, GeometryData>();
    final usedPreviewIds = new Map<String, Bool>();
    previewRevision++;

    function pushEntry(id:String, label:String, color:Int, entry:Null<PreviewMeshEntry>,
        visible:Bool = true):Bool {
      if (entry == null) return false;
      final item = fastPreviewMeshOf(entry, id);
      usedPreviewIds.set(id, true);
      meshes.set(item.key, item.mesh);
      records.push(new SceneObjectData {
        id = "hxon:" + id,
        label,
        type = "cad-preview",
        meshSnapshot = item.key,
        x = item.center[0] * CadSceneGeometry.METRES_PER_MILLIMETRE,
        y = item.center[1] * CadSceneGeometry.METRES_PER_MILLIMETRE,
        z = item.center[2] * CadSceneGeometry.METRES_PER_MILLIMETRE,
        width = item.size[0],
        height = item.size[1],
        depth = item.size[2],
        red = ((color >> 16) & 255) / 255,
        green = ((color >> 8) & 255) / 255,
        blue = (color & 255) / 255,
        visible,
        mass = 0.0,
        dynamicBody = false,
        collisionEnabled = false
      });
      return true;
    }

    function addPreview(id:String, label:String, color:Int, visible:Bool = true):Bool {
      return pushEntry(id, label, color, model.get(id), visible);
    }

    final site = building.terrain;
    if (site != null) {
      final soil = building.earthworks?.soil;
      if (soil == null || soil.faces.length > 0) {
        final item = buildTerrainMesh('archkit:preview:$previewRevision:site', site, building.earthworks, false);
        meshes.set(item.key, item.mesh);
        records.push(new SceneObjectData {
          id = "hxon:" + site.id,
          label = building.earthworks?.label() ?? "Existing terrain",
          type = "cad-preview",
          meshSnapshot = item.key,
          x = item.center[0] / 1000,
          y = item.center[1] / 1000,
          z = item.center[2] / 1000,
          width = item.size[0],
          height = item.size[1],
          depth = item.size[2],
          red = 0.51,
          green = 0.64,
          blue = 0.39,
          visible = true,
          mass = 0.0,
          dynamicBody = false,
          collisionEnabled = false
        });
      }
      final formation = building.earthworks;
      if (formation != null && formation.wallFaces.length > 0) {
        final wall = buildTerrainMesh('archkit:preview:$previewRevision:retaining', site, formation, true);
        meshes.set(wall.key, wall.mesh);
        records.push(new SceneObjectData {
          id = "hxon:" + site.id + ":derived:retaining",
          label = "Retaining walls",
          type = "cad-preview",
          meshSnapshot = wall.key,
          x = wall.center[0] / 1000,
          y = wall.center[1] / 1000,
          z = wall.center[2] / 1000,
          width = wall.size[0],
          height = wall.size[1],
          depth = wall.size[2],
          red = 0.41,
          green = 0.46,
          blue = 0.53,
          visible = true,
          mass = 0.0,
          dynamicBody = false,
          collisionEnabled = false
        });
      }
    }

    for (s in building.stairs) for (group in s.groups) {
      final finishMat = s.spec.railing.railMaterial;
      final label = group == "" ? "stair" : group == ":derived:glass" ? "glass panels"
        : group == ":derived:timber" ? "timber balusters" : finishMat + " railing";
      final color = group == "" ? 0xbb8651 : group == ":derived:glass" ? 0x9bcfd9
        : group == ":derived:timber" || finishMat == "timber" ? 0x905738 : finishMat == "steel" ? 0x455664 : 0xbec9d1;
      if (addPreview(s.spec.id + group, s.spec.label + " / " + label, color) && group == ":derived:rail"
        && (finishMat == "steel" || finishMat == "aluminium"))
        records[records.length - 1].appearance = materia.project.Appearance.Appearances.preset(finishMat == "steel"
          ? "machined-steel" : finishMat);
    }

    for (r in building.roofs) {
      _ = addPreview(r.spec.id, r.spec.label + " / roof", finish(r.spec.assembly, true, 0x526b80), !r.spec.framed());
      for (part in r.trim) {
        final material = part.layer.definition;
        final glass = part.id.endsWith(":derived:glass");
        final fallback = if (glass) 0x8acde2 else if (part.id.endsWith(":derived:roof")) finish(r.spec.assembly, true,
          0x526b80)
          else if (part.id.endsWith(":derived:flashing")) 0x92a2ad
          else if (r.spec.penetrations.exists(p -> p.kind == "chimney"
          && (part.id == p.id || part.id == p.id + ":derived:cap")))
          (part.id.endsWith(":derived:cap") ? 0xbeb9af : 0xb47458)
          else if (r.spec.dormers.exists(d -> d.id == part.id)) 0xd5c8b3
          else if (part.label == "Parapet") 0xd4c9b8
          else if (part.label == "Fascia") 0x855539 else if (part.label == "Soffit") 0xe9dfca else 0x536675;
        final tint = material == null ? fallback : materialkit.MaterialProperties.rgb(material);
        if (addPreview(part.id, r.spec.label + " / " + part.label, tint) && glass)
          records[records.length - 1].appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
      }
    }

    for (pad in building.pads) _ = addPreview(pad.id, pad.column.label + " / pad footing", 0x969da4);
    final raft = building.raft;
    if (raft != null) _ = addPreview(raft.id, "Raft foundation", 0x969da4);
    final strip = building.foundation;
    if (strip != null) _ = addPreview(strip.id, "Strip foundation", 0x969da4);
    for (b in building.beams) _ = addPreview(b.spec.id, b.spec.label + " / beam", 0x55798b);
    for (c in building.columns) _ = addPreview(c.id, c.label + " / column", 0xb47c50);

    for (l in building.storeys) {
      function addPreviewOpenings(openings:Array<bimkit.core.Opening>):Void {
        for (o in openings) {
          final label = l.label + " / " + o.label + " " + o.kind;
          final infillEntry = model.openingPart(o.id, FastPreviewModel.PART_INFILL) ?? model.get(o.id);
          if (o.kind == "window") {
            if (pushEntry(o.id, label, OpeningFields.tint(o.materials?.panel, 0x93c6dc), infillEntry, true))
              records[records.length - 1].appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
          } else {
            _ = pushEntry(o.id, label, OpeningFields.tint(o.materials?.panel, 0xb06c39), infillEntry, true);
          }
          final trimEntry = model.openingPart(o.id, FastPreviewModel.PART_TRIM);
          if (trimEntry != null) {
            final trim = o.lintelHeight == 0 ? "sill" : o.sillThickness == 0 ? "lintel" : "sill and lintel";
            _ = pushEntry(o.id + ":derived:trim", label + " / " + trim, OpeningFields.tint(o.materials?.trim, 0xaaa79f),
              trimEntry, true);
          }
          function finishedPart(partName:String, bucketName:String, finishName:String,
              material:Null<materialkit.MaterialDef>):Void {
            final partEntry = model.openingPart(o.id, bucketName);
            if (partEntry == null) return;
            final tint = OpeningFields.finish(material, finishName);
            if (pushEntry(o.id + ":derived:" + partName, label + " / " + partName, tint, partEntry, true)
              && material == null && finishName != "timber")
              records[records.length - 1].appearance =
                materia.project.Appearance.Appearances.preset(finishName == "aluminium" ? "aluminium" : "painted");
          }
          finishedPart("frame", FastPreviewModel.PART_FRAME, o.frameFinish, o.materials?.frame);
          final joinery = o.trim;
          if (joinery != null) {
            finishedPart("casing", FastPreviewModel.PART_CASING, joinery.finish, o.materials?.casing);
            if (joinery.threshold != "none")
              finishedPart("threshold", FastPreviewModel.PART_THRESHOLD, joinery.thresholdFinish,
                o.materials?.threshold);
          }
        }
      }

      for (part in building.polygonParts(l)) {
        final deck = l.decks.find(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"));
        if (deck != null) {
          final glass = part.id.contains(":derived:guard-glass-");
          final frame = deck.framed() && part.id.contains(":derived:guard-");
          if (addPreview(part.id, l.label + " / " + part.label, glass ? 0x9bcfd9 : frame ? 0x455664
            : finish(part.assembly, true, part.id == deck.id ? 0xb6b8b8 : 0xd4d0c8)) && glass)
            records[records.length - 1].appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
          continue;
        }
        final ceiling = part.id.contains(":derived:ceiling-");
        _ = addPreview(part.id, l.label + " / " + part.label,
          part.floor ? finish(part.assembly, !ceiling, ceiling ? 0xeeeae0 : 0x91a7ac) : 0xdacdb9);
        addPreviewOpenings(part.openings);
      }

      final names = new archkit.RoomNames(l);
      for (panel in l.horizontalPanels()) {
        final suffix = panel.space.parts.length > 1 ? " #" + panel.part.id : "";
        if (panel.ceiling == null)
          _ = addPreview(panel.id, l.label + " / " + names.label(panel.space) + " floor" + suffix,
            finish(panel.assembly, true, 0x91a7ac), panel.floorProfile == "");
      }

      for (w in l.walls) {
        _ = addPreview(w.id, l.label + " / " + w.label,
          finish(w.assembly, false, w.neighbor == "" ? 0xeadcc5 : 0xb9cbbb), true);
        for (provider in additiveWallContributions) {
          for (item in provider.resolve(w, l)) {
            final along = item.along + item.width * 0.5;
            records.push(new SceneObjectData {
              id = "hxon:" + w.id + ":derived:" + item.id,
              label = w.label + " / " + item.label,
              type = "rectangle",
              meshSnapshot = null,
              x = (w.vertical ? w.x - item.offset : w.left() + along) / 1000,
              y = (w.vertical ? w.bottom() + along : w.y + item.offset) / 1000,
              z = (l.elevation + item.base + item.height * 0.5) / 1000,
              width = (w.vertical ? item.depth : item.width) / 1000,
              height = (w.vertical ? item.width : item.depth) / 1000,
              depth = item.height / 1000,
              red = 0.78,
              green = 0.66,
              blue = 0.50,
              visible = true,
              mass = 0,
              dynamicBody = false,
              collisionEnabled = false
            });
          }
        }
        addPreviewOpenings(w.openings);
      }
    }

    if (services != null) ServiceRouteGeometry.add(services, records, (key, build) -> {
      final mesh = nextSections.get(key) ?? sectionCache.get(key) ?? build();
      nextSections.set(key, mesh);
      meshes.set(key, mesh);
    });

    final staleIds:Array<String> = [];
    for (id in previewMeshes.keys()) if (!usedPreviewIds.exists(id)) staleIds.push(id);
    for (id in staleIds) previewMeshes.remove(id);

    for (bench in workbenches.all()) if (bench is ArchitectureWorkbenchAdapter)
      bench.workbench.project(this, records);
    if (scene != null) scene.replaceGeneratedGeometry(records, meshes);
    lastPreviewStats = model.stats;
    return {records: records, meshes: meshes, stats: model.stats};
  }
}
