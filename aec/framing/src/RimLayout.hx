package materia.framing;

import materia.bim.core.Storey.FrameFixing;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedFloorFraming;
import materia.framing.ResolvedFraming.ResolvedWallFraming;

struct RimIssue {
  public final lo:Float;
  public final hi:Float;
  public final reason:String;
  public final blocked:Bool = false;
}

struct RimSupport {
  public final target:String;
  public final mode:String;
  public final lo:Float;
  public final hi:Float;
  public final wall:Null<ResolvedWallFraming>;
}

struct RimContact {
  public final u:Float;
  public final x:Float;
  public final y:Float;
  public final target:String;
  public final rail:Null<MemberSchedule>;
  public final station:Float;
  public final across:Float;
}

/** All spans and stations are measured along the rim, including reversed X-span decks. */
class RimLayout {
  public static inline final pitch = 600;
  static inline final separation = 40;

  public static function supports(frame:ResolvedFraming, run:ResolvedFloorFraming, rim:String,
      ?selected:Map<String, String>):Array<RimSupport> {
    final p = run.panel;
    final edge = run.schedule.find(e -> e.member.component.id == "rim/" + rim)
      ?? throw Exception("Missing bearing rim");
    final v = edge.member.centerZ();
    final z = p.base(run.storey.elevation);
    final cross = p.turned ? p.part.x + v : p.part.y + v;
    final length = p.across();
    final list:Array<RimSupport> = [];
    function local(along:Float):Float return p.turned ? p.part.y + p.part.depth - along : along - p.part.x;
    function add(id:String, a:Float, b:Float, wall:Null<ResolvedWallFraming>):Void {
      final lo = Math.max(0, Math.min(local(a), local(b)));
      final hi = Math.min(length, Math.max(local(a), local(b)));
      if (hi > lo) list.push(RimSupport(id, wall == null ? "concreteBeam" : "wall", lo, hi, wall));
    }
    for (lower in frame.walls) {
      final w = lower.wall;
      if ((selected != null && !selected.exists(w.id)) || w.vertical != p.turned || w.bearing == "no" || w.steelRoofHead
        || lower.storey.elevation + lower.storey.clearHeight != z) {
        continue;
      }
      final origin = w.vertical ? w.bottom() : w.left();
      final offset = w.vertical ? w.x - cross : cross - w.y;
      var start = Math.POSITIVE_INFINITY;
      var end = Math.NEGATIVE_INFINITY;
      for (e in lower.schedule) {
        if (e.member.role == "top-track") {
          final m = e.member;
          if (Math.abs(offset - m.component.offset) > m.component.depth / 2 - 12
            || Math.abs(lower.storey.elevation + m.centerZ() + m.component.height / 2 - z) > 0.001) {
            continue;
          }
          start = Math.min(start, origin + m.component.along);
          end = Math.max(end, origin + m.component.along + m.length);
        }
      }
      if (end <= start) continue;
      // A returning track stops at the steel face of the corner host.
      // Its steel closes the run to the junction, but cannot take this row's holes.
      for (node in lower.junctions) {
        if (node.kind == Corner) {
          final joint = w.vertical ? node.y : node.x;
          for (peer in node.contacts) {
            if (peer.wall.vertical != w.vertical
              && peer.wall.assembly.wallContribution == SteelFraming.ID && !peer.wall.steelRoofHead) {
              final half = SteelFraming.track(peer.wall).web / 2;
              if (Math.abs(start - joint - half) < 0.001) start = joint;
              if (Math.abs(end - joint + half) < 0.001) end = joint;
            }
          }
        }
      }
      add(w.id, start, end, lower);
    }
    if (selected == null) {
      for (b in frame.building.beams) {
        final side = p.turned ? b.left : b.south;
        if (b.vertical != p.turned || b.bottom + b.spec.depth != z || b.spec.depth < BaseAnchor.drillDepth + 20
          || cross < side + 60 || cross > side + b.spec.width - 60) {
          continue;
        }
        final a = p.turned ? b.south : b.left;
        var lo = a;
        var hi = a + b.span;
        // Adjacent beams finish at opposite faces of a shared column.
        // Only a flush head directly under the rim completes that contact.
        for (c in frame.building.columns) {
          if ((c.id == b.spec.start || c.id == b.spec.end) && c.bottom + c.height == z) {
            final left = p.turned ? c.left() : c.south();
            if (cross < left || cross > left + (p.turned ? c.width : c.depth)) continue;
            final center = p.turned ? c.y : c.x;
            lo = Math.min(lo, center);
            hi = Math.max(hi, center);
          }
        }
        if (Math.max(local(a), local(a + b.span)) > 0 && Math.min(local(a), local(a + b.span)) < length)
          add(b.spec.id, lo, hi, null);
      }
    }
    list.sort((a, b) -> a.lo != b.lo ? std.Comparison.compare(a.lo, b.lo) : std.Comparison.compare(a.target, b.target));
    return list;
  }

