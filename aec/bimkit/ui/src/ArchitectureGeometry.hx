package bimkit.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.WorkbenchRegistry;
import archkit.BuildingSceneMesh;
import archkit.BuildingSceneStyle;
import archkit.BuildingSceneStyle.BuildingAppearanceKind;
import bimkit.core.Building;
import bimkit.core.WallContribution;
import bimkit.geometry.FastPreviewModel;
import bimkit.geometry.FastPreviewModel.FastPreviewCache;
import bimkit.geometry.FastPreviewModel.FastPreviewStats;
import bimkit.geometry.FastPreviewModel.PreviewMeshEntry;
import bimkit.geometry.GeometryIndex;
import bimkit.geometry.LiveModel;
import bimkit.ui.ArchitectureWorkbenchHooks.ArchitectureProjector;
import cabinetrykit.BaseCabinets;
import cadkit.modeling.Plane;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.scene.CadSceneGeometry;
import cadkit.scene.CadSceneGeometry.CenteredSceneMesh;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.SteelFraming;
import framingkit.WallSheathing;
import framingkit.geometry.AnchorGeometry;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.JointGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.PurlinGeometry;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;

typedef TerrainRecordSpec = {
  final meshPrefix:String;
  final terrainId:String;
  final terrainLabel:String;
  final retainingId:String;
  final retainingLabel:String;
}

class ArchitectureGeometry {
  static final wallContributions:ReadonlyMap<String, WallContribution> = [SteelFraming.ID => SteelFraming()];
  static final additiveWallContributions:ReadonlyArray<WallContribution> = [BaseCabinets()];
  var cache = Map<String, CenteredSceneMesh>();
  final previewCache:FastPreviewCache;
  var previewMeshes = new Map<String, {final contentKey:String;
  final cached:CenteredSceneMesh;
  }>();
  var previewRevision = 0;
  public private(set) var lastPreviewStats:Null<FastPreviewStats> = null;
  public var detailedWall:Null<String>;
  public private(set) var framing:Null<framingkit.ResolvedFraming>;
  var sectionCache = Map<String, GeometryData>();
  var previous:Null<GeometryIndex>;
  var revision = 0;
  public private(set) var tessellations:Int = 0;

  public function new(final workbenches:WorkbenchRegistry, ?previewCache:FastPreviewCache) {
    this.previewCache = previewCache ?? FastPreviewCache();
  }

  public static function roofSteelId(steel:framingkit.PurlinRoof, part:framingkit.PurlinRoof.RoofSteelPart):String
    return "hxon:" + steel.roof.spec.id + ":derived:steel/" + part.id;

  public static function serviceSteelId(frame:framingkit.ServiceFrameSteel,
      part:framingkit.PurlinRoof.RoofSteelPart):String return "hxon:" + frame.spec.id + ":derived:steel/" + part.id;

  public static function sourceId(sceneId:String):String return BuildingSceneStyle.sourceId(sceneId);

  static function afterHost(id:String, host:String):String {
    final rest = id.removePrefix(host);
    return rest == "" ? "" : rest.slice(rest.indexAfter(rest.startIndex()));
  }

