package terrainkit;

import terrainkit.Terrain.Vertex;
import terrainkit.Grading.Surface;
import terrainkit.Grading.Platform;
import terrainkit.Grading.Patch;
import terrainkit.Terrain.Segment;
import terrainkit.Terrain.Triangle;

struct Excavation {
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;
  public final bottom:Float;
}

/** Disjoint portions of the foundation, in local mm. */
struct FoundationSolid {
  public final west:Float;
  public final south:Float;
  public final bottom:Float;
  public final east:Float;
  public final north:Float;
  public final top:Float;
}

/** Renderable ground after subtracting exposed concrete. */
struct SoilMesh {
  public final vertices:Array<Vertex>;
  public final faces:Array<Triangle>;
}

/** Whole-site geometric quantities. These stay fixed when the displayed stage changes. */
struct StageVolumes {
  public final excavationM3:Float;
  public final formationFillM3:Float;
  public final gradingCutM3:Float;
  public final foundationM3:Float;
  public final backfillM3:Float;

  public function extraCutM3():Float return Math.max(0,excavationM3-gradingCutM3);
  public function placedM3():Float return formationFillM3+backfillM3;
}

/** Proposed formation, independent of the surveyed vertices. Coordinates in local mm. */
class Earthworks {
  public final vertices:Array<Vertex> = [];
  public final faces:Array<Triangle> = [];
  public final edges:Array<Segment> = [];
  public var cutM3(default,null) = 0.0;
  public var fillM3(default,null) = 0.0;
  public var outsideM2(default,null) = 0.0;
  public var low(default,null) = Math.POSITIVE_INFINITY;
  public var high(default,null) = Math.NEGATIVE_INFINITY;

  public var soil(default,null):Null<SoilMesh>;
  public var stages(default,null):Null<StageVolumes>;
  public var finished(default,null) = false;

  public function label():String
    return stages == null ? "Proposed terrain" : finished ? "Finished terrain" : "Foundation excavation";

  public function balanceM3():Float {
    final s = stages;
    return s == null ? cutM3-fillM3 : s.excavationM3-s.placedM3();
  }

  function new() {}

  public function section(alongX:Bool,offset:Float):Array<Segment> {
    final result:Array<Segment> = [];
    for (f in faces) Terrain.slice(vertices,f,alongX ? 1 : 0,offset,result);
    return result;
  }

  static function coord(v:Vertex,axis:Int):Float return axis == 0 ? v.x : axis == 1 ? v.y : v.z;

  // Clip a convex patch of the original triangle, interpolating its elevations.
  static function clip(poly:Array<Vertex>,axis:Int,limit:Float,above:Bool):Array<Vertex> {
    if (poly.length == 0) return [];
    final out:Array<Vertex> = [];
    var a = poly[poly.length-1];
    for (b in poly) {
      final u = coord(a,axis)-limit, v = coord(b,axis)-limit;
      if (u*v < 0) {
        final t = u/(u-v);
        out.push(new Vertex(axis == 0 ? limit : a.x+t*(b.x-a.x),
          axis == 1 ? limit : a.y+t*(b.y-a.y),axis == 2 ? limit : a.z+t*(b.z-a.z)));
      }
      if (above ? v >= 0 : v <= 0) out.push(b);
      a = b;
    }
    return out;
  }

  internal function triangle(a:Vertex,b:Vertex,c:Vertex):Void {
    final i = vertices.length;
    vertices.push(a);
    vertices.push(b);
    vertices.push(c);
    faces.push(new Triangle(i,i+1,i+2));
    low = Math.min(low,Math.min(a.z,Math.min(b.z,c.z)));
    high = Math.max(high,Math.max(a.z,Math.max(b.z,c.z)));
  }

  public final wallVertices:Array<Vertex> = [];
  public final wallFaces:Array<Triangle> = [];
  public final wallLines:Array<Segment> = [];
  public var wallM2(default,null) = 0.0;
  public var wallM3(default,null) = 0.0;
  public var wallLength(default,null) = 0.0;
  public var footprint(default,null):Null<GradeFootprint>;
  public final platforms:Array<Platform> = [];
  public final areas:Map<String,Float> = [];
  public var platformM2(default,null) = 0.0;
  public var platformOutsideM2(default,null) = 0.0;

