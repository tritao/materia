package materia.bim.ifc;

import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcWallPart;
import materia.bim.IfcWallPart.IfcPartGeometry;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;
import materia.framing.geometry.WallInterference;

internal typedef RivetPlacement = {
  final placement:Plane;
  final offset:Vector;
  final ?vertical:Bool;
}

/** Steel members and connection rivets, with one machined solid for every distinct shape. */
internal class BuildingIfcSteel {
  public static function steelParts(ctx:BuildingIfcContext, host:String, baseline:Float,
      schedule:Array<materia.framing.FramingMachining.MemberSchedule>, floor:Bool, guid:(String) -> String,
      checkJoint:Bool = false):Array<IfcWallPart> {
    final children:Array<IfcWallPart> = [];
    for (entry in schedule) {
      final member = entry.member;
      final item = member.component;
      final section = item.section ?? throw Exception('Missing steel section on #$host');
      final horizontal = section.horizontal;
      final flange = horizontal ? item.height : item.width;
      final center = if (member.lattice) Vector(member.centerX(), item.offset,
        member.centerZ()) else if (floor) Vector(item.along + item.width / 2, item.base + item.height / 2,
        item.depth / 2) else Vector(item.along + item.width / 2, baseline + item.offset, item.base + item.height / 2);
      var plane:Plane;
      var geometry:IfcPartGeometry;
      var volume:Float;
      var geometryKey = "";
      if (floor || entry.operations.length > 0 || member.trackSlope != 0 || member.headSlope != 0) {
        geometryKey = machinedGeometryKey(entry, flange, floor);
        var cached = ctx.machined.get(geometryKey);
        if (cached == null || (checkJoint && !ctx.stockByKey.exists(geometryKey))) {
          final profile = MachinedProfile.forMember(entry);
          defer profile.close();
          if (checkJoint) ctx.stockByKey.set(geometryKey, Part(profile.shape.cloneShape()));
          final net = profile.volume();
          if (net <= 0 || !Math.isFinite(net) || profile.solidCount() != 1)
            throw Exception('Invalid machined solid for #$host/${item.id}');
          cached = {
            geometry: BuildingIfcGeometry.solidMesh(profile, '$host/${item.id}'),
            volume: net
          };
          ctx.machined.set(geometryKey, cached);
        }
        final local = MachinedProfile.placementFor(member, false);
        plane = Plane(center.add(local.origin), local.xDirection, local.normal);
        geometry = cached.geometry;
        volume = cached.volume;
      } else {
        final origin = Vector(horizontal ? item.along : center.x, center.y, horizontal ? center.z : item.base);
        plane = Plane(origin, horizontal ? Vector.Z() : Vector.X(), horizontal ? Vector.X() : Vector.Z());
        final outline = [for (point in section.outline(flange, item.depth)) IfcPoint3(point[0], point[1], 0.0)];
        geometry = Sweep(outline, member.length);
        final t = section.thickness;
        volume = member.length * t * (item.depth + 2 * (flange + Math.max(section.lip, t) - 2 * t));
      }
      children.push(IfcWallPart(guid(item.id), '$host/${item.id}', item.label, member.role,
        member.role == "stud" ? Stud : Member, "Steel", BuildingIfcGeometry.toIfcPlane(plane), geometry,
        profile: member.profile,
        thickness: section.thickness, length: member.length, volume:, geometryKey:, mark: member.mark(),
        panel: member.panel, trackAngle: Math.atan(member.trackSlope), headAngle: Math.atan(member.headSlope)));
    }
    return children;
  }

  public static function addRivet(ctx:BuildingIfcContext, pin:materia.framing.ConnectionPattern.Rivet,
      place:RivetPlacement,
      joint:SolidInterference, children:Array<IfcWallPart>, guid:(String) -> String):Void {
    final shapeKey = pin.key();
    var solid = ctx.stockByKey.get(shapeKey);
    if (solid == null) {
      solid = CassetteGeometry.rivet(pin);
      ctx.stockByKey.set(shapeKey, solid);
      ctx.machined.set(shapeKey, {
        geometry: BuildingIfcGeometry.solidMesh(solid, pin.id),
        volume: solid.volume()
      });
    }
    final data = ctx.machined.get(shapeKey) ?? throw Exception("Missing rivet mesh");
    joint.add(pin.id, pin.id, solid, WallInterference.world(place.offset, place.vertical ?? false, place.placement));
    children.push(IfcWallPart(guid(pin.id), pin.id, "Connection rivet", "rivet",
      Rivet(pin.spec().diameter, pin.grip()), "Steel", BuildingIfcGeometry.toIfcPlane(place.placement), data.geometry,
      length: pin.grip(), volume: data.volume, geometryKey: shapeKey));
  }

  static function machinedGeometryKey(entry:materia.framing.FramingMachining.MemberSchedule, flange:Float,
      floor:Bool):String {
    final member = entry.member;
    final item = member.component;
    final section = item.section ?? throw Exception('Missing steel section on #${item.id}');
    // A host-frame bore can land on opposite local flanges of mirrored studs.
    var geometryKey = [
      item.depth,
      flange,
      section.lip,
      section.thickness,
      member.length,
      member.trackSlope,
      member.headSlope,
      section.flipped ? 1 : 0,
      section.horizontal ? 1 : 0,
      floor ? 1 : 0
    ].join("/") + ":"
      + [for (op in entry.operations) [
        '${op.kind}', '${op.station}', '${op.length}', '${op.diameter}',
        '${op.step}', '${op.lead}', '${op.reversed}', op.bore?.key() ?? ""
      ].join("/")].join(";");
    final sheet = member.sheetPiece;
    if (sheet != null) {
      geometryKey += "/" + member.role + "/"
        + [for (v in sheet.points) v.y + "," + v.z].join("/");
    }
    return geometryKey;
  }
}
