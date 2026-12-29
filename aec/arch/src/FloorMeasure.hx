package materia.arch;

import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Clear floor strip or a pair of perpendicular measurement spans, in millimetres. */
struct FloorSpan {
  public final west:Float;
  public final east:Float;
  public final south:Float;
  public final north:Float;

  public function width():Float return east - west;
  public function depth():Float return north - south;
  public function area():Float return width() * depth();
  public function centreX():Float return (west + east) / 2;
  public function centreY():Float return (south + north) / 2;
}

/** Usable floor inside joined wall faces. Thresholds remain part of the wall. */
class FloorMeasure {
  public final areaM2:Float;
  public final perimeterM:Float;
  public final parts:Array<FloorSpan>;
  public final anchor:Null<FloorSpan>;
  public final clear:Null<FloorSpan>;

  public static function room(level:Storey, space:Space):FloorMeasure
    return fromWalls(space, level.walls);

  internal static function fromWalls(space:Space, walls:Array<Wall>,
      ?obstacles:Array<materia.bim.core.FootprintPart>):FloorMeasure
    return FloorMeasure([for (p in space.parts) FloorSpan(p.x, p.east(), p.y, p.north())], walls, obstacles);

  public static function enclosure(level:Storey, face:Enclosure):FloorMeasure
    return FloorMeasure([for (p in face.parts) FloorSpan(p.west, p.east, p.south, p.north)], level.walls);

  /** Continuous clear width and depth through an interior point. Stop at the first obstruction. */
  public function spansAt(x:Float, y:Float):Null<FloorSpan> {
    final hit = parts.find(p -> x > p.west && x < p.east && y >= p.south && y <= p.north);
    if (hit == null) return null;
    var south = hit.south;
    var north = hit.north;
    // Parts are in ascending band order. A gap must terminate the section.
    for (p in parts) {
      if (p.south == north && x > p.west && x < p.east) north = p.north;
    }
    var i = parts.length;
    while (i > 0) {
      final p = parts[--i];
      if (p.north == south && x > p.west && x < p.east) south = p.south;
    }
    if (y <= south || y >= north) return null;
    return FloorSpan(hit.west, hit.east, south, north);
  }

  function new(footprint:Array<FloorSpan>, walls:Array<Wall>, ?obstacles:Array<materia.bim.core.FootprintPart>) {
    final cuts:Array<FloorSpan> = [];
    final rows:Array<Float> = [];
    for (p in footprint) {
      rows.push(p.south);
      rows.push(p.north);
    }
    if (obstacles != null) {
      for (p in obstacles) {
        cuts.push(FloorSpan(p.x, p.east(), p.y, p.north()));
        rows.push(p.y);
        rows.push(p.north());
      }
    }
    for (w in walls) {
      final cut = FloorSpan(w.left(), w.right(), w.bottom(), w.top());
      if (!footprint.exists(p -> cut.east > p.west && cut.west < p.east && cut.north > p.south && cut.south < p.north))
        continue;
      cuts.push(cut);
      rows.push(cut.south);
      rows.push(cut.north);
    }
    rows.sort((a, b) -> std.Comparison.compare(a, b));
    footprint.sort((a, b) -> std.Comparison.compare(a.west, b.west));
    cuts.sort((a, b) -> std.Comparison.compare(a.west, b.west));
    parts = [];
    var previous:Array<Int> = [];
    var area = 0.0;
    var perimeter = 0.0;
    for (i in 1...rows.length) {
      final y = rows[i - 1];
      final top = rows[i];
      if (y == top) continue;
      final band:Array<FloorSpan> = [];
      // Merge touching footprint intervals before subtracting the wall union.
      for (p in footprint) {
        if (p.south <= y && p.north >= top) {
          final last = band.length - 1;
          if (last >= 0 && band[last].east == p.west)
            band[last] = FloorSpan(band[last].west, p.east, y, top);
          else band.push(FloorSpan(p.west, p.east, y, top));
        }
      }
      final current:Array<Int> = [];
      function emit(left:Float, right:Float):Void {
        final span = FloorSpan(left, right, y, top);
        area += span.area();
        perimeter += 2 * (span.width() + span.depth());
        var index = parts.length;
        for (j in previous) {
          final p = parts[j];
          final overlap = Math.min(right, p.east) - Math.max(left, p.west);
          if (overlap > 0) perimeter -= 2 * overlap;
          if (left == p.west && right == p.east) index = j;
        }
        if (index == parts.length) parts.push(span);
        else parts[index] = FloorSpan(left, right, parts[index].south, top);
        current.push(index);
      }
      for (p in band) {
        var cursor = p.west;
        for (cut in cuts) {
          if (cut.west >= p.east || cursor >= p.east) break;
          if (cut.east <= cursor || cut.south >= top || cut.north <= y) continue;
          if (cut.west > cursor) emit(cursor, cut.west);
          cursor = cut.east;
        }
        if (cursor < p.east) emit(cursor, p.east);
      }
      previous = current;
    }
    areaM2 = area / 1000000.0;
    perimeterM = perimeter / 1000.0;
    var largest:Null<FloorSpan> = null;
    for (p in parts) {
      if (largest == null || p.area() > largest.area()) largest = p;
    }
    anchor = largest;
    clear = largest == null ? null : spansAt(largest.centreX(), largest.centreY());
  }
}
