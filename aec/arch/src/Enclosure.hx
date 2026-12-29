package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** A horizontal strip of the centreline footprint, in model millimetres. */
struct Strip {
  public final west:Int;
  public final east:Int;
  public final south:Int;
  public final north:Int;

  public function area():Float return (east * 1.0 - west) * (north * 1.0 - south);
}

private class Region {
  public var parent:Region;
  public function new() parent = this;

  public function root():Region {
    var p = this;
    while (p.parent != p) {
      p.parent = p.parent.parent;
      p = p.parent;
    }
    return p;
  }

  public function connect(other:Region):Void root().parent = other.root();
}

private typedef Span = {west:Int, east:Int, region:Region}
private typedef Cell = {strip:Strip, region:Region}
private typedef Contact = {a:Region, b:Region, length:Float}

/** A derived bounded face. Never assigns a room identity or creates a slab. */
class Enclosure {
  public final parts:Array<Strip> = [];
  public private(set) var labelPart:Strip;
  public private(set) var areaM2:Float = 0;
  public private(set) var perimeterM:Float = 0;

  function new(first:Strip) labelPart = first;

  public function contains(x:Int, y:Int):Bool {
    for (p in parts) {
      if (x >= p.west && x <= p.east && y >= p.south && y <= p.north) return true;
    }
    return false;
  }

  /** Resolve named rooms against the same unclaimed faces offered by the editor. */
  internal static function resolve(level:Storey,
      inputs:Array<materia.arch.BuildingRoomInput.RoomInput>):Result<Void, String> {
    if (inputs.length == 0) return Ok();
    final available = detect(level);
    for (input in inputs) {
      final id = try Plan.identity(input.header);
      if (input.use.trim() == "") return Err('Room #$id requires a use');
      final x = try Plan.mm(input.x, '#$id.x');
      final y = try Plan.mm(input.y, '#$id.y');
      for (w in level.walls) {
        if (w.independent() && x >= w.x && x <= w.endX() && y >= w.y && y <= w.endY())
          return Err('Room #$id point lies on wall #${w.id}');
      }
      final face = available.find(f -> f.contains(x, y));
      if (face == null) return Err('Room #$id needs a point inside an unclaimed closed enclosure');
      available.remove(face);
      final space = try face.footprint(id, input.header.labels[0], input.use);
      level.spaces.push(space);
    }
    return Ok();
  }

  function footprint(id:String, name:String, use:String):Result<materia.bim.core.Space, String> {
    // Merge matching vertical runs so unrelated wall endpoints do not split floor panels.
    final panels:Array<materia.bim.core.FootprintPart> = [];
    final last = Map<Int, Int>();
    var west = parts[0].west;
    var east = parts[0].east;
    for (p in parts) {
      west = west.min(p.west);
      east = east.max(p.east);
      if (east * 1.0 - west > 2147483647 || p.north * 1.0 - parts[0].south > 2147483647)
        return Err('Room #$id exceeds the coordinate range');
      final i = last.get(p.west);
      if (i != null && panels[i].east() == p.east && panels[i].north() == p.south) {
        final prev = panels[i];
        panels[i] = materia.bim.core.FootprintPart(prev.id, p.west, prev.y, prev.width, p.north - prev.y);
      } else {
        final key = panels.length == 0 ? id : id + "-strip-" + panels.length;
        last.set(p.west, panels.length);
        panels.push(materia.bim.core.FootprintPart(key, p.west, p.south, p.east - p.west, p.north - p.south));
      }
    }
    final first = panels[0];
    return Ok(materia.bim.core.Space(id, name, use, {
      x: first.x,
      y: first.y,
      width: first.width,
      depth: first.depth
    }, panels.slice(1)));
  }

  /** Sweep horizontal bands. Only positive-width gaps connect adjacent bands. */
  public static function detect(level:Storey):Array<Enclosure> {
    final walls = level.walls.filter(w -> w.independent());
    if (walls.length < 4) return [];
    walls.sort((a, b) -> std.Comparison.compare(a.x, b.x));
    final rows = Map<Int, Bool>();
    for (w in walls) {
      rows.set(w.y, true);
      rows.set(w.endY(), true);
    }
    final ys = [for (y in rows.keys()) y];
    ys.sort((a, b) -> std.Comparison.compare(a, b));
    final outside = Region();
    final cells:Array<Cell> = [];
    final contacts:Array<Contact> = [];
    final left = -2147483647 - 1;
    final right = 2147483647;
    var below:Array<Span> = [{west: left, east: right, region: outside}];
    for (i in 0...ys.length) {
      final y = ys[i];
      final above:Array<Span> = [];
      final barriers:Array<Wall> = [];
      var west = left;
      for (w in walls) {
        if (!w.vertical && w.y == y) barriers.push(w);
        if (!w.vertical || w.y > y || w.endY() <= y) continue;
        var region = outside;
        if (above.length > 0) {
          region = Region();
          final top = ys[i + 1];
          cells.push({strip: Strip(west, w.x, y, top), region: region});
          contacts.push({a: above[above.length - 1].region, b: region, length: top * 1.0 - y});
        }
        above.push({west: west, east: w.x, region: region});
        west = w.x;
      }
      above.push({west: west, east: right, region: outside});

      // Intersect two ordered interval lists. Contiguous split walls seal a gap together.
      var j = 0;
      var k = 0;
      var h = 0;
      while (j < below.length && k < above.length) {
        final a = below[j];
        final b = above[k];
        final start = a.west.max(b.west);
        final end = a.east.min(b.east);
        if (start < end && a.region != b.region) {
          var cursor = start;
          while (h < barriers.length && barriers[h].x <= cursor && cursor < end) {
            cursor = cursor.max(barriers[h].endX());
            if (cursor <= end) h++;
          }
          if (cursor < end) a.region.connect(b.region);
          contacts.push({a: a.region, b: b.region, length: end * 1.0 - start});
        }
        if (a.east <= b.east) j++;
        if (b.east <= a.east) k++;
      }
      below = above;
    }

    final found:Array<Enclosure> = [];
    final groups = Map<Region, Enclosure>();
    for (cell in cells) {
      final root = cell.region.root();
      if (root == outside.root()) continue;
      final p = cell.strip;
      var face = groups.get(root);
      if (face == null) {
        face = Enclosure(p);
        groups.set(root, face);
        found.push(face);
      }
      face.parts.push(p);
      if (p.area() > face.labelPart.area()) face.labelPart = p;
      face.areaM2 += p.area();
      face.perimeterM += 2.0 * (p.east * 1.0 - p.west + p.north - p.south);
    }
    // Cancel shared edges even when a dangling wall separates two parts of one face.
    for (edge in contacts) {
      if (edge.a.root() == edge.b.root()) {
        final face = groups.get(edge.a.root());
        if (face != null) face.perimeterM -= 2.0 * edge.length;
      }
    }
    for (face in found) {
      face.areaM2 /= 1000000.0;
      face.perimeterM /= 1000.0;
    }
    return found.filter(face -> {
      for (room in level.spaces) {
        for (part in room.parts) {
          for (p in face.parts) {
            if (part.x < p.east && part.east() > p.west && part.y < p.north && part.north() > p.south) return false;
          }
        }
      }
      for (room in level.polygons) {
        for (p in face.parts) {
          if (materia.bim.core.PolygonRoom.overlaps(room.outer, p.west, p.south, p.east, p.north)) return false;
        }
      }
      return true;
    });
  }
}
