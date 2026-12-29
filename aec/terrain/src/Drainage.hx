package materia.terrain;

import materia.terrain.Terrain.Segment;
import materia.terrain.Terrain.Vertex;

struct DrainSpec {
  public final outlets:String;
  public final channels:String;
  public final profile:Null<ChannelCut.ChannelProfile> = null;
  public final visible:Bool = true;
}

class FlowNode {
  public final point:Vertex;
  public final neighbors:Array<Int> = [];
  public var next = -1;
  public var surveyId = "";
  /** What messages call the survey point here, empty on a node that is not surveyed. */
  public var name = "";
  public var assigned = false;
  public var channel = false;
  public var outlet = false;
  public var areaM2 = 0.0;
  public function new(p:Vertex) point = p;
}

/** Single-direction routing on the finished TIN. Area is horizontal catchment, not discharge. */
class Drainage {
  public final nodes:Array<FlowNode> = [];
  public final outlets:Array<FlowNode> = [];
  public final lows:Array<FlowNode> = [];
  public private(set) var trappedM2 = 0.0;
  public private(set) var cut:Null<ChannelCut>;
  public private(set) var channelM = 0.0;

  final indices:Map<String, Int> = [];
  function new() {}

  /** Connect within a containing face, then follow existing downhill links.
      A roof discharge does not add a second copy of the ground catchment. */
  public function route(sample:Earthworks.GradeSample, blocked:(Vertex, Vertex) -> Bool):Array<FlowNode> {
    final start = sample.point;
    var best:Array<FlowNode> = [];
    var priority = -1;
    var distance = Math.POSITIVE_INFINITY;
    for (p in sample.corners) {
      if (p.z > start.z + 0.0001) continue;
      final index = indices.get(key(p) + "," + Math.fround(p.z * 10000));
      if (index == null) continue;
      final path:Array<FlowNode> = [];
      var i:Int = index;
      var last = start;
      var channel = false;
      while (i >= 0) {
        final node = nodes[i];
        if (blocked(last, node.point)) break;
        path.push(node);
        if (node.channel) channel = true;
        last = node.point;
        i = node.next;
      }
      if (i >= 0 || path.length == 0) continue;
      final end = path[path.length - 1];
      final dx = start.x - p.x;
      final dy = start.y - p.y;
      final d = dx * dx + dy * dy;
      final rank = if (!end.outlet) 0 else if (channel || end.assigned) 2 else 1;
      if (d < 1e-8) return path;
      if (rank > priority || (rank == priority && d < distance)) {
        best = path;
        priority = rank;
        distance = d;
      }
    }
    return best;
  }

  // Use the survey perimeter, since clipped grade patches have internal unpaired edges.
  static function perimeter(site:Terrain):Array<Segment> {
    final edges:Map<Int, Segment> = [];
    function edge(i:Int, j:Int):Void {
      final key = i < j ? i * site.vertices.length + j : j * site.vertices.length + i;
      if (!edges.remove(key)) edges.set(key, Segment(site.vertices[i], site.vertices[j]));
    }
    for (f in site.faces) {
      edge(f.a, f.b);
      edge(f.b, f.c);
      edge(f.c, f.a);
    }
    return [for (e in edges) e];
  }

  static function onEdge(p:Vertex, e:Segment):Bool {
    final x = e.b.x - e.a.x;
    final y = e.b.y - e.a.y;
    final t = Math.max(0, Math.min(1, ((p.x - e.a.x) * x + (p.y - e.a.y) * y) / (x * x + y * y)));
    return Math.abs(e.a.x + t * x - p.x) < 0.0001 && Math.abs(e.a.y + t * y - p.y) < 0.0001;
  }