  public static function coverage(list:Array<RimSupport>, length:Float, rim:String):Null<RimIssue> {
    var end = 0.0;
    for (s in list) {
      if (s.lo > end + 0.001) return gap(rim, end, s.lo);
      if (s.lo < end - 0.001) {
        return RimIssue(s.lo, Math.min(end, s.hi),
          'Ambiguous supports at $rim rim near ${s.lo} mm');
      }
      end = s.hi;
    }
    return end < length - 0.001 ? gap(rim, end, length) : null;
  }

  static function gap(rim:String, a:Float, b:Float):RimIssue
    return RimIssue(a, b, 'No clear contact at $rim rim: unsupported from $a to $b mm');

  public static function plan(frame:ResolvedFraming, run:ResolvedFloorFraming,
      specs:Array<FrameFixing>):Array<RimContact> {
    final p = run.panel;
    final rim = specs[0].rim;
    final list = supports(frame, run, rim).filter(s -> specs.exists(f -> f.target == s.target
      && (f.mode == s.mode || (f.mode == "dowelledBeam" && s.mode == "concreteBeam"))));
    if (list.length != specs.length) throw Exception('Invalid or duplicate support on #${p.id} $rim rim');
    return switch assess(frame, run, rim, list) {
      case Ok(row): row;
      case Err(issue): throw Exception(issue.reason);
    };
  }

  /** Run exactly the same non-mutating checks for a preview and for authored fixings. */
  public static function assess(frame:ResolvedFraming, run:ResolvedFloorFraming, rim:String, list:Array<RimSupport>,
      ?blocked:(Float, String) -> Void):Result<Array<RimContact>, RimIssue> {
    final p = run.panel;
    final length = p.across();
    final edge = run.schedule.find(e -> e.member.component.id == "rim/" + rim)
      ?? throw Exception("Missing bearing rim");
    final problem = coverage(list, length, rim);
    if (problem != null) return Err(problem);
    final contacts:Array<RimContact> = [];
    final groups:Array<Int> = [];
    final v = edge.member.centerZ();
    final joists = run.schedule.filter(e -> e.member.role == "joist");
    for (i in 0...list.length) {
      final s = list[i];
      final wall = s.wall;
      final beam = wall == null ? frame.building.beams.find(b -> b.spec.id == s.target) : null;
      final first = contacts.length;
      for (k in Math.ceil(s.lo / 5)...Math.floor(s.hi / 5) + 1) {
        final u = k * 5.0;
        final joist = joists.find(j -> Math.abs(j.member.centerX() - u) < 36);
        if (joist != null || !FrameBearing.clear(edge, u)) {
          if (blocked != null) blocked(u, p.id + "/" + (joist ?? edge).member.component.id);
          continue;
        }
        final x = p.part.x + p.planX(u, v);
        final y = p.part.y + p.planY(u, v);
        if (wall != null) {
          final w = wall.wall;
          final along = w.vertical ? y - w.bottom() : x - w.left();
          final stud = wall.schedule.find(e -> e.member.role == "stud" && Math.abs(e.member.centerX() - along) < 36);
          if (stud != null) {
            if (blocked != null) blocked(u, w.id + "/" + stud.member.component.id);
            continue;
          }
          final rail = wall.schedule.find(e -> e.member.role == "top-track"
            && FrameBearing.clear(e, along - e.member.component.along));
          if (rail == null) {
            if (blocked != null) {
              final track = wall.schedule.find(e -> e.member.role == "top-track" && along >= e.member.component.along
                && along <= e.member.component.along + e.member.length);
              blocked(u, track == null ? w.id : w.id + "/" + track.member.component.id);
            }
            continue;
          }
          final m = rail.member;
          final across = (w.vertical ? w.x - x : y - w.y) - m.component.offset;
          contacts.push(RimContact(u, x, y, s.target, rail, station: along - m.component.along, across:));
        } else {
          if (beam == null || x < beam.left + 60 || x > beam.left + beam.sizeX() - 60
            || y < beam.south + 60 || y > beam.south + beam.sizeY() - 60) {
            if (blocked != null) blocked(u, s.target);
            continue;
          }
          contacts.push(RimContact(u, x, y, s.target, null, station: 0, across: 0));
        }
        groups.push(i);
      }
      if (contacts.length == first) {
        return Err(RimIssue(s.lo, s.hi, 'No clear contact at $rim rim on #${s.target}',
          true));
      }
    }
    return distribute(contacts, groups, length, rim);
  }

