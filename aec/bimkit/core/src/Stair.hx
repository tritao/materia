package bimkit.core;

/** The origin is the centre of the first riser. Zero risers selects automatic sizing. */
struct StairSpec {
  public final id:String;
  public final label:String;
  public final base:String;
  public final top:String;
  public final x:Int;
  public final y:Int;
  public final direction:String;
  public final run:Int;
  public final width:Int;
  public final risers:Int;
  public final headroom:Int;
  public final layout:String;
  public final winders:Int;
  public final stringerWidth:Int;
  public final treadThickness:Int;
  public final railHeight:Int;
  public final postSpacing:Int;
  public final landingDepth:Int;
  public final balanced:Bool;
  public final railing:RailingSpec;
}

struct RailingSpec {
  public final railSides:String;
  public final railMaterial:String;
  public final railThickness:Int;
  public final infill:String;
  public final infillSpacing:Int;
  public final infillThickness:Int;
  public final autoGuard:Bool;
  public final guardHeight:Int;

  public static function preset(sides:String, material:String, style:String, guard:Bool):RailingSpec
    return new RailingSpec(sides, material, 40, style, 120, 16, guard, 1100);

  public function includes(left:Bool):Bool return railSides == "both" || railSides == (left ? "left" : "right");
}

/** A directed strip of treads, or a single flat landing. Heights count from the lower floor. */
class StairStrip {
  public final part:FootprintPart;
  public final regions:Array<FootprintPart>;
  public final vertical:Bool;
  public final sign:Int;
  public final offset:Int;
  public final steps:Int;
  public final run:Int;
  public final width:Int;
  public final going:Float;
  public final start:Int;

  public function new(p:FootprintPart, vertical:Bool, sign:Int, offset:Int, steps:Int, covered:Int,
      ?regions:Array<FootprintPart>) {
    this.regions = regions ?? [p];
    part = p;
    this.vertical = vertical;
    this.sign = sign;
    this.offset = offset;
    this.steps = steps;
    run = vertical ? p.depth : p.width;
    width = vertical ? p.width : p.depth;
    going = run / steps;
    start = Math.floor((covered - offset).max(0).min(steps) * 1.0 * run / steps);
  }

  public function at(distance:Float):Float {
    final origin = vertical ? part.y : part.x;
    return origin + (sign > 0 ? distance : run - distance);
  }

  public function exposed():Array<FootprintPart> {
    if (start == 0) return regions;
    return start == run ? [] : [span(start, run)];
  }

  public function span(a:Int, b:Int):FootprintPart {
    final pos = Math.round(at(sign > 0 ? a : b));
    return new FootprintPart(part.id, vertical ? part.x : pos, vertical ? pos : part.y,
      vertical ? width : b - a, vertical ? b - a : width);
  }
}

class Stair {
  public final spec:StairSpec;
  public final bottom:Int;
  public final rise:Int;
  /** Underside of the slab beside the opening, measured from the stair base. */
  public final slabUnderside:Int;
  public final count:Int;
  public final riser:Float;
  public final strips:Array<StairStrip>;
  public final footprint:Array<FootprintPart>;
  public final openings:Array<FootprintPart>;
  public final lower:FootprintPart;
  public final upper:FootprintPart;
  public final bottomRoom:String;
  public final topRoom:String;
  public final pieces:Array<StairPiece>;
  public final guards:Array<FootprintPart>;
  public final groups:Array<String>;

  function new(s:StairSpec, low:Storey, high:Storey, n:Int, parts:Array<StairStrip>, a:String, b:Slab) {
    spec = s;
    bottom = low.elevation;
    rise = high.elevation - bottom;
    count = n;
    riser = rise / n;
    strips = parts;
    footprint = [for (f in parts) for (r in f.regions) r];
    openings = [for (f in parts) for (r in f.exposed()) r];
    lower = parts[0].span(-s.width, 0);
    final last = parts[parts.length - 1];
    upper = last.span(last.run, last.run + s.width);
    bottomRoom = a;
    topRoom = b.space.id;
    slabUnderside = rise - b.thickness;
    guards = s.railing.autoGuard ? StairGuard.edges(openings, upper, s.railing.railThickness) : [];
    groups = [""];
    pieces = StairPiece.build(this);
    for (piece in pieces) {
      final key = group(piece);
      if (!groups.contains(key)) groups.push(key);
    }
  }

  public function group(piece:StairPiece):String {
    if (piece.role == "glass") return ":derived:glass";
    if (piece.role == "baluster") return ":derived:timber";
    if (piece.role == "rail" || piece.role == "post" || piece.role == "infill")
      return spec.railing.railMaterial == "match" ? "" : ":derived:rail";
    return "";
  }

