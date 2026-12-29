package materia.bim.ui;

import materia.arch.DimensionLock;
import materia.arch.Plan;
import materia.bim.core.Storey;
import materia.project.drawing.DrawingSnap;
import materia.project.drawing.DrawingSnap.SnapKind as DrawSnapKind;
import materia.project.drawing.DrawingSnap.SnapTarget;

/** Semantic provenance of a floor-plan snap guide or lock-blocked edge. */
enum SnapKind {
  WallFace;
  RoomEdge;
  Opening;
  Axis;
  Grid;
  LockBlocked;
}

/** Structured guide coordinate, provenance kind, and short user-facing reason pill. */
struct SnapGuide {
  public final horizontal:Bool;
  public final coordinateMm:Int;
  public final kind:SnapKind;
  public final label:String;
}

/** Pointer position and tolerances handed to `DrawingSnap.pick`. */
typedef SnapProbe = {
  final raw:Float;
  final across:Float;
  final scale:Float;
  final grid:Float;
  final radius:Float;
}

/** Plan features used to classify the provenance of a picked target along one axis. */
typedef SnapScene = {
  final horizontal:Bool;
  final level:Storey;
  final ?reference:Storey;
  final ?guides:Array<materia.arch.PlanGuide>;
}

/** Project stationary architectural features onto a single axis at pointer down. */
class PlanSnaps {
  public static function build(level:Storey, horizontal:Bool, origin:Int, ?exclude:String,
      ?reference:Storey, ?guides:Array<materia.arch.PlanGuide>):DrawingSnap
    return project(level, horizontal, origin, exclude, reference, guides);

  // At overview zoom, do not pull an opening more than one grid interval.
  public static function openingRadius(scale:Float):Float return Math.min(8, 100 * scale);

  /** Resolve a snapped target together with its structured provenance guide. */
  public static function pickWithGuide(snaps:DrawingSnap, probe:SnapProbe, scene:SnapScene):{
    target:Null<SnapTarget>,
    guide:Null<SnapGuide>
  } {
    final target = snaps.pick(probe.raw, probe.across, probe.scale, probe.grid, probe.radius);
    return {
      target: target,
      guide: target == null ? null : guideFor(target, scene.horizontal, scene.level, scene.reference, scene.guides)
    };
  }

  /** Classify a `DrawingSnap.SnapTarget` into a structured `SnapGuide` with provenance. */
  public static function guideFor(mark:SnapTarget, horizontal:Bool, level:Storey, ?reference:Storey,
      ?guides:Array<materia.arch.PlanGuide>):SnapGuide {
    final coord = Math.round(mark.at + mark.guideOffset);
    switch mark.kind {
      case DrawSnapKind.Grid:
        return SnapGuide(horizontal, coord, Grid, 'Grid $coord mm');
      case DrawSnapKind.Guide:
        final axisLabel = horizontal ? "Guide X" : "Guide Y";
        return SnapGuide(horizontal, coord, Axis, '$axisLabel $coord mm');
      case DrawSnapKind.Face:
        return SnapGuide(horizontal, coord, WallFace, "Wall face");
      case DrawSnapKind.Centre:
        if (matchesOpening(level, horizontal, coord) || (reference != null
          && matchesOpening(reference, horizontal, coord))) {
          return SnapGuide(horizontal, coord, Opening, "Opening centre");
        }
        return SnapGuide(horizontal, coord, Axis, "Wall axis");
      case DrawSnapKind.Endpoint, DrawSnapKind.Midpoint, DrawSnapKind.Alignment:
        if (guides != null && guides.exists(g -> g.vertical == horizontal && g.at == coord)) {
          final axisLabel = horizontal ? "Guide X" : "Guide Y";
          return SnapGuide(horizontal, coord, Axis, '$axisLabel $coord mm');
        }
        if (matchesOpening(level, horizontal, coord) || (reference != null
          && matchesOpening(reference, horizontal, coord))) {
          return SnapGuide(horizontal, coord, Opening,
            mark.kind == DrawSnapKind.Midpoint ? "Opening centre" : "Opening jamb");
        }
        if (matchesRoomEdge(level, horizontal, coord)) return SnapGuide(horizontal, coord, RoomEdge, "Room edge");
        if (reference != null && matchesRoomEdge(reference, horizontal, coord))
          return SnapGuide(horizontal, coord, RoomEdge, "Reference edge");
        if (matchesWallFace(level, horizontal, coord) || (reference != null
          && matchesWallFace(reference, horizontal, coord))) {
          return SnapGuide(horizontal, coord, WallFace, "Wall alignment");
        }
        return SnapGuide(horizontal, coord, Axis, mark.label());
    }
  }

  /** Build a `LockBlocked` guide when a drag hits a `DimensionLock` or formula-constrained face. */
  public static function lockGuide(plan:Plan, horizontal:Bool, coordinateMm:Int, problem:String,
      ?roomId:String):Null<SnapGuide> {
    if (problem == "") return null;
    if (problem.contains("locked at") || problem.contains("Unlock")
      || (roomId != null && DimensionLock.has(plan, roomId, horizontal))) {
      return SnapGuide(horizontal, coordinateMm, LockBlocked, problem);
    }
    if (problem.contains("Formula") || problem.contains("formula") || problem.contains("Source")
      || problem.contains("driver") || problem.contains("Aligned")) {
      return SnapGuide(horizontal, coordinateMm, LockBlocked, problem);
    }
    return null;
  }