  function placed(live:LiveModel, id:String, shared:Null<CenteredSceneMesh>, opening:Null<bimkit.core.Opening>,
      casingCount:Int):CenteredSceneMesh {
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
    var first = 0;
    var last = casing;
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

  function meshOf(shape:cadkit.Shape, id:String, shared:Null<CenteredSceneMesh>):CenteredSceneMesh {
    // Geometry is centered in local coordinates. Each instance retains its own world placement.
    if (shared != null) {
      return {
        key: shared.key,
        mesh: shared.mesh,
        center: CadSceneGeometry.boundsFrame(shape.bounds()).center,
        size: shared.size
      };
    }
    return CadSceneGeometry.centeredShape(shape, "archkit:" + revision + ":" + id, 0.5, 0.75);
  }

  // The scene has one tint per selectable host. Use its outermost finish.
  static function finish(assembly:Null<bimkit.core.Assembly>, top:Bool, fallback:Int):Int {
    return BuildingSceneStyle.assemblyFinishRgb(assembly, top, fallback);
  }

  static function applyAppearance(record:SceneObjectData, kind:BuildingAppearanceKind):Void {
    switch kind {
      case None:
      case WindowGlass:
        record.appearance = {finish: "window-glass", metallic: 0.0, roughness: 0.12};
      case Aluminium:
        record.appearance = materia.project.Appearance.Appearances.preset("aluminium");
      case Painted:
        record.appearance = materia.project.Appearance.Appearances.preset("painted");
      case MachinedSteel:
        record.appearance = materia.project.Appearance.Appearances.preset("machined-steel");
    }
  }

  public static function buildTerrainMesh(key:String, site:terrainkit.Terrain, work:Null<terrainkit.Earthworks>,
      walls:Bool = false):CenteredSceneMesh {
    final tri = BuildingSceneMesh.terrain(site, work, walls);
    return {
      key: key,
      mesh: ServiceRouteGeometry.toGeometryData(tri),
      center: tri.center,
      size: [tri.size[0] / 1000.0, tri.size[1] / 1000.0, (tri.size[2] / 1000.0).max(0.001)]
    };
  }

  /** Project terrain soil and optional retaining walls into `records` and `meshes`. */
  public static function appendTerrainRecords(site:terrainkit.Terrain, work:Null<terrainkit.Earthworks>,
      spec:TerrainRecordSpec, records:Array<SceneObjectData>, meshes:Map<String, GeometryData>):Void {
    final soil = work?.soil;
    if (soil == null || soil.faces.length > 0) {
      final item = buildTerrainMesh(spec.meshPrefix + ":site", site, work, false);
      meshes.set(item.key, item.mesh);
      records.push(CadSceneGeometry.meshRecord(spec.terrainId, spec.terrainLabel, item, {
        red: 0.51,
        green: 0.64,
        blue: 0.39
      }));
    }
    if (work != null && work.wallFaces.length > 0) {
      final wall = buildTerrainMesh(spec.meshPrefix + ":retaining", site, work, true);
      meshes.set(wall.key, wall.mesh);
      records.push(CadSceneGeometry.meshRecord(spec.retainingId, spec.retainingLabel, wall, {
        red: 0.41,
        green: 0.46,
        blue: 0.53
      }));
    }
  }

  /** `services` are the routes to show with the building, if any. */
  public function prepare(live:LiveModel, building:Building, ?scene:SceneSurface,
      ?services:archkit.ServiceLayout.ServiceRoutes):{
        records:Array<SceneObjectData>,
        meshes:Map<String, GeometryData>
      } {
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final nextSections = Map<String, GeometryData>();
    final keys = GeometryIndex(building);
    final next = Map<String, CenteredSceneMesh>();
    final prototypes = Map<String, CenteredSceneMesh>();
    // Seed from surviving instances so source order and deletion of the first
    // occurrence cannot change the resource used by the rest of the group.
    final prior = previous;
    if (prior != null) {
      for (id => old in cache) {
        final key = keys.prototype(id);
        if (key != null && keys.same(prior, id)) prototypes.set(key, old);
      }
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
      records.push(CadSceneGeometry.tintedMeshRecord("hxon:" + id, label, item, color, visible));
    }
    final site = building.terrain;
    if (site != null) {
      appendTerrainRecords(site, building.earthworks, {
        meshPrefix: 'archkit:$revision',
        terrainId: "hxon:" + site.id,
        terrainLabel: building.earthworks?.label() ?? "Existing terrain",
        retainingId: "hxon:" + site.id + ":derived:retaining",
        retainingLabel: "Retaining walls"
      }, records, meshes);
    }
    for (s in building.stairs) {
      for (group in s.groups) {
        final spec = BuildingSceneStyle.stairGroupSpec(s, group);
        add(spec.id, spec.label, spec.color, spec.visible);
        applyAppearance(records[records.length - 1], spec.appearance);
      }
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
      return if (section == null) null else (if (floor) "floor-section:" else "wall-section:") + [
        item.width, item.height, item.depth, section.thickness, section.lip,
        (if (section.horizontal) 1 else 0), (if (section.flipped) 1 else 0), (if (vertical) 1 else 0)
      ].join("/") + featureKey;
    }
    final connected = framingkit.ResolvedFraming.connected(building)
      ? framingkit.ResolvedFraming(building) : null;
    for (r in building.roofs) {
      add(r.spec.id, r.spec.label + " / roof", finish(r.spec.assembly, true, 0x526b80), !r.spec.framed());
      for (part in r.trim) {
        final spec = BuildingSceneStyle.roofTrimSpec(r, part);
        add(spec.id, spec.label, spec.color, spec.visible);
        applyAppearance(records[records.length - 1], spec.appearance);
      }
      if (connected != null) {
        for (unit in connected.cassettes) {
          if (unit.roof.spec.id == r.spec.id) {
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
              records.push(CadSceneGeometry.staticRecordMm({
                id: "hxon:" + r.spec.id + ":derived:" + prefix + id,
                label: r.spec.label + " / Cassette " + unit.index + " / " + label,
                type: "cad-preview",
                xMm: center.x,
                yMm: center.y,
                zMm: center.z,
                widthMm: size.x,
                heightMm: size.y,
                depthMm: size.z,
                red: eps ? 0.90 : 0.53,
                green: eps ? 0.87 : 0.62,
                blue: eps ? 0.79 : 0.67,
                meshSnapshot: key
              }));
            }
            for (entry in unit.schedule) {
              final m = entry.member, item = m.component;
              final key = sectionKey(item, entry, false, false) ?? throw Exception("Missing cassette section");
              show(item.id, item.label, orientation + m.role + "/" + key + "/" + m.braceRise,
                unit.point(m.centerX(), item.offset, m.centerZ() - r.spec.thickness),
                CassetteGeometry.size(unit, m.extentX(), item.depth, m.extentZ()),
                MachinedProfile.placementFor(m, false),
                () -> MachinedProfile.forMember(entry), false);
            }
            for (pin in unit.rivets) {
              final name = afterHost(pin.id, unit.id);
              show(name, "Rivet " + name, orientation + pin.key() + "/" + pin.dy + "/" + pin.dz,
                unit.point(pin.x, pin.y, pin.z - r.spec.thickness), cadkit.modeling.Vector(9, 12, 12),
                CassetteGeometry.rivetAxes(pin), () -> CassetteGeometry.rivet(pin), false);
            }
            for (p in unit.panels) {
              show("eps/" + p.index, "EPS " + p.index,
                orientation + "eps/" + [p.length, p.width, p.low, p.high].join("/"),
                unit.point(p.x + p.length / 2, p.y + p.width / 2, p.high / 2),
                CassetteGeometry.size(unit, p.length, p.width, p.high), Plane.XY(),
                () -> CassetteGeometry.insulation(p),
                true);
            }
          }
        }
      }
    }
    function showSteel(id:String, owner:String, p:framingkit.PurlinRoof.RoofSteelPart):Void {
      final o = p.origin;
      final along = p.along;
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
      final shape = solid.shape;
      final frame = CadSceneGeometry.boundsFrame(shape.bounds());
      final mesh = sectionCache.get(key) ?? CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape, frame.center);
      nextSections.set(key, mesh);
      meshes.set(key, mesh);
      records.push(CadSceneGeometry.meshRecord(id, owner + " / " + p.label + " / " + p.section.profile,
        {key: key, mesh: mesh, center: frame.center, size: frame.size}, {red: 0.53, green: 0.62, blue: 0.67}));
    }
    if (connected != null) {
      for (steel in connected.purlins) {
        for (p in steel.parts)
          showSteel(roofSteelId(steel, p), steel.roof.spec.label, p);
      }
      for (frame in connected.serviceFrames) {
        for (p in frame.parts)
          showSteel(serviceSteelId(frame, p), frame.spec.label, p);
      }
    }
    for (pad in building.pads) {
      add(pad.id, pad.column.label + " / pad footing", 0x969da4,
        connected == null || !connected.dowels.exists(p -> p.target == pad.id));
    }
    final raft = building.raft;
    if (raft != null) add(raft.id, "Raft foundation", 0x969da4);
    final strip = building.foundation;
    if (strip != null) add(strip.id, "Strip foundation", 0x969da4);
    final direct = connected?.foundationSupport;
    if (connected != null && direct != null) {
      final supportId = direct.id;
      final holes = connected.anchors.filter(a -> a.supportId == supportId);
      if (holes.length > 0) {
        final host = records.find(r -> r.id == "hxon:" + supportId) ?? throw Exception("Missing concrete host");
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
    for (b in building.beams) {
      add(b.spec.id, b.spec.label + " / beam", 0x55798b,
        connected == null || !connected.bearings.exists(a -> a.beam() && a.spec.target == b.spec.id));
    }
    for (c in building.columns) {
      add(c.id, c.label + " / column", 0xb47c50,
        connected == null || !connected.dowels.exists(p -> p.touches(c.id)));
    }
    for (l in building.storeys) {
      function addOpenings(openings:Array<bimkit.core.Opening>, depth:Float):Void {
        for (o in openings) {
          for (spec in BuildingSceneStyle.openingPartSpecs(l.label, o, depth)) {
            add(spec.id, spec.label, spec.color, true, o, spec.casingCount);
            applyAppearance(records[records.length - 1], spec.appearance);
          }
        }
      }
      for (part in building.polygonParts(l)) {
        final spec = BuildingSceneStyle.polygonPartSpec(l, part);
        add(spec.id, spec.label, spec.color, spec.visible);
        applyAppearance(records[records.length - 1], spec.appearance);
        if (!l.decks.exists(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"))) {
          addOpenings(part.openings, part.depth);
        }
      }
      final names = archkit.RoomNames(l);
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
        records.push(CadSceneGeometry.staticRecordMm({
          id: id,
          label: label,
          type: "cad-preview",
          xMm: x,
          yMm: y,
          zMm: z,
          widthMm: width,
          heightMm: depth,
          depthMm: height,
          red: 0.54,
          green: 0.62,
          blue: 0.67,
          meshSnapshot: key
        }));
      }
      for (b in building.serviceBoxes) {
        if (b.level == l.id) {
          baseMesh("hxon:" + b.id, b.label, "service-box/" + [b.width, b.depth, b.height].join("/"),
            () -> JointGeometry.drilled(bimkit.core.PadFooting.ConcreteBox(0, 0, 0, b.width, b.depth, b.height),
            []),
            b.x, b.y, b.z, b.width, b.depth, b.height);
        }
      }
      if (connected != null) {
        for (a in connected.anchors) {
          if (a.run.storey.id == l.id) {
            final size = a.concrete() ? 24 : 9;
            baseMesh("hxon:" + a.run.wall.id + ":derived:" + afterHost(a.id, a.run.wall.id), a.description(),
              a.key(),
              () -> AnchorGeometry.hardware(a), a.x, a.y, l.elevation, size, size, a.grip() + (a.concrete() ? 10 : 3));
          }
        }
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
        for (c in building.columns) {
          if (c.base == l.id) body(c.id, "Drilled column", JointGeometry.column(c), 0);
        }
        for (pad in building.pads) {
          if (pad.column.base == l.id) {
            for (i in 0...pad.parts.length) body(pad.id, "Drilled footing", pad.parts[i], i);
          }
        }
        for (p in connected.dowels) {
          if (building.columns.exists(c -> c.id == p.host && c.base == l.id)
            || building.beams.exists(b -> b.spec.id == p.host && b.spec.level == l.id)) {
            baseMesh("hxon:" + p.host + ":derived:" + afterHost(p.id, p.host), framingkit.ConcreteJoint.label,
              "dowel/" + p.axis, () -> JointGeometry.dowel(p), p.x, p.y, p.z,
              p.axis == "x" ? 200 : 16, p.axis == "y" ? 200 : 16, p.axis == "z" ? 200 : 16);
          }
        }
      }
      if (connected != null) {
        for (b in building.beams) {
          if (b.spec.level == l.id) {
            final fixings = connected.bearings.filter(a -> a.beam() && a.spec.target == b.spec.id);
            if (fixings.length == 0) continue;
            final joints = connected.dowels.filter(p -> p.host == b.spec.id);
            final key = "bearing-beam/" + [for (p in joints) p.key()].join(";") + "/" + [
              b.sizeX(),
              b.sizeY(),
              b.spec.depth
            ].join("/") + "/" + [for (a in fixings)(a.x - b.left) + "/" + (a.y - b.south)].join(";");
            baseMesh("hxon:" + b.spec.id + ":derived:drilled", "Drilled beam", key,
              () -> JointGeometry.drilled(JointGeometry.bounds(b), joints, b, fixings),
              b.left, b.south, b.bottom, b.sizeX(), b.sizeY(), b.spec.depth);
          }
        }
      }
      for (panel in l.horizontalPanels()) {
        final suffix = panel.space.parts.length > 1 ? " #" + panel.part.id : "";
        final anchors = connected == null ? [] : connected.anchors.filter(a -> a.supportId == panel.id);
        final concrete = anchors.length > 0 && anchors[0].concrete();
        if (panel.ceiling == null) {
          add(panel.id, l.label + " / " + names.label(panel.space) + " floor" + suffix,
            finish(panel.assembly, true, 0x91a7ac), panel.floorProfile == "" && !concrete);
        }
        final p = panel.part;
        if (concrete) {
          final key = "foundation/" + [p.width, p.depth,
            panel.thickness].join("/") + "/" + [for (a in anchors)(a.x - p.x) + "/" + (a.y - p.y)].join(";");
          baseMesh("hxon:" + panel.id + ":derived:foundation", "Drilled slab", key,
            () -> AnchorGeometry.drilled(panel, anchors),
            p.x, p.y, panel.base(l.elevation), p.width, p.depth, panel.thickness);
        }
        final resolvedFloor = connected?.floors?.find(f -> f.panel.id == panel.id);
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
          for (a in bolts) {
            baseMesh("hxon:" + panel.id + ":derived:" + afterHost(a.id, panel.id),
              a.description(),
              a.key(),
              () -> AnchorGeometry.floorBolt(a), p.x + a.x, p.y + a.y, bearing, 30, 30, a.grip() + 10);
          }
        }
        if (connected != null) {
          for (a in connected.bearings) {
            if (a.spec.frame == panel.id) {
              baseMesh("hxon:" + panel.id + ":derived:" + afterHost(a.id, panel.id), a.description(), a.key(),
                () -> AnchorGeometry.bearing(a), a.x, a.y, a.z, 24, 24, a.grip() + 24);
            }
          }
        }
        if (resolvedFloor != null) {
          for (pin in resolvedFloor.rivets) {
            baseMesh("hxon:" + panel.id + ":derived:" + afterHost(pin.id, panel.id),
              if (pin.secondHost != "") "Bay rivet" else if (pin.recessed) "Flange rivet" else "Lattice rivet",
              "floor/" + panel.turned + "/" + pin.dx + "/" + pin.key() + "/" + pin.dy + "/" + pin.dz, () -> {
                final stock = CassetteGeometry.rivet(pin);
                defer stock.close();
                final axes = CassetteGeometry.rivetAxes(pin);
                return stock.placed((panel.turned
                  ? framingkit.geometry.HorizontalPlacement.axes(axes) : axes).location());
              }, p.x + panel.planX(pin.x, pin.y), p.y + panel.planY(pin.x, pin.y), panel.base(l.elevation) + pin.z, 9,
                pin.grip() + 3, 9);
          }
        }
        if (resolvedFloor != null) {
          for (piece in resolvedFloor.finishes) {
            final c = piece.component;
            final wool = piece.face == "insulation";
            records.push(CadSceneGeometry.staticRecordMm({
              id: "hxon:" + panel.id + ":derived:" + c.id,
              label: panel.space.label + " / " + piece.material,
              type: "rectangle",
              xMm: p.x + panel.planX(c.along + c.width / 2, c.base + c.height / 2),
              yMm: p.y + panel.planY(c.along + c.width / 2, c.base + c.height / 2),
              zMm: panel.base(l.elevation) + c.offset,
              widthMm: panel.turned ? c.height : c.width,
              heightMm: panel.turned ? c.width : c.height,
              depthMm: c.depth,
              red: wool ? 0.79 : 0.91,
              green: wool ? 0.69 : 0.88,
              blue: wool ? 0.43 : 0.82
            }));
          }
        }
        final floorSchedule = resolvedFloor == null ? framingkit.FloorFraming.machining(panel) : resolvedFloor.schedule;
        for (entry in floorSchedule) {
          final item = entry.member.component;
          final member = entry.member;
          final lattice = member.lattice;
          final key = (sectionKey(item, entry, false, true) ?? throw Exception("Missing floor section"))
            + (lattice ? ":lattice:" + member.braceRise : "") + (panel.turned ? ":x-span" : "");
          if (!nextSections.exists(key)) {
            final mesh = sectionCache.get(key) ?? WallSectionMesh.machined(entry, false, panel.turned);
            nextSections.set(key, mesh);
            meshes.set(key, mesh);
          }
          records.push(CadSceneGeometry.staticRecordMm({
            id: "hxon:" + panel.id + ":derived:" + item.id,
            label: panel.space.label + " / " + item.label,
            type: "cad-preview",
            xMm: panel.part.x + panel.planX(member.centerX(), lattice ? item.offset : item.base + item.height / 2),
            yMm: panel.part.y + panel.planY(member.centerX(), lattice ? item.offset : item.base + item.height / 2),
            zMm: panel.base(l.elevation) + (lattice ? member.centerZ() : item.depth / 2),
            widthMm: panel.turned ? item.height : member.extentX(),
            heightMm: if (panel.turned) member.extentX() else if (lattice) item.depth else item.height,
            depthMm: lattice ? member.extentZ() : item.depth,
            red: 0.53,
            green: 0.62,
            blue: 0.67,
            meshSnapshot: key
          }));
        }
      }
      var sheathingNetwork:Null<bimkit.core.WallNetwork> = null;
      for (w in l.walls) {
        final contribution = wallContributions.get(w.assembly.wallContribution);
        add(w.id, l.label + " / " + w.label, finish(w.assembly, false, w.neighbor == "" ? 0xeadcc5 : 0xb9cbbb),
          contribution == null);
        final showDetails = detailedWall == w.id && w.assembly.wallContribution == SteelFraming.ID;
        final run = connected?.walls?.find(row -> row.wall.id == w.id);
        if (run != null) {
          for (pin in run.rivets) {
            final axes = CassetteGeometry.rivetAxes(pin);
            function rotate(v:cadkit.modeling.Vector):cadkit.modeling.Vector
              return w.vertical ? cadkit.modeling.Vector(-v.y, v.x, v.z) : v;
            baseMesh("hxon:" + w.id + ":derived:" + afterHost(pin.id, w.id),
              if (pin.id.contains("/fastener/opening/")) "Opening rivet" else if (pin.first.startsWith("block/"))
              "Blocking rivet" else if (pin.first.startsWith("wall-strap/")) "Strap rivet" else if (pin.secondHost
              != "") "Wall junction rivet" else if (pin.dx == 0) "Flange rivet" else "Panel rivet",
              "wall/" + w.vertical + "/" + pin.dx + "/" + pin.dy + "/" + pin.dz + "/" + pin.key(), () -> {
                final stock = CassetteGeometry.rivet(pin);
                defer stock.close();
                return stock.placed(Plane(axes.origin, rotate(axes.xDirection), rotate(axes.normal)).location());
              }, w.vertical ? w.x - pin.y : w.left() + pin.x, w.vertical ? w.bottom() + pin.x : w.y + pin.y,
                l.elevation + pin.z, 9, 9, 9);
          }
        }
        final schedule = if (run != null) run.schedule else if (showDetails || w.machining != null
          || w.steelPreset != ""
          || w.steelRoofHead) SteelFraming.machining(w, l,
          head: framingkit.SteelRoofHead.resolve(building, w, l)) else null;
        final components = if (schedule != null) [for (entry in schedule) entry.member.component]
          else contribution == null ? [] : contribution.resolve(w, l);
        final panelMeshes = Map<String, String>();
        final skinColors = Map<String, Int>();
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
            skinColors.set(item.id, BuildingSceneStyle.sheathingColorRgb(piece.material, piece.source?.definition));
          }
        }
        for (provider in additiveWallContributions) {
          for (item in provider.resolve(w, l)) components.push(item);
        }
        final details = Map<String, MemberSchedule>();
        if (schedule != null) {
          for (entry in schedule) {
            final id = entry.member.component.id;
            // Nominal walls still need the seats and clearance for installed flange rivets.
            if (!showDetails && entry.member.trackSlope == 0 && entry.member.headSlope == 0
              && entry.operations.exists(op -> op.bore != null)
              && !entry.operations.exists(op -> op.kind == ConnectionHole)) {
              details.set(id, MemberSchedule(entry.member,
                entry.operations.filter(op -> op.bore != null || op.kind == Swage || op.kind == LipNotch)));
              continue;
            }
            if (entry.operations.exists(op -> op.bore != null) || entry.member.trackSlope != 0
              || entry.member.headSlope != 0
              || (showDetails && (entry.operations.exists(op -> op.kind == Chamfer || op.kind == ServiceHole)
              || w.openings.exists(o -> o.sill > 0 && (id == o.id + "/jamb-start" || id == o.id + "/jamb-end"
              || id == o.id + "/header" || id == o.id + "/sill"))))) {
              details.set(id, entry);
            }
          }
        }
        for (item in components) {
          final section = item.section;
          final detail = details.get(item.id);
          final meshKey = panelMeshes.get(item.id) ?? sectionKey(item, detail, w.vertical, false);
          if (meshKey != null && section != null && !nextSections.exists(meshKey)) {
            final mesh = sectionCache.get(meshKey) ?? (if (detail == null) WallSectionMesh.build(item, section,
              w.vertical) else WallSectionMesh.machined(detail, w.vertical));
            nextSections.set(meshKey, mesh);
            meshes.set(meshKey, mesh);
          }
          final box = BuildingSceneStyle.wallComponentPlacement(l.elevation, w, item);
          final color = skinColors.get(item.id);
          records.push(CadSceneGeometry.staticRecordMm({
            id: "hxon:" + w.id + ":derived:" + item.id,
            label: w.label + " / " + item.label,
            type: meshKey == null ? "rectangle" : "cad-preview",
            xMm: box.cx,
            yMm: box.cy,
            zMm: box.cz,
            widthMm: box.sx,
            heightMm: box.sy,
            depthMm: box.sz,
            red: if (color != null) BuildingSceneStyle.red(color) else if (section == null) 0.78 else 0.53,
            green: if (color != null) BuildingSceneStyle.green(color) else if (section == null) 0.66 else 0.62,
            blue: if (color != null) BuildingSceneStyle.blue(color) else if (section == null) 0.50 else 0.67,
            meshSnapshot: meshKey
          }));
        }
        addOpenings(w.openings, w.assembly.thickness);
      }
    }
    if (services != null) {
      ServiceRouteGeometry.add(services, records, (key, build) -> {
        final mesh = nextSections.get(key) ?? sectionCache.get(key) ?? build();
        nextSections.set(key, mesh);
        meshes.set(key, mesh);
      });
    }
    // Publish the cache only after the scene transaction has succeeded.
    final priorFrame = framing;
    framing = connected;
    try {
      for (bench in workbenches.all()) {
        if (bench is ArchitectureProjector) bench.projectArchitecture(this, records);
      }
      scene?.replaceGeneratedGeometry(records, meshes);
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

  function fastPreviewMeshOf(entry:PreviewMeshEntry, id:String):CenteredSceneMesh {
    final existing = previewMeshes.get(id);
    if (existing != null && existing.contentKey == entry.contentKey) return existing.cached;
    final cached = CadSceneGeometry.centeredFastPreviewMesh(entry.mesh, entry.bounds, entry.watertight,
      'archkit:preview:$previewRevision:$id');
    previewMeshes.set(id, {contentKey: entry.contentKey, cached: cached});
    return cached;
  }

  /**
   * Project a candidate `Building` directly into `SceneSurface` using Manifold fast-preview meshes
   * (zero OCCT `LiveModel.apply` or OCCT tessellation during interactive drags). Call `prepare(...)`
   * on drag release or commit to swap back to authoritative exact OCCT B-Rep geometry.
   */
  public function prepareFastPreview(building:Building, ?scene:SceneSurface,
      ?services:archkit.ServiceLayout.ServiceRoutes, ?fallbackLive:LiveModel,
      circularSegments:Int = 0, ?blueprintCache:CompiledBlueprintCache):{
        records:Array<SceneObjectData>,
        meshes:Map<String, GeometryData>,
        stats:FastPreviewStats
      } {
    final model = FastPreviewModel.build(building, previewCache, fallbackLive, circularSegments, true,
      blueprintCache);
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final nextSections = Map<String, GeometryData>();
    final usedPreviewIds = Map<String, Bool>();
    previewRevision++;

    function pushEntry(id:String, label:String, color:Int, entry:Null<PreviewMeshEntry>,
        visible:Bool = true):Bool {
      if (entry == null) return false;
      final item = fastPreviewMeshOf(entry, id);
      usedPreviewIds.set(id, true);
      meshes.set(item.key, item.mesh);
      records.push(CadSceneGeometry.tintedMeshRecord("hxon:" + id, label, item, color, visible));
      return true;
    }

    function addPreview(id:String, label:String, color:Int, visible:Bool = true):Bool {
      return pushEntry(id, label, color, model.get(id), visible);
    }

    final site = building.terrain;
    if (site != null) {
      appendTerrainRecords(site, building.earthworks, {
        meshPrefix: 'archkit:preview:$previewRevision',
        terrainId: "hxon:" + site.id,
        terrainLabel: building.earthworks?.label() ?? "Existing terrain",
        retainingId: "hxon:" + site.id + ":derived:retaining",
        retainingLabel: "Retaining walls"
      }, records, meshes);
    }

    for (s in building.stairs) {
      for (group in s.groups) {
        final spec = BuildingSceneStyle.stairGroupSpec(s, group);
        if (addPreview(spec.id, spec.label, spec.color, spec.visible)) {
          applyAppearance(records[records.length - 1], spec.appearance);
        }
      }
    }

    for (r in building.roofs) {
      _ = addPreview(r.spec.id, r.spec.label + " / roof", finish(r.spec.assembly, true, 0x526b80), !r.spec.framed());
      for (part in r.trim) {
        final spec = BuildingSceneStyle.roofTrimSpec(r, part);
        if (addPreview(spec.id, spec.label, spec.color, spec.visible)) {
          applyAppearance(records[records.length - 1], spec.appearance);
        }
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
      function addPreviewOpenings(openings:Array<bimkit.core.Opening>, depth:Float):Void {
        for (o in openings) {
          for (spec in BuildingSceneStyle.openingPartSpecs(l.label, o, depth)) {
            final entry = spec.bucket == BuildingSceneStyle.BUCKET_INFILL
              ? (model.openingPart(o.id, FastPreviewModel.PART_INFILL) ?? model.get(o.id))
              : model.openingPart(o.id, spec.bucket);
            if (pushEntry(spec.id, spec.label, spec.color, entry, true)) {
              applyAppearance(records[records.length - 1], spec.appearance);
            }
          }
        }
      }

      for (part in building.polygonParts(l)) {
        final spec = BuildingSceneStyle.polygonPartSpec(l, part);
        if (addPreview(spec.id, spec.label, spec.color, spec.visible)) {
          applyAppearance(records[records.length - 1], spec.appearance);
        }
        if (!l.decks.exists(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"))) {
          addPreviewOpenings(part.openings, part.depth);
        }
      }

      final names = archkit.RoomNames(l);
      for (panel in l.horizontalPanels()) {
        final suffix = panel.space.parts.length > 1 ? " #" + panel.part.id : "";
        if (panel.ceiling == null) {
          _ = addPreview(panel.id, l.label + " / " + names.label(panel.space) + " floor" + suffix,
            finish(panel.assembly, true, 0x91a7ac), panel.floorProfile == "");
        }
      }

      for (w in l.walls) {
        _ = addPreview(w.id, l.label + " / " + w.label,
          finish(w.assembly, false, w.neighbor == "" ? 0xeadcc5 : 0xb9cbbb), true);
        for (provider in additiveWallContributions) {
          for (item in provider.resolve(w, l)) {
            final box = BuildingSceneStyle.wallComponentPlacement(l.elevation, w, item);
            records.push(CadSceneGeometry.staticRecordMm({
              id: "hxon:" + w.id + ":derived:" + item.id,
              label: w.label + " / " + item.label,
              type: "rectangle",
              xMm: box.cx,
              yMm: box.cy,
              zMm: box.cz,
              widthMm: box.sx,
              heightMm: box.sy,
              depthMm: box.sz,
              red: 0.78,
              green: 0.66,
              blue: 0.50
            }));
          }
        }
        addPreviewOpenings(w.openings, w.assembly.thickness);
      }
    }

    if (services != null) {
      ServiceRouteGeometry.add(services, records, (key, build) -> {
        final mesh = nextSections.get(key) ?? sectionCache.get(key) ?? build();
        nextSections.set(key, mesh);
        meshes.set(key, mesh);
      });
    }
    for (k => v in nextSections) sectionCache.set(k, v);

    final staleIds:Array<String> = [];
    for (id in previewMeshes.keys()) {
      if (!usedPreviewIds.exists(id)) staleIds.push(id);
    }
    for (id in staleIds) previewMeshes.remove(id);

    for (bench in workbenches.all()) {
      if (bench is ArchitectureProjector) bench.projectArchitecture(this, records);
    }
    scene?.replaceGeneratedGeometry(records, meshes);
    lastPreviewStats = model.stats;
    return {records: records, meshes: meshes, stats: model.stats};
  }
}
