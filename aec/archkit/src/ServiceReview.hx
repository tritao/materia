package archkit;

import archkit.ServiceLayout.ServiceSegment;
import framingkit.OrientedBox;

/** A segment of a run, or a service box as segment 0, that reaches into the element or run `other` by `overlap` mm. */
struct ServiceClash {
  public final run:String;
  public final segment:Int;
  public final other:String;
  public final overlap:Float;
}

/** Route lengths in a validated containment tree. Each circuit uses a common
    segment once regardless of downstream device count. No conductor sizing. */
class ServiceReview {
  public final circuitMetres:Map<String, Float> = [];
  public private(set) var longest = 0.0;
  public private(set) var shared = 0.0;
  public private(set) var peak = 0;
  final groups:Map<String, Array<String>> = [];
  final segments:Array<ServiceSegment>;

  public function new(routes:Array<ServiceSegment>) {
    segments = routes.filter(s -> s.system == "electrical");
    final parent:Map<String, ServiceSegment> = [];
    for (s in segments) parent.set(s.b.id, s);
    for (s in segments) if (s.b.circuit != "") {
      final circuit = s.b.circuit;
      var p = s.b, path = 0.0;
      var hops = 0;
      while (p.device != "board") {
        if (++hops > segments.length) throw new Exception("Cycle in electrical route");
        final edge = parent.get(p.id) ?? throw new Exception("Missing upstream containment");
        final users = groups.get(p.id) ?? [];
        final metres = edge.length() / 1000;
        if (!users.contains(circuit)) {
          users.push(circuit);
          groups.set(p.id, users);
          circuitMetres.set(circuit, (circuitMetres.get(circuit) ?? 0) + metres);
          if (users.length == 2) shared += metres;
          if (users.length > peak) peak = users.length;
        }
        path += metres;
        p = edge.a;
      }
      longest = Math.max(longest, path);
    }
  }

  /** The circuits in one conduit segment. */
  public function circuits(s:ServiceSegment):Array<String> return groups.get(s.b.id) ?? [];

  public function csv():String {
    final rows = ["run,segment,start,end,diameter_mm,length_mm,circuit_count,circuits"];
    final text = QuantityExport.field;
    for (s in segments) {
      final users = groups.get(s.b.id) ?? [];
      users.sort((a, b) -> std.Comparison.compare(a, b));
      rows.push('${text(s.id)},${s.index},${text(s.a.id)},${text(s.b.id)},${s.diameter},${s.length()},${users.length},${text(users.join(" "))}');
    }
    return rows.join("\r\n") + "\r\n";
  }

  /** Where a service runs into steel, a raft anchor, a beam, a column, a door or window, a roof panel or its edge, a board or cabinet, the space over a hatch or another run, and where a box meets wall steel. Runs may meet at a shared point. */
  public static function clashes(plan:Plan):Result<Array<ServiceClash>, String> {
    final routes = try ServiceLayout.resolve(plan), result:Array<ServiceClash> = [];
    if (routes.length == 0 && plan.building.serviceBoxes.length == 0) return Ok(result);
    final frame = new framingkit.ResolvedFraming(plan.building);
    final boxes = OrientedBox.steel(frame).concat(OrientedBox.openings(plan.building))
      .concat(OrientedBox.roofing(plan.building)).concat(OrientedBox.anchors(frame));
    for (b in plan.building.beams)
      boxes.push(OrientedBox.aligned(b.spec.id, [b.left, b.south, b.bottom], [b.sizeX(), b.sizeY(), b.spec.depth]));
    for (c in plan.building.columns)
      boxes.push(OrientedBox.aligned(c.id, [c.left(), c.south(), c.bottom], [c.width, c.depth, c.height]));
    for (made in frame.serviceFrames) for (p in made.parts) {
      final box = framingkit.ServiceFrameSteel.box(p);
      boxes.push(OrientedBox.aligned(p.id, box.low, box.size));
    }
    for (h in try CeilingHatch.resolve(plan))
      boxes.push(OrientedBox.aligned(h.id, [h.x, h.y, h.z], [h.width, h.depth, CeilingHatch.headroom]));
    for (b in plan.building.serviceBoxes)
      boxes.push(OrientedBox.aligned(b.id, [b.x, b.y, b.z], [b.width, b.depth, b.height]));
    steel(frame, result);
    for (i in 0...routes.length) {
      final s = routes[i], radius = s.diameter / 2;
      function found(other:String, gap:Float):Void {
        final overlap = Math.round(-gap * 1000) / 1000;
        if (overlap > 0) result.push(new ServiceClash(s.id, s.index, other, overlap));
      }
      for (box in boxes) if (near(s, box) && !own(plan.building, box.id, s))
        found(box.id, distance(s, t -> box.square(s.a.x + (s.b.x - s.a.x) * t, s.a.y + (s.b.y - s.a.y) * t,
        s.a.z + (s.b.z - s.a.z) * t)) - radius);
      for (j in i + 1...routes.length) {
        final o = routes[j];
        if (!joined(s, o)) found(o.id, distance(s, t -> square(o, s.a.x + (s.b.x - s.a.x) * t,
          s.a.y + (s.b.y - s.a.y) * t, s.a.z + (s.b.z - s.a.z) * t)) - radius - o.diameter / 2);
      }
    }
    return Ok(result);
  }

