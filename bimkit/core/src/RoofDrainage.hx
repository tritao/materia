package bimkit.core;

import bimkit.core.Roof.ProfilePoint;
import bimkit.core.Roof.RoofSpec;
import bimkit.core.RoofTrim.RoofPrism;
import bimkit.core.RoofSurface.RoofEdge;

struct GutterRun {
  public final horizontal:Bool;
  public final centre:Float;
  public final start:Float;
  public final end:Float;
  public final outlet:Null<Float>;
}

private typedef Run = {
  horizontal:Bool, sign:Int, at:Float, first:Float, last:Float, wall:Float
}

/** Level channels and hollow square drops. Work in a local section with U
    positive outwards and Z zero at the channel rim. */
struct RoofDrainage {
  public final gutter:Layer;
  public final pipe:Layer;
  public final round:Bool;
  public final width:Int;
  public final depth:Int;
  public final position:String;
  public final size:Int;
  public final inset:Int;

  static function areaPath(points:Array<ProfilePoint>,run:Run,centre:Float,rim:Float,
      first:Float,last:Float):RoofPrism {
    final path = [for (p in points) {u:centre+run.sign*p.u,z:rim+p.z}];
    return new RoofPrism(run.horizontal,first,last,path);
  }

  function runs(s:RoofSpec,surface:RoofSurface,low:Float,ends:Array<RoofEnd>):Array<Run> {
    final result:Array<Run> = [];
    final vertices = surface.vertices;
    final edges = surface.edges.filter(e -> e.kind == Perimeter);
    final fascia = s.trim?.fascia?.thickness ?? 0.0;
    for (edge in edges) {
      final a = vertices[edge.a], b = vertices[edge.b];
      if (Math.abs(a.z-low) > 0.0001 || Math.abs(b.z-low) > 0.0001) continue;
      final horizontal = a.y == b.y;
      final u = horizontal ? a.x : a.y, v = horizontal ? b.x : b.y;
      if (u == v) continue;
      final sign = (v > u ? 1 : -1)*(horizontal ? -1 : 1);
      final at = horizontal ? a.y : a.x;
      final end = ends.find(e -> e.horizontal == horizontal && e.at == at
        && e.start <= (u+v)/2 && e.end >= (u+v)/2);
      final overhang = end?.eave?.overhang ?? s.overhang;
      // Independent, capped runs stop short at a re-entrant corner.
      function extension(other:Null<RoofEdge>,start:Bool):Float {
        if (other == null) return 0;
        final p = vertices[other.a], q = vertices[other.b];
        final turn = (start ? -1 : 1)*((b.x-a.x)*(q.y-p.y)-(b.y-a.y)*(q.x-p.x));
        return turn == 0 ? 0 : turn > 0 ? fascia : -fascia-width;
      }
      final l = extension(edges.find(e -> e.b == edge.a),true);
      final h = extension(edges.find(e -> e.a == edge.b),false);
      final line = {horizontal:horizontal,sign:sign,at:at+sign*fascia,wall:at-sign*overhang,
        first:Math.min(u,v)-(u < v ? l : h),last:Math.max(u,v)+(u < v ? h : l)};
      // Panel seams can split a single straight eave into several edges.
      for (other in result.copy()) if (other.horizontal == horizontal && other.sign == sign && other.at == line.at
        && (other.last == line.first || other.first == line.last)) {
        line.first = Math.min(line.first,other.first);
        line.last = Math.max(line.last,other.last);
        result.remove(other);
      }
      result.push(line);
    }
    return result;
  }

  /** Search the wall span in increasing world X or Y. Preserve an explicit
      inset exactly, and try the other end and jambs only in automatic mode. */
  function outlet(r:Run,level:Storey,levels:Array<Storey>):Null<Float> {
    final margin = size/2 + 25;
    var start = r.first, end = r.last;
    final avoid:Array<{l:Float,h:Float}> = [];
    var found = false;
    for (l in levels) if (l.elevation <= level.elevation) for (w in l.walls) {
      if (w.vertical == r.horizontal || w.neighbor != "") continue;
      final face = r.horizontal ? (r.sign > 0 ? w.top() : w.bottom()) : (r.sign > 0 ? w.right() : w.left());
      if (Math.abs(face-r.wall) > 1) continue;
      final a = r.horizontal ? w.left() : w.bottom(), b = r.horizontal ? w.right() : w.top();
      if (b <= r.first || a >= r.last) continue;
      if (l.id == level.id) {
        start = found ? Math.min(start,a) : a;
        end = found ? Math.max(end,b) : b;
        found = true;
      }
      for (o in w.openings) {
        final u = (r.horizontal ? w.x : w.y)*1.0+o.along;
        final gap = margin + (o.trim?.overhang(o) ?? 0.0);
        avoid.push({l:u-gap,h:u+o.width+gap});
      }
    }
    start = Math.max(start,r.first);
    end = Math.min(end,r.last);
    final candidates = [position == "end" ? end-inset : start+inset];
    if (position == "auto") {
      candidates.push(end-inset);
      candidates.push((start+end)/2);
      for (span in avoid) {
        candidates.push(span.l);
        candidates.push(span.h);
      }
      candidates.push(start+margin);
      candidates.push(end-margin);
    }
    for (u in candidates) if (u >= start+margin && u <= end-margin && !avoid.exists(span -> u > span.l && u < span.h))
      return u;
    return null;
  }

