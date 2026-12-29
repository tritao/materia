package materia.framing;

import materia.bim.core.OrientedBox as Box;
import materia.bim.core.OrientedBox.TaggedOrientedBox;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SteelFraming.CutMember;

/** Framing member and anchor envelopes as oriented bounding boxes in building coordinates. */
class OrientedBox {
  /** Every member of the walls, floors, ceilings and roofs. */
  public static function steel(frame:ResolvedFraming):Array<Box> {
    final result:Array<Box> = [];
    function add(host:String, schedule:Array<MemberSchedule>, flat:Bool,
        world:(Float, Float, Float) -> RoofVertex):Void {
      for (entry in schedule) result.push(member(host, entry.member, flat && !entry.member.lattice, world));
    }
    for (host in frame.hosts()) {
      switch host.source {
        case WallHost(run):
          final w = run.wall;
          final base = run.storey.elevation;
          add(w.id, run.schedule, false, (x, y, z) -> ({
            x: w.vertical ? w.x - y : w.left() + x,
            y: w.vertical ? w.bottom() + x : w.y + y,
            z: base + z
          }));
        case FloorHost(floor):
          final p = floor.panel;
          final base = p.base(floor.storey.elevation);
          add(p.id, floor.schedule, true, (x, y, z) -> ({
            x: p.part.x + p.planX(x, y),
            y: p.part.y + p.planY(x, y),
            z: base + z
          }));
        case CassetteHost(unit):
          add(unit.id, unit.schedule, false, (x, y, z) -> unit.point(x, y, z - unit.roof.spec.thickness));
        case GeneralRoofHost(roofFrame):
          for (m in roofFrame.members) {
            final mid = m.stationPoint(m.length / 2);
            result.push(Box(roofFrame.id + "/" + m.id, mid.toVertex(), [
              m.pose.yDirection.toVertex(),
              m.pose.normal.toVertex(),
              m.pose.xDirection.toVertex()
            ], [
              m.length / 2,
              m.preset.flange / 2,
              m.preset.web / 2
            ]));
          }
      }
    }
    for (roof in frame.purlins) {
      for (p in roof.parts) {
        final a = p.across;
        final b = p.along;
        final depth = p.section.depth / 2;
        final length = p.length / 2;
        final up = {x: b.y * a.z - b.z * a.y, y: b.z * a.x - b.x * a.z, z: b.x * a.y - b.y * a.x};
        result.push(Box(p.id, {
          x: p.origin.x + up.x * depth + b.x * length,
          y: p.origin.y + up.y * depth + b.y * length,
          z: p.origin.z + up.z * depth + b.z * length
        }, [
          a,
          up,
          b
        ],
          [p.section.width / 2, depth, length]));
      }
    }
    return result;
  }

  /** Every member of the walls, floors, ceilings and roofs, tagged with storey, semantic kind, and roof flag. */
  public static function taggedSteel(frame:ResolvedFraming):Array<TaggedOrientedBox> {
    final hostMeta = Map<String, {storey:String, kind:String, isRoof:Bool}>();
    for (host in frame.hosts()) {
      final isRoof = host.isRoof();
      final kind = if (host.isWall()) "steel_wall" else if (host.isFloor()) "steel_floor" else "steel_roof";
      hostMeta.set(host.id, {storey: host.level, kind: kind, isRoof: isRoof});
    }
    for (p in frame.purlins) {
      for (part in p.parts) {
        hostMeta.set(part.id, {storey: p.roof.spec.level, kind: "steel_roof", isRoof: true});
      }
    }
    final out:Array<TaggedOrientedBox> = [];
    for (box in steel(frame)) {
      final slash = box.id.find("/");
      final hostId = slash == null ? box.id : box.id.slice(box.id.startIndex(), slash);
      final tag = hostMeta.get(hostId) ?? hostMeta.get(box.id);
      if (tag != null) {
        out.push(TaggedOrientedBox(box, tag.storey, tag.kind, tag.isRoof));
      } else {
        out.push(TaggedOrientedBox(box, "", "steel_member", false));
      }
    }
    return out;
  }

  /** The bolts that hold the walls down to the raft. */
  public static function anchors(frame:ResolvedFraming):Array<Box> return [for (a in frame.anchors)
    if (a.concrete()) Box.aligned(a.id, [
      a.x - BaseAnchor.bit,
      a.y - BaseAnchor.bit,
      a.run.storey.elevation - BaseAnchor.drillDepth
    ],
    [2 * BaseAnchor.bit, 2 * BaseAnchor.bit, BaseAnchor.drillDepth])];

  /** Members are drawn in elevation, with their depth across it. Joists and floor tracks are drawn in plan. */
  static function member(host:String, m:CutMember, flat:Bool,
      world:(Float, Float, Float) -> RoofVertex):Box {
    final c = m.component;
    final line = m.strap;
    var along = m.centerX();
    var rise = m.centerZ();
    var dx = 1.0;
    var dz = 0.0;
    var long = c.width / 2;
    var short = c.height / 2;
    if (line != null) {
      dx = line.dx;
      dz = line.dz;
      long = m.length / 2;
      short = line.width / 2;
    } else if (m.braceRise != 0) {
      dx = m.braceRun() / m.length;
      dz = m.braceRise / m.length;
      long = m.length / 2;
      short = c.width / 2;
    } else if (m.trackSlope != 0) {
      dx = 1 / m.trackFactor();
      dz = m.trackSlope * dx;
      long = m.length / 2;
      // The web is on the datum and the flanges hang below it. Plumb end cuts leave the flanges further downhill.
      final skew = m.trackSlope * short;
      along += dz * short - dx * skew;
      rise -= dx * short + dz * skew;
      long += Math.abs(skew);
    }
    function local(x:Float, across:Float, z:Float):RoofVertex
      return flat ? world(x, z, across) : world(x, across, z);
    // Members drawn in plan rest on the underside of their floor.
    final centre = local(along, flat ? c.depth / 2 : c.offset, rise);
    final zero = world(0, 0, 0);
    function axis(x:Float, across:Float, z:Float):RoofVertex {
      final p = local(x, across, z);
      return {x: p.x - zero.x, y: p.y - zero.y, z: p.z - zero.z};
    }
    return Box(host + "/" + c.id, centre, [axis(dx, 0, dz), axis(-dz, 0, dx), axis(0, 1, 0)],
      [long, short, c.depth / 2]);
  }
}