  public function shapeKey():String {
    final r = spec.railing;
    final rail =
      '${r.railSides}:${r.railMaterial}:${r.railThickness}:${r.infill}:${r.infillSpacing}:${r.infillThickness}:${r.autoGuard}:${r.guardHeight}';
    final cut = r.autoGuard ? slabUnderside + ":" + [for (f in strips) f.start].join(",") : "";
    return '$rail:$cut:'
      + '${spec.balanced}:${spec.landingDepth}:${spec.winders}:${spec.stringerWidth}:${spec.treadThickness}:${spec.railHeight}:${spec.postSpacing}:${spec.layout}:${spec.direction}:${spec.run}:${spec.width}:$rise:$count';
  }
  public function walkingRadius():Float {
    final lead = strips[1].run - spec.width;
    return Math.min(spec.width * 0.8, (spec.winders * strips[0].going - 2 * lead) * 2 / Math.PI);
  }

  public function turnGoing():Float
    return (2 * (strips[1].run - spec.width) + walkingRadius() * Math.PI / 2) / spec.winders;

  public function volume(?part:String):Float {
    var total = 0.0;
    for (p in pieces) {
      if (part == null || group(p) == part) total += p.volume();
    }
    return total;
  }
  public function visible(level:String):Bool return spec.base == level || spec.top == level;
  public function parts(level:String):Array<FootprintPart> return level == spec.base ? footprint : openings;
  public function occupied(level:String):Array<FootprintPart>
    return level == spec.base ? footprint.concat([lower]) : openings.concat([upper]).concat(guards);

  /** Lay out the first run, then turn across a square or double-width platform. */
  static function layout(s:StairSpec, n:Int, covered:Int):Array<StairStrip> {
    final vertical = s.direction == "north" || s.direction == "south";
    final sign = s.direction == "north" || s.direction == "east" ? 1 : -1;
    final turn = s.winders == 0 ? 1 : s.winders * (s.layout.startsWith("u-") ? 2 : 1);
    final split = s.layout == "straight" ? n : Math.ceil((n + 1 - turn) / 2);
    final first = new StairStrip(span(s, 0, s.run), vertical, sign, 0, split - 1, covered);
    if (split == n) return [first];
    final w = s.width;
    final side = (s.layout.endsWith("left") ? 1 : -1) * (vertical ? -sign : sign);
    final back = s.layout.startsWith("u-");
    final length = Math.round(first.going * (n - split - turn));
    // Give each quarter turn a straight lead-in and lead-out at the inner edge.
    final lead = s.winders > 0 && s.balanced ? Math.round(Math.min(w * 0.15, first.going * 0.4)) : 0;
    final depth = s.winders == 0 ? s.landingDepth.max(w) : w + lead;
    final quarter = w + lead;
    final corner = span(s, s.run, s.run + depth);
    final across = vertical ? corner.x : corner.y;
    final along = vertical ? corner.y : corner.x;
    function rect(a:Int, b:Int, da:Int, db:Int):FootprintPart {
      return vertical ? new FootprintPart(s.id, b, a, db, da) : new FootprintPart(s.id, a, b, da, db);
    }
    final breadth = back ? 2 * quarter : quarter;
    final outer = across - (side < 0 ? breadth - w : 0);
    final platform = rect(along, outer, depth, breadth);
    final exit = along + (sign > 0 ? depth - w : 0);
    var regions = [platform];
    if (lead > 0) {
      // Preserve the inside notch in the slab, clash checks and usable floor area.
      final near = along + (sign > 0 ? 0 : w);
      regions = [rect(exit, outer, w, breadth), rect(near, across, lead, w)];
      if (back) regions.push(rect(near, across + side * (breadth - w), lead, w));
    }
    final next = back ? rect(along + (sign > 0 ? -length : depth), across + side * (breadth - w), length, w)
      : rect(exit, across + (side > 0 ? quarter : -lead - length), w, length);
    // Keep the entire turn open if any step needs clearance.
    final after = split - 1 + turn;
    return [
      first,
      new StairStrip(platform, vertical, sign, split - 1, turn, covered < after ? 0 : covered, regions),
      new StairStrip(next, back ? vertical : !vertical, back ? -sign : side, after, n - after - 1, covered)
    ];
  }

  public static function span(s:StairSpec, start:Int, end:Int):FootprintPart {
    final vertical = s.direction == "north" || s.direction == "south";
    final first = s.direction == "north" || s.direction == "east" ? start : -end;
    final half = Math.floor(s.width / 2);
    return new FootprintPart(s.id, s.x + (vertical ? -half : first), s.y + (vertical ? first : -half),
      vertical ? s.width : end - start, vertical ? end - start : s.width);
  }

  static function covers(p:FootprintPart, r:FootprintPart):Bool
    return p.x <= r.x && p.y <= r.y && p.east() >= r.east() && p.north() >= r.north();