  // Lower half of the section, in increasing U. Use identical chords on
  // both sides of the sheet and at each cut through the outlet.
  function curve(t:Float):Array<ProfilePoint> {
    final radius = width/2-t;
    if (!round) return [{u:-radius,z:-depth+t},{u:radius,z:-depth+t}];
    return [for (i in 0...25) {u:-radius*Math.cos(i*Math.PI/24),z:-radius*Math.sin(i*Math.PI/24)}];
  }

  static function slice(path:Array<ProfilePoint>,l:Float,h:Float):Array<ProfilePoint> {
    final result:Array<ProfilePoint> = [];
    var a = path[0];
    for (b in path) {
      for (x in [l,h]) if (x > a.u && x < b.u)
        result.push({u:x,z:a.z+(b.z-a.z)*(x-a.u)/(b.u-a.u)});
      if (b.u >= l && b.u <= h) result.push(b);
      a = b;
    }
    return result;
  }

  public function build(s:RoofSpec,surface:RoofSurface,low:Float,level:Storey,levels:Array<Storey>,
      ends:Array<RoofEnd>):Result<Array<RoofTrim>,String> {
    final t = gutter.thickness, gauge = pipe.thickness;
    if (t <= 0 || width <= 2*t || (!round && depth <= t)) return Err("Gutter dimensions must leave an open channel");
    if (position != "none" && (gauge <= 0 || size <= 2*gauge || size >= width-2*t || inset < 0))
      return Err("Downpipe must fit inside the gutter and have a nonnegative inset");
    final marks:Array<GutterRun> = [];
    final channels:Array<RoofPrism> = [], pipes:Array<RoofPrism> = [];
    final radius = width/2, half = size/2, bore = half-gauge;
    final rim = low+s.thickness-15;
    final bottom = round ? radius : depth*1.0;
    var grade = level.elevation;
    for (l in levels) grade = grade.min(l.elevation);
    final outer = curve(0), inner = curve(t);
    final cap = outer.copy();
    if (!round) {
      cap.unshift({u:-radius,z:0.0});
      cap.push({u:radius,z:0.0});
      inner.unshift({u:t-radius,z:0.0});
      inner.push({u:radius-t,z:0.0});
    }
    for (run in runs(s,surface,low,ends)) {
      final centre = run.at+run.sign*radius;
      if (run.last-run.first <= 2*t) return Err("Gutter is too wide for a roof return");
      function channel(path:Array<ProfilePoint>,l:Float,h:Float):Void
        channels.push(areaPath(path,run,centre,rim,l,h));
      function trough(l:Float,h:Float,a:Float,b:Float):Void {
        final lining = slice(inner,a,b);
        lining.reverse();
        channel(slice(cap,a,b).concat(lining),l,h);
      }
      channel(cap,run.first,run.first+t);
      channel(cap,run.last-t,run.last);
      if (position == "none") {
        marks.push(new GutterRun(run.horizontal,centre,run.first,run.last,null));
        trough(run.first+t,run.last-t,-radius,radius);
        continue;
      }
      final at = outlet(run,level,levels);
      if (at == null) return Err("No clear downpipe position on this eave. Adjust the inset or choose none.");
      marks.push(new GutterRun(run.horizontal,centre,run.first,run.last,at));
      trough(run.first+t,at-bore,-radius,radius);
      trough(at+bore,run.last-t,-radius,radius);
      trough(at-bore,at+bore,-radius,-bore);
      trough(at-bore,at+bore,bore,radius);

      // Fold the square tube back under the fascia, leaving 25 mm to
      // the finished wall. Four sheet prisms keep the bore open at the bends.
      final shift = Math.max(0,(centre-run.wall)*run.sign-half-25);
      final bend = -Math.max(bottom+60,s.thickness+(s.trim?.drop ?? 0)+half+30);
      final foot = grade+100.0-rim;
      if (foot >= bend-shift) return Err("Downpipe has no clearance beneath the eave");
      function side(u:Float):Array<ProfilePoint> {
        final path:Array<ProfilePoint> = [];
        if (shift > 0) {
          path.push({u:u,z:bend});
          path.push({u:u-shift,z:bend-shift});
        }
        path.push({u:u-shift,z:foot});
        return path;
      }
      function wall(a:Float,b:Float,l:Float,h:Float):Void {
        final left = side(a);
        left.reverse();
        final path = left.concat(slice(outer,a,b)).concat(side(b));
        pipes.push(areaPath(path,run,centre,rim,at+l,at+h));
      }
      wall(-half,half,-half,-bore);
      wall(-half,half,bore,half);
      wall(-half,-bore,-bore,bore);
      wall(bore,half,-bore,bore);
    }
    final result:Array<RoofTrim> = [];
    if (channels.length > 0) result.push(new RoofTrim(s.id+":derived:gutter","Gutter",gutter,new RoofPanels([]),0,channels,marks));
    if (pipes.length > 0) result.push(new RoofTrim(s.id+":derived:downpipe","Downpipe",pipe,new RoofPanels([]),0,pipes));
    return Ok(result);
  }
}