  /** The nodes after `from` on the straight run of mesh edges to `to`, empty when there is none.
      Grading splits survey edges, even far from the platform whose outline cuts them, so a run
      can pass nodes that are not surveyed. */
  public function follow(from:Int, to:Int):Array<Int> {
    final a = nodes[from].point;
    final b = nodes[to].point;
    final x = b.x - a.x;
    final y = b.y - a.y;
    final length = Math.sqrt(x * x + y * y);
    final run:Array<Int> = [];
    var at = from;
    var along = 0.0;
    while (!nodes[at].neighbors.contains(to)) {
      var next = -1;
      var nearest = length;
      for (i in nodes[at].neighbors) {
        final p = nodes[i].point;
        final u = ((p.x - a.x) * x + (p.y - a.y) * y) / length;
        if (nodes[i].surveyId != "" || u <= along || u >= nearest
          || Math.abs((p.x - a.x) * y - (p.y - a.y) * x) > length * 0.0001) {
          continue;
        }
        next = i;
        nearest = u;
      }
      if (next < 0) return [];
      run.push(next);
      at = next;
      along = nearest;
    }
    run.push(to);
    return run;
  }

  // Leave out the nodes where the grade does not change. A channel's profile needs only its bends.
  static function bends(run:Array<Vertex>):Array<Vertex> {
    final result = [run[0]];
    for (i in 1...run.length - 1) {
      final a = result[result.length - 1];
      final p = run[i];
      final b = run[i + 1];
      final x = b.x - a.x;
      final y = b.y - a.y;
      final t = ((p.x - a.x) * x + (p.y - a.y) * y) / (x * x + y * y);
      if (Math.abs(a.z + t * (b.z - a.z) - p.z) > 0.0001) result.push(p);
    }
    result.push(run[run.length - 1]);
    return result;
  }

  static function key(p:Vertex):String return Math.fround(p.x * 10000) + "," + Math.fround(p.y * 10000);

