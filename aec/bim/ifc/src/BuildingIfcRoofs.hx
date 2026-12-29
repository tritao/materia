package materia.bim.ifc;

import materia.bim.IfcGeometry.IfcPlane;
import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcWallPart;
import materia.bim.IfcWallPart.IfcWallPartKind;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.GeneralRoofFraming;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.GeneralRoofGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;

/** Steel, insulation and rivets of cassette, general and purlin roofs, relative to the placement of the roof. */
internal class BuildingIfcRoofs {
  public static function encodeCassette(ctx:BuildingIfcContext, framing:ResolvedFraming,
      unit:materia.framing.RoofCassette):Void {
    final roof = unit.roof;
    final key = roof.spec.id;
    final children = ctx.children(key);
    final joint = ctx.joints.get(key) ?? SolidInterference();
    ctx.joints.set(key, joint);
    final base = BuildingIfcGeometry.roofOrigin(roof);
    function guid(id:String):String return ctx.guid('cassette:${unit.id}:$id');
    function origin(u:Float, v:Float, w:Float):Vector {
      final p = unit.point(u, v, w);
      return Vector(p.x, p.y, p.z).subtract(base);
    }
    // Resolve the actual trimmed and split wall tracks in the same roof-relative frame.
    for (seat in unit.bearings) {
      final wall = seat.wall;
      final run = framing.walls.find(r -> r.wall.id == wall.id) ?? throw Exception("Missing bearing wall");
      for (entry in run.schedule) {
        if (entry.member.role == "top-track") {
          final m = entry.member;
          final item = m.component;
          final station = item.along + item.width / 2;
          final center = Vector(wall.vertical ? wall.x : wall.left() + station,
            wall.vertical ? wall.bottom() + station : wall.y, run.storey.elevation + m.centerZ());
          final stock = MachinedProfile.forMember(entry);
          defer stock.close();
          final axes = MachinedProfile.placementFor(m, wall.vertical);
          joint.add(wall.id + "/" + item.id, "wall-tracks", stock,
            Plane(center.subtract(base).add(axes.origin), axes.xDirection, axes.normal));
        }
      }
    }
    final bottom = origin(0, 0, -roof.spec.thickness);
    for (part in BuildingIfcSteel.steelParts(ctx, unit.id, 0, unit.schedule, true, guid, true)) {
      final local = CassetteGeometry.orient(unit, BuildingIfcGeometry.toCadPlane(part.placement));
      final placement = Plane(bottom.add(local.origin), local.xDirection, local.normal);
      final stock = ctx.stockByKey.get(part.geometryKey) ?? throw Exception("Missing machined cassette solid");
      joint.add(part.source, (part.panel == "ridge" || part.panel == "eave" || part.panel == "transverse"
        || part.panel == "opening") ? part.source : unit.id, stock, placement);
      children.push(part.with(placement: BuildingIfcGeometry.toIfcPlane(placement)));
    }
    for (pin in unit.rivets) {
      final axes = CassetteGeometry.orient(unit, CassetteGeometry.rivetAxes(pin));
      final placement = Plane(origin(pin.x, pin.y, pin.z - roof.spec.thickness), axes.xDirection, axes.normal);
      BuildingIfcSteel.addRivet(ctx, pin, {placement: placement, offset: Vector(0, 0, 0)}, joint, children, guid);
    }
    for (p in unit.panels) {
      final name = "eps/" + p.index;
      final tag = unit.id + "/" + name;
      final stock = CassetteGeometry.insulation(p);
      defer stock.close();
      final center = origin(p.x + p.length / 2, p.y + p.width / 2, p.high / 2);
      final axes = CassetteGeometry.orient(unit, Plane.XY());
      final placement = Plane(center, axes.xDirection, axes.normal);
      joint.add(tag, unit.id, stock, placement);
      children.push(IfcWallPart(guid(name), tag, "Tapered EPS " + p.index, "top-insulation",
        Insulation, "EPS", BuildingIfcGeometry.toIfcPlane(placement),
        BuildingIfcGeometry.solidMesh(stock, tag), length: p.length, area: p.area(),
        volume: p.volume(), panel: unit.id));
    }
    ctx.parts.set(key, children);
  }

  public static function encodeGeneralRoof(ctx:BuildingIfcContext, general:GeneralRoofFraming):Void {
    final roof = general.roof;
    final key = roof.spec.id;
    final children = ctx.children(key);
    final base = BuildingIfcGeometry.roofOrigin(roof);
    for (member in general.members) {
      final pieceId = member.pieceId(roof.spec.level, general.id);
      final shapeKey = GeneralRoofGeometry.geometryKey(member);
      var cached = ctx.machined.get(shapeKey);
      if (cached == null) {
        final local = switch GeneralRoofGeometry.localSolid(member) {
          case Ok(part): part;
          case Err(reason): throw Exception('Invalid general roof solid for #$pieceId: $reason');
        };
        defer local.close();
        final net = local.volume();
        if (net <= 0 || !Math.isFinite(net) || local.solidCount() != 1)
          throw Exception('Invalid general roof solid for #$pieceId');
        cached = {
          geometry: BuildingIfcGeometry.solidMesh(local, pieceId),
          volume: net
        };
        ctx.machined.set(shapeKey, cached);
      }
      final pose = MachinedProfile.toPlane(member.pose);
      final placement = Plane(pose.origin.subtract(base), pose.xDirection, pose.normal);
      final kind:IfcWallPartKind = switch member.role {
        case DormerCheekStud | DormerFrontStud | DormerFrontJamb: Stud;
        default: Member;
      };
      children.push(IfcWallPart(ctx.guid('general-roof:${roof.spec.id}:${member.id}'),
        pieceId,
        member.label,
        member.role,
        kind,
        "Steel",
        BuildingIfcGeometry.toIfcPlane(placement),
        cached.geometry,
        profile: member.profile,
        thickness: member.preset.thickness,
        length: member.length,
        volume: cached.volume,
        geometryKey: shapeKey,
        mark: member.id,
        panel: 'face/${member.faceIndex}'));
    }
    ctx.parts.set(key, children);
  }

  public static function encodePurlins(ctx:BuildingIfcContext, steel:materia.framing.PurlinRoof):Void {
    final roof = steel.roof;
    final key = roof.spec.id;
    final base = BuildingIfcGeometry.roofOrigin(roof);
    ctx.parts.set(key, [for (p in steel.parts) {
      final across = IfcPoint3(p.across.x, p.across.y, p.across.z);
      final along = IfcPoint3(p.along.x, p.along.y, p.along.z);
      final origin = BuildingIfcGeometry.toPoint(Vector(p.origin.x, p.origin.y, p.origin.z).subtract(base));
      final outline = [for (v in p.section.outline) IfcPoint3(v.y, v.z, 0.0)];
      IfcWallPart(ctx.guid('roof-steel:${p.id}'), p.id, p.label, p.role,
        Member, "Steel", IfcPlane(origin, across, along), Sweep(outline, p.length),
        profile: p.section.profile, length: p.length, volume: p.kg() / 7850 * 1e9);
    }]);
  }
}
