package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.Stair.StairStrip;

/** One prism shared by the CAD model and section views. Profiles are in XZ or YZ,
    except for horizontal profiles whose XY polygons are swept upwards. */
private typedef BandGeometry = {
  final a:Float;
  final b:Float;
  final cross:Float;
  final bottomA:Float;
  final ?bottomB:Float;
  final topA:Float;
  final ?topB:Float;
  final thickness:Float;
}

class StairPiece {

  function new(public final role:String, public final strip:Int, public final vertical:Bool,
      public final path:Array<ProfilePoint>, public final low:Float, public final high:Float,
      public final horizontal:Bool = false) {}

  public function volume():Float {
    final origin = path[0];
    var area = 0.0;
    for (i in 2...path.length) {
      final a = path[i - 1];
      final b = path[i];
      area += (a.u - origin.u) * (b.z - origin.z) - (b.u - origin.u) * (a.z - origin.z);
    }
    return Math.abs(area) * (high - low) / 2;
  }

  public static function build(s:Stair):Array<StairPiece> {
    final out:Array<StairPiece> = [];
    for (i in 0...s.strips.length) {
      final f = s.strips[i];
      if (i == 1 && s.spec.winders > 0) winders(out, s, f);
      else if (i == 1 && s.spec.stringerWidth > 0) landing(out, s, f);
      else body(out, s, f, i);
      if (s.spec.railHeight > 0) {
        if (i == 1) {
          final left = s.spec.layout.endsWith("left");
          if (s.spec.railing.includes(!left)) cornerRail(out, s, f);
          if (s.spec.railing.includes(left)) innerRail(out, s, f);
        } else {
          flightRails(out, s, f, i);
        }
      }
    }
    for (g in s.guards) guard(out, s, g);
    if (s.spec.railing.infill != "none") {
      final rails = out.filter(p -> p.role == "rail");
      final posts = out.filter(p -> p.role == "post");
      for (rail in rails) fill(out, s, rail, posts);
    }
    return out;
  }

  static function body(out:Array<StairPiece>, s:Stair, f:StairStrip, index:Int):Void {
    final base = f.vertical ? f.part.x : f.part.y;
    final side = s.spec.stringerWidth;
    final thickness = side == 0 ? 0 : s.spec.treadThickness;
    final path:Array<ProfilePoint> = [];
    for (i in 0...f.steps) {
      final a = f.at(i * f.going);
      final b = f.at((i + 1) * f.going);
      final z = (f.offset + i + 1) * s.riser - thickness;
      path.push({u: a, z: z});
      path.push({u: b, z: z});
      if (side > 0) {
        out.push(StairPiece("tread", index, f.vertical,
          [{u: a, z: z}, {u: b, z: z}, {u: b, z: z + thickness}, {u: a, z: z + thickness}], base, base + f.width));
      }
    }
    if (side == 0) {
      path.push({u: f.at(f.run), z: 0.0});
      path.push({u: f.at(0), z: 0.0});
      out.push(StairPiece("solid", index, f.vertical, path, base, base + f.width));
      return;
    }
    // A continuous inclined soffit, clipped at the floor, under the sawtooth seats.
    final z0 = (f.offset - 1) * s.riser - thickness;
    final z1 = z0 + f.steps * s.riser;
    path.push({u: f.at(f.run), z: Math.max(0, z1)});
    if (z0 < 0 && z1 > 0) path.push({u: f.at(-z0 * f.going / s.riser), z: 0.0});
    path.push({u: f.at(0), z: Math.max(0, z0)});
    for (a in [base, base + f.width - side])
      out.push(StairPiece("stringer", index, f.vertical, path, a, a + side));
  }

  static function across(s:Stair, f:StairStrip, distance:Float):Float {
    final side = (s.spec.layout.endsWith("left") ? 1 : -1) * (f.vertical ? -f.sign : f.sign);
    return (f.vertical ? f.part.x : f.part.y) + (side > 0 ? distance : f.width - distance);
  }

