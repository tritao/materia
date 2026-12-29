package materia.bim.core;

import materia.bim.core.PolygonRoom.Corner;
import materia.terrain.ChannelVolume;
import materia.terrain.Drainage.FlowNode;
import materia.terrain.GradeFootprint;
import materia.terrain.Terrain.Vertex;

struct DrainageIssue {
  public final kind:String;
  public final message:String;
  public final x:Float;
  public final y:Float;
  public final from:Vertex;
  public final to:Vertex;
  public final volumes:Array<ChannelVolume> = [];
}

/** Advisory checks against the resolved model. The runoff graph stays unchanged. */
class DrainageReview {
  public static function footprint(levels:Array<Storey>, grade:Float):Array<Array<Corner>> {
    final paths:Array<Array<Corner>> = [];
    for (storey in levels) {
      if (storey.elevation == grade) {
        for (space in storey.spaces) {
          for (p in space.parts) paths.push(rect(p.x, p.y, p.east(), p.north()));
        }
        for (w in storey.walls) {
          if (w.neighbor == "") paths.push(rect(w.left(), w.bottom(), w.right(), w.top()));
        }
        for (room in storey.polygons) paths.push(room.outer);
      }
    }
    return paths;
  }

  static function rect(x:Float, y:Float, right:Float, north:Float):Array<Corner>
    return [
      Corner("", "", x, y),
      Corner("", "", right, y),
      Corner("", "", right, north),
      Corner("", "", x, north)
    ];

  static function foundations(building:Building):Array<Array<Corner>> {
    final paths:Array<Array<Corner>> = [];
    final strips = building.foundation;
    if (strips != null) {
      for (r in strips.parts) paths.push(rect(r.west, r.south, r.east, r.north));
      for (p in strips.profiles) paths.push(p);
    }
    final raft = building.raft;
    if (raft != null) {
      for (box in raft.parts) {
        if (box.top == raft.top)
          paths.push(box.path ?? rect(box.west, box.south, box.east, box.north));
      }
    }
    for (pad in building.pads) {
      final r = pad.footprint;
      paths.push(rect(r.west, r.south, r.east, r.north));
    }
    return paths;
  }

  // Split at boundary crossings, then test interval interiors. A tangent
  // or a run along the outside edge does not pass through the footprint.
  static function entry(path:Array<Corner>, a:Vertex, b:Vertex):Null<Float> {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final cuts = [0.0, 1.0];
    var last = path[path.length - 1];
    for (p in path) {
      final u = p.x - last.x;
      final v = p.y - last.y;
      final det = dx * v - dy * u;
      if (Math.abs(det) > 1e-8) {
        final x = last.x - a.x;
        final y = last.y - a.y;
        final t = (x * v - y * u) / det;
        final s = (x * dy - y * dx) / det;
        if (t > 0 && t < 1 && s >= 0 && s <= 1) cuts.push(t);
      }
      last = p;
    }
    cuts.sort((u, v) -> std.Comparison.compare(u, v));
    for (i in 1...cuts.length) {
      if (cuts[i] - cuts[i - 1] < 1e-10) continue;
      final t = (cuts[i] + cuts[i - 1]) / 2;
      final x = a.x + t * dx;
      final y = a.y + t * dy;
      if (!PolygonRoom.contains(path, x, y)) continue;
      final q = Corner("", "", x, y);
      var edge = path[path.length - 1];
      var onEdge = false;
      for (p in path) {
        if (PolygonRoom.intersects(q, q, edge, p)) onEdge = true;
        edge = p;
      }
      if (!onEdge) return cuts[i - 1];
    }
    return null;
  }

  static function first(paths:Array<Array<Corner>>, a:Vertex, b:Vertex):Null<Float> {
    var hit:Null<Float> = null;
    for (path in paths) {
      final t = entry(path, a, b);
      if (t != null && (hit == null || t < hit)) hit = t;
    }
    return hit;
  }

