package terrainkit;

import terrainkit.Terrain.Vertex;
import terrainkit.Terrain.Segment;
import terrainkit.Grading.Patch;
import terrainkit.Grading.Surface;

/** Local millimetres. The first ring bounds the formation, subsequent rings
    leave the surveyed surface in place. Winding is immaterial. */
class GradeFootprint {
  public final rings:Array<Array<Vertex>>;
  public final edges:Array<Segment> = [];
  public final treatments:Array<String>;
  public final owners:Array<Int> = [];
  public var west(default,null) = Math.POSITIVE_INFINITY;
  public var south(default,null) = Math.POSITIVE_INFINITY;
  public var areaM2(default,null) = 0.0;

  public function new(rings:Array<Array<Vertex>>,?modes:Array<String>) {
    this.rings = rings;
    for (i in 0...rings.length) {
      final ring = rings[i];
      var area = 0.0;
      for (j in 0...ring.length) {
        final a = ring[j], b = ring[(j+1)%ring.length];
        edges.push(new Segment(a,b));
        owners.push(i);
        area += cross(ring[0],a,b);
        west = Math.min(west,a.x);
        south = Math.min(south,a.y);
      }
      areaM2 += Math.abs(area)/(i == 0 ? 2e6 : -2e6);
    }
    treatments = modes ?? [for (_ in edges) ""];
  }

  public function treatment(i:Int,fallback:String):String
    return treatments[i] == "" ? fallback : treatments[i];

  public function uses(mode:String,fallback:String):Bool
    return treatments.contains(mode) || (mode == fallback && treatments.contains(""));

  // Intersection of the two left-offset edge lines at one corner.
  static function mitre(ring:Array<Vertex>,i:Int,w:Float):Vertex {
    final n = ring.length;
    final a = ring[(i+n-1)%n], b = ring[i], c = ring[(i+1)%n];
    final dx = b.x-a.x, dy = b.y-a.y, ex = c.x-b.x, ey = c.y-b.y;
    final u = Math.sqrt(dx*dx+dy*dy), v = Math.sqrt(ex*ex+ey*ey);
    final scale = w/(1+(dx*ex+dy*ey)/(u*v));
    return new Vertex(b.x-scale*(dy/u+ey/v),b.y+scale*(dx/u+ex/v),0);
  }

  // At a transition the last wall ends square to its own edge.
  function corner(ring:Array<Vertex>,i:Int,start:Int,w:Float,fallback:String):Vertex {
    final prev = (i+ring.length-1)%ring.length;
    final before = treatment(start+prev,fallback) == "retained";
    final after = treatment(start+i,fallback) == "retained";
    if (before && after) return mitre(ring,i,w);
    final p = ring[i];
    if (!before && !after) return p;
    final edge = edges[start+(after ? i : prev)];
    final dx = edge.b.x-edge.a.x, dy = edge.b.y-edge.a.y;
    final scale = w/Math.sqrt(dx*dx+dy*dy);
    return new Vertex(p.x-dy*scale,p.y+dx*scale,0);
  }

  internal function checkWalls(thickness:Float,fallback:String):Result<GradeFootprint,String> {
    var outer = this;
    final error = "Reduce wall thickness or increase clearance at platform corners and exclusions";
    // Test both faces together. Holes may have either winding, so normalize
    // the offset direction relative to the graded region.
    for (side in [-1,1]) {
      final shifted:Array<Array<Vertex>> = [];
      var start = 0;
      for (k in 0...rings.length) {
        final ring = rings[k], n = ring.length;
        var area = 0.0;
        for (i in 0...n) area += cross(ring[0],ring[i],ring[(i+1)%n]);
        final w = ((area > 0) == (k == 0) ? side : -side)*thickness/2;
        final face = [for (i in 0...n) corner(ring,i,start,w,fallback)];
        start += n;
        for (i in 0...n) {
          final j = (i+1)%n;
          if ((face[j].x-face[i].x)*(ring[j].x-ring[i].x)+(face[j].y-face[i].y)*(ring[j].y-ring[i].y) <= 0)
            return Err(error);
        }
        shifted.push(face);
      }
      final face = new GradeFootprint(shifted);
      if (face.validate().isErr()) return Err(error);
      if (side == -1) outer = face;
    }
    return Ok(outer);
  }

