package bimkit.core;

typedef PlanPoint = {x:Int, y:Int}

private class Run {
  public final a:PlanPoint;
  public final b:PlanPoint;
  public final direction:Int;
  public final source:Boundary;
  public var used:Bool;
  public function new(a:PlanPoint, b:PlanPoint, direction:Int, source:Boundary) {
    this.a = a;
    this.b = b;
    this.direction = direction;
    this.source = source;
    used = false;
  }
}

/** A closed loop of exposed room boundaries, with occupied space to the left.
    Points omit collinear seams. Spans retain every original owner and face. */
class Perimeter {
  public final points:Array<PlanPoint>;
  public final spans:Array<Boundary>;
  public final signedArea:Float;

  function new(runs:Array<Run>) {
    points = [];
    spans = [];
    var previous = runs[runs.length - 1];
    var area = 0.0;
    for (run in runs) {
      if (previous.direction != run.direction) points.push(run.a);
      spans.push(run.source);
      area += (run.a.x * 1.0 - runs[0].a.x) * (run.b.y * 1.0 - run.a.y);
      previous = run;
    }
    signedArea = area;
  }

  public function courtyard():Bool return signedArea < 0;

  public static function trace(boundaries:Array<Boundary>):Result<Array<Perimeter>, String> {
    final starts = new Map<String, Array<Run>>();
    final runs:Array<Run> = [];
    function key(p:PlanPoint):String return p.x + ":" + p.y;
    for (edge in boundaries) {
      if (edge.neighbor == null) {
        final direction = switch edge.face {
          case South: 0;
          case East: 1;
          case North: 2;
          case West: 3;
        };
        final p = {x: edge.x1, y: edge.y1}, q = {x: edge.x2, y: edge.y2};
        if (direction % 2 == 0 ? p.x >= q.x || p.y != q.y : p.y >= q.y || p.x != q.x)
          return Err("Invalid exposed boundary on " + edge.owner);
        final run = new Run(direction < 2 ? p : q, direction < 2 ? q : p, direction, edge);
        runs.push(run);
        final id = key(run.a);
        final list = starts.get(id);
        if (list == null) starts.set(id, [run]);
        else list.push(run);
      }
    }
    runs.sort((a, b) -> a.a.x != b.a.x ? std.Comparison.compare(a.a.x, b.a.x)
      : a.a.y != b.a.y ? std.Comparison.compare(a.a.y, b.a.y) : a.direction - b.direction);
    final loops:Array<Perimeter> = [];
    for (first in runs) {
      if (!first.used) {
        final path:Array<Run> = [];
        var current = first;
        while (true) {
          current.used = true;
          path.push(current);
          final id = key(current.b);
          // Prefer a left turn at point contacts to keep components separate.
          var next:Null<Run> = null;
          var best = 4;
          for (candidate in starts.get(id) ?? []) {
            final rank = (current.direction - candidate.direction + 5) % 4;
            if (rank < best) {
              best = rank;
              next = candidate;
            }
          }
          if (next == null || best == 3) return Err("Open perimeter at " + id);
          if (next == first) break;
          if (next.used) return Err("Ambiguous perimeter at " + id);
          current = next;
        }
        final loop = new Perimeter(path);
        if (loop.signedArea == 0) return Err("Empty perimeter");
        loops.push(loop);
      }
    }
    return Ok(loops);
  }
}