  public static function create(site:Terrain, surface:Earthworks, spec:DrainSpec):Result<Drainage, String> {
    final result = Drainage();
    final nodes = result.nodes;
    final positions:Map<String, Int> = [];
    final indices = result.indices;
    function index(p:Vertex):Int {
      final xy = key(p);
      final xyz = xy + "," + Math.fround(p.z * 10000);
      final existing = indices.get(xyz);
      if (existing != null) return existing;
      final i = nodes.length;
      nodes.push(FlowNode(p));
      indices.set(xyz, i);
      positions.set(xy, positions.exists(xy) ? -1 : i);
      return i;
    }
    function link(i:Int, j:Int):Void {
      if (!nodes[i].neighbors.contains(j)) {
        nodes[i].neighbors.push(j);
        nodes[j].neighbors.push(i);
      }
    }
    for (f in surface.faces) {
      final a = surface.vertices[f.a];
      final b = surface.vertices[f.b];
      final c = surface.vertices[f.c];
      final area = Math.abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2e6;
      // Vertical risers and retaining walls must not connect upper and lower surfaces.
      if (area < 1e-12) continue;
      final i = index(a);
      final j = index(b);
      final k = index(c);
      link(i, j);
      link(j, k);
      link(k, i);
      for (v in [i, j, k]) nodes[v].areaM2 += area / 3;
    }
    final ids = [for (i in 0...site.points.length) site.points[i].id => key(site.vertices[i])];
    final names = [for (p in site.points) p.id => p.name()];
    function name(id:String):String return names.get(id) ?? "#" + id;
    function lookup(id:String):Result<Int, String> {
      final xy = ids.get(id);
      if (xy == null) return Err('Unknown drainage point #$id');
      final i = positions.get(xy);
      if (i == null || i < 0) return Err('Choose a drainage point away from a grade break at ${name(id)}');
      return Ok(i);
    }
    for (id => value in ids) {
      final i = positions.get(value);
      if (i != null && i >= 0) {
        nodes[i].surveyId = id;
        nodes[i].name = name(id);
      }
    }
    for (id in spec.outlets.split(" ")) {
      if (id != "") {
        final node = nodes[try lookup(id)];
        node.assigned = true;
        node.outlet = true;
      }
    }
    final paths:Array<Array<Vertex>> = [];
    for (path in spec.channels.split(";")) {
      if (path.trim() != "") {
        final points:Array<Vertex> = [];
        var last = -1;
        for (id in path.split(" ")) {
          if (id != "") {
            final i = try lookup(id);
            if (last < 0) {
              points.push(nodes[i].point);
            }
            else {
              final from = nodes[last].point;
              final to = nodes[i].point;
              final run = result.follow(last, i);
              if (run.length == 0) {
                final leg = Segment(from, to);
                return Err(nodes.exists(n -> positions.get(key(n.point)) == -1 && onEdge(n.point, leg))
                  ? 'Channel crosses a vertical grade edge before ${name(id)}'
                  : 'Channel must follow a finished terrain edge to ${name(id)}');
              }
              final length = Math.sqrt((to.x - from.x) * (to.x - from.x) + (to.y - from.y) * (to.y - from.y));
              var at = last;
              for (j in run) {
                final n = nodes[at];
                final p = n.point;
                final q = nodes[j].point;
                final x = p.x - q.x;
                final y = p.y - q.y;
                final z = p.z - q.z;
                // Every part of the leg falls, in proportion to its share of the length.
                if (z * length < 0.0001 * Math.sqrt(x * x + y * y))
                  return Err('Channel must fall downhill to ${name(id)}');
                if (n.channel || n.outlet) return Err("A channel cannot branch or continue past an outlet");
                n.channel = true;
                n.next = j;
                result.channelM += Math.sqrt(x * x + y * y + z * z) / 1000;
                at = j;
              }
              final kept = bends([from].concat([for (j in run) nodes[j].point]));
              for (k in 1...kept.length) points.push(kept[k]);
            }
            last = i;
          }
        }
        if (points.length < 2) return Err("A channel requires two or more survey point IDs");
        paths.push(points);
      }
    }
    if (spec.profile != null) {
      final cut = try ChannelCut.create(paths, spec.profile);
      if (paths.length > 0) result.cut = cut;
    }

    final boundary = perimeter(site);
    final queue:Array<Int> = [];
    final routed = [for (_ in nodes) false];
    // Choose steepest descent, then spread routes back across level patches.
    for (i in 0...nodes.length) {
      final n = nodes[i];
      final p = n.point;
      if (!n.channel && !n.outlet) {
        var best = 0.0;
        for (j in n.neighbors) {
          final q = nodes[j].point;
          final x = p.x - q.x;
          final y = p.y - q.y;
          if (Math.fround(p.z * 10000) <= Math.fround(q.z * 10000)) continue;
          final slope = (p.z - q.z) / Math.sqrt(x * x + y * y);
          if (slope > best) {
            best = slope;
            n.next = j;
          }
        }
        if (n.next < 0 && boundary.exists(e -> onEdge(p, e))) n.outlet = true;
      }
      if (n.outlet || n.next >= 0) {
        queue.push(i);
        routed[i] = true;
      }
    }
    var cursor = 0;
    function spread():Void {
      while (cursor < queue.length) {
        final i = queue[cursor++];
        for (j in nodes[i].neighbors) {
          if (!routed[j]
            && Math.fround(nodes[i].point.z * 10000) == Math.fround(nodes[j].point.z * 10000)) {
            nodes[j].next = i;
            routed[j] = true;
            queue.push(j);
          }
        }
      }
    }
    spread();
    // A closed flat counts as one depression.
    for (i in 0...nodes.length) {
      if (!routed[i]) {
        queue.push(i);
        routed[i] = true;
        spread();
      }
    }
    final incoming = [for (_ in nodes) 0];
    for (n in nodes) {
      if (n.next >= 0) incoming[n.next]++;
    }
    final ready = [for (i in 0...nodes.length) if (incoming[i] == 0) i];
    cursor = 0;
    while (cursor < ready.length) {
      final n = nodes[ready[cursor++]];
      if (n.next >= 0) {
        nodes[n.next].areaM2 += n.areaM2;
        if (--incoming[n.next] == 0) ready.push(n.next);
      } else if (n.outlet) {
        result.outlets.push(n);
      }
      else {
        result.lows.push(n);
        result.trappedM2 += n.areaM2;
      }
    }
    return Ok(result);
  }
}
