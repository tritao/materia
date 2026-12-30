package materia.bim.ui;

import haxeon.ui.Rect;
import materia.arch.RoomResize;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.bim.core.Boundary.Face;
import materia.bim.core.FootprintPart;
import materia.bim.core.Space;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import std.collections.ReadonlyArray;

/** The visible room handles and their pointer hit areas share one projection. */
class PlanHandles {
  public static final faces:ReadonlyArray<Face> = [East, West, North, South];

  public static function polygonCorners(level:materia.bim.core.Storey,
      selected:String):Array<materia.bim.core.PolygonRoom.Corner> {
    for (room in level.polygons) {
      for (part in room.parts) {
        if (selected == "hxon:" + part.id)
          return part.floor ? room.corners : [part.start, part.end];
      }
    }
    return [];
  }

  /** The wall of the selected cabinet run. Its panels in 3D select the run as the wall itself does. */
  public static function cabinetHost(level:materia.bim.core.Storey, selected:String):Null<materia.bim.core.Wall>
    return level.walls.find(w -> w.cabinetRun != null && (selected == "hxon:" + w.id
      || w.allCabinetRuns().exists(r -> selected.startsWith("hxon:" + w.id + ":derived:" + r.id + "/"))));

  /** The grip that slides a run is at its centre, and the one that adds and removes cabinets at its far end. */
  public static function cabinetGrips(frame:PlanFrame, wall:materia.bim.core.Wall):Array<{rect:Rect, resize:Bool}> {
    final area = materia.arch.PlanDrawing.cabinets(wall);
    if (area == null) return [];
    final cx = frame.x((area.west + area.east) / 2);
    final cy = frame.y((area.south + area.north) / 2);
    return if (wall.vertical) [
      {rect: Rect(cx - 12, frame.y(area.north) - 6, 24, 12), resize: true},
      {rect: Rect(cx - 12, cy - 6, 24, 12), resize: false}
    ] else [
      {rect: Rect(frame.x(area.east) - 6, cy - 12, 12, 24), resize: true},
      {rect: Rect(cx - 6, cy - 12, 12, 24), resize: false}
    ];
  }

  /** The scene draws a run as its segments, so its first one stands for it. */
  public static function runSceneId(run:String):String return "hxon:" + run + ":derived:segment/1";

  /** The point of the storey under the pointer. Of those at one place, the highest is on top. */
  public static function pickNode(routes:ServiceRoutes, frame:PlanFrame, x:Float, y:Float):Null<ServicePoint> {
    var best:Null<ServicePoint> = null;
    var distance = 49.0;
    for (p in routes.points) {
      if (p.level != frame.level.id) continue;
      final dx = frame.x(p.x) - x;
      final dy = frame.y(p.y) - y;
      final away = dx * dx + dy * dy;
      if (away < distance || (away == distance && best != null && p.z > best.z)) {
        best = p;
        distance = away;
      }
    }
    return best;
  }