  /** Keep a single deck above a level frame. The two outside legs meet
      at the back rim and the inside legs meet under the re-entrant corner. */
  static function landing(out:Array<StairPiece>, s:Stair, f:StairStrip):Void {
    final side = s.spec.stringerWidth;
    final w = s.spec.width;
    final back = s.spec.layout.startsWith("u-");
    final top = (f.offset + 1) * s.riser;
    final seat = top - s.spec.treadThickness;
    final bottom = Math.max(0, seat - 2 * s.riser);
    function beam(a:Float, b:Float, left:Float, right:Float):Void {
      final cross = Math.min(across(s, f, left), across(s, f, right));
      band(out, "stringer", 1, f.vertical, {
        a: f.at(a),
        b: f.at(b),
        cross: cross,
        bottomA: bottom,
        topA: seat,
        thickness: right - left
      });
    }
    band(out, "landing", 1, f.vertical, {
      a: f.at(0),
      b: f.at(f.run),
      cross: Math.min(across(s, f, 0), across(s, f, f.width)),
      bottomA: seat,
      topA: top,
      thickness: f.width
    });
    beam(0, f.run - side, 0, side);
    beam(f.run - side, f.run, 0, f.width);
    if (back) beam(0, f.run - side, f.width - side, f.width);
    beam(0, f.run - w + side, w - side, back ? w + side : w);
  }

  /** Intersect a tread with one half-plane in local plan coordinates. */
  static function clipPlan(poly:Array<ProfilePoint>, distance:(ProfilePoint) -> Float):Array<ProfilePoint> {
    final clipped:Array<ProfilePoint> = [];
    if (poly.length == 0) return clipped;
    var a = poly[poly.length - 1];
    var da = distance(a);
    for (b in poly) {
      final db = distance(b);
      if ((da < 0 && db > 0) || (da > 0 && db < 0)) {
        final t = da / (da - db);
        clipped.push({u: a.u + (b.u - a.u) * t, z: a.z + (b.z - a.z) * t});
      }
      if (db >= 0) clipped.push(b);
      a = b;
      da = db;
    }
    return clipped;
  }

  /** Intersect equal-angle rays with the outside edges of one or two squares. */
  static function winders(out:Array<StairPiece>, s:Stair, f:StairStrip):Void {
    final w = s.spec.width;
    final n = s.spec.winders;
    final lead = f.run - w;
    final side = s.spec.stringerWidth;
    function point(a:Float, b:Float):ProfilePoint return {u: a, z: b};
    function tread(poly:Array<ProfilePoint>, step:Int):Void {
      final top = (f.offset + step + 1) * s.riser;
      final seat = side == 0 ? 0.0 : top - s.spec.treadThickness;
      final returning = step >= n;
      function prism(role:String, path:Array<ProfilePoint>, low:Float, high:Float):Void {
        if (path.length < 3) return;
        final world = [for (p in path) {
          final a = f.at(p.u);
          final b = across(s, f, returning ? f.width - p.z : p.z);
          f.vertical ? point(b, a) : point(a, b);
        }];
        final piece = StairPiece(role, 1, false, world, low, high, true);
        if (piece.volume() > 0) out.push(piece);
      }
      prism("winder", poly, seat, top);
      if (side == 0) return;
      // Mitre both edge strips on the corner diagonal. Adjacent seats share
      // a riser's depth, including where they meet the straight stringers.
      final bottom = Math.max(0, seat - 2 * s.riser);
      final entry = clipPlan(poly, p -> f.run - p.u - p.z);
      final exit = clipPlan(poly, p -> p.u + p.z - f.run);
      prism("stringer", clipPlan(entry, p -> side - p.z), bottom, seat);
      prism("stringer", clipPlan(entry, p -> p.z - (w - side)), bottom, seat);
      prism("stringer", clipPlan(exit, p -> p.u - (f.run - side)), bottom, seat);
      prism("stringer", clipPlan(exit, p -> lead + side - p.u), bottom, seat);
    }
    if (lead > 0) {
      // Divide the walking path into equal distances. Extend each division
      // from its inner-edge station through the walk point to the outer edge.
      final radius = s.walkingRadius();
      final going = s.turnGoing();
      for (quarter in 0...(f.steps / n).toInt()) {
        final inner:Array<ProfilePoint> = [];
        final outer:Array<ProfilePoint> = [];
        for (i in 0...(n + 1)) {
          final station = i * 2.0 * lead / n;
          final x = Math.min(lead, station);
          final y = w + Math.max(0, station - lead);
          inner.push(point(x, y));
          if (i == 0) outer.push(point(0, 0));
          else if (i == n) outer.push(point(f.run, f.run));
          else if (2 * i == n) {
            outer.push(point(f.run, 0));
          }
          else {
            final angle = (i * going - lead) / radius;
            final dx = lead + radius * Math.sin(angle) - x;
            final dy = w - radius * Math.cos(angle) - y;
            outer.push(2 * i < n ? point(x - dx * y / dy, 0) : point(f.run, y + dy * (f.run - x) / dx));
          }
        }
        for (j in 0...n) {
          final k = quarter == 0 ? j : n - 1 - j;
          final poly = [inner[k], outer[k]];
          if (2 * k + 1 == n) poly.push(point(f.run, 0));
          poly.push(outer[k + 1]);
          poly.push(inner[k + 1]);
          if (2 * k + 1 == n) poly.push(point(lead, w));
          tread(poly, quarter * n + j);
        }
      }
      return;
    }
    function ray(i:Int):ProfilePoint {
      if (i == 0) return point(0, 0);
      if (i == n) return point(w, w);
      final d = i * 2 == n ? w : w * Math.tan(Math.min(i, n - i) * Math.PI / (2 * n));
      return i * 2 <= n ? point(d, 0) : point(w, w - d);
    }
    for (i in 0...f.steps) {
      final j = i < n ? i : 2 * n - 1 - i;
      final poly = [point(0, w), ray(j)];
      if (2 * j + 1 == n) poly.push(point(w, 0));
      poly.push(ray(j + 1));
      tread(poly, i);
    }
  }