  // Centre the stem on the grade break. Offsetting the four corners by
  // half the thickness mitres adjacent panels without overlapping them.
  internal function wall(a:Vertex,b:Vertex,c:Vertex,d:Vertex,g:Grading,polygon:Int):Void {
    final dx = b.x-a.x, dy = b.y-a.y;
    final length = Math.sqrt(dx*dx+dy*dy);
    final area = length*((a.z-c.z)+(b.z-d.z))/2e6;
    wallLength += length/1000;
    wallM2 += area;
    wallM3 += area*g.thickness/1000;
    wallLines.push(new Segment(a,b));
    final cx = g.west+g.width/2, cy = g.south+g.depth/2;
    final sign = (a.x-cx)*(b.y-a.y)-(a.y-cy)*(b.x-a.x) > 0 ? 1 : -1;
    function offset(p:Vertex,side:Int):Vertex {
      if (polygon >= 0 && g.footprint != null) {
        final e = g.footprint.edges[polygon];
        final reverse = dx*(e.b.x-e.a.x)+dy*(e.b.y-e.a.y) < 0;
        return g.footprint.wallPoint(polygon,p,(reverse ? side : -side)*g.thickness/2,g.edge);
      }
      final w = sign*side*g.thickness;
      return new Vertex(p.x+(p.x-cx)*w/g.width,p.y+(p.y-cy)*w/g.depth,p.z);
    }
    function face(p:Vertex,q:Vertex,r:Vertex):Void {
      final i = wallVertices.length;
      wallVertices.push(p);
      wallVertices.push(q);
      wallVertices.push(r);
      wallFaces.push(new Triangle(i,i+1,i+2));
    }
    final u = offset(a,1), v = offset(b,1), l = offset(c,1), r = offset(d,1);
    final s = offset(a,-1), t = offset(b,-1), m = offset(c,-1), n = offset(d,-1);
    if (a.z > c.z) { face(u,l,r); face(s,n,m); }
    if (b.z > d.z) { face(u,r,v); face(s,t,n); }
    face(s,u,v); face(s,v,t);
    face(m,r,l); face(m,n,r);
    if (polygon >= 0 && g.footprint != null) {
      if (a.z > c.z && g.footprint.cap(polygon,a,g.edge)) { face(s,m,l); face(s,l,u); }
      if (b.z > d.z && g.footprint.cap(polygon,b,g.edge)) { face(v,r,n); face(v,n,t); }
    }
  }

  public function wallSection(alongX:Bool,offset:Float):Array<Segment> {
    final result:Array<Segment> = [];
    for (f in wallFaces) Terrain.slice(wallVertices,f,alongX ? 1 : 0,offset,result);
    return result;
  }

  // The signed difference is affine on each triangle. Its integral equals
  // projected area times mean vertex depth, after splitting at zero depth.
  function patch(poly:Array<Vertex>,target:Surface):Float {
    var area = 0.0;
    for (i in 2...poly.length) {
      final a = poly[0], b = poly[i-1], c = poly[i];
      final m2 = ((b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x))/2e6;
      if (m2 <= 1e-12) continue;
      area += m2;
      if (target.ground) triangle(a,b,c);
      else {
        final u = target.value(a), v = target.value(b), w = target.value(c);
        final volume = m2*((a.z-u)+(b.z-v)+(c.z-w))/3000;
        if (volume >= 0) cutM3 += volume;
        else fillM3 -= volume;
        triangle(new Vertex(a.x,a.y,u),new Vertex(b.x,b.y,v),new Vertex(c.x,c.y,w));
      }
    }
    return area;
  }