  // Check actual soil removed from finished grade even in excavation view.
  // Collapse the many triangulated fragments into one warning per channel and target.
  static function conflicts(building:Building, walls:Array<Array<Corner>>, issues:Array<DrainageIssue>):Void {
    final work = building.earthworks;
    if (work == null || work.channelVolumes.length == 0) return;
    final volumes = work.channelVolumes;
    final groups:Map<Int, Array<ChannelVolume>> = [];
    function collect(piece:ChannelVolume):Void {
      final group = groups.get(piece.channel);
      if (group == null) groups.set(piece.channel, [piece]);
      else group.push(piece);
    }
    function checkPath(path:Array<Corner>, ?bottom:Float, ?top:Float):Void {
      final shape = GradeFootprint([[for (p in path) Vertex(p.x, p.y, 0)]]);
      var east = shape.west;
      var north = shape.south;
      for (p in path) {
        east = Math.max(east, p.x);
        north = Math.max(north, p.y);
      }
      for (cut in volumes) {
        if (!cut.poly.exists(p -> p.x < east) || !cut.poly.exists(p -> p.y < north)) continue;
        for (piece in cut.intersect(shape, bottom, top)) collect(piece);
      }
    }
    function report(kind:String, description:String):Void {
      final ids = [for (id in groups.keys()) id];
      ids.sort((a, b) -> std.Comparison.compare(a, b));
      for (id in ids) {
        final pieces = groups.get(id);
        if (pieces == null) continue;
        var largest = pieces[0];
        for (piece in pieces) {
          if (piece.area() > largest.area()) largest = piece;
        }
        final hit = largest.centre();
        issues.push(DrainageIssue(kind, "Channel " + id + " " + description, hit.x, hit.y, hit, hit, pieces));
      }
      groups.clear();
    }
    function boxes(parts:Array<PadFooting.ConcreteBox>):Void {
      for (p in parts) checkPath(p.path ?? rect(p.west, p.south, p.east, p.north), p.bottom, p.top);
    }
    final strip = building.foundation;
    if (strip != null) {
      boxes(strip.boxes);
      for (pour in strip.pours) checkPath(pour.path, pour.base, strip.top);
      report("channelFoundation", "intersects strip footing");
    }
    for (pad in building.pads) boxes(pad.parts);
    report("channelFoundation", "intersects pad footing");
    final raft = building.raft;
    if (raft != null) {
      boxes(raft.parts);
      report("channelFoundation", "intersects raft");
    }
    for (panel in work.wallBases) {
      for (cut in volumes) {
        for (piece in cut.intersectBase(panel)) collect(piece);
      }
    }
    report("channelFoundation", "intersects retaining wall base");
    for (path in walls) checkPath(path);
    report("channelBuilding", "enters building footprint");
  }

  public static function check(building:Building):Array<DrainageIssue> {
    final issues:Array<DrainageIssue> = [];
    final flow = building.drainage;
    if (flow == null) return issues;
    var grade = Math.POSITIVE_INFINITY;
    for (level in building.storeys) grade = Math.min(grade, level.elevation);
    final walls = footprint(building.storeys, grade);
    final bases = foundations(building);
    conflicts(building, walls, issues);
    function add(kind:String, label:String, a:Vertex, b:Vertex, t:Float):Void
      issues.push(DrainageIssue(kind, label, a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a, b));
    function tag(n:FlowNode, link:String):String return n.name == "" ? "" : " " + link + " " + n.name;
    for (roof in building.roofs) {
      for (part in roof.trim) {
        for (run in part.runs) {
          final d = run.discharge;
          if (d == null) continue;
          final label = roof.spec.label + (run.edge == "" ? "" : " " + run.edge);
          if (d.route.length == 0) add("disconnected", label + " · " + d.destination(), d.foot, d.foot, 0);
          else if (!d.route[d.route.length - 1].outlet)
            add("trappedPipe", label + " drains to a low point", d.foot, d.foot, 0);
        }
      }
    }
    for (n in flow.lows) {
      add("trapped",
        "Trapped runoff" + tag(n, "at") + " · " + n.areaM2.roundTo(1) + " m²",
        n.point, n.point, 0);
    }
    for (n in flow.nodes) {
      if (n.next >= 0) {
        final a = n.point;
        var end = flow.nodes[n.next];
        if (n.channel) {
          // Grading can split a leg between two survey points. Check it once, as a whole.
          if (n.surveyId == "") continue;
          while (end.surveyId == "" && end.next >= 0) end = flow.nodes[end.next];
        }
        final b = end.point;
        if (n.channel) {
          // A physical channel was checked over the entire cut above.
          if (flow.cut != null) continue;
          final t = first(walls, a, b);
          if (t != null) {
            add("crossing", "Channel" + tag(n, "from") + " crosses building", a, b, t);
            continue;
          }
        }
        // Only flag incoming flow. Surface triangulation also spans the
        // building itself, and outgoing runs are not evidence of ponding.
        if (a.z <= b.z + 0.0001 || bases.length == 0 || walls.exists(p -> PolygonRoom.contains(p, a.x, a.y))) continue;
        final t = first(bases, a, b);
        if (t != null && t > 0) add("foundation", "Runoff" + tag(n, "from") + " enters foundation footprint", a, b, t);
      }
    }
    return issues;
  }
}