  static function band(out:Array<StairPiece>, role:String, index:Int, vertical:Bool, geom:BandGeometry):Void {
    final bottomB = geom.bottomB ?? geom.bottomA;
    final topB = geom.topB ?? geom.topA;
    out.push(StairPiece(role, index, vertical, [
      {u: geom.a, z: geom.bottomA},
      {u: geom.b, z: bottomB},
      {u: geom.b, z: topB},
      {u: geom.a, z: geom.topA}
    ], geom.cross, geom.cross + geom.thickness));
  }

  /** Slab-side runs touching the outside face of a flight rail. A return flight may
      border the open well on one side, with no slab or guard to take over there. */
  static function adjacentGuards(s:Stair, vertical:Bool, cross:Float):Array<{a:Float, b:Float}> {
    final t = s.spec.railing.railThickness;
    final runs:Array<{a:Float, b:Float}> = [];
    for (g in s.guards) {
      final low = vertical ? g.x : g.y, high = vertical ? g.east() : g.north();
      if (low != cross + t && high != cross) continue;
      runs.push({a: vertical ? g.y : g.x, b: vertical ? g.north() : g.east()});
    }
    return runs;
  }

  static function flightRails(out:Array<StairPiece>, s:Stair, f:StairStrip, index:Int):Void {
    final base = f.vertical ? f.part.x : f.part.y;
    final interval = Math.floor(s.spec.postSpacing / f.going).max(1);
    final t = s.spec.railing.railThickness;
    function top(d:Float):Float return (f.offset + 1 + d / f.going) * s.riser + s.spec.railHeight;
    for (left in [true, false]) {
      if (s.spec.railing.includes(left)) {
        final positive = left == ((f.vertical ? -f.sign : f.sign) > 0);
        final cross = base + (positive ? f.width - t : 0);
        final guards = adjacentGuards(s, f.vertical, cross);
        band(out, "rail", index, f.vertical, {
          a: f.at(0),
          b: f.at(f.run),
          cross: cross,
          bottomA: top(0) - t,
          bottomB: top(f.run) - t,
          topA: top(0),
          topB: top(f.run),
          thickness: t
        });
        // If the handrail is higher than the floor guard, continue the terminal
        // post above its cap. Only bridge a full post footprint on the slab side.
        if (index == s.strips.length - 1 && s.spec.railHeight > s.spec.railing.guardHeight) {
          final u = f.at(f.run - t);
          final v = f.at(f.run);
          final outside = cross + (positive ? t : -t);
          if (s.guards.exists(g -> g.contains(f.vertical ? outside : Math.min(u, v),
            f.vertical ? Math.min(u, v) : outside)
            && g.contains(f.vertical ? outside + t : Math.max(u, v), f.vertical ? Math.max(u, v) : outside + t))) {
            final z = s.rise + s.spec.railing.guardHeight;
            band(out, "post", -1, f.vertical, {
              a: u,
              b: v,
              cross: outside,
              bottomA: z,
              topA: top(f.run),
              thickness: t
            });
          }
        }
        for (j in 0...f.steps) {
          if (j % interval == 0 || j == f.steps - 1) {
            final a = (j + 0.5) * f.going - t / 2;
            final b = a + t;
            // The sloped rail meets the side of the guard posts above floor level.
            // Keep the supports below the rim so clear bays still respect post spacing.
            final lo = Math.min(f.at(a), f.at(b));
            final hi = Math.max(f.at(a), f.at(b));
            final shared = top(b) - t > s.slabUnderside && top(b) <= s.rise + s.spec.railing.guardHeight
              && guards.exists(g -> g.a <= lo && hi <= g.b);
            final foot = (f.offset + j + 1) * s.riser;
            if (shared && foot >= s.slabUnderside) continue;
            final u = f.at(a);
            final v = f.at(b);
            if (shared) {
              final path = clipHeight([{u: u, z: foot}, {u: v, z: foot}, {u: v, z: top(b) - t}, {u: u, z: top(a) - t}],
                s.slabUnderside, true);
              out.push(StairPiece("post", index, f.vertical, path, cross, cross + t));
            } else {
              band(out, "post", index, f.vertical, {
                a: u,
                b: v,
                cross: cross,
                bottomA: foot,
                topA: top(a) - t,
                topB: top(b) - t,
                thickness: t
              });
            }
          }
        }
      }
    }
  }