  /** Lowest design elevation under a rectangle, including interior survey
      vertices and grade breaks. Missing survey coverage is never extrapolated. */
  public function minimumGrade(west:Float,south:Float,east:Float,north:Float):Result<Float,String> {
    final expected = (east-west)*(north-south);
    var lowest = Math.POSITIVE_INFINITY, area = 0.0;
    for (f in faces) {
      final a = vertices[f.a], b = vertices[f.b], c = vertices[f.c];
      if (Math.max(a.x,Math.max(b.x,c.x)) <= west || Math.min(a.x,Math.min(b.x,c.x)) >= east
        || Math.max(a.y,Math.max(b.y,c.y)) <= south || Math.min(a.y,Math.min(b.y,c.y)) >= north) continue;
      if ((b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x) <= 0) continue;
      final band = clip(clip([a,b,c],0,west,true),0,east,false);
      final poly = clip(clip(band,1,south,true),1,north,false);
      for (i in 2...poly.length) {
        final u = poly[0], v = poly[i-1], w = poly[i];
        final size = ((v.x-u.x)*(w.y-u.y)-(v.y-u.y)*(w.x-u.x))/2;
        if (size <= 0) continue;
        area += size;
        lowest = Math.min(lowest,Math.min(u.z,Math.min(v.z,w.z)));
      }
    }
    if (!lowest.isFinite() || Math.abs(area-expected) > Math.max(1e-5,expected*1e-8))
      return Err("The survey must cover the entire stepped strip foundation");
    return Ok(lowest);
  }

  // Integrate max(surface Z - level, 0) exactly on a clipped survey facet.
  static function above(poly:Array<Vertex>,level:Float):Float {
    final cap = clip(poly,2,level,true);
    var volume = 0.0;
    for (i in 2...cap.length) {
      final a = cap[0], b = cap[i-1], c = cap[i];
      final twiceArea = (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x);
      volume += twiceArea*((a.z-level)+(b.z-level)+(c.z-level))/6e9;
    }
    return volume;
  }

  // Foundation parts already exclude shared pours. Clip each part to the
  // measured surface and integrate only the height between bottom and top.
  function buriedM3(solids:Array<FoundationSolid>):Float {
    var total = 0.0;
    for (f in faces) {
      final a = vertices[f.a], b = vertices[f.b], c = vertices[f.c];
      if ((b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x) <= 0) continue;
      final west = Math.min(a.x,Math.min(b.x,c.x)), east = Math.max(a.x,Math.max(b.x,c.x));
      final south = Math.min(a.y,Math.min(b.y,c.y)), north = Math.max(a.y,Math.max(b.y,c.y));
      for (s in solids) {
        if (east <= s.west || west >= s.east || north <= s.south || south >= s.north || s.top <= s.bottom) continue;
        final band = clip(clip([a,b,c],0,s.west,true),0,s.east,false);
        final poly = clip(clip(band,1,s.south,true),1,s.north,false);
        if (poly.length >= 3) total += above(poly,s.bottom)-above(poly,s.top);
      }
    }
    return total;
  }

  // Keep the continuous design surface for sections and integration.
  // For display, let the concrete own the coplanar top of a footing.
  static function subtractSolid(cell:Array<Vertex>,s:FoundationSolid,out:Array<Array<Vertex>>):Void {
    if (!cell.exists(p -> p.x > s.west) || !cell.exists(p -> p.x < s.east)
      || !cell.exists(p -> p.y > s.south) || !cell.exists(p -> p.y < s.north)
      || !cell.exists(p -> p.z >= s.bottom) || !cell.exists(p -> p.z <= s.top)) {
      out.push(cell);
      return;
    }
    var inside = cell;
    final bounds = [s.west,s.east,s.south,s.north,s.bottom,s.top];
    for (i in 0...6) {
      final axis = i >> 1, low = i%2 == 0, level = bounds[i];
      if (!inside.exists(p -> low ? coord(p,axis) < level : coord(p,axis) > level)) continue;
      final outside = clip(inside,axis,level,!low);
      if (outside.length >= 3) out.push(outside);
      inside = clip(inside,axis,level,low);
      if (inside.length < 3) break;
    }
  }