  // Interpolate on the offset edge so adjacent survey facets share exactly
  // the same wall endpoints, including where the grade changes sign.
  internal function wallPoint(index:Int,p:Vertex,w:Float,fallback:String):Vertex {
    final edge = edges[index], dx = edge.b.x-edge.a.x, dy = edge.b.y-edge.a.y;
    final t = ((p.x-edge.a.x)*dx+(p.y-edge.a.y)*dy)/(dx*dx+dy*dy);
    var i = index;
    for (ring in rings) {
      if (i < ring.length) {
        final a = corner(ring,i,index-i,w,fallback), b = corner(ring,(i+1)%ring.length,index-i,w,fallback);
        return new Vertex(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y),p.z);
      }
      i -= ring.length;
    }
    throw new Exception("Unknown platform edge");
  }

  internal function cap(index:Int,p:Vertex,fallback:String):Bool {
    final e = edges[index];
    for (i in 0...edges.length) if (i != index && owners[i] == owners[index] && treatment(i,fallback) == "retained") {
      final s = edges[i];
      if ((Math.abs(s.a.x-p.x) < 1e-6 && Math.abs(s.a.y-p.y) < 1e-6)
        || (Math.abs(s.b.x-p.x) < 1e-6 && Math.abs(s.b.y-p.y) < 1e-6)) return false;
    }
    return (Math.abs(e.a.x-p.x) < 1e-6 && Math.abs(e.a.y-p.y) < 1e-6)
      || (Math.abs(e.b.x-p.x) < 1e-6 && Math.abs(e.b.y-p.y) < 1e-6);
  }

  static function cross(a:Vertex,b:Vertex,p:Vertex):Float
    return (b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x);

  static function inside(ring:Array<Vertex>,x:Float,y:Float):Bool {
    var hit = false;
    var a = ring[ring.length-1];
    for (b in ring) {
      if ((a.y > y) != (b.y > y) && x < a.x+(y-a.y)*(b.x-a.x)/(b.y-a.y)) hit = !hit;
      a = b;
    }
    return hit;
  }

  static function separate(a:Float,b:Float,c:Float,d:Float):Bool
    return Math.max(a,b) < Math.min(c,d) || Math.min(a,b) > Math.max(c,d);

  /** Boundaries cannot cross or touch. A pad may sit inside a courtyard. */
  internal function overlaps(other:GradeFootprint):Bool {
    for (e in edges) for (f in other.edges) {
      final a = e.a, b = e.b, c = f.a, d = f.b;
      if (!separate(a.x,b.x,c.x,d.x) && !separate(a.y,b.y,c.y,d.y)
        && cross(a,b,c)*cross(a,b,d) <= 0 && cross(c,d,a)*cross(c,d,b) <= 0) return true;
    }
    return region([other.rings[0][0]]) == -1 || other.region([rings[0][0]]) == -1;
  }

  public function validate():Result<Bool,String> {
    if (treatments.length != edges.length || treatments.exists(m -> !["","vertical","batter","retained"].contains(m)))
      return Err("Choose vertical, batter or retained for each platform edge");
    if (rings.length == 0 || edges.length > 256) return Err("Use a platform with up to 256 total corners");
    var start = 0;
    for (ring in rings) {
      final n = ring.length;
      if (n < 3) return Err("Each platform or exclusion needs at least three corners");
      for (i in 0...n) {
        final a = ring[i], b = ring[(i+1)%n], prev = ring[(i+n-1)%n];
        if (!a.x.isFinite() || !a.y.isFinite() || (a.x == b.x && a.y == b.y))
          return Err("Invalid or repeated platform corner");
        if (cross(prev,a,b) == 0 && (prev.x-a.x)*(b.x-a.x)+(prev.y-a.y)*(b.y-a.y) > 0)
          return Err("Platform edges cannot double back");
        for (j in 0...start+i) {
          if (j == start+i-1 && i > 0 || j == start && i == n-1) continue;
          final c = edges[j].a, d = edges[j].b;
          if (!separate(a.x,b.x,c.x,d.x) && !separate(a.y,b.y,c.y,d.y)
            && cross(a,b,c)*cross(a,b,d) <= 0 && cross(c,d,a)*cross(c,d,b) <= 0)
            return Err("Platform and exclusion edges cannot cross or touch");
        }
      }
      start += n;
    }
    for (i in 1...rings.length) {
      final p = rings[i][0];
      if (!inside(rings[0],p.x,p.y)) return Err("Exclusions must be inside the platform");
      for (j in 1...rings.length) if (i != j && inside(rings[j],p.x,p.y))
        return Err("Exclusions cannot contain each other");
    }
    if (areaM2 <= 0 || !areaM2.isFinite()) return Err("Platform needs positive area");
    return Ok(true);
  }

  public function region(poly:Array<Vertex>):Int {
    var x = 0.0, y = 0.0;
    for (p in poly) { x += p.x; y += p.y; }
    // -1 is graded, 0 is exterior, positive indices identify exclusions.
    for (i in 0...rings.length) if (inside(rings[i],x/poly.length,y/poly.length) != (i == 0)) return i;
    return -1;
  }

  // Split convex survey cells on the supporting lines of nearby edges.
  // The resulting cells never straddle a boundary, even at reentrant corners.
  public function split(poly:Array<Vertex>):Array<Array<Vertex>> {
    var cells = [poly];
    final zero = new Surface(0,0,0);
    for (edge in edges) {
      final a = edge.a, b = edge.b;
      final dx = b.x-a.x, dy = b.y-a.y, len = Math.sqrt(dx*dx+dy*dy);
      final side = new Surface(-dy/len,dx/len,(dy*a.x-dx*a.y)/len);
      final next:Array<Array<Vertex>> = [];
      for (cell in cells) {
        if (cell.exists(p -> side.value(p) > 1e-7) && cell.exists(p -> side.value(p) < -1e-7)
          && cell.exists(p -> (p.x-a.x)*dx+(p.y-a.y)*dy >= -1e-7)
          && cell.exists(p -> (p.x-b.x)*dx+(p.y-b.y)*dy <= 1e-7)) {
          next.push(Patch.half(cell,side,zero));
          next.push(Patch.half(cell,zero,side));
        } else next.push(cell);
      }
      cells = next;
    }
    return cells;
  }
}
