package bimkit.core;

import bimkit.core.PadFooting.ConcreteBox;

struct StripSpec {
  public final level:String;
  public final width:Int;
  public final depth:Int;
  public final slab:Int;
  public final axis:String = "off";
  public final run:Int = 2000;
  public final rise:Int = 200;
  public final embedment:Int = 300;
}

struct StripRect {
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;
}

/** One concrete pour. Disjoint rectangles keep CAD and takeoff identical
    even at tees, crosses, short returns and split room boundaries. */
class StripFoundation {
  public final id:String;
  public final spec:StripSpec;
  public final top:Int;
  public final parts:Array<StripRect>;
  public final area:Float;
  public final boxes:Array<ConcreteBox> = [];
  public final transitions:Array<Float> = [];
  public final risers:Array<StripRect> = [];
  public var bottom(default,null):Float;

  function new(spec:StripSpec,top:Int,parts:Array<StripRect>) {
    this.spec = spec;
    this.top = top;
    bottom = top-1.0*spec.depth;
    id = spec.level + ":derived:strip";
    this.parts = parts;
    var total = 0.0;
    for (p in parts) total += (p.east-p.west)*(p.north-p.south);
    area = total;
  }

  public function volume():Float {
    var total = 0.0;
    for (box in boxes) total += box.volume();
    return total;
  }
  public function key():String {
    final values = [top*1.0,spec.depth*1.0];
    for (p in boxes) for (v in [p.west,p.south,p.east,p.north,p.bottom]) values.push(v);
    return "strip:"+values.join("/");
  }

  public static function resolve(level:Storey,spec:StripSpec,?surface:terrainkit.Earthworks):Result<Null<StripFoundation>,String> {
    if (level.id != spec.level || spec.width <= 0 || spec.depth <= 0 || spec.slab < 0
      || level.elevation-1.0*spec.slab-spec.depth < -2147483648.0) return Err("Invalid strip foundation dimensions or level");
    final strips:Array<StripRect> = [];
    final half = spec.width/2;
    for (wall in level.walls) {
      if (wall.bearing == "no" || (wall.bearing == "auto" && (wall.independent() || wall.neighbor != ""))) continue;
      if (half < Math.max(wall.faceDepth(true),wall.faceDepth(false)))
        return Err('Strip width must cover wall #${wall.id}');
      final p = new StripRect(wall.x-half,wall.y-half,wall.endX()+half,wall.endY()+half);
      strips.push(p);
    }
    if (strips.length == 0) return Ok(null);
    final result = new StripFoundation(spec,level.elevation-spec.slab,union(strips));
    if (spec.axis == "off") {
      for (p in result.parts) result.boxes.push(new ConcreteBox(p.west,p.south,result.bottom,p.east,p.north,result.top));
    } else {
      if (surface == null) return Err("Add a terrain survey before enabling stepped strips");
      _ = try result.step(surface);
    }
    return Ok(result);
  }