  function exposedSoil(solids:Array<FoundationSolid>):SoilMesh {
    final mesh = new SoilMesh([],[]);
    for (f in faces) {
      final a = vertices[f.a], b = vertices[f.b], c = vertices[f.c];
      var cells = [[a,b,c]];
      final vertical = (b.x-a.x)*(c.y-a.y) == (b.y-a.y)*(c.x-a.x);
      if (!vertical) for (s in solids) {
        if (s.top <= s.bottom) continue;
        final next:Array<Array<Vertex>> = [];
        for (cell in cells) subtractSolid(cell,s,next);
        cells = next;
        if (cells.length == 0) break;
      }
      for (cell in cells) {
        final first = mesh.vertices.length;
        for (v in cell) mesh.vertices.push(v);
        for (i in 2...cell.length) {
          final p = cell[0], q = cell[i-1], r = cell[i];
          if (vertical || (q.x-p.x)*(r.y-p.y)-(q.y-p.y)*(r.x-p.x) > 1e-6)
            mesh.faces.push(new Triangle(first,first+i-1,first+i));
        }
      }
    }
    return mesh;
  }

  /** The dig and final surface use identical survey and grading inputs.
      Their signed volume difference includes working clearance and pit
      batters, even where an excavation crosses from cut to fill. */
  public static function staged(site:Terrain,pits:Array<Excavation>,grade:Null<Float>,settings:Null<Grading>,
      additional:Null<Array<Platform>>,solids:Array<FoundationSolid>,stage:String):Result<Earthworks,String> {
    if (stage != "excavation" && stage != "finished") return Err("Choose excavation or finished terrain");
    final dig = try create(site,pits,grade,settings,additional);
    if (pits.length == 0) return Ok(dig);
    final finalGrade = try create(site,[],grade,settings,additional);
    final space = (dig.cutM3-finalGrade.cutM3)+(finalGrade.fillM3-dig.fillM3);
    final buried = finalGrade.buriedM3(solids);
    if (buried > space+1e-7*Math.max(1,space)) return Err("Foundation volume exceeds excavated space");
    final view = stage == "finished" ? finalGrade : dig;
    view.finished = stage == "finished";
    if (view.finished) view.soil = view.exposedSoil(solids);
    view.outsideM2 = dig.outsideM2;
    view.stages = new StageVolumes(dig.cutM3,dig.fillM3,finalGrade.cutM3,buried,Math.max(0,space-buried));
    return Ok(view);
  }

