package framingkit;

import bimkit.core.Building;
import bimkit.core.RoofSurface.RoofVertex;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.SteelFraming.CutMember;

/** The box around one part, turned with it, in building coordinates. Notches, lips and holes count as solid. */
class OrientedBox {
  public final id:String;
  public final centre:RoofVertex;
  /** Unit axes, with half the size of the box along each. */
  public final axes:Array<RoofVertex>;
  public final half:Array<Float>;

  public function new(id:String, centre:RoofVertex, axes:Array<RoofVertex>, half:Array<Float>) {
    this.id = id;
    this.centre = centre;
    this.axes = axes;
    this.half = half;
  }

  public static function aligned(id:String, low:Array<Float>, size:Array<Float>):OrientedBox
    return new OrientedBox(id, {x: low[0] + size[0] / 2, y: low[1] + size[1] / 2, z: low[2] + size[2] / 2},
      [{x: 1.0, y: 0.0, z: 0.0}, {x: 0.0, y: 1.0, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}], [for (v in size) v / 2]);

  /** The squared distance to a point, or zero inside. */
  public function square(x:Float, y:Float, z:Float):Float {
    final dx = x - centre.x, dy = y - centre.y, dz = z - centre.z;
    var sum = 0.0;
    for (i in 0...3) {
      final a = axes[i], d = Math.max(0, Math.abs(dx * a.x + dy * a.y + dz * a.z) - half[i]);
      sum += d * d;
    }
    return sum;
  }

  /** Half the size of the upright box around this one. */
  public function reach():RoofVertex {
    var x = 0.0, y = 0.0, z = 0.0;
    for (i in 0...3) {
      x += Math.abs(axes[i].x) * half[i];
      y += Math.abs(axes[i].y) * half[i];
      z += Math.abs(axes[i].z) * half[i];
    }
    return {x: x, y: y, z: z};
  }

  /** Every member of the walls, floors, ceilings and roofs. */
  public static function steel(frame:ResolvedFraming):Array<OrientedBox> {
    final result:Array<OrientedBox> = [];
    function add(host:String, schedule:Array<MemberSchedule>, flat:Bool,
        world:(Float, Float, Float) -> RoofVertex):Void {
      for (entry in schedule) result.push(member(host, entry.member, flat && !entry.member.lattice, world));
    }
    for (run in frame.walls) {
      final w = run.wall, base = run.storey.elevation;
      add(w.id, run.schedule, false, (x, y, z) -> ({
        x: w.vertical ? w.x - y : w.left() + x,
        y: w.vertical ? w.bottom() + x : w.y + y,
        z: base + z
      }));
    }
    for (floor in frame.floors) {
      final p = floor.panel, base = p.base(floor.storey.elevation);
      add(p.id, floor.schedule, true, (x, y, z) -> ({
        x: p.part.x + p.planX(x, y),
        y: p.part.y + p.planY(x, y),
        z: base + z
      }));
    }
    for (unit in frame.cassettes)
      add(unit.id, unit.schedule, false, (x, y, z) -> unit.point(x, y, z - unit.roof.spec.thickness));
    for (roof in frame.purlins) for (p in roof.parts) {
      final a = p.across, b = p.along, depth = p.section.depth / 2, length = p.length / 2;
      final up = {x: b.y * a.z - b.z * a.y, y: b.z * a.x - b.x * a.z, z: b.x * a.y - b.y * a.x};
      result.push(new OrientedBox(p.id, {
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
    return result;
  }

  /** The clear opening of each door and window, through the whole wall. */
  public static function openings(building:Building):Array<OrientedBox> return [for (level in building.storeys)
    for (w in level.walls) for (o in w.openings) {
      final low = w.faceDepth(false), depth = low + w.faceDepth(true), base = level.elevation + o.cutBase();
      final height = o.sill + o.height - o.cutBase();
      w.vertical ? aligned(o.id, [w.x - w.faceDepth(true), w.y + o.along, base], [depth, o.width, height])
        : aligned(o.id, [w.x + o.along, w.y - low, base], [o.width, depth, height]);
    }];

  /** The roof panels and the boards that close their edges. Ends cut plumb count as cut square. */
  public static function roofing(building:Building):Array<OrientedBox> return [for (roof in building.roofs)
    for (part in roof.trim) for (face in part.panels.faces) sheet(part.id, face, part.height)];

  /** The bolts that hold the walls down to the raft. */
  public static function anchors(frame:ResolvedFraming):Array<OrientedBox> return [for (a in frame.anchors)
    if (a.concrete()) aligned(a.id, [
      a.x - BaseAnchor.bit,
      a.y - BaseAnchor.bit,
      a.run.storey.elevation - BaseAnchor.drillDepth
    ],
    [2 * BaseAnchor.bit, 2 * BaseAnchor.bit, BaseAnchor.drillDepth])];

  /** A flat outline swept straight up. */
  static function sheet(id:String, face:Array<RoofVertex>, height:Float):OrientedBox {
    var nx = 0.0, ny = 0.0, nz = 0.0;
    for (i in 0...face.length) {
      final p = face[i], q = face[(i + 1) % face.length];
      nx += (p.y - q.y) * (p.z + q.z);
      ny += (p.z - q.z) * (p.x + q.x);
      nz += (p.x - q.x) * (p.y + q.y);
    }
    final long = Math.sqrt(nx * nx + ny * ny + nz * nz), flat = Math.sqrt(nx * nx + ny * ny);
    final normal = {x: nx / long, y: ny / long, z: nz / long};
    // The level direction in the sheet. Any does for a flat one, and most outlines follow the axes.
    final level = flat < 1e-6 * long ? {x: 1.0, y: 0.0, z: 0.0} : {x: -ny / flat, y: nx / flat, z: 0.0};
    final up = {
      x: normal.y * level.z - normal.z * level.y,
      y: normal.z * level.x - normal.x * level.z,
      z: normal.x * level.y - normal.y * level.x
    };
    final axes = [level, up, normal], half:Array<Float> = [];
    var x = 0.0, y = 0.0, z = 0.0;
    for (a in axes) {
      var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
      for (p in face) for (rise in [0.0, height]) {
        final at = p.x * a.x + p.y * a.y + (p.z + rise) * a.z;
        low = Math.min(low, at);
        high = Math.max(high, at);
      }
      final middle = (low + high) / 2;
      half.push((high - low) / 2);
      x += a.x * middle;
      y += a.y * middle;
      z += a.z * middle;
    }
    return new OrientedBox(id, {x: x, y: y, z: z}, axes, half);
  }

  /** Members are drawn in elevation, with their depth across it. Joists and floor tracks are drawn in plan. */
  static function member(host:String, m:CutMember, flat:Bool,
      world:(Float, Float, Float) -> RoofVertex):OrientedBox {
    final c = m.component, line = m.strap;
    var along = m.centerX(), rise = m.centerZ(), dx = 1.0, dz = 0.0, long = c.width / 2, short = c.height / 2;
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
    final centre = local(along, flat ? c.depth / 2 : c.offset, rise), zero = world(0, 0, 0);
    function axis(x:Float, across:Float, z:Float):RoofVertex {
      final p = local(x, across, z);
      return {x: p.x - zero.x, y: p.y - zero.y, z: p.z - zero.z};
    }
    return new OrientedBox(host + "/" + c.id, centre, [axis(dx, 0, dz), axis(-dz, 0, dx), axis(0, 1, 0)],
      [long, short, c.depth / 2]);
  }
}