  public static function resolve(s:StairSpec, levels:Array<Storey>, columns:Array<Column>, beams:Array<Beam>,
      others:Array<Stair>):Result<Stair, String> {
    var i = 0;
    while (i < levels.length && levels[i].id != s.base) i++;
    if (i < 0 || i + 1 >= levels.length || levels[i + 1].id != s.top)
      return Err("Choose a lower floor with a storey directly above");
    final low = levels[i], high = levels[i + 1];
    if ((switch s.direction {
      case "east" | "west" | "north" | "south": false;
      default: true;
    })) {
      return Err("Invalid stair direction");
    }
    final rise = high.elevation * 1.0 - low.elevation;
    if (rise <= 0 || rise > 2147483647.0 || s.width <= 0 || s.run <= 0 || s.headroom <= 0
      || Math.max(Math.abs(s.x), Math.abs(s.y)) + s.run + s.width > 2147483647.0) {
      return Err("Invalid stair dimensions");
    }
    final n = s.risers == 0 ? Math.ceil(rise / 180) : s.risers;
    if (n < 2 || n > 512 || s.run < n - 1 || rise < n) return Err("Use 2 to 512 risers with positive tread depth");
    if (s.headroom > low.clearHeight || s.headroom > high.clearHeight) return Err("Insufficient landing headroom");
    if ((switch s.layout {
      case "straight" | "l-left" | "l-right" | "u-left" | "u-right": false;
      default: true;
    })) {
      return Err("Invalid stair layout");
    }
    if (s.winders != 0 && (s.layout == "straight" || s.winders < 2 || s.winders > 4))
      return Err("Use 2 to 4 winders per quarter turn, or 0 for a landing");
    final turn = s.winders == 0 ? 1 : s.winders * (s.layout.startsWith("u-") ? 2 : 1);
    if (s.layout != "straight" && n < turn + 3) return Err("Add risers to leave a tread on both sides of the turn");
    if (s.stringerWidth < 0 || s.stringerWidth * 2.0 >= s.width || s.treadThickness <= 0
      || (s.stringerWidth > 0 && s.treadThickness >= rise / n)) {
      return Err("Check stringer width and tread thickness");
    }
    final rail = s.railing;
    if ((switch rail.railSides {
      case "both" | "left" | "right" | "none": false;
      default: true;
    })
      || (switch rail.infill {
      case "none" | "balusters" | "horizontal" | "glass": false;
      default: true;
    })
      || (switch rail.railMaterial {
      case "match" | "timber" | "steel" | "aluminium": false;
      default: true;
    })) {
      return Err("Unknown railing side, infill or material");
    }
    final t = rail.railThickness;
    if (t < 20 || t > 80 || rail.infillThickness <= 0 || rail.infillThickness > t
      || rail.infillSpacing <= rail.infillThickness) {
      return Err("Use 20–80 mm rails with thinner infill and positive clear spacing");
    }
    if (rail.autoGuard && (rail.guardHeight <= 2 * t || rail.guardHeight > high.clearHeight || s.postSpacing < 2 * t))
      return Err("Check guard height and post spacing");
    if (s.railHeight < 0 || s.postSpacing <= 0
      || (s.railHeight > 0 && (s.width < 6 * t || s.railHeight <= 2 * t + (s.winders > 0 ? 2 * rise / n : 0)
      || s.railHeight + rise / n > s.headroom || s.postSpacing < 100))) {
      return Err("Check rail height, width and post spacing");
    }
    if (s.landingDepth < 0
      || (s.landingDepth > 0 && (s.landingDepth < s.width || s.winders > 0 || s.layout == "straight"))) {
      return Err("Use a landing at least one stair width deep, or 0 for automatic");
    }
    if (s.layout != "straight"
      && Math.max(Math.abs(s.x), Math.abs(s.y)) + s.run + 3.0 * s.width + s.landingDepth > 2147483647.0) {
      return Err("Stair extends outside the coordinate range");
    }
    if ((rail.autoGuard || s.railHeight > 0) && (s.run * 2.0 + s.width * 6.0 + s.landingDepth * 2.0)
      / Math.min(s.postSpacing, rail.infill == "balusters" ? rail.infillSpacing : s.postSpacing) > 2048) {
      return Err("Increase spacing or shorten the railing");
    }
    if (rail.infill == "horizontal" && Math.max(s.railHeight, rail.guardHeight) / rail.infillSpacing > 128)
      return Err("Increase horizontal rail spacing");
    final covered = (n - 2).min(Math.floor((low.clearHeight - s.headroom) * 1.0 * n / rise));
    final strips = layout(s, n, covered);
    if (s.railHeight > 0) {
      for (f in strips) {
        if ((strips.length == 1 || f != strips[1])
          && (f.going < 2 * t || f.going > s.postSpacing)) {
          return Err("Rail posts need going at least twice the rail thickness and a spacing of one tread or more");
        }
      }
    }
    final lower = [for (f in strips) for (r in f.regions) r];
    lower.push(strips[0].span(-s.width, 0));
    final last = strips[strips.length - 1];
    final upper = [for (f in strips) for (r in f.exposed()) r];
    upper.push(last.span(last.run, last.run + s.width));
    final a = low.spaces.find(r -> r.parts.exists(p -> !lower.exists(q -> !covers(p, q))));
    final b = high.slabs.find(panel -> panel.space.parts.exists(p -> p.id == panel.part.id
      && !upper.exists(q -> !covers(p, q))));
    if (a == null) return Err("Flights and landings must fit inside one room part");
    if (b == null) return Err("Draw a room on the level above, over the stair");
    if (b.latticePattern != "") return Err("Stair openings require a slab or solid-web joists");
    final stair = new Stair(s, low, high, n, strips, a.id, b);
    if (stair.guards.exists(g -> !b.space.parts.exists(p -> covers(p, g))))
      return Err("Leave slab space for the opening guard");
    for (level in [low, high]) {
      for (r in (level.id == low.id ? lower : upper.concat(stair.guards))) {
        function hit(x:Float, y:Float, right:Float, top:Float):Bool
          return x < r.east() && right > r.x && y < r.north() && top > r.y;
        for (w in level.walls) {
          if (hit(w.left(), w.bottom(), w.right(), w.top())) return Err('Stair meets wall #${w.id}');
        }
        for (c in columns) {
          if (c.crosses(level) && hit(c.left(), c.south(), c.left() + c.width, c.south() + c.depth))
            return Err('Stair meets column #${c.id}');
        }
        for (beam in beams) {
          if (beam.spec.level == level.id
            && hit(beam.left, beam.south, beam.left + beam.sizeX(), beam.south + beam.sizeY())) {
            var surface = level.elevation * 1.0;
            if (level.id == low.id) {
              for (f in strips) {
                if (f.regions.contains(r)) {
                  final edge = f.vertical ? beam.south : beam.left;
                  final far = edge + (f.vertical ? beam.sizeY() : beam.sizeX());
                  final distance = f.sign > 0 ? far - f.at(0) : f.at(0) - edge;
                  final step = s.winders > 0 && f == strips[1]
                    ? f.steps : Math.min(f.steps, Math.ceil(distance / f.going));
                  surface += (f.offset + step) * stair.riser;
                }
              }
            }
            if (beam.bottom - surface < s.headroom) return Err('Insufficient clearance under beam #${beam.spec.id}');
          }
        }
        for (other in others) {
          if (other.visible(level.id)) {
            if (other.occupied(level.id).exists(p -> r.overlaps(p))) return Err('Stair overlaps #${other.spec.id}');
          }
        }
      }
    }
    return Ok(stair);
  }

