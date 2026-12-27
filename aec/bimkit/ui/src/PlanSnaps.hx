package bimkit.ui;

import bimkit.core.Storey;
import projectkit.drawing.DrawingSnap;

/** Project stationary architectural features onto a single axis at pointer down. */
class PlanSnaps {
  public static function build(level:Storey, horizontal:Bool, origin:Int, ?exclude:String,
      ?reference:Storey, ?guides:Array<archkit.PlanGuide>):DrawingSnap
    return project(level, horizontal, origin, exclude, reference, guides);

  // At overview zoom, do not pull an opening more than one grid interval.
  public static function openingRadius(scale:Float):Float return Math.min(8, 100 * scale);

  /** Opening offsets are always measured from the host baseline start. */
  public static function opening(level:Storey, host:bimkit.core.Wall, width:Int, ?exclude:String,
      ?reference:Storey, ?moving:Int, ?guides:Array<archkit.PlanGuide>):DrawingSnap {
    final origin = host.vertical ? host.y : host.x;
    final cross = host.vertical ? host.x : host.y;
    final result = moving == null ? DrawingSnap() : build(level, !host.vertical, moving, exclude, reference);
    if (guides != null) {
      for (line in guides) {
        if (line.vertical != host.vertical) {
          result.add(line.at, cross, Guide);
          if (width > 0) {
            result.add(line.at * 1.0 - width, cross, Guide, width);
            if (width % 2 == 0) result.add(line.at - width / 2, cross, Guide, width / 2);
          }
        }
      }
    }
    // Place either jamb on a usable wall end, rounding half-mm trims inward.
    final first = Math.ceil(Math.max(0, host.startTrim));
    final last = host.length - width - Math.ceil(Math.max(0, host.endTrim));
    if (first <= last) {
      result.add(origin + first, cross, Alignment);
      result.add(origin + last, cross, Alignment, width);
    }
    final centre = (host.length - width) / 2;
    if (centre == Math.fround(centre)) result.add(origin + centre, cross, Centre, width / 2);
    function projectCuts(storey:Storey):Void {
      for (wall in storey.walls) {
        if (wall.vertical == host.vertical) {
          final start = host.vertical ? wall.y : wall.x;
          final witness = host.vertical ? wall.x : wall.y;
          for (cut in wall.openings) {
            if (cut.id != exclude) {
              final low = start * 1.0 + cut.along;
              final high = low + cut.width;
              result.add(low - width, witness, Alignment, width);
              result.add(high, witness, Alignment);
              if (storey.id != level.id || wall.id != host.id) {
                result.add(low, witness, Alignment);
                result.add(high - width, witness, Alignment, width);
                final middle = low + (cut.width - width) / 2;
                if (middle == Math.fround(middle)) result.add(middle, witness, Centre, width / 2);
              }
            }
          }
        }
      }
    }
    projectCuts(level);
    if (reference != null) projectCuts(reference);
    return result;
  }

  /** Project stationary wall faces, corners, midpoints and jambs for the drawing pen. */
  public static function creation(level:Storey, horizontal:Bool, ?reference:Storey,
      ?guides:Array<archkit.PlanGuide>):DrawingSnap
    return project(level, horizontal, null, null, reference, guides);

  static function project(level:Storey, horizontal:Bool, origin:Null<Int>, exclude:Null<String>,
      reference:Null<Storey>, guides:Null<Array<archkit.PlanGuide>>):DrawingSnap {
    final result = DrawingSnap();
    if (guides != null) {
      for (line in guides) {
        if (line.vertical == horizontal)
          result.add(line.at, 0, Guide);
      }
    }
    function point(x:Float, y:Float, middle:Bool):Void {
      final at = horizontal ? x : y;
      final across = horizontal ? y : x;
      if ((origin != null && at == origin) || at != Math.fround(at)) return;
      if (middle || origin != null) result.add(at, across, middle ? Midpoint : Endpoint);
      if (!middle) result.add(at, across, Alignment);
    }
    if (origin == null) {
      for (room in level.spaces) {
        for (part in room.parts) {
          point(part.x, part.y, false);
          point(horizontal ? part.east() : part.x, horizontal ? part.y : part.north(), false);
        }
      }
    } else {
      for (edge in level.boundaries) {
        point(edge.x1, edge.y1, false);
        point(edge.x2, edge.y2, false);
        if ((horizontal ? edge.x1 : edge.y1) != origin && (horizontal ? edge.x2 : edge.y2) != origin)
          point((edge.x1 * 1.0 + edge.x2) / 2, (edge.y1 * 1.0 + edge.y2) / 2, true);
      }
    }
    for (wall in level.walls) {
      if (wall.id == exclude) continue;
      if (origin == null || wall.independent()) {
        point(wall.x, wall.y, false);
        point(wall.endX(), wall.endY(), false);
      }
      if (wall.vertical != horizontal && (origin == null || (wall.independent()
        && (horizontal ? wall.x : wall.y) != origin && (horizontal ? wall.endX() : wall.endY()) != origin))) {
        point(wall.x + (wall.vertical ? 0 : wall.length / 2), wall.y + (wall.vertical ? wall.length / 2 : 0), true);
      }

      if (wall.vertical == horizontal) {
        final line = horizontal ? wall.x : wall.y;
        if (line == origin) continue;
        final witness = (horizontal ? wall.y : wall.x) + wall.length / 2;
        if (origin != null) result.add(line, witness, Centre);
        // HXON lengths must resolve to integral millimetres.
        final low = line - wall.faceDepth(horizontal);
        final high = line + wall.faceDepth(!horizontal);
        if (low == Math.ffloor(low)) result.add(low, witness, Face);
        if (high == Math.ffloor(high)) result.add(high, witness, Face);
      } else {
        for (opening in wall.openings) {
          if (opening.id == exclude) continue;
          final start = (horizontal ? wall.x : wall.y) * 1.0 + opening.along;
          final cross = horizontal ? wall.y : wall.x;
          for (offset in [0.0, opening.width / 2, opening.width * 1.0]) {
            final at = start + offset;
            point(horizontal ? at : cross, horizontal ? cross : at, offset > 0 && offset < opening.width);
          }
        }
      }
    }
    // Reference walls supply only alignment guides, never editable features.
    if (reference != null) {
      for (wall in reference.walls) {
        final start = horizontal ? wall.x : wall.y;
        final end = horizontal ? wall.endX() : wall.endY();
        if (start != origin) result.add(start, horizontal ? wall.y : wall.x, Alignment);
        if (end != start && end != origin) result.add(end, horizontal ? wall.endY() : wall.endX(), Alignment);
      }
    }
    return result;
  }
}
