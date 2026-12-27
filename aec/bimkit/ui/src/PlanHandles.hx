package bimkit.ui;

import archkit.RoomResize;
import bimkit.core.Boundary.Face;
import bimkit.core.Space;
import bimkit.ui.FloorPlanEdit.PlanFrame;
import haxeon.ui.Rect;

/** The visible room handles and their pointer hit areas share one projection. */
class PlanHandles {
  public static final faces:Array<Face> = [East, West, North, South];

  public static function polygonCorners(level:bimkit.core.Storey,
      selected:String):Array<bimkit.core.PolygonRoom.Corner> {
    for (room in level.polygons) {
      for (part in room.parts) {
        if (selected == "hxon:" + part.id)
          return part.floor ? room.corners : [part.start, part.end];
      }
    }
    return [];
  }

  public static function handle(frame:PlanFrame, room:Space, face:Face):Rect {
    final vertical = face == East || face == West;
    final at = RoomResize.coordinate(room, face);
    final cx = vertical ? frame.x(at) : frame.x(room.x + room.width / 2);
    final cy = vertical ? frame.y(room.y + room.depth / 2) : frame.y(at);
    return vertical ? Rect(cx - 6, cy - 12, 12, 24) : Rect(cx - 12, cy - 6, 24, 12);
  }

  /** Inset grips leave hosted windows and doors available for picking. */
  public static function wallGrips(plan:archkit.Plan, index:Int, frame:PlanFrame, room:Space):Array<{
    rect:Rect,
    wall:bimkit.core.Wall
  }> {
    final grips:Array<{rect:Rect, wall:bimkit.core.Wall}> = [];
    final measure = plan.roomMeasure(frame.level, room);
    final span = measure.clear, anchor = measure.anchor;
    if (span == null || anchor == null || Math.min(span.width(), span.depth()) * frame.view.scale < 64) return grips;
    for (horizontal in [true, false]) {
      if (archkit.DimensionLock.has(plan, room.id, horizontal)) continue;
      final dimension = switch archkit.ClearDimension.bind(plan, index, room.id, horizontal) {
        case Ok(value): value;
        case Err(_): continue;
      };
      for (face in faces) {
        final id = dimension.wallAt(face);
        if (id == null) continue;
        final wall = frame.level.walls.find(w -> w.id == id);
        if (wall == null) continue;
        final cx = if (horizontal)(if (face == West) frame.x(span.west) + 8 else frame.x(span.east) - 8)
          else frame.x(anchor.centreX());
        final cy = if (horizontal) frame.y(anchor.centreY()) else if (face == North) frame.y(span.north)
          + 8 else frame.y(span.south) - 8;
        final rect = horizontal ? Rect(cx - 6, cy - 12, 12, 24) : Rect(cx - 12, cy - 6, 24, 12);
        grips.push({rect: rect, wall: wall});
      }
    }
    return grips;
  }

  public static function pick(frame:PlanFrame, room:Space, x:Float, y:Float):Null<Face> {
    var best:Null<Face> = null;
    var distance = Math.POSITIVE_INFINITY;
    for (face in faces) {
      final r = handle(frame, room, face);
      final dx = Math.abs(x - r.x - r.width / 2);
      final dy = Math.abs(y - r.y - r.height / 2);
      if (dx <= r.width / 2 + 3 && dy <= r.height / 2 + 3 && dx * dx + dy * dy < distance) {
        best = face;
        distance = dx * dx + dy * dy;
      }
    }
    return best;
  }
}