  /** The segment of the storey under the pointer. */
  public static function pickSegment(routes:ServiceRoutes, frame:PlanFrame, x:Float, y:Float):Null<ServiceSegment> {
    var best:Null<ServiceSegment> = null;
    var distance = 16.0;
    for (s in routes.segments) {
      if (s.a.level != frame.level.id || s.vertical()) continue;
      final ax = frame.x(s.a.x);
      final ay = frame.y(s.a.y);
      final dx = frame.x(s.b.x) - ax;
      final dy = frame.y(s.b.y) - ay;
      final t = (((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
      final u = x - ax - t * dx;
      final v = y - ay - t * dy;
      if (u * u + v * v < distance) {
        best = s;
        distance = u * u + v * v;
      }
    }
    return best;
  }

  /**
   * Where a selected run can take another point: the middle of each segment that is long enough on screen. A selected
   * point offers the segments that meet there. Only authored runs have them, not the ones that circuits and pipes derive.
   */
  public static function midpoints(plan:materia.arch.Plan, routes:ServiceRoutes, frame:PlanFrame,
      selected:String):Array<{
        rect:Rect,
        segment:ServiceSegment
      }> {
    final id = ArchitectureGeometry.sourceId(selected);
    final result:Array<{rect:Rect, segment:ServiceSegment}> = [];
    for (s in routes.segments) {
      if ((s.id != id && s.a.id != id && s.b.id != id) || s.a.level != frame.level.id || s.vertical()
        || plan.binding.document.byId(s.id)?.kind != "serviceRun") {
        continue;
      }
      final dx = frame.x(s.b.x) - frame.x(s.a.x);
      final dy = frame.y(s.b.y) - frame.y(s.a.y);
      if (dx * dx + dy * dy < 40.0 * 40.0) continue;
      final cx = frame.x((s.a.x + s.b.x) / 2);
      final cy = frame.y((s.a.y + s.b.y) / 2);
      result.push({rect: Rect(cx - 7, cy - 7, 14, 14), segment: s});
    }
    return result;
  }

  public static function handle(frame:PlanFrame, room:Space, face:Face):Rect {
    final vertical = face == East || face == West;
    final at = RoomResize.coordinate(room, face);
    final cx = vertical ? frame.x(at) : frame.x(room.x + room.width / 2);
    final cy = vertical ? frame.y(room.y + room.depth / 2) : frame.y(at);
    return vertical ? Rect(cx - 6, cy - 12, 12, 24) : Rect(cx - 12, cy - 6, 24, 12);
  }

  public static function partHandle(frame:PlanFrame, part:FootprintPart, face:Face):Rect {
    final vertical = face == East || face == West;
    final at = RoomResize.partCoordinate(part, face);
    final cx = vertical ? frame.x(at) : frame.x(part.x + part.width / 2);
    final cy = vertical ? frame.y(part.y + part.depth / 2) : frame.y(at);
    return vertical ? Rect(cx - 6, cy - 12, 12, 24) : Rect(cx - 12, cy - 6, 24, 12);
  }

  public static function partHandles(frame:PlanFrame, room:Space):Array<{
    rect:Rect,
    part:FootprintPart,
    face:Face
  }> {
    return [for (entry in RoomResize.exteriorPartFaces(room))
      {rect: partHandle(frame, entry.part, entry.face), part: entry.part, face: entry.face}];
  }

  public static function pickPart(frame:PlanFrame, room:Space, x:Float, y:Float):Null<{
    rect:Rect,
    part:FootprintPart,
    face:Face
  }> {
    var best:Null<{rect:Rect, part:FootprintPart, face:Face}> = null;
    var distance = Math.POSITIVE_INFINITY;
    for (grip in partHandles(frame, room)) {
      final r = grip.rect;
      final dx = Math.abs(x - r.x - r.width / 2);
      final dy = Math.abs(y - r.y - r.height / 2);
      if (dx <= r.width / 2 + 3 && dy <= r.height / 2 + 3 && dx * dx + dy * dy < distance) {
        best = grip;
        distance = dx * dx + dy * dy;
      }
    }
    return best;
  }

  /** Inset grips leave hosted windows and doors available for picking. */
  public static function wallGrips(plan:materia.arch.Plan, index:Int, frame:PlanFrame, room:Space):Array<{
    rect:Rect,
    wall:materia.bim.core.Wall
  }> {
    final grips:Array<{rect:Rect, wall:materia.bim.core.Wall}> = [];
    final measure = plan.roomMeasure(frame.level, room);
    final span = measure.clear, anchor = measure.anchor;
    if (span == null || anchor == null || Math.min(span.width(), span.depth()) * frame.view.scale < 64) return grips;
    for (horizontal in [true, false]) {
      if (materia.arch.DimensionLock.has(plan, room.id, horizontal)) continue;
      final dimension = switch materia.arch.ClearDimension.bind(plan, index, room.id, horizontal) {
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