  /** Shortest path by row size. The moving minimum includes only predecessors
      within pitch on this or the immediately preceding support. */
  static function distribute(points:Array<RimContact>, groups:Array<Int>, length:Int,
      rim:String):Result<Array<RimContact>, RimIssue> {
    final n = points.length;
    final last = groups[n - 1];
    for (i in 0...n + 1) {
      final a = i == 0 ? 0.0 : points[i - 1].u;
      final b = i == n ? length : points[i].u;
      if (b - a > pitch) {
        return Err(RimIssue(a, b,
          'No clear contact at $rim rim: $a to $b mm exceeds $pitch mm pitch', true));
      }
    }
    final minimum = FrameBearing.stations(length).max(last + 1);
    return solve(points, groups, length, rim, minimum);
  }

  static function solve(points:Array<RimContact>, groups:Array<Int>, length:Int, rim:String,
      minimum:Int):Result<Array<RimContact>, RimIssue> {
    final n = points.length;
    final last = groups[n - 1];
    final step = length / minimum;
    final parents:Array<Array<Int>> = [];
    final inf = Math.POSITIVE_INFINITY;
    var costs = [for (i in 0...n) groups[i] == 0 && points[i].u <= pitch ? Math.abs(points[i].u - step / 2) : inf];
    for (row in 1...n) {
      final next:Array<Float> = [];
      final prev:Array<Int> = [];
      final queue:Array<Int> = [];
      var head = 0;
      var cursor = 0;
      var best = -1;
      final ideal = Math.min(length - 20, (row + 0.5) * step);
      for (i in 0...n) {
        final u = points[i].u;
        while (cursor < i && points[cursor].u <= u - separation) {
          if (costs[cursor] < inf) {
            while (queue.length > head && costs[queue[queue.length - 1]] > costs[cursor]) queue.pop();
            queue.push(cursor);
          }
          cursor++;
        }
        while (head < queue.length
          && (points[queue[head]].u < u - pitch || groups[queue[head]] < groups[i] - 1)) {
          head++;
        }
        final parent = head < queue.length ? queue[head] : -1;
        prev.push(parent);
        next.push(parent < 0 ? inf : costs[parent] + Math.abs(u - ideal));
        if (parent >= 0 && row + 1 >= minimum && groups[i] == last && length - u <= pitch
          && (best < 0 || next[i] < next[best])) {
          best = i;
        }
      }
      if (queue.length == 0) break;
      parents.push(prev);
      if (best >= 0) {
        // If a blocked zone forced extra fixings, balance the row against its actual count.
        if (row + 1 > minimum) return solve(points, groups, length, rim, row + 1);
        final result = [points[best]];
        while (parents.length > 0) {
          final layer = parents.pop() ?? throw Exception("Missing rim solution");
          best = layer[best];
          result.push(points[best]);
        }
        result.reverse();
        return Ok(result);
      }
      costs = next;
    }
    return Err(RimIssue(0, length, 'No clear contact at $rim rim within $pitch mm pitch', true));
  }
}
