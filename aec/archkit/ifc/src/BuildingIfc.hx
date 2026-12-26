import bimkit.IfcExporter;
import bimkit.IfcSolidMesh;
import bimkit.IfcWallPart;
import bimkit.IfcWallPart.IfcPartGeometry;
import bimkit.IfcWallPart.IfcWallPartKind;
import bimkit.core.Building;
import bimkit.geometry.LiveModel;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ConcreteJoint;
import framingkit.GeneralRoofFraming;
import framingkit.ResolvedFraming;
import framingkit.geometry.AnchorGeometry;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.GeneralRoofGeometry;
import framingkit.geometry.JointGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.WallInterference;

/** IFC projection of the native architectural wall model and its catalog parts. */
class BuildingIfc {
  static function __init__():Void framingkit.authoring.FramingAuthoring.register();
  /** Whether the building has steel framing or structural connections, which take most of the time of an export. */
  public static function hasFraming(building:Building):Bool
    return ResolvedFraming.connected(building) || building.roofs.exists(r -> GeneralRoofFraming.shouldAutoResolve(r));

  /**
   * The building as IFC4 text. `timestamp` is the export time as `YYYY-MM-DDTHH:MM:SS`; without it the text has the
   * start of 1970, so equal buildings give equal text. Without `withFraming` a framed element keeps its plain body, and the
   * members, boards, fixings and suspended ceilings of the steel structure are left out.
   */
  public static function encode(live:LiveModel, ?resolved:ResolvedFraming, ?timestamp:String,
      withFraming:Bool = true):String {
    final ceilings:Map<String, bimkit.IfcCeiling> = [];
    final parts:Map<String, Array<IfcWallPart>> = [];
    final building = live.building;
    final machined:Map<String, {geometry:IfcPartGeometry, volume:Float}> = [];
    // Keep the original OCCT solids only while checking roof interfaces.
    final stockByKey:Map<String, cadkit.modeling.Part> = [];
    final joints:Map<String, framingkit.geometry.SolidInterference> = [];
    function release():Void {
      for (joint in joints) joint.close();
      for (stock in stockByKey) stock.close();
      joints.clear();
      stockByKey.clear();
    }
    defer release();
    resolved?.requireSnapshot(building);
    for (item in framingkit.RoomCourse.resolve(building)) {
      final panel = item.part, course = item.course, tag = item.id();
      final key = live.element(panel.id).id.value;
      final children = parts.get(key) ?? [];
      final path = [for (p in panel.path) new Vector(p.x, p.y, 0)];
      if (bimkit.core.PolygonRoom.area(panel.path) < 0) path.reverse();
      final material = course.layer.material;
      children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:room-part:$tag'), tag,
        material, item.role, Panel, material, new Plane(new Vector(0, 0, course.offset), Vector.X(), Vector.Z()),
        Sweep(path, course.layer.thickness), thickness: item.thickness(), area: item.area(), volume: course.volume));
      parts.set(key, children);
    }
    // Deck slab placements are at the first corner's elevation, with world XY.
    // Sweep each vertical section across the level axis to preserve course thickness.
    for (level in building.storeys) for (deck in level.decks) if (deck.outwardFall > 0) for (p in deck.parts) {
      final a = p.path[0], b = p.path[2];
      final acrossX = p.slopeX == 0;
      final span = acrossX ? b.x - a.x : b.y - a.y;
      final run = acrossX ? b.y - a.y : b.x - a.x;
      final rise = p.rise(b.x, b.y);
      final children:Array<IfcWallPart> = [];
      function course(role:String, material:String, offset:Float, height:Float):Void {
        final tag = deck.id + "/exterior/" + role;
        final plane = new Plane(new Vector(a.x, a.y, offset), acrossX ? Vector.Y() : new Vector(-1, 0, 0),
          acrossX ? Vector.X() : Vector.Y());
        final end = acrossX ? run : -run;
        final path = [new Vector(0, 0), new Vector(end, rise), new Vector(end, rise + height), new Vector(0, height)];
        if (!acrossX) path.reverse();
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:deck:$tag'), tag, p.label, role,
          Panel, material, plane, Sweep(path, span), thickness: height, area: span * run, volume: span * run * height));
      }
      if (p.assembly != null) {
        for (c in p.layers()) course("surface-" + c.layer.id, c.layer.material, c.offset, c.layer.thickness);
      } else if (p.role == "") course("base", "Concrete", 0, p.height);
      else course(p.role, p.role == "movement-seal" ? "Flexible joint" : "Metal", 0, p.height);
      parts.set(live.element(p.id).id.value, children);
    }
    if (!withFraming) return IfcExporter.encode(live.model.cad, timestamp, parts);
    final framing = resolved ?? new ResolvedFraming(building);
    function steelParts(host:String, baseline:Float, schedule:Array<framingkit.FramingMachining.MemberSchedule>,
        floor:Bool, guid:String->String, checkJoint:Bool = false):Array<IfcWallPart> {
      final children:Array<IfcWallPart> = [];
      for (entry in schedule) {
        final member = entry.member;
        final item = member.component;
        final section = item.section ?? throw new Exception('Missing steel section on #$host');
        final horizontal = section.horizontal;
        final flange = horizontal ? item.height : item.width;
        final center = member.lattice ? new Vector(member.centerX(), item.offset, member.centerZ())
          : floor ? new Vector(item.along + item.width / 2, item.base + item.height / 2, item.depth / 2)
          : new Vector(item.along + item.width / 2, baseline + item.offset, item.base + item.height / 2);
        var plane:Plane;
        var geometry:IfcPartGeometry;
        var volume:Float;
        var geometryKey = "";
        if (floor || entry.operations.length > 0 || member.trackSlope != 0 || member.headSlope != 0) {
          // A host-frame bore can land on opposite local flanges of mirrored studs.
          geometryKey = [
            item.depth,
            flange,
            section.lip,
            section.thickness,
            member.length,
            member.trackSlope,
            member.headSlope,
            section.flipped ? 1 : 0,
            horizontal ? 1 : 0,
            floor ? 1 : 0
          ].join("/") + ":"
            + [for (op in entry.operations)[
              '${op.kind}', '${op.station}', '${op.length}', '${op.diameter}',
              '${op.step}', '${op.lead}', '${op.reversed}', op.bore?.key() ?? ""
            ].join("/")].join(";");
          final sheet = member.sheetPiece;
          if (sheet != null) geometryKey += "/" + member.role + "/"
            + [for (v in sheet.points) v.y + "," + v.z].join("/");
          var cached = machined.get(geometryKey);
          if (cached == null || (checkJoint && !stockByKey.exists(geometryKey))) {
            final profile = MachinedProfile.forMember(entry);
            defer profile.close();
            if (checkJoint) stockByKey.set(geometryKey, new cadkit.modeling.Part(profile.shape.cloneShape()));
            final net = profile.volume();
            if (net <= 0 || !Math.isFinite(net) || profile.solidCount() != 1)
              throw new Exception('Invalid machined solid for #$host/${item.id}');
            cached = {
              geometry: IfcSolidMesh.geometry(profile.shape.tessellate(0.01, 0.1), '$host/${item.id}'),
              volume: net
            };
            machined.set(geometryKey, cached);
          }
          final local = MachinedProfile.placementFor(member, false);
          plane = new Plane(center.add(local.origin), local.xDirection, local.normal);
          geometry = cached.geometry;
          volume = cached.volume;
        } else {
          final origin = new Vector(horizontal ? item.along : center.x, center.y, horizontal ? center.z : item.base);
          plane = new Plane(origin, horizontal ? Vector.Z() : Vector.X(), horizontal ? Vector.X() : Vector.Z());
          final outline = [for (point in section.outline(flange, item.depth)) new Vector(point[0], point[1])];
          geometry = Sweep(outline, member.length);
          final t = section.thickness;
          volume = member.length * t * (item.depth + 2 * (flange + Math.max(section.lip, t) - 2 * t));
        }
        children.push(new IfcWallPart(guid(item.id), '$host/${item.id}', item.label, member.role,
          member.role == "stud" ? Stud : Member, "Steel", plane, geometry, profile: member.profile,
          thickness: section.thickness, length: member.length, volume:, geometryKey:, mark: member.mark(),
          panel: member.panel, trackAngle: Math.atan(member.trackSlope), headAngle: Math.atan(member.headSlope)));
      }
      return children;
    }
    function addRivet(pin:framingkit.ConnectionPattern.Rivet, placement:Plane, offset:Vector,
        joint:framingkit.geometry.SolidInterference, children:Array<IfcWallPart>, guid:String->String,
        vertical:Bool = false):Void {
      final shapeKey = pin.key();
      var solid = stockByKey.get(shapeKey);
      if (solid == null) {
        solid = CassetteGeometry.rivet(pin);
        stockByKey.set(shapeKey, solid);
        machined.set(shapeKey, {
          geometry: IfcSolidMesh.geometry(solid.shape.tessellate(0.01, 0.1), pin.id),
          volume: solid.volume()
        });
      }
      final data = machined.get(shapeKey) ?? throw new Exception("Missing rivet mesh");
      joint.add(pin.id, pin.id, solid, WallInterference.world(offset, vertical, placement));
      children.push(new IfcWallPart(guid(pin.id), pin.id, "Connection rivet", "rivet",
        Rivet(pin.spec().diameter, pin.grip()), "Steel", placement, data.geometry,
        length: pin.grip(), volume: data.volume, geometryKey: shapeKey));
    }
    for (unit in framing.cassettes) {
      final roof = unit.roof;
      final key = live.element(roof.spec.id).id.value;
      final children = parts.get(key) ?? [];
      final joint = joints.get(key) ?? new framingkit.geometry.SolidInterference();
      joints.set(key, joint);
      final y = roof.panels != null || roof.alongX() ? roof.south : roof.north;
      final base = new Vector(roof.west, y, roof.low);
      function guid(id:String):String return IfcExporter.guidFor('archkit:${building.id}:cassette:${unit.id}:$id');
      function origin(u:Float, v:Float, w:Float):Vector {
        final p = unit.point(u, v, w);
        return new Vector(p.x, p.y, p.z).subtract(base);
      }
      // Resolve the actual trimmed and split wall tracks in the same roof-relative frame.
      for (seat in unit.bearings) {
        final wall = seat.wall;
        final run = framing.walls.find(r -> r.wall.id == wall.id) ?? throw new Exception("Missing bearing wall");
        for (entry in run.schedule) if (entry.member.role == "top-track") {
          final m = entry.member, item = m.component;
          final station = item.along + item.width / 2;
          final center = new Vector(wall.vertical ? wall.x : wall.left() + station,
            wall.vertical ? wall.bottom() + station : wall.y, run.storey.elevation + m.centerZ());
          final stock = MachinedProfile.forMember(entry);
          defer stock.close();
          final axes = MachinedProfile.placementFor(m, wall.vertical);
          joint.add(wall.id + "/" + item.id, "wall-tracks", stock,
            new Plane(center.subtract(base).add(axes.origin), axes.xDirection, axes.normal));
        }
      }
      final bottom = origin(0, 0, -roof.spec.thickness);
      for (part in steelParts(unit.id, 0, unit.schedule, true, guid, true)) {
        final local = CassetteGeometry.orient(unit, part.placement);
        final placement = new Plane(bottom.add(local.origin), local.xDirection, local.normal);
        final stock = stockByKey.get(part.geometryKey) ?? throw new Exception("Missing machined cassette solid");
        joint.add(part.source, (part.panel == "ridge" || part.panel == "eave" || part.panel == "transverse"
          || part.panel == "opening") ? part.source : unit.id, stock, placement);
        children.push(part.with(placement:));
      }
      for (pin in unit.rivets) {
        final axes = CassetteGeometry.orient(unit, CassetteGeometry.rivetAxes(pin));
        final placement = new Plane(origin(pin.x, pin.y, pin.z - roof.spec.thickness), axes.xDirection, axes.normal);
        addRivet(pin, placement, new Vector(0, 0, 0), joint, children, guid);
      }
      for (p in unit.panels) {
        final name = "eps/" + p.index;
        final tag = unit.id + "/" + name;
        final stock = CassetteGeometry.insulation(p);
        defer stock.close();
        final center = origin(p.x + p.length / 2, p.y + p.width / 2, p.high / 2);
        final axes = CassetteGeometry.orient(unit, Plane.XY());
        final placement = new Plane(center, axes.xDirection, axes.normal);
        joint.add(tag, unit.id, stock, placement);
        children.push(new IfcWallPart(guid(name), tag, "Tapered EPS " + p.index, "top-insulation",
          Insulation, "EPS", placement,
          IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), tag), length: p.length, area: p.area(),
          volume: p.volume(), panel: unit.id));
      }
      parts.set(key, children);
    }
    for (general in framing.generalRoofs) {
      final roof = general.roof;
      final key = live.element(roof.spec.id).id.value;
      final children = parts.get(key) ?? [];
      final base = new Vector(roof.west,
        roof.panels != null || roof.spec.form == "hip" || roof.alongX() ? roof.south : roof.north, roof.low);
      for (member in general.members) {
        final pieceId = member.pieceId(roof.spec.level, general.id);
        final shapeKey = GeneralRoofGeometry.geometryKey(member);
        var cached = machined.get(shapeKey);
        if (cached == null) {
          final local = switch GeneralRoofGeometry.localSolid(member) {
            case Ok(part): part;
            case Err(reason): throw new Exception('Invalid general roof solid for #$pieceId: $reason');
          };
          defer local.close();
          final net = local.volume();
          if (net <= 0 || !Math.isFinite(net) || local.solidCount() != 1)
            throw new Exception('Invalid general roof solid for #$pieceId');
          cached = {
            geometry: IfcSolidMesh.geometry(local.shape.tessellate(0.01, 0.1), pieceId),
            volume: net
          };
          machined.set(shapeKey, cached);
        }
        final pose = MachinedProfile.toPlane(member.pose);
        final placement = new Plane(pose.origin.subtract(base), pose.xDirection, pose.normal);
        final kind:IfcWallPartKind = switch member.role {
          case DormerCheekStud | DormerFrontStud | DormerFrontJamb: Stud;
          default: Member;
        };
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:general-roof:${roof.spec.id}:${member.id}'),
          pieceId,
          member.label,
          member.role,
          kind,
          "Steel",
          placement,
          cached.geometry,
          profile: member.profile,
          thickness: member.preset.thickness,
          length: member.length,
          volume: cached.volume,
          geometryKey: shapeKey,
          mark: member.id,
          panel: 'face/${member.faceIndex}'));
      }
      parts.set(key, children);
    }
    for (steel in framing.purlins) {
      final roof = steel.roof, key = live.element(roof.spec.id).id.value;
      final base = new Vector(roof.west, roof.panels != null || roof.alongX() ? roof.south : roof.north, roof.low);
      parts.set(key, [for (p in steel.parts) {
        final across = new Vector(p.across.x, p.across.y, p.across.z);
        final along = new Vector(p.along.x, p.along.y, p.along.z);
        final origin = new Vector(p.origin.x, p.origin.y, p.origin.z).subtract(base);
        final outline = [for (v in p.section.outline) new Vector(v.y, v.z)];
        new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:roof-steel:${p.id}'), p.id, p.label, p.role,
          Member, "Steel", new Plane(origin, across, along), Sweep(outline, p.length),
          profile: p.section.profile, length: p.length, volume: p.kg() / 7850 * 1e9);
      }]);
    }
    release();
    final bases = new framingkit.geometry.SolidInterference();
    defer bases.close();
    for (floor in framing.floors) {
      final panel = floor.panel;
      final host = floor.panel.id;
      final anchored = floor.foundations.length > 0 || floor.rivets.length > 0
        || framing.anchors.exists(a -> a.supportId == host);
      final children = steelParts(host, 0, floor.schedule, true,
        id -> IfcExporter.guidFor('archkit:${building.id}:floor-part:$host:$id'), anchored);
      if (panel.turned) for (i in 0...children.length) {
        final child = children[i];
        children[i] = child.with(placement: framingkit.geometry.HorizontalPlacement.place(panel, child.placement));
      }
      if (anchored) for (child in children) {
        final solid = stockByKey.get(child.geometryKey) ?? throw new Exception("Missing floor stock");
        final p = child.placement;
        final base = new Vector(floor.panel.part.x, floor.panel.part.y, floor.panel.base(floor.storey.elevation));
        bases.add(child.source, "support", solid, new Plane(base.add(p.origin), p.xDirection, p.normal));
      }
      for (pin in floor.rivets) {
        final axes = CassetteGeometry.rivetAxes(pin);
        final placement = framingkit.geometry.HorizontalPlacement.place(panel,
          new Plane(new Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
        final base = new Vector(floor.panel.part.x, floor.panel.part.y, floor.panel.base(floor.storey.elevation));
        addRivet(pin, placement, base, bases, children,
          id -> IfcExporter.guidFor('archkit:${building.id}:floor-part:$host:$id'));
      }
      if (floor.foundations.length > 0) {
        final p = floor.panel;
        final base = new Vector(p.part.x, p.part.y, floor.storey.elevation - p.thickness);
        final concrete = AnchorGeometry.floorBase(floor);
        defer concrete.close();
        final tag = host + "/concrete";
        final corner = new Vector(0, 0, -p.floorFoundation - floor.foundations[0].gap);
        bases.add(tag, tag, concrete, new Plane(base.add(corner), Vector.X(), Vector.Z()));
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:foundation:$tag'), tag,
          "Drilled floor foundation", "foundation", Panel, "Concrete", new Plane(corner, Vector.X(), Vector.Z()),
          IfcSolidMesh.geometry(concrete.shape.tessellate(0.01, 0.1), tag), volume: concrete.volume()));
        for (a in floor.foundations) {
          final bolt = AnchorGeometry.floorBolt(a);
          defer bolt.close();
          final pos = new Vector(a.x, a.y, 0);
          bases.add(a.id, a.id, bolt, new Plane(base.add(pos), Vector.X(), Vector.Z()));
          children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:anchor:${a.id}'), a.id,
            a.description(), "base-anchor", AnchorBolt(framingkit.BaseAnchor.shaft, a.grip()), "Steel",
            new Plane(pos, Vector.X(), Vector.Z()), IfcSolidMesh.geometry(bolt.shape.tessellate(0.01, 0.1), a.id),
            length: a.grip(), volume: bolt.volume(), geometryKey: a.key()));
        }
      }
      for (a in framing.bearings) if (a.spec.frame == host) {
        final stock = AnchorGeometry.bearing(a);
        defer stock.close();
        final pos = new Vector(a.x, a.y, a.z);
        bases.add(a.id, a.id, stock, new Plane(pos, Vector.X(), Vector.Z()));
        final base = new Vector(panel.part.x, panel.part.y, panel.base(floor.storey.elevation));
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:bearing:${a.id}'), a.id,
          a.description(), a.spec.mode, a.hanger() ? SuspensionRod(a.diameter(), a.grip()) : a.beam()
          ? AnchorBolt(a.diameter(), a.grip()) : Rivet(a.diameter(), a.grip()),
          "Steel", new Plane(pos.subtract(base), Vector.X(), Vector.Z()),
          IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), a.id), length: a.grip(), volume: stock.volume(),
          geometryKey: a.key()));
      }
      final spec = panel.ceiling;
      if (spec == null) parts.set(live.element(host).id.value, children);
      else {
        final key = "ceiling:" + host;
        final origin = new Vector(panel.part.x, panel.part.y, spec.elevation);
        ceilings.set(key, new bimkit.IfcCeiling(live.element(floor.storey.id).id.value,
          IfcExporter.guidFor('archkit:${building.id}:$key'), host, panel.space.label,
          new Plane(origin, Vector.X(), Vector.Z())));
        for (piece in floor.finishes) {
          final c = piece.component;
          final pos = new Vector(c.along + c.width / 2, c.base + c.height / 2, c.offset - c.depth / 2);
          children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:$key/${c.id}'), host + "/" + c.id,
            c.label, piece.face, piece.face == "insulation" ? Insulation : Panel, piece.material,
            framingkit.geometry.HorizontalPlacement.place(panel, new Plane(pos, Vector.X(), Vector.Z())),
            Box(c.width, c.height, c.depth),
            thickness: c.depth, area: piece.area(), volume: piece.area() * c.depth));
        }
        parts.set(key, children);
      }
    }
    for (run in framing.walls) {
      final wall = run.wall;
      final baseline = wall.faceDepth(false);
      function guid(id:String):String return IfcExporter.guidFor('archkit:${building.id}:wall-part:${wall.id}:$id');
      final anchored = run.rivets.length > 0 || wall.steelBase != "none";
      final children = steelParts(wall.id, baseline, run.schedule, false, guid, anchored);
      if (anchored) for (child in children) {
        final solid = stockByKey.get(child.geometryKey);
        if (solid == null) continue;
        final p = child.placement;
        final base = new Vector(wall.vertical ? wall.x + baseline : wall.left(),
          wall.vertical ? wall.bottom() : wall.y - baseline, run.storey.elevation);
        // Each blocking part must clear the frame and the clips of neighbouring bays.
        final opening = wall.openings.exists(o -> o.steelReinforced
          && child.source.startsWith(wall.id + "/" + o.id + "/"));
        final group = opening || child.role == "blocking" || child.role == "block-clip" ? child.source : "support";
        bases.add(child.source, group, solid, WallInterference.world(base, wall.vertical, p));
      }
      for (pin in run.rivets) {
        final base = new Vector(wall.vertical ? wall.x + baseline : wall.left(),
          wall.vertical ? wall.bottom() : wall.y - baseline, run.storey.elevation);
        final axes = CassetteGeometry.rivetAxes(pin);
        final placement = new Plane(new Vector(pin.x, baseline + pin.y, pin.z), axes.xDirection, axes.normal);
        addRivet(pin, placement, base, bases, children, guid, wall.vertical);
      }
      for (piece in run.sheathing) {
        final item = piece.component;
        final origin = new Vector(item.along + item.width / 2, baseline + item.offset, item.base);
        final area = piece.area();
        final inclined = piece.rise != 0;
        final plane = inclined ? new Plane(origin.add(new Vector(0, item.depth / 2, item.height / 2)), Vector.X(),
          new Vector(0, -1, 0))
          : new Plane(origin, Vector.X(), Vector.Z());
        final geometry:IfcPartGeometry = inclined
          ? Sweep([for (p in piece.outline()) new Vector(p[0], p[1])], item.depth)
          : Box(item.width, item.depth, item.height);
        children.push(new IfcWallPart(guid(item.id), '${wall.id}/${item.id}', item.label, piece.face,
          piece.material == "EPS" || piece.face == "cavity" ? Insulation : Panel, piece.material,
          plane, geometry,
          thickness: piece.thickness, area:, volume: area * piece.thickness));
      }
      for (o in wall.openings) if (o.bracketPitch > 0) {
        // A wall void cuts its aggregated children too. Attach the kit to the filling
        // and express each sweep relative to the nominal frame origin.
        final kit:Array<IfcWallPart> = [];
        final along = o.along - wall.startTrim;
        for (p in framingkit.OpeningInstallation.parts(wall, o)) {
          // Wall-local Y points west on a vertical wall. Reflect the outside-in axis only.
          final reverse = wall.exteriorPositive;
          final depth = wall.assembly.thickness;
          final path = [for (q in p.outline) {
            final v = q[p.plan ? 1 : 0];
            final y = reverse ? depth - v : v;
            p.plan ? new Vector(q[0], y) : new Vector(y, q[1]);
          }];
          if (p.signedArea() * (reverse ? -1 : 1) < 0) path.reverse();
          final placement = p.plan
            ? new Plane(new Vector(-along, 0, p.station - o.sill), Vector.X(), Vector.Z())
            : new Plane(new Vector(p.station - along, 0, -o.sill), Vector.Y(), Vector.X());
          kit.push(new IfcWallPart(guid(p.id), wall.id + "/" + p.id, p.role + " (review)", p.role,
            p.role == "reveal" ? Insulation : Panel, p.material, placement, Sweep(path, p.length),
            length: p.length, volume: p.volume()));
        }
        parts.set(live.element(o.id).id.value, kit);
      }
      parts.set(live.element(wall.id).id.value, children);
    }
    function attachBase(id:String, base:Vector, anchors:Array<framingkit.BaseAnchor>,
        ?concrete:cadkit.modeling.Part):Void {
      final key = live.element(id).id.value;
      final children = parts.get(key) ?? [];
      if (concrete != null) {
        final stock = concrete;
        final tag = id + "/concrete";
        bases.add(tag, "support", stock, new Plane(base, Vector.X(), Vector.Z()));
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:foundation:$tag'), tag,
          "Drilled foundation", "foundation", Panel, "Concrete", Plane.XY(),
          IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), tag), volume: stock.volume()));
      }
      for (a in anchors) {
        final stock = AnchorGeometry.hardware(a);
        defer stock.close();
        final origin = new Vector(a.x, a.y, a.run.storey.elevation);
        bases.add(a.id, a.id, stock, new Plane(origin, Vector.X(), Vector.Z()));
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:anchor:${a.id}'), a.id,
          a.description(), "base-anchor",
          a.concrete() ? AnchorBolt(a.diameter(), a.grip()) : Rivet(a.diameter(), a.grip()),
          "Steel", new Plane(origin.subtract(base), Vector.X(), Vector.Z()),
          IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), a.id), length: a.grip(), volume: stock.volume(),
          geometryKey: a.key()));
      }
      parts.set(key, children);
    }
    for (level in building.storeys) for (panel in level.slabs) {
      final anchors = framing.anchors.filter(a -> a.supportId == panel.id);
      if (anchors.length == 0) continue;
      final base = new Vector(panel.part.x, panel.part.y, level.elevation - panel.thickness);
      if (anchors[0].concrete()) {
        final stock = AnchorGeometry.drilled(panel, anchors);
        defer stock.close();
        attachBase(panel.id, base, anchors, stock);
      } else attachBase(panel.id, base, anchors);
    }
    final support = framing.foundationSupport;
    if (support != null) {
      final anchors = framing.anchors.filter(a -> a.supportId == support.id);
      if (anchors.length > 0) {
        final stock = AnchorGeometry.drilledSupport(support, anchors);
        defer stock.close();
        attachBase(support.id, new Vector(0, 0, support.bottom), anchors, stock);
      }
    }
    for (b in building.beams) {
      final anchors = framing.bearings.filter(a -> a.beam() && a.spec.target == b.spec.id);
      if (anchors.length == 0) continue;
      final pins = framing.dowels.filter(p -> p.host == b.spec.id);
      final stock = JointGeometry.drilled(JointGeometry.bounds(b), pins, b, anchors);
      defer stock.close();
      final tag = b.spec.id + "/concrete";
      bases.add(tag, tag, stock, new Plane(new Vector(b.left, b.south, b.bottom), Vector.X(), Vector.Z()));
      parts.set(live.element(b.spec.id).id.value,
        [new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:beam:$tag'), tag,
        "Drilled concrete beam", "beam", Panel, "Concrete", Plane.XY(),
        IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), tag), volume: stock.volume())]);
    }
    function concrete(id:String, role:String, origin:Vector, boxes:Array<bimkit.core.PadFooting.ConcreteBox>):Void {
      final pins = framing.dowels.filter(p -> p.touches(id));
      if (pins.length == 0) return;
      final children:Array<IfcWallPart> = [];
      for (i in 0...boxes.length) {
        final box = boxes[i];
        final tag = id + "/concrete/" + i;
        final pos = new Vector(box.west, box.south, box.bottom);
        final stock = JointGeometry.drilled(box, pins);
        defer stock.close();
        bases.add(tag, tag, stock, new Plane(pos, Vector.X(), Vector.Z()));
        children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:concrete:$tag'), tag,
          "Concrete " + role, role, Panel, "Concrete", new Plane(pos.subtract(origin), Vector.X(), Vector.Z()),
          IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), tag), volume: stock.volume()));
      }
      parts.set(live.element(id).id.value, children);
    }
    for (c in building.columns)
      concrete(c.id, "column", new Vector(c.left(), c.south(), c.bottom), [JointGeometry.column(c)]);
    for (pad in building.pads)
      concrete(pad.id, "pad-footing", new Vector(0, 0, pad.bottom), pad.parts);
    for (pin in framing.dowels) {
      final stock = JointGeometry.dowel(pin);
      defer stock.close();
      final pos = new Vector(pin.x, pin.y, pin.z);
      bases.add(pin.id, pin.id, stock, new Plane(pos, Vector.X(), Vector.Z()));
      final children = parts.get(live.element(pin.host).id.value) ?? throw new Exception("Missing concrete joint host");
      final base = if (pin.axis == "z") {
        final c = building.columns.find(c -> c.id == pin.host) ?? throw new Exception("Missing column");
        new Vector(c.left(), c.south(), c.bottom);
      } else {
        final b = building.beams.find(b -> b.spec.id == pin.host) ?? throw new Exception("Missing beam");
        new Vector(b.left, b.south, b.bottom);
      };
      final length = 2 * ConcreteJoint.embed;
      children.push(new IfcWallPart(IfcExporter.guidFor('archkit:${building.id}:dowel:${pin.id}'), pin.id,
        ConcreteJoint.label, "dowel", Dowel(ConcreteJoint.diameter, length), "Steel",
        new Plane(pos.subtract(base), Vector.X(), Vector.Z()),
        IfcSolidMesh.geometry(stock.shape.tessellate(0.01, 0.1), pin.id), length:, volume: stock.volume(),
        geometryKey: "dowel/" + pin.axis));
    }
    return IfcExporter.encode(live.model.cad, timestamp, parts, ceilings);
  }
}
