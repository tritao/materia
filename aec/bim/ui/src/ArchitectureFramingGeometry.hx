package materia.bim.ui;

import materia.arch.BuildingSceneStyle;
import materia.bim.core.Building;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution;
import materia.cad.modeling.Plane;
import materia.cad.scene.CadSceneGeometry;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import materia.framing.geometry.AnchorGeometry;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.JointGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.PurlinGeometry;
import materia.project.scene.SceneObjectData;
import nativekit.scene.GeometryData;

/** Shared mutable buffers passed into framing/hardware projection helpers during `ArchitectureGeometry.prepare`. */
internal typedef FramingSceneTarget = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
  final sectionCache:Map<String, GeometryData>;
  final nextSections:Map<String, GeometryData>;
}

/** The wall being framed, its owning storey and building, and how much of it to detail. */
internal typedef WallFramingRequest = {
  final building:Building;
  final storey:Storey;
  final wall:Wall;
  final detailedWall:Null<String>;
  final contribution:Null<WallContribution>;
}

/** Scene-record placement of a hardware or drilled mesh: origin and extents in mm. */
private struct MeshBox {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final width:Float;
  public final depth:Float;
  public final height:Float;
}

/**
 * OCCT framing, steel cassette, purlin, hardware anchor/dowel/bearing, floor joist, and wall sheathing
 * projection helpers extracted from `ArchitectureGeometry.prepare`.
 */
internal class ArchitectureFramingGeometry {
  public static function sectionKey(item:materia.bim.core.WallContribution.WallComponent, detail:Null<MemberSchedule>,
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

  public static function appendRoofCassettes(r:materia.bim.core.Roof, connected:materia.framing.ResolvedFraming,
      target:FramingSceneTarget):Void {
    for (unit in connected.cassettes) {
      if (unit.roof.spec.id != r.spec.id) continue;
      final prefix = "cassette/" + unit.index + "/";
      final orientation = prefix + r.spec.ridge + "/" + r.spec.pitch + "/";
      function show(id:String, label:String, key:String, center:materia.bim.core.RoofSurface.RoofVertex,
          size:materia.cad.modeling.Vector, plane:Plane, build:() -> materia.cad.modeling.Part, eps:Bool):Void {
        if (!target.nextSections.exists(key)) {
          var mesh = target.sectionCache.get(key);
          if (mesh == null) {
            final part = build();
            defer part.close();
            final placed = part.placed(CassetteGeometry.orient(unit, plane).location());
            defer placed.close();
            final shape = placed.shape;
            mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape, [0.0, 0.0, 0.0]);
          }
          target.nextSections.set(key, mesh);
          target.meshes.set(key, mesh);
        }
        target.records.push(CadSceneGeometry.staticRecordMm({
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
        final m = entry.member;
        final item = m.component;
        final key = sectionKey(item, entry, false, false) ?? throw Exception("Missing cassette section");
        show(item.id, item.label, orientation + m.role + "/" + key + "/" + m.braceRise,
          unit.point(m.centerX(), item.offset, m.centerZ() - r.spec.thickness),
          CassetteGeometry.size(unit, m.extentX(), item.depth, m.extentZ()),
          MachinedProfile.placementFor(m, false),
          () -> MachinedProfile.forMember(entry), false);
      }
      for (pin in unit.rivets) {
        final name = ArchitectureGeometry.afterHost(pin.id, unit.id);
        show(name, "Rivet " + name, orientation + pin.key() + "/" + pin.dy + "/" + pin.dz,
          unit.point(pin.x, pin.y, pin.z - r.spec.thickness), materia.cad.modeling.Vector(9, 12, 12),
          CassetteGeometry.rivetAxes(pin), () -> CassetteGeometry.rivet(pin), false);
      }
      for (p in unit.panels) {
        show("eps/" + p.index, "EPS " + p.index,
          orientation + "eps/" + [p.length, p.width, p.low, p.high].join("/"),
          unit.point(p.x + p.length / 2, p.y + p.width / 2, p.high / 2),
          CassetteGeometry.size(unit, p.length, p.width, p.high), Plane.XY(),
          () -> CassetteGeometry.insulation(p), true);
      }
    }
  }

  public static function appendSteelFrames(connected:materia.framing.ResolvedFraming, target:FramingSceneTarget):Void {
    function showSteel(id:String, owner:String, p:materia.framing.PurlinRoof.RoofSteelPart):Void {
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
      final mesh = target.sectionCache.get(key)
        ?? CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape, frame.center);
      target.nextSections.set(key, mesh);
      target.meshes.set(key, mesh);
      target.records.push(CadSceneGeometry.meshRecord(id, owner + " / " + p.label + " / " + p.section.profile,
        {key: key, mesh: mesh, center: frame.center, size: frame.size}, {red: 0.53, green: 0.62, blue: 0.67}));
    }
    for (steel in connected.purlins) {
      for (p in steel.parts)
        showSteel(ArchitectureGeometry.roofSteelId(steel, p), steel.roof.spec.label, p);
    }
    for (frame in connected.serviceFrames) {
      for (p in frame.parts)
        showSteel(ArchitectureGeometry.serviceSteelId(frame, p), frame.spec.label, p);
    }
  }

  public static function applyDrilledFoundationSupport(connected:materia.framing.ResolvedFraming,
      target:FramingSceneTarget):Void {
    final direct = connected.foundationSupport;
    if (direct == null) return;
    final supportId = direct.id;
    final holes = connected.anchors.filter(a -> a.supportId == supportId);
    if (holes.length == 0) return;
    final host = target.records.find(r -> r.id == "hxon:" + supportId) ?? throw Exception("Missing concrete host");
    final key = "drilled/" + direct.key + "/" + [for (a in holes) a.x + "/" + a.y].join(";");
    var mesh = target.sectionCache.get(key);
    if (mesh == null) {
      final stock = AnchorGeometry.drilledSupport(direct, holes);
      defer stock.close();
      final shape = stock.shape;
      mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.25, 0.5), shape,
        [host.x * 1000, host.y * 1000, host.z * 1000 - direct.bottom]);
    }
    target.nextSections.set(key, mesh);
    target.meshes.set(key, mesh);
    host.meshSnapshot = key;
  }