  public static function create(site:Terrain,pits:Array<Excavation>,grade:Null<Float>,?settings:Grading,?additional:Array<Platform>):Result<Earthworks,String> {
    final work = new Earthworks();
    final xs = [site.low.x,site.high.x], ys = [site.low.y,site.high.y];
    final g = settings ?? new Grading(false,0,0,0,0,0,0,"vertical",0,0,0);
    _ = try g.validate();
    final pads = work.platforms;
    final others:Array<GradeEdges> = [];
    if (additional != null && additional.length > 0) {
      if (!g.bounded || grade == null) return Err("Enable grading and limit it to a platform first");
      final primary = new Platform(site.id,grade,g);
      final limits:Array<GradeFootprint> = [];
      for (p in [primary].concat(additional)) {
        if (!p.level.isFinite()) return Err("Invalid platform grade");
        _ = try p.spec.validate();
        for (prior in pads) {
          if (prior.id == p.id) return Err("Duplicate platform ID");
          if (p.shape.overlaps(prior.shape)) return Err("Leave a gap between grading platforms");
        }
        final bounds = p.shape.uses("retained",p.spec.edge)
          ? try p.shape.checkWalls(p.spec.thickness,p.spec.edge) : p.shape;
        for (limit in limits) if (limit.overlaps(bounds)) return Err("Leave clearance between platform walls");
        limits.push(bounds);
        pads.push(p);
        if (pads.length > 1) others.push(new GradeEdges(work,p.spec));
      }
    }
    final sides = new GradeEdges(work,pads.length == 0 ? g : pads[0].spec);
    final shape = g.bounded ? g.footprint : null;
    work.footprint = shape;
    if (g.bounded) {
      if (grade == null) return Err("A platform requires a grade level");
      if (pads.length > 0) {
        for (p in pads) work.platformOutsideM2 += p.shape.areaM2;
      } else if (shape == null) {
        for (x in [g.west,g.east()]) if (!xs.contains(x)) xs.push(x);
        for (y in [g.south,g.north()]) if (!ys.contains(y)) ys.push(y);
        work.platformOutsideM2 = g.width*g.depth/1e6;
      } else work.platformOutsideM2 = shape.areaM2;
    }
    for (p in pits) {
      if (p.west >= p.east || p.south >= p.north || !p.bottom.isFinite()) return Err("Invalid excavation");
      for (x in [p.west,p.east]) if (!xs.contains(x)) xs.push(x);
      for (y in [p.south,p.north]) if (!ys.contains(y)) ys.push(y);
    }
    xs.sort((a,b) -> std.Comparison.compare(a,b));
    ys.sort((a,b) -> std.Comparison.compare(a,b));
    final nx = xs.length-1, ny = ys.length-1;
    if (nx*1.0*ny > 100000) return Err("Too many excavation boundaries");
    // Disjoint cells have one formation level, even at overlapping clearances.
    final limits = [for (_ in 0...nx*ny) Math.POSITIVE_INFINITY];
    for (p in pits) {
      final x1 = xs.indexOf(p.east), y0 = ys.indexOf(p.south), y1 = ys.indexOf(p.north);
      for (i in xs.indexOf(p.west)...x1) for (j in y0...y1) {
        final k = i*ny+j;
        limits[k] = Math.min(limits[k],p.bottom);
      }
    }
    final covered = [for (z in limits) z.isFinite()];
    for (i in 0...nx) for (j in 0...ny) {
      final k = i*ny+j;
      if (limits[k].isFinite()) work.outsideM2 += (xs[i+1]-xs[i])*(ys[j+1]-ys[j])/1e6;

    }
    for (f in site.faces) {
      final a = site.vertices[f.a], b = site.vertices[f.b], c = site.vertices[f.c];
      final west = Math.min(a.x,Math.min(b.x,c.x)), east = Math.max(a.x,Math.max(b.x,c.x));
      for (i in 0...nx) {
        if (xs[i+1] <= west || xs[i] >= east) continue;
        final band = clip(clip([a,b,c],0,xs[i],true),0,xs[i+1],false);
        var south = Math.POSITIVE_INFINITY, north = -south;
        for (v in band) { south = Math.min(south,v.y); north = Math.max(north,v.y); }
        for (j in 0...ny) {
          if (ys[j+1] <= south || ys[j] >= north) continue;
          final poly = clip(clip(band,1,ys[j],true),1,ys[j+1],false);
          if (poly.length < 3) continue;
          final k = i*ny+j, mx = (xs[i]+xs[i+1])/2, my = (ys[j]+ys[j+1])/2;
          var cells = [poly];
          if (pads.length > 0) {
            for (p in pads) cells = [for (cell in cells) for (piece in p.shape.split(cell)) piece];
          } else if (shape != null) cells = shape.split(poly);
          for (cell in cells) {
            final region = shape == null ? 0 : shape.region(cell);
            var owner = -1;
            for (n in 0...pads.length) if (pads[n].shape.region(cell) == -1) { owner = n; break; }
            final onPad = pads.length > 0 ? owner >= 0 : shape != null ? region == -1
              : g.bounded && mx > g.west && mx < g.east() && my > g.south && my < g.north();
            final parts = try Patch.form(cell,mx,my,grade,g,pits,limits[k],region,pads,owner);
            for (part in parts) {
              var area = 0.0;
              for (piece in part.splitDepth()) area += work.patch(piece.poly,piece.plane);
              if (area == 0) continue;
              if (covered[k]) work.outsideM2 -= area;
              if (onPad) {
                final id = owner < 0 ? site.id : pads[owner].id;
                work.areas.set(id,(work.areas.get(id) ?? 0.0)+area);
                work.platformM2 += area;
                work.platformOutsideM2 -= area;
              }
              sides.collect(part,xs,ys,i,j,others);
            }
          }
          if (work.faces.length > 150000) return Err("Simplify the survey or foundation excavations");
        }
      }
    }
    sides.finish();
    for (other in others) other.finish();
    if (work.platformOutsideM2 < 1e-8) work.platformOutsideM2 = 0;
    if (work.outsideM2 < 1e-8) work.outsideM2 = 0;
    return Ok(work);
  }
}