  static function matchesOpening(level:Storey, horizontal:Bool, coord:Int):Bool {
    for (wall in level.walls) {
      if (wall.vertical == horizontal) continue;
      final base = horizontal ? wall.x : wall.y;
      for (cut in wall.openings) {
        final start = base + cut.along;
        if (start == coord || start + cut.width == coord || Math.round(start + cut.width / 2.0) == coord) return true;
      }
    }
    return false;
  }

  static function matchesRoomEdge(level:Storey, horizontal:Bool, coord:Int):Bool {
    for (room in level.spaces) {
      for (part in room.parts) {
        if (horizontal ? (part.x == coord || part.east() == coord) : (part.y == coord || part.north() == coord))
          return true;
      }
    }
    return false;
  }

  static function matchesWallFace(level:Storey, horizontal:Bool, coord:Int):Bool {
    for (wall in level.walls) {
      if (wall.vertical == horizontal) {
        final line = horizontal ? wall.x : wall.y;
        if (line == coord || Math.round(line - wall.faceDepth(horizontal)) == coord
          || Math.round(line + wall.faceDepth(!horizontal)) == coord) {
          return true;
        }
      } else {
        final start = horizontal ? wall.x : wall.y;
        final end = horizontal ? wall.endX() : wall.endY();
        if (start == coord || end == coord) return true;
      }
    }
    return false;
  }

  /** Opening offsets are always measured from the host baseline start. */
  public static function opening(level:Storey, host:materia.bim.core.Wall, width:Int, ?exclude:String,
      ?reference:Storey, ?moving:Int, ?guides:Array<materia.arch.PlanGuide>):DrawingSnap {
    final origin = host.vertical ? host.y : host.x;
    final cross = host.vertical ? host.x : host.y;
    final result = moving == null ? DrawingSnap() : build(level, !host.vertical, moving, exclude, reference);
    if (guides != null) {
      for (line in guides) {
        if (line.vertical != host.vertical) {
          result.add(line.at, cross, DrawSnapKind.Guide);
          if (width > 0) {
            result.add(line.at * 1.0 - width, cross, DrawSnapKind.Guide, width);
            if (width % 2 == 0) result.add(line.at - width / 2, cross, DrawSnapKind.Guide, width / 2);
          }
        }
      }
    }
    // Place either jamb on a usable wall end, rounding half-mm trims inward.
    final first = Math.ceil(Math.max(0, host.startTrim));
    final last = host.length - width - Math.ceil(Math.max(0, host.endTrim));
    if (first <= last) {
      result.add(origin + first, cross, DrawSnapKind.Alignment);
      result.add(origin + last, cross, DrawSnapKind.Alignment, width);
    }
    final centre = (host.length - width) / 2;
    if (centre == Math.fround(centre)) result.add(origin + centre, cross, DrawSnapKind.Centre, width / 2);
    function projectCuts(storey:Storey):Void {
      for (wall in storey.walls) {
        if (wall.vertical == host.vertical) {
          final start = host.vertical ? wall.y : wall.x;
          final witness = host.vertical ? wall.x : wall.y;
          for (cut in wall.openings) {
            if (cut.id != exclude) {
              final low = start * 1.0 + cut.along;
              final high = low + cut.width;
              result.add(low - width, witness, DrawSnapKind.Alignment, width);
              result.add(high, witness, DrawSnapKind.Alignment);
              if (storey.id != level.id || wall.id != host.id) {
                result.add(low, witness, DrawSnapKind.Alignment);
                result.add(high - width, witness, DrawSnapKind.Alignment, width);
                final middle = low + (cut.width - width) / 2;
                if (middle == Math.fround(middle)) result.add(middle, witness, DrawSnapKind.Centre, width / 2);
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
      ?guides:Array<materia.arch.PlanGuide>):DrawingSnap
    return project(level, horizontal, null, null, reference, guides);

  static function project(level:Storey, horizontal:Bool, origin:Null<Int>, exclude:Null<String>,
      reference:Null<Storey>, guides:Null<Array<materia.arch.PlanGuide>>):DrawingSnap {
    final result = DrawingSnap();
    if (guides != null) {
      for (line in guides) {
        if (line.vertical == horizontal)
          result.add(line.at, 0, DrawSnapKind.Guide);
      }
    }
    function point(x:Float, y:Float, middle:Bool):Void {
      final at = horizontal ? x : y;
      final across = horizontal ? y : x;
      if ((origin != null && at == origin) || at != Math.fround(at)) return;
      if (middle || origin != null)
        result.add(at, across, middle ? DrawSnapKind.Midpoint : DrawSnapKind.Endpoint);
      if (!middle) result.add(at, across, DrawSnapKind.Alignment);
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
        if (origin != null) result.add(line, witness, DrawSnapKind.Centre);
        // HXON lengths must resolve to integral millimetres.
        final low = line - wall.faceDepth(horizontal);
        final high = line + wall.faceDepth(!horizontal);
        if (low == Math.ffloor(low)) result.add(low, witness, DrawSnapKind.Face);
        if (high == Math.ffloor(high)) result.add(high, witness, DrawSnapKind.Face);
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
        if (start != origin) result.add(start, horizontal ? wall.y : wall.x, DrawSnapKind.Alignment);
        if (end != start && end != origin) {
          result.add(end, horizontal ? wall.endY() : wall.endX(), DrawSnapKind.Alignment);
        }
      }
    }
    return result;
  }
}