  static function appendBaseMesh(target:FramingSceneTarget, id:String, label:String, key:String,
      part:() -> materia.cad.modeling.Part, box:MeshBox):Void {
    if (!target.nextSections.exists(key)) {
      var mesh = target.sectionCache.get(key);
      if (mesh == null) {
        final stock = part();
        defer stock.close();
        final shape = stock.shape;
        mesh = CadSceneGeometry.fromMesh(shape.tessellate(0.25, 0.5), shape, [0.0, 0.0, 0.0]);
      }
      target.nextSections.set(key, mesh);
      target.meshes.set(key, mesh);
    }
    target.records.push(CadSceneGeometry.staticRecordMm({
      id: id,
      label: label,
      type: "cad-preview",
      xMm: box.x,
      yMm: box.y,
      zMm: box.z,
      widthMm: box.width,
      heightMm: box.depth,
      depthMm: box.height,
      red: 0.54,
      green: 0.62,
      blue: 0.67,
      meshSnapshot: key
    }));
  }

  public static function appendStoreyHardware(building:Building, l:Storey,
      connected:Null<materia.framing.ResolvedFraming>,
      target:FramingSceneTarget):Void {
    for (b in building.serviceBoxes) {
      if (b.level == l.id) {
        appendBaseMesh(target, "hxon:" + b.id, b.label, "service-box/" + [b.width, b.depth, b.height].join("/"),
          () -> JointGeometry.drilled(materia.bim.core.PadFooting.ConcreteBox(0, 0, 0, b.width, b.depth, b.height), []),
          MeshBox(b.x, b.y, b.z, b.width, b.depth, b.height));
      }
    }
    if (connected == null) return;
    for (a in connected.anchors) {
      if (a.run.storey.id == l.id) {
        final size = a.concrete() ? 24 : 9;
        appendBaseMesh(target, "hxon:" + a.run.wall.id + ":derived:"
          + ArchitectureGeometry.afterHost(a.id, a.run.wall.id), a.description(), a.key(),
          () -> AnchorGeometry.hardware(a),
          MeshBox(a.x, a.y, l.elevation, size, size, a.grip() + (a.concrete() ? 10 : 3)));
      }
    }
    if (connected.dowels.length > 0) {
      final dowels = connected.dowels;
      function body(id:String, label:String, box:materia.bim.core.PadFooting.ConcreteBox, index:Int):Void {
        final pins = dowels.filter(p -> p.touches(id));
        if (pins.length == 0) return;
        final key = "joint/" + [box.west, box.south, box.bottom, box.east, box.north,
          box.top].join("/") + "/" + [for (p in pins) p.key()].join(";");
        appendBaseMesh(target, "hxon:" + id + ":derived:drilled/" + index, label, key,
          () -> JointGeometry.drilled(box, pins), MeshBox(box.west, box.south, box.bottom, box.east - box.west,
          box.north - box.south, box.top - box.bottom));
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
          appendBaseMesh(target, "hxon:" + p.host + ":derived:" + ArchitectureGeometry.afterHost(p.id, p.host),
            materia.framing.ConcreteJoint.label, "dowel/" + p.axis, () -> JointGeometry.dowel(p), MeshBox(p.x, p.y, p.z,
            p.axis == "x" ? 200 : 16, p.axis == "y" ? 200 : 16, p.axis == "z" ? 200 : 16));
        }
      }
    }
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
        appendBaseMesh(target, "hxon:" + b.spec.id + ":derived:drilled", "Drilled beam", key,
          () -> JointGeometry.drilled(JointGeometry.bounds(b), joints, b, fixings), MeshBox(b.left, b.south, b.bottom,
          b.sizeX(), b.sizeY(), b.spec.depth));
      }
    }
  }

  public static function appendFloorFraming(l:Storey, panel:materia.bim.core.Slab,
      connected:Null<materia.framing.ResolvedFraming>, target:FramingSceneTarget):Void {
    final anchors = connected == null ? [] : connected.anchors.filter(a -> a.supportId == panel.id);
    final concrete = anchors.length > 0 && anchors[0].concrete();
    final p = panel.part;
    if (concrete) {
      final key = "foundation/" + [p.width, p.depth,
        panel.thickness].join("/") + "/" + [for (a in anchors)(a.x - p.x) + "/" + (a.y - p.y)].join(";");
      appendBaseMesh(target, "hxon:" + panel.id + ":derived:foundation", "Drilled slab", key,
        () -> AnchorGeometry.drilled(panel, anchors), MeshBox(p.x, p.y, panel.base(l.elevation), p.width, p.depth,
        panel.thickness));
    }
    final resolvedFloor = connected?.floors?.find(f -> f.panel.id == panel.id);
    if (resolvedFloor != null && resolvedFloor.foundations.length > 0) {
      final foundationFloor = resolvedFloor;
      final bolts = foundationFloor.foundations;
      final bearing = panel.base(l.elevation);
      final depth = panel.floorFoundation;
      final key = "floor-concrete/" + [p.width, p.depth,
        depth].join("/") + "/" + [for (a in bolts) a.x + "/" + a.y].join(";");
      appendBaseMesh(target, "hxon:" + panel.id + ":derived:concrete", "Floor foundation", key,
        () -> AnchorGeometry.floorBase(foundationFloor),
        MeshBox(p.x, p.y, bearing - bolts[0].gap - depth, p.width, p.depth,
        depth));
      for (a in bolts) {
        appendBaseMesh(target, "hxon:" + panel.id + ":derived:" + ArchitectureGeometry.afterHost(a.id, panel.id),
          a.description(), a.key(), () -> AnchorGeometry.floorBolt(a), MeshBox(p.x + a.x, p.y + a.y, bearing, 30, 30,
          a.grip() + 10));
      }
    }
    if (connected != null) {
      for (a in connected.bearings) {
        if (a.spec.frame == panel.id) {
          appendBaseMesh(target, "hxon:" + panel.id + ":derived:" + ArchitectureGeometry.afterHost(a.id, panel.id),
            a.description(), a.key(), () -> AnchorGeometry.bearing(a), MeshBox(a.x, a.y, a.z, 24, 24, a.grip() + 24));
        }
      }
    }
    if (resolvedFloor != null) {
      for (pin in resolvedFloor.rivets) {
        appendBaseMesh(target, "hxon:" + panel.id + ":derived:" + ArchitectureGeometry.afterHost(pin.id, panel.id),
          if (pin.secondHost != "") "Bay rivet" else if (pin.recessed) "Flange rivet" else "Lattice rivet",
          "floor/" + panel.turned + "/" + pin.dx + "/" + pin.key() + "/" + pin.dy + "/" + pin.dz, () -> {
            final stock = CassetteGeometry.rivet(pin);
            defer stock.close();
            final axes = CassetteGeometry.rivetAxes(pin);
            return stock.placed((panel.turned
              ? materia.framing.geometry.HorizontalPlacement.axes(axes) : axes).location());
          }, MeshBox(p.x + panel.planX(pin.x, pin.y), p.y + panel.planY(pin.x, pin.y),
            panel.base(l.elevation) + pin.z, 9, pin.grip() + 3, 9));
      }
      for (piece in resolvedFloor.finishes) {
        final c = piece.component;
        final wool = piece.face == "insulation";
        target.records.push(CadSceneGeometry.staticRecordMm({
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
    final floorSchedule = resolvedFloor == null
      ? materia.framing.FloorFraming.machining(panel) : resolvedFloor.schedule;
    for (entry in floorSchedule) {
      final item = entry.member.component;
      final member = entry.member;
      final lattice = member.lattice;
      final key = (sectionKey(item, entry, false, true) ?? throw Exception("Missing floor section"))
        + (lattice ? ":lattice:" + member.braceRise : "") + (panel.turned ? ":x-span" : "");
      if (!target.nextSections.exists(key)) {
        final mesh = target.sectionCache.get(key) ?? WallSectionMesh.machined(entry, false, panel.turned);
        target.nextSections.set(key, mesh);
        target.meshes.set(key, mesh);
      }
      target.records.push(CadSceneGeometry.staticRecordMm({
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

  public static function appendWallFraming(request:WallFramingRequest, connected:Null<materia.framing.ResolvedFraming>,
      network:() -> materia.bim.core.WallNetwork, target:FramingSceneTarget):Void {
    final building = request.building;
    final l = request.storey;
    final w = request.wall;
    final detailedWall = request.detailedWall;
    final contribution = request.contribution;
    final showDetails = detailedWall == w.id && w.assembly.wallContribution == SteelFraming.ID;
    final run = connected?.walls?.find(row -> row.wall.id == w.id);
    if (run != null) {
      for (pin in run.rivets) {
        final axes = CassetteGeometry.rivetAxes(pin);
        function rotate(v:materia.cad.modeling.Vector):materia.cad.modeling.Vector
          return w.vertical ? materia.cad.modeling.Vector(-v.y, v.x, v.z) : v;
        appendBaseMesh(target, "hxon:" + w.id + ":derived:" + ArchitectureGeometry.afterHost(pin.id, w.id),
          if (pin.id.contains("/fastener/opening/")) "Opening rivet" else if (pin.first.startsWith("block/"))
          "Blocking rivet" else if (pin.first.startsWith("wall-strap/")) "Strap rivet" else if (pin.secondHost
          != "") "Wall junction rivet" else if (pin.dx == 0) "Flange rivet" else "Panel rivet",
          "wall/" + w.vertical + "/" + pin.dx + "/" + pin.dy + "/" + pin.dz + "/" + pin.key(), () -> {
            final stock = CassetteGeometry.rivet(pin);
            defer stock.close();
            return stock.placed(Plane(axes.origin, rotate(axes.xDirection), rotate(axes.normal)).location());
          }, MeshBox(w.vertical ? w.x - pin.y : w.left() + pin.x,
            w.vertical ? w.bottom() + pin.x : w.y + pin.y, l.elevation + pin.z, 9, 9, 9));
      }
    }
    final schedule = if (run != null) run.schedule else if (showDetails || w.machining != null
      || w.steelPreset != ""
      || w.steelRoofHead) SteelFraming.machining(w, l,
      head: materia.framing.SteelRoofHead.resolve(building, w, l)) else null;
    final components = if (schedule != null) [for (entry in schedule) entry.member.component]
      else contribution == null ? [] : contribution.resolve(w, l);
    final panelMeshes = Map<String, String>();
    final skinColors = Map<String, Int>();
    if (!showDetails && w.assembly.coreThickness > 0) {
      final skin = run != null ? run.sheathing : WallSheathing.pieces(w, l, network(),
        materia.framing.SteelRoofHead.resolve(building, w, l));
      for (piece in skin) {
        final item = piece.component;
        components.push(item);
        if (piece.rise != 0) {
          final key = 'wall-panel/${w.vertical}/${item.width}/${item.height}/${item.depth}/${piece.rise}';
          panelMeshes.set(item.id, key);
          if (!target.nextSections.exists(key)) {
            final mesh = target.sectionCache.get(key) ?? WallSectionMesh.panel(piece, w.vertical);
            target.nextSections.set(key, mesh);
            target.meshes.set(key, mesh);
          }
        }
        skinColors.set(item.id, BuildingSceneStyle.sheathingColorRgb(piece.material, piece.source?.definition));
      }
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
      if (meshKey != null && section != null && !target.nextSections.exists(meshKey)) {
        final mesh = target.sectionCache.get(meshKey) ?? (if (detail == null) WallSectionMesh.build(item, section,
          w.vertical) else WallSectionMesh.machined(detail, w.vertical));
        target.nextSections.set(meshKey, mesh);
        target.meshes.set(meshKey, mesh);
      }
      final box = BuildingSceneStyle.wallComponentPlacement(l.elevation, w, item);
      final color = skinColors.get(item.id);
      target.records.push(CadSceneGeometry.staticRecordMm({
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
  }
}