  /** Connect inside rails across the return, with a vertical transition at the tight corner. */
  static function innerRail(out:Array<StairPiece>, s:Stair, f:StairStrip):Void {
    final t = s.spec.railing.railThickness;
    final w = s.spec.width;
    final back = s.spec.layout.startsWith("u-");
    final inset = f.run - w;
    final z = (f.offset + 1) * s.riser + s.spec.railHeight;
    final high = z + f.steps * s.riser;
    function link(b:Float, length:Float, h:Float):Void {
      if (length <= 0) return;
      final cross = Math.min(across(s, f, b), across(s, f, b + t));
      band(out, "rail", 1, f.vertical, {
        a: f.at(0),
        b: f.at(length),
        cross: cross,
        bottomA: h - t,
        topA: h,
        thickness: t
      });
    }
    link(w - t, inset, z);
    if (back) link(f.width - w, inset, high);
    final cross = Math.min(f.at(inset), f.at(inset + t));
    final end = back ? f.width - w + t : f.width;
    band(out, "post", 1, !f.vertical, {
      a: across(s, f, w - t),
      b: across(s, f, w),
      cross: cross,
      bottomA: z - t,
      topA: high,
      thickness: t
    });
    if (end > w) {
      band(out, "rail", 1, !f.vertical, {
        a: across(s, f, w),
        b: across(s, f, end),
        cross: cross,
        bottomA: high - t,
        topA: high,
        thickness: t
      });
    }
  }