  /** Subtract the opening as disjoint panels, leaving the room footprint intact. */
  public function cut(level:Storey):Storey {
    var result = level;
    for (i in 0...openings.length) result = subtract(result, openings[i], i);
    return result;
  }

  function subtract(level:Storey, o:FootprintPart, index:Int):Storey {
    final panels:Array<Slab> = [];
    for (slab in level.slabs) {
      final p = slab.part;
      if (!p.overlaps(o)) {
        panels.push(slab);
        continue;
      }
      if (slab.floorProfile != "") {
        final bays = p.subtract(o, slab.turned);
        for (i in 0...bays.length) {
          final key = i == 0 ? slab.id : slab.id + "-" + spec.id + "-" + index + "-" + i;
          panels.push(slab.bay(key, bays[i], slab.frameCuts.concat([o])));
        }
        continue;
      }
      final x = p.x.max(o.x), y = p.y.max(o.y);
      final right = p.east().min(o.east()), top = p.north().min(o.north());
      var first = true;
      function add(side:String, a:Int, b:Int, w:Int, h:Int):Void {
        if (w <= 0 || h <= 0) return;
        final key = first ? slab.id : slab.id + "-" + spec.id + (index == 0 ? "" : "-" + index) + "-" + side;
        first = false;
        panels.push(new Slab(key, slab.space, slab.thickness, new FootprintPart(p.id, a, b, w, h)));
      }
      add("west", p.x, p.y, x - p.x, p.depth);
      add("east", right, p.y, p.east() - right, p.depth);
      add("south", x, p.y, right - x, y - p.y);
      add("north", x, top, right - x, p.north() - top);
    }
    return new Storey(level.id, level.label, level.elevation, level.height, level.clearHeight,
      level.spaces, level.boundaries, panels, level.walls, level.polygons, level.ceilings, level.frameFixings);
  }
}