  // Keep the entire pour level at the slab. All intersecting supports
  // in one band share a base elevation so tees and corners stay continuous.
  function step(surface:terrainkit.Earthworks):Result<Bool,String> {
    if (spec.axis != "x" && spec.axis != "y") return Err("Choose off, x or y for the strip step axis");
    if (spec.run <= 0 || spec.rise <= 0 || spec.embedment < 0)
      return Err("Strip run and rise must be positive and embedment cannot be negative");
    final x = spec.axis == "x";
    var start = Math.POSITIVE_INFINITY, end = -start;
    for (p in parts) {
      start = Math.min(start,x ? p.west : p.south);
      end = Math.max(end,x ? p.east : p.north);
    }
    final span = end-start;
    if (span/spec.run >= 257) return Err("Increase the strip run to use at most 256 bands");
    final count = (Math.max(1,Math.floor(span/spec.run))).toInt();
    final cuts = [for (i in 0...count+1) start+Math.ffloor(span*i/count)];
    final bases:Array<Float> = [];
    function slice(p:StripRect,a:Float,b:Float):StripRect {
      return x ? new StripRect(Math.max(a,p.west),p.south,Math.min(b,p.east),p.north)
        : new StripRect(p.west,Math.max(a,p.south),p.east,Math.min(b,p.north));
    }
    for (i in 0...count) {
      var low = Math.POSITIVE_INFINITY;
      for (p in parts) {
        final r = slice(p,cuts[i],cuts[i+1]);
        if (r.east <= r.west || r.north <= r.south) continue;
        final z = try surface.minimumGrade(r.west,r.south,r.east,r.north);
        low = Math.min(low,z);
      }
      final drop = Math.max(0,bottom+spec.embedment-low-1e-6);
      final base = bottom-Math.fceil(drop/spec.rise)*spec.rise;
      if (base < -2147483648.0) return Err("Strip base exceeds the modelling range");
      bases.push(base);
    }
    // Deepen neighbouring runs as needed. Never lift a base above its cover.
    for (i in 1...count) bases[i] = Math.min(bases[i],bases[i-1]+spec.rise);
    var j = count-1;
    while (j > 0) {
      bases[j-1] = Math.min(bases[j-1],bases[j]+spec.rise);
      j--;
    }
    var first = 0;
    for (i in 1...count+1) {
      if (i < count && bases[i] == bases[first]) continue;
      if (first > 0) transitions.push(cuts[first]);
      for (p in parts) {
        final r = slice(p,cuts[first],cuts[i]);
        if (r.east <= r.west || r.north <= r.south) continue;
        boxes.push(new ConcreteBox(r.west,r.south,bases[first],r.east,r.north,top));
        bottom = Math.min(bottom,bases[first]);
      }
      first = i;
    }
    // A band boundary in open space is not a step. Only mark intervals
    // where two concrete boxes meet at different base elevations.
    for (cut in transitions) {
      for (a in boxes) if ((x ? a.east : a.north) == cut)
        for (b in boxes) if ((x ? b.west : b.south) == cut && b.bottom != a.bottom) {
          final lo = x ? Math.max(a.south,b.south) : Math.max(a.west,b.west);
          final hi = x ? Math.min(a.north,b.north) : Math.min(a.east,b.east);
          if (hi > lo) risers.push(x ? new StripRect(cut,lo,cut,hi) : new StripRect(lo,cut,hi,cut));
        }
    }
    return Ok(true);
  }

  /** Disjoint west-to-east bands shared by strips and raft footprints.
      The input is scratch space and is sorted in place. */
  internal static function union(strips:Array<StripRect>):Array<StripRect> {
    final cuts:Array<Float> = [];
    for (p in strips) {
      cuts.push(p.west);
      cuts.push(p.east);
    }
    cuts.sort((a,b) -> a < b ? -1 : a > b ? 1 : 0);
    strips.sort((a,b) -> a.south < b.south ? -1 : a.south > b.south ? 1 : 0);
    final parts:Array<StripRect> = [];
    var previous = 0;
    for (i in 1...cuts.length) {
      final left = cuts[i-1], right = cuts[i];
      if (left == right) continue;
      final first = parts.length;
      var start = 0.0, end = 0.0;
      for (p in strips) {
        if (p.west >= right || p.east <= left) continue;
        if (end == start || p.south > end) {
          if (end > start) parts.push(new StripRect(left,start,right,end));
          start = p.south;
          end = p.north;
        } else end = Math.max(end,p.north);
      }
      if (end > start) parts.push(new StripRect(left,start,right,end));
      // Drop room seams when adjacent bands have the same complete profile.
      // Keep the sweep ordering for orthographic section cuts.
      final count = parts.length-first;
      var same = count > 0 && first-previous == count;
      if (same) for (j in 0...count) {
        final a = parts[previous+j], b = parts[first+j];
        if (a.east != left || a.south != b.south || a.north != b.north) {
          same = false;
          break;
        }
      }
      if (same) {
        for (j in previous...first) {
          final p = parts[j];
          parts[j] = new StripRect(p.west,p.south,right,p.north);
        }
        parts.truncate(first);
      } else previous = first;
    }
    return parts;
  }
}