  /** The outside path runs from the first flight to the last. Each bend owns
      a square, level cap so both rail faces meet it at exactly the same height. */
  static function cornerRail(out:Array<StairPiece>, s:Stair, f:StairStrip):Void {
    final back = s.spec.layout.startsWith("u-");
    final t = s.spec.railing.railThickness;
    final n = s.spec.winders;
    final side = f.run - t;
    final far = f.width - t;
    final foot = (f.offset + 1) * s.riser;
    final start = foot + s.spec.railHeight;
    final end = start + f.steps * s.riser;
    final first = start + n * 0.5 * s.riser;
    final second = first + n * s.riser;
    final cross = Math.min(f.at(side), f.at(f.run));
    function lane(d:Float):Float return Math.min(across(s, f, d), across(s, f, d + t));
    function bend(d:Int, height:Float, quarter:Int):Void {
      final a = across(s, f, d);
      final b = across(s, f, d + t);
      final base = foot + (quarter * n + Math.floor(n / 2)) * s.riser;
      band(out, "post", 1, !f.vertical, {a: a, b: b, cross: cross, bottomA: base, topA: height - t, thickness: t});
      band(out, "rail", 1, !f.vertical, {a: a, b: b, cross: cross, bottomA: height - t, topA: height, thickness: t});
    }
    function run(vertical:Bool, a:Float, b:Float, low:Float, h0:Float, h1:Float):Void {
      final length = Math.abs(b - a);
      final sign = b > a ? 1 : -1;
      // On a flat landing only the final going rises into the next flight.
      final flat = n == 0 && h1 > h0 ? Math.max(0, length - s.strips[2].going) : 0.0;
      final split = a + sign * flat;
      if (flat > 0) {
        band(out, "rail", 1, vertical, {a: a, b: split, cross: low, bottomA: h0 - t, topA: h0, thickness: t});
      }
      band(out, "rail", 1, vertical, {
        a: split,
        b: b,
        cross: low,
        bottomA: h0 - t,
        bottomB: h1 - t,
        topA: h0,
        topB: h1,
        thickness: t
      });
      function post(d:Float, base:Float):Void {
        function underside(x:Float):Float return h0 - t + (h1 - h0) * Math.max(0, x - flat) / (length - flat);
        final l = d - t / 2;
        final r = d + t / 2;
        final path:Array<ProfilePoint> = [
          {u: a + sign * l, z: base},
          {u: a + sign * r, z: base},
          {u: a + sign * r, z: underside(r)}
        ];
        if (l < flat && flat < r) path.push({u: split, z: h0 - t});
        path.push({u: a + sign * l, z: underside(l)});
        out.push(StairPiece("post", 1, vertical, path, low, low + t));
      }
      if (n == 0) {
        final count = Math.ceil(length / s.spec.postSpacing);
        for (i in 1...count) post(length * i / count, foot);
      } else if (vertical == f.vertical) {
        final d = f.run * 0.25;
        if (h0 == start) post(d, foot);
        else post(length - d, foot + (f.steps - 1) * s.riser);
      } else if (back) {
        post(f.width * 0.375 - t, foot + (n - 1) * s.riser);
        post(f.width * 0.625 - t, foot + n * s.riser);
      } else {
        post(f.width * 0.75 - t, foot + (n - 1) * s.riser);
      }
    }
    run(f.vertical, f.at(0), f.at(side), lane(0), start, first);
    bend(0, first, 0);
    run(!f.vertical, across(s, f, t), across(s, f, back ? far : f.width), cross, first, back ? second : end);
    if (back) {
      bend(far, second, 1);
      run(f.vertical, f.at(side), f.at(0), lane(far), second, end);
    }
  }

  static function guard(out:Array<StairPiece>, s:Stair, g:FootprintPart):Void {
    final v = g.depth > g.width;
    final a = v ? g.y : g.x;
    final cross = v ? g.x : g.y;
    final length = v ? g.depth : g.width;
    final depth = v ? g.width : g.depth;
    final t = s.spec.railing.railThickness;
    final z = s.rise + s.spec.railing.guardHeight;
    band(out, "rail", -1, v, {a: a, b: a + length, cross: cross, bottomA: z - t, topA: z, thickness: depth});
    if (length < t) return;
    // StairGuard tiles corners into the horizontal run. Count its end post as
    // the vertical run's support too, including it in the spacing calculation.
    function corner(y:Int):Bool return v && depth == t && s.guards.exists(other -> other.width >= 2 * t
      && other.depth == t && other.y == y && (other.x == cross || other.east() == cross + t));
    final first = corner(a - t) ? a - t : a;
    final last = corner(a + length) ? a + length : a + length - t;
    final intervals = last - first < t ? 0 : Math.ceil((last - first) / s.spec.postSpacing);
    for (j in 0...(intervals + 1)) {
      if ((j == 0 && first < a) || (j == intervals && last >= a + length)) continue;
      final x = intervals == 0 ? a + (length - t) / 2 : first + j * 1.0 * (last - first) / intervals;
      band(out, "post", -1, v, {a: x, b: x + t, cross: cross, bottomA: s.rise, topA: z - t, thickness: depth});
    }
  }

  /** Clip a sloped infill profile at a horizontal guard boundary. Keep the actual
      crossing point so a triangular remnant stays closed in CAD and sections. */
  static function clipHeight(path:Array<ProfilePoint>, z:Float, below:Bool):Array<ProfilePoint> {
    final result:Array<ProfilePoint> = [];
    var a = path[path.length - 1];
    for (b in path) {
      if ((a.z < z && b.z > z) || (a.z > z && b.z < z))
        result.push({u: a.u + (b.u - a.u) * (z - a.z) / (b.z - a.z), z: z});
      if (below ? b.z <= z : b.z >= z) result.push(b);
      a = b;
    }
    return result;
  }

