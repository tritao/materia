package materia.arch;

import materia.arch.PlanTransaction.Motion;
import materia.bim.core.Boundary.Face;
import materia.bim.core.Space;

private typedef ApplyMotion = (Plan, Motion) -> Result<Plan, String>;

private typedef End = {
  face:Face,
  at:Float,
  axis:Int,
  wall:Null<String>,
  shared:Bool,
  editable:Bool
}

/** A clear dimension bound to the displayed section of one immutable plan. */
class ClearDimension {
  public final base:Plan;
  public final length:Float;
  public final centre:Float;
  public final preferred:Face;

  function new(plan:Plan, public final index:Int, public final roomId:Null<String>, public final horizontal:Bool,
      final low:End, final high:End) {
    base = plan;
    length = high.at - low.at;
    centre = (high.at + low.at) / 2;
    preferred = low.editable && (!high.editable || (low.shared && !high.shared)) ? low.face : high.face;
  }

  /** A null room identifies the sole unclaimed enclosure on a room-free storey. */
  public static function bind(plan:Plan, index:Int, roomId:Null<String>,
      horizontal:Bool):Result<ClearDimension, String> {
    if (index < 0 || index >= plan.levels.length) return Err("Missing storey");
    final level = plan.levels[index];
    final room = level.spaces.find(s -> s.id == roomId);
    final measure = if (room != null) plan.roomMeasure(level, room) else {
      if (roomId != null || level.spaces.length != 0 || plan.enclosures(index).length != 1)
        return Err("Select a room to edit its clear dimensions");
      plan.enclosureMeasure(level, plan.enclosures(index)[0]);
    };
    final spans = measure.clear;
    final anchor = measure.anchor;
    if (spans == null || anchor == null) return Err("No clear floor");
    final cross = horizontal ? anchor.centreY() : anchor.centreX();
    final a = endpoint(plan, index, room, horizontal ? West : South, horizontal ? spans.west : spans.south, cross);
    final b = endpoint(plan, index, room, horizontal ? East : North, horizontal ? spans.east : spans.north, cross);
    return Ok(ClearDimension(plan, index, roomId, horizontal, a, b));
  }

  static function endpoint(plan:Plan, index:Int, room:Null<Space>, face:Face, at:Float, cross:Float):End {
    final level = plan.levels[index];
    final horizontal = face == West || face == East;
    final positive = face == East || face == North;
    // The span may stop at an interior partition well before the room extent.
    for (w in level.walls) {
      if (w.vertical == horizontal && w.independent()) {
        final surface = if (horizontal)(if (positive) w.left() else w.right()) else if (positive) w.bottom()
          else w.top();
        if (at != surface || cross < (horizontal ? w.bottom() : w.left())
          || cross > (horizontal ? w.top() : w.right())) {
          continue;
        }
        final axis = horizontal ? w.x : w.y;
        final beyond = axis + (positive ? 0.5 : -0.5);
        final x = horizontal ? beyond : cross;
        final y = horizontal ? cross : beyond;
        final shared = level.spaces.exists(s -> s.parts.exists(p -> p.contains(x, y)))
          || plan.enclosures(index).exists(f -> f.parts.exists(p -> x > p.west && x < p.east && y >= p.south
          && y <= p.north));
        return {face: face, at: at, axis: axis, wall: w.id, shared: shared, editable: true};
      }
    }
    final editable = room != null && !plan.followsWalls(room.id) && room.parts.length == 1;
    return {
      face: face,
      at: at,
      axis: room == null ? 0 : RoomResize.coordinate(room, face),
      wall: null,
      shared: room != null && RoomResize.shared(level, room.id, face),
      editable: editable
    };
  }

  /** The independent wall that defines this end of a clear section, when present. */
  public function wallAt(face:Face):Null<String>
    return if (face == low.face) low.wall else if (face == high.face) high.wall else null;

  internal function compensate(previous:ClearDimension, mm:Float, apply:ApplyMotion):Result<Plan, String> {
    final movedLow = low.at != previous.low.at;
    final movedHigh = high.at != previous.high.at;
    if (movedLow == movedHigh || low.wall != previous.low.wall || high.wall != previous.high.wall)
      return Err("Cannot identify a single moved face");
    final other = movedLow ? high : low;
    if (!other.shared) return Err("The opposite face is exterior");
    return drive(mm, other.face, apply);
  }

  /** Move one endpoint by the exact delta. Never retry by moving an exterior wall. */
  public function setLength(mm:Float, ?side:Face):Result<Plan, String> {
    if (roomId != null && mm != length && DimensionLock.has(base, roomId, horizontal))
      return Err("Unlock this dimension before changing its size");
    return drive(mm, side ?? preferred, PlanTransaction.move);
  }

  function drive(mm:Float, face:Face, apply:ApplyMotion):Result<Plan, String> {
    if (!Math.isFinite(mm) || mm <= 0) return Err("Enter a positive clear size in mm");
    if (face != low.face && face != high.face) return Err("Wrong dimension axis");
    if (mm == length) return Ok(base);
    final end = face == low.face ? low : high;
    if (!end.editable) return Err("Choose a movable wall or edit the footprint parts");
    final delta = face == low.face ? length - mm : mm - length;
    final target = end.axis + delta;
    if (target < -2147483648.0 || target > 2147483647.0) return Err("Outside the coordinate range");
    if (target != (target).toInt()) return Err("Wall movement must be whole millimetres");
    final wall = end.wall;
    final id = roomId;
    final motion:Motion = if (wall != null) WallAxis(wall, null, (target).toInt()) else {
      if (id == null) return Err("Missing room");
      RoomEdge(id, face, (target).toInt(), end.shared);
    };
    final candidate = try apply(base, motion);
    final next = try bind(candidate, index, roomId, horizontal);
    if (next.length != mm || next.low.wall != low.wall || next.high.wall != high.wall
      || next.low.at != low.at + (face == low.face ? delta : 0)
      || next.high.at != high.at + (face == high.face ? delta : 0)) {
      return Err("The edit changes the measured faces. Move the wall directly");
    }
    return Ok(candidate);
  }
}
