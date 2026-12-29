package materia.project.drawing;

/** Axis-aligned rectangle in paper millimetres, +Y down. */
struct BalloonRect {
  public final minX:Float;
  public final minY:Float;
  public final maxX:Float;
  public final maxY:Float;
}

/** One part a balloon points at, in paper millimetres. */
struct BalloonTarget {
  public final item:String;
  public final x:Float;
  public final y:Float;
}

/** The centre of one placed balloon and the point its leader runs to. */
struct PlacedBalloon {
  public final item:String;
  public final x:Float;
  public final y:Float;
  public final targetX:Float;
  public final targetY:Float;
}

/** Where balloons go: around `geometry`, inside `limits`, and clear of every `obstacle`. */
struct BalloonLayoutArea {
  public final geometry:BalloonRect;
  /** Balloon centres stay at least one radius inside this rectangle. */
  public final limits:BalloonRect;
  public final obstacles:Array<BalloonRect> = [];
}

/** A balloon being placed: its side of the geometry and its position along that side. */
private class Seat {
  public function new(public final target:BalloonTarget, public final side:Int, public var along:Float) {}
}

/**
 * Layer-2 perimeter layout of leader balloons. Each balloon takes the side of the part bounds nearest its target,
 * keeps the order of the targets along that side so leaders do not cross, and is relaxed until neighbours are at
 * least `SPACING_RADII` radii apart. A balloon that still has no clear seat takes the nearest free one further out.
 */
class DrawingBalloonLayout {
  public static inline final DEFAULT_RADIUS_MM = 3.6;
  public static inline final SPACING_RADII = 2.4;
  /** Clearance between the part bounds and the balloon outline. */
  public static inline final STANDOFF_MM = 3.0;

  static inline final RIGHT = 0;
  static inline final LEFT = 1;
  static inline final TOP = 2;
  static inline final BOTTOM = 3;

  /** Targets with no free seat anywhere inside the limits are left out of the result. */
  public static function layout(targets:Array<BalloonTarget>, area:BalloonLayoutArea,
      radius:Float = DEFAULT_RADIUS_MM):Array<PlacedBalloon> {
    final geometry = area.geometry;
    final spacing = radius * SPACING_RADII;
    final standoff = radius + STANDOFF_MM;
    final sides:Array<Array<Seat>> = [[], [], [], []];
    for (target in targets) {
      final distances = [
        geometry.maxX - target.x,
        target.x - geometry.minX,
        target.y - geometry.minY,
        geometry.maxY - target.y
      ];
      var side = RIGHT;
      for (i in 1...4) {
        if (distances[i] < distances[side]) side = i;
      }
      sides[side].push(Seat(target, side, side < TOP ? target.y : target.x));
    }

    final placed:Array<PlacedBalloon> = [];
    final homeless:Array<Seat> = [];
    for (side in 0...4) {
      final seats = sides[side];
      seats.sort((a, b) -> {
        final byPlace = std.Comparison.compare(a.along, b.along);
        return byPlace != 0 ? byPlace : std.Comparison.compare(a.target.item, b.target.item);
      });
      final vertical = side < TOP;
      relax(seats, spacing, (vertical ? area.limits.minY : area.limits.minX) + radius,
        (vertical ? area.limits.maxY : area.limits.maxX) - radius);
      for (seat in seats) {
        final x = seatX(geometry, seat.side, seat.along, standoff);
        final y = seatY(geometry, seat.side, seat.along, standoff);
        if (clear(x, y, area, placed, radius)) {
          placed.push(PlacedBalloon(seat.target.item, x, y, seat.target.x, seat.target.y));
        } else {
          homeless.push(seat);
        }
      }
    }
    for (seat in homeless) {
      final balloon = nearestSeat(seat.target, area, placed, radius);
      if (balloon != null) placed.push(balloon);
    }
    return placed;
  }

  static function seatX(geometry:BalloonRect, side:Int, along:Float, standoff:Float):Float {
    if (side == RIGHT) return geometry.maxX + standoff;
    return side == LEFT ? geometry.minX - standoff : along;
  }

  static function seatY(geometry:BalloonRect, side:Int, along:Float, standoff:Float):Float {
    if (side == TOP) return geometry.minY - standoff;
    return side == BOTTOM ? geometry.maxY + standoff : along;
  }

  /** Spread sorted seats to the minimum spacing without reordering them. */
  static function relax(seats:Array<Seat>, spacing:Float, low:Float, high:Float):Void {
    if (seats.length == 0) return;
    for (_ in 0...32) {
      var moved = false;
      for (i in 1...seats.length) {
        final overlap = seats[i - 1].along + spacing - seats[i].along;
        if (overlap > 1e-9) {
          seats[i - 1].along -= overlap * 0.5;
          seats[i].along += overlap * 0.5;
          moved = true;
        }
      }
      if (!moved) break;
    }
    // Two sweeps settle what averaging left: inside the far limit first, then strictly spaced from the near one.
    var ceiling = high;
    for (i in 0...seats.length) {
      final seat = seats[seats.length - 1 - i];
      seat.along = Math.min(seat.along, ceiling);
      ceiling = seat.along - spacing;
    }
    var floor = low;
    for (seat in seats) {
      seat.along = Math.max(seat.along, floor);
      floor = seat.along + spacing + 1e-6;
    }
  }

  static function clear(x:Float, y:Float, area:BalloonLayoutArea, placed:Array<PlacedBalloon>, radius:Float):Bool {
    final limits = area.limits;
    if (x - radius < limits.minX || x + radius > limits.maxX || y - radius < limits.minY
      || y + radius > limits.maxY) {
      return false;
    }
    if (overlaps(x, y, radius, area.geometry)) return false;
    for (obstacle in area.obstacles) {
      if (overlaps(x, y, radius, obstacle)) return false;
    }
    final spacing = radius * SPACING_RADII;
    for (other in placed) {
      if ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y) < spacing * spacing) return false;
    }
    return true;
  }

  static function overlaps(x:Float, y:Float, radius:Float, rect:BalloonRect):Bool {
    final dx = x - Math.max(rect.minX, Math.min(rect.maxX, x));
    final dy = y - Math.max(rect.minY, Math.min(rect.maxY, y));
    return dx * dx + dy * dy < radius * radius;
  }

  /** The free seat closest to the target on successively wider rings around the geometry. */
  static function nearestSeat(target:BalloonTarget, area:BalloonLayoutArea, placed:Array<PlacedBalloon>,
      radius:Float):Null<PlacedBalloon> {
    final geometry = area.geometry;
    final limits = area.limits;
    final step = radius * SPACING_RADII * 0.5;
    final reach = Math.max(limits.maxX - limits.minX, limits.maxY - limits.minY);
    var standoff = radius + STANDOFF_MM;
    while (standoff < reach) {
      var best:Null<PlacedBalloon> = null;
      var bestDistance = Math.POSITIVE_INFINITY;
      for (side in 0...4) {
        final vertical = side < TOP;
        var along = (vertical ? geometry.minY : geometry.minX) - standoff;
        final end = (vertical ? geometry.maxY : geometry.maxX) + standoff;
        while (along <= end) {
          final x = seatX(geometry, side, along, standoff);
          final y = seatY(geometry, side, along, standoff);
          final distance = (x - target.x) * (x - target.x) + (y - target.y) * (y - target.y);
          if (distance < bestDistance && clear(x, y, area, placed, radius)) {
            best = PlacedBalloon(target.item, x, y, target.x, target.y);
            bestDistance = distance;
          }
          along += step;
        }
      }
      if (best != null) return best;
      standoff += step;
    }
    return null;
  }
}