  /** Divide each rail into clear bays between posts, in ascending world coordinates. */
  static function fill(out:Array<StairPiece>, s:Stair, rail:StairPiece, posts:Array<StairPiece>):Void {
    final r = s.spec.railing;
    final a = rail.path[0];
    final b = rail.path[1];
    final start = Math.min(a.u, b.u);
    final end = Math.max(a.u, b.u);
    final t = r.infillThickness;
    if (end - start <= t || rail.high - rail.low < t) return;
    final cross = (rail.low + rail.high - t) / 2;
    final height = rail.strip < 0 ? r.guardHeight : s.spec.railHeight;
    final landing = rail.strip == 1 && s.spec.winders == 0;
    final clearance = if (rail.strip < 0 && r.infill == "glass") 0.0 else if (rail.strip == 1 && !landing)
      Math.max(60.0, 2 * s.riser) else 60.0;
    final depth = height - r.railThickness - clearance;
    final guards = rail.strip < 0 ? [] : adjacentGuards(s, rail.vertical, rail.low);
    guards.sort((p, q) -> std.Comparison.compare(p.a, q.a));
    if (depth <= 2 * t) return;
    function top(u:Float):Float return a.z + (u - a.u) * (b.z - a.z) / (b.u - a.u);
    function bar(role:String, x:Float, y:Float, drop:Float, h:Float):Void {
      function segment(left:Float, right:Float, shared:Bool):Void {
        if (right <= left) return;
        final l = top(left) - drop;
        final m = top(right) - drop;
        final levelBottom = landing && role == "glass";
        final base = levelBottom ? (s.strips[1].offset + 1) * s.riser + clearance : 0.0;
        final bottomL = levelBottom ? base : l - h;
        final bottomR = levelBottom ? base : m - h;
        if (!shared) {
          band(out, role, rail.strip, rail.vertical, {
            a: left,
            b: right,
            cross: cross,
            bottomA: bottomL,
            bottomB: bottomR,
            topA: l,
            topB: m,
            thickness: t
          });
          return;
        }
        final path:Array<ProfilePoint> = [
          {u: left, z: bottomL},
          {u: right, z: bottomR},
          {u: right, z: m},
          {u: left, z: l}
        ];
        for (below in [true, false]) {
          final clipped = clipHeight(path, below ? s.slabUnderside : s.rise + r.guardHeight, below);
          if (clipped.length >= 3) out.push(StairPiece(role, rail.strip, rail.vertical, clipped, cross, cross + t));
        }
      }
      var cursor = x;
      if (Math.max(top(x), top(y)) - drop > s.slabUnderside) {
        for (g in guards) {
          if (g.b <= cursor || g.a >= y) continue;
          segment(cursor, g.a, false);
          segment(Math.max(cursor, g.a), Math.min(y, g.b), true);
          cursor = Math.min(y, g.b);
        }
      }
      segment(cursor, y, false);
    }
    function bay(x:Float, y:Float):Void {
      if (y - x < t) return;
      if (r.infill == "glass") bar("glass", x, y, 0, depth);
      else if (r.infill == "horizontal") {
        final count = Math.ceil(depth / r.infillSpacing);
        for (i in 1...(count + 1)) bar("infill", x, y, i * (depth - t) / count, t);
      } else {
        bar("infill", x, y, depth - t, t);
        final count = Math.ceil((y - x) / r.infillSpacing);
        for (i in 0...count) {
          final u = x + (i + 0.5) * (y - x) / count - t / 2;
          if (u >= x && u + t <= y) bar("baluster", u, u + t, 0, depth - t);
        }
      }
    }
    final matching = posts.filter(p -> p.strip == rail.strip && p.vertical == rail.vertical && p.low == rail.low);
    matching.sort((p, q) -> {
      final left = Math.min(p.path[0].u, p.path[1].u), right = Math.min(q.path[0].u, q.path[1].u);
      return if (left < right) -1 else if (left > right) 1 else 0;
    });
    var cursor = start;
    for (post in matching) {
      final l = Math.min(post.path[0].u, post.path[1].u);
      final h = Math.max(post.path[0].u, post.path[1].u);
      if (h <= cursor || l >= end) continue;
      bay(cursor, l);
      cursor = h;
    }
    bay(cursor, end);
  }
}