  /** A tee or bend is intended. Two runs that leave their shared point in the same direction are not. */
  static function joined(s:ServiceSegment, o:ServiceSegment):Bool {
    final start = s.a.id == o.a.id || s.a.id == o.b.id;
    if (!start && s.b.id != o.a.id && s.b.id != o.b.id) return false;
    final p = start ? s.a : s.b, q = start ? s.b : s.a, r = o.a.id == p.id ? o.b : o.a;
    final ux = q.x - p.x, uy = q.y - p.y, uz = q.z - p.z, vx = r.x - p.x, vy = r.y - p.y, vz = r.z - p.z;
    return ux * vx + uy * vy + uz * vz < (1 - 1e-9) * s.length() * o.length();
  }

  /** A quick test that leaves out the boxes on the other side of the house. */
  static function near(s:ServiceSegment, box:OrientedBox):Bool {
    final r = box.reach(), c = box.centre, d = s.diameter / 2;
    return Math.min(s.a.x, s.b.x) - d < c.x + r.x && Math.max(s.a.x, s.b.x) + d > c.x - r.x
      && Math.min(s.a.y, s.b.y) - d < c.y + r.y && Math.max(s.a.y, s.b.y) + d > c.y - r.y
      && Math.min(s.a.z, s.b.z) - d < c.z + r.z && Math.max(s.a.z, s.b.z) + d > c.z - r.z;
  }

  /** Power runs belong in the board and data runs in the cabinet, which also has a mains socket. */
  static function own(building:bimkit.core.Building, id:String, s:ServiceSegment):Bool {
    final box = building.serviceBoxes.find(b -> b.id == id);
    return box != null && (s.system == (box.spaces > 0 ? "electrical" : "telecom")
      || s.b.device == "socket" && box.holds(s.b.x, s.b.y, s.b.z));
  }

  /** A box has to fit between the wall members. Braces are measured along their centre line. */
  static function steel(frame:framingkit.ResolvedFraming, result:Array<ServiceClash>):Void {
    for (run in frame.walls) for (box in frame.building.serviceBoxes) {
      if (run.storey.id != box.level) continue;
      final wall = run.wall, vertical = wall.vertical;
      // Offsets run along the left normal, which points west on a vertical wall.
      final near = (vertical ? wall.x - box.x - box.width : box.y - wall.y) * 1.0;
      final reach = near + (vertical ? box.width : box.depth);
      final start = (vertical ? box.y - wall.y : box.x - wall.x) * 1.0 - wall.startTrim;
      final end = start + (vertical ? box.depth : box.width);
      final low = box.z - run.storey.elevation * 1.0, high = low + box.height;
      for (entry in run.schedule) {
        final m = entry.member, c = m.component;
        if (c.offset - c.depth / 2 >= reach || c.offset + c.depth / 2 <= near) continue;
        var overlap = 0.0;
        if (m.braceRise == 0) overlap = Math.min(Math.min(end, c.along + c.width) - Math.max(start, c.along),
          Math.min(high, c.base + c.height) - Math.max(low, c.base));
        else for (i in 0...101) {
          final x = m.centerX() + m.braceRun() * (i / 100 - 0.5), z = m.centerZ() + m.braceRise * (i / 100 - 0.5);
          overlap = Math.max(overlap,
            c.width / 2 - Math.max(Math.max(start - x, x - end), Math.max(low - z, z - high)));
        }
        if (overlap > 0.001) result.push(new ServiceClash(box.id, 0, wall.id + "/" + c.id,
          Math.round(overlap * 1000) / 1000));
      }
    }
  }

  /** The squared distance from a point to a segment. */
  static function square(s:ServiceSegment, x:Float, y:Float, z:Float):Float {
    final ux = s.b.x - s.a.x, uy = s.b.y - s.a.y, uz = s.b.z - s.a.z;
    final t = ((x - s.a.x) * ux + (y - s.a.y) * uy + (z - s.a.z) * uz) / (ux * ux + uy * uy + uz * uz);
    final u = Math.max(0, Math.min(1, t));
    final dx = x - s.a.x - ux * u, dy = y - s.a.y - uy * u, dz = z - s.a.z - uz * u;
    return dx * dx + dy * dy + dz * dz;
  }

  /** The least distance along a segment to a convex body, whose squared distance has a single valley. */
  static function distance(s:ServiceSegment, square:Float->Float):Float {
    var low = 0.0, high = 1.0;
    while ((high - low) * s.length() > 0.0001) {
      final a = low + (high - low) / 3, b = high - (high - low) / 3;
      if (square(a) <= square(b)) high = b;
      else low = a;
    }
    return Math.sqrt(square((low + high) / 2));
  }

  public static function clashCsv(plan:Plan):Result<String, String> {
    final rows = ["run,segment,other,overlap_mm"], text = QuantityExport.field;
    for (c in try clashes(plan)) rows.push('${text(c.run)},${c.segment},${text(c.other)},${c.overlap}');
    return Ok(rows.join("\r\n") + "\r\n");
  }
}
