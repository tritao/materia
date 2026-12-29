package materia.bim.ui;

import haxeon.ui.Rect;
import haxeon.ui.core.RenderNode.CursorShape;
import materia.arch.OpeningTag;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.ui.FloorPlanEdit.PlanFeature;
import materia.bim.ui.FloorPlanEdit.PlanFrame;

typedef PlanHandleHit = {
  rect:Rect,
  feature:PlanFeature
}

typedef MidpointHit = {
  rect:Rect,
  segment:ServiceSegment
}

typedef HoverOptions = {
  editable:Bool,
  showTags:Bool,
  dimensionHit:Bool
}

/** A pointer position on a floor plan and what a pick there is made against. */
struct PlanProbe {
  public final plan:Plan;
  public final floorIndex:Int;
  public final frame:PlanFrame;
  public final selectedId:String;
  public final x:Float;
  public final y:Float;
  public final routes:Null<ServiceRoutes> = null;
  public final room:Null<Space> = null;
}

/** Result of resolving a pointer hover over a floor plan in Select mode. */
struct HoverHit {
  public final hotId:Null<String> = null;
  public final hotHandle:Null<Rect> = null;
  public final cursor:Null<CursorShape> = null;
}

/** Pure spatial picking and hit-testing queries for 2D floor plans. */
class FloorPlanHitTest {
  /** Pixels across a wall that leave room to click it on both sides of a pipe, which takes 4 on each side. */
  public static inline final WALL_BESIDE_PIPE = 16.0;

  /** Normalises derived opening trim/frame scene IDs back to their authored opening scene ID. */
  public static function normalizePlanSelection(selectedId:String):String {
    return (selectedId.endsWith(":derived:frame") || selectedId.endsWith(":derived:trim")
      || selectedId.endsWith(":derived:casing")
      || selectedId.endsWith(":derived:threshold")) ? "hxon:" + ArchitectureGeometry.sourceId(selectedId) : selectedId;
  }

  /** Resolves the currently selected room space on `level` from scene selection and plan-local room ID. */
  public static function selectedSpace(level:Storey, selectedId:String, localRoom:String = ""):Null<Space> {
    if (selectedId.contains(":derived:finish-") || selectedId.contains(":derived:ceiling-")
      || selectedId.contains(":derived:skirting-")) {
      return level.spaces.find(s -> s.id == ArchitectureGeometry.sourceId(selectedId));
    }
    for (panel in level.slabs) {
      if ("hxon:" + panel.id == selectedId) return panel.space;
    }
    if (selectedId == "scene") {
      for (s in level.spaces) {
        if (s.id == localRoom) return s;
      }
    }
    return null;
  }

  /** The service routes that the plan shows: those of the 3D view, while they matter to the active tool. */
  public static function shownRoutes(plan:Plan, servicesVisible:Bool, tool:String):Null<ServiceRoutes>
    return (servicesVisible && (tool == "Select" || tool == "Service" || tool == "Cabinets"
      || tool == "Remove")) ? ServiceToolState.routesOf(plan) : null;

  /** The segment whose `+` midpoint grip is under the pointer. */
  public static function pickMidpoint(plan:Plan, routes:Null<ServiceRoutes>, frame:PlanFrame, selectedId:String,
      x:Float, y:Float):Null<MidpointHit> {
    if (routes == null) return null;
    return PlanHandles.midpoints(plan, routes, frame,
      selectedId).find(grip -> Math.abs(grip.rect.x + 7 - x) <= 8 && Math.abs(grip.rect.y + 7 - y) <= 8);
  }

  /** The wall whose cabinets are under the pointer. `target` is the element that the plan has there. */
  public static function cabinetsAt(level:Storey, target:Null<String>, wx:Float, wy:Float):Null<Wall>
    return target == null ? null
      : level.walls.find(w -> w.id == target && (PlanDrawing.cabinets(w)?.contains(wx, wy) ?? false));

  /**
   * The route segment under the pointer. Floors, decks and cabinets give way to it, openings do not. Pipes often run
   * along the middle of a wall, so a wall gives way only where it is drawn wide enough to be clicked beside the pipe.
   */
  public static function pickPipe(routes:Null<ServiceRoutes>, frame:PlanFrame, target:Null<String>, x:Float,
      y:Float):Null<ServiceSegment> {
    if (routes == null) return null;
    final level = frame.level;
    if (target != null) {
      final wall = level.walls.find(w -> w.id == target);
      final gives = if (wall != null) wall.assembly.thickness * frame.view.scale >= WALL_BESIDE_PIPE
        || cabinetsAt(level, target, frame.view.worldX(x), frame.view.worldY(y)) != null
        else level.slabs.exists(panel -> panel.id == target) || level.polygons.exists(polygon -> polygon.id == target)
        || level.decks.exists(deck -> deck.id == target);
      if (!gives) return null;
    }
    return PlanHandles.pickSegment(routes, frame, x, y);
  }

  /** First stair, column or beam hit at world coordinates `(wx, wy)`. */
  public static function pickStructuralMember(plan:Plan, level:Storey, wx:Float, wy:Float):Null<String>
    return PlanDrawing.stair(plan, level, wx, wy) ?? PlanDrawing.column(plan, level, wx, wy)
      ?? PlanDrawing.beam(plan, level, wx, wy);

  /**
   * The ID of what the Remove tool takes at the pointer, or null where there is nothing. Stairs, columns and beams come
   * first, then what Select would pick there: service points, pipes, cabinets and the other elements of the plan.
   */
  public static function removalTarget(plan:Plan, routes:Null<ServiceRoutes>, frame:PlanFrame, x:Float,
      y:Float):Null<String> {
    final level = frame.level;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final member = pickStructuralMember(plan, level, wx, wy);
    if (member != null) return member;
    final node = routes == null ? null : PlanHandles.pickNode(routes, frame, x, y);
    if (node != null && plan.binding.document.byId(node.id)?.kind == "servicePoint") return node.id;
    final target = PlanDrawing.element(level, wx, wy, 5 / frame.view.scale);
    final pipe = pickPipe(routes, frame, target, x, y);
    if (pipe != null) return pipe.id;
    final cabinets = cabinetsAt(level, target, wx, wy)?.cabinetRun;
    if (cabinets != null) return cabinets.id;
    final room = frame.hit(level, x, y);
    if (room != null && (target == null || level.slabs.exists(panel -> panel.id == target))) return room.id;
    return target;
  }

  /** Handles of the selection come before the service points, which can be anywhere on the storey. */
  public static function pickHandle(probe:PlanProbe):Null<PlanHandleHit> {
    final plan = probe.plan;
    final frame = probe.frame;
    final routes = probe.routes;
    final x = probe.x;
    final y = probe.y;
    final own = pickSelectionHandle(plan, probe.floorIndex, frame, probe.room, probe.selectedId, x, y);
    if (own != null) return own;
    final node = routes == null ? null : PlanHandles.pickNode(routes, frame, x, y);
    // A circuit or pipe derives points of its own, which have nothing to edit.
    if (node == null || plan.binding.document.byId(node.id)?.kind != "servicePoint") return null;
    return {rect: Rect(frame.x(node.x) - 6, frame.y(node.y) - 6, 12, 12), feature: ServiceNode(node)};
  }

  /** Picks an interactive handle belonging to the current selection (polygon corner, wall, opening, cabinet, or room). */
  public static function pickSelectionHandle(plan:Plan, floorIndex:Int, frame:PlanFrame, room:Null<Space>,
      selectedId:String, x:Float, y:Float):Null<PlanHandleHit> {
    final planSel = normalizePlanSelection(selectedId);
    for (p in PlanHandles.polygonCorners(frame.level, planSel)) {
      final sx = frame.x(p.x);
      final sy = frame.y(p.y);
      if (Math.abs(x - sx) <= 9 && Math.abs(y - sy) <= 9)
        return {rect: Rect(sx - 7, sy - 7, 14, 14), feature: PolygonCorner(p)};
    }
    for (wall in frame.level.walls) {
      if (wall.independent() && selectedId == "hxon:" + wall.id) {
        for (finish in [false, true]) {
          final sx = frame.x(finish ? wall.endX() : wall.x);
          final sy = frame.y(finish ? wall.endY() : wall.y);
          if (Math.abs(x - sx) <= 9 && Math.abs(y - sy) <= 9)
            return {rect: Rect(sx - 7, sy - 7, 14, 14), feature: WallBaseline(wall, finish)};
        }
      }
      for (cut in wall.openings) {
        if (planSel == "hxon:" + cut.id) {
          final length = cut.width * frame.view.scale;
          final inset = Math.max(0, (24 - length) / 2);
          for (finish in [false, true]) {
            final along = cut.along + (finish ? cut.width : 0);
            final shift = finish ? inset : -inset;
            final px = frame.x(wall.x + (wall.vertical ? 0 : along)) + (wall.vertical ? 0 : shift);
            final py = frame.y(wall.y + (wall.vertical ? along : 0)) - (wall.vertical ? shift : 0);
            if (Math.abs(px - x) <= 8 && Math.abs(py - y) <= 8)
              return {rect: Rect(px - 6, py - 6, 12, 12), feature: Aperture(wall, cut, finish)};
          }
        }
      }
    }
    final host = PlanHandles.cabinetHost(frame.level, selectedId);
    final run = host?.cabinetRun;
    if (host != null && run != null) {
      for (grip in PlanHandles.cabinetGrips(frame, host)) {
        final r = grip.rect;
        if (x >= r.x - 2 && x <= r.x + r.width + 2 && y >= r.y - 2 && y <= r.y + r.height + 2)
          return {rect: r, feature: Cabinets(host, run, grip.resize)};
      }
    }
    if (room == null) return null;
    if (plan.followsWalls(room.id)) {
      for (grip in PlanHandles.wallGrips(plan, floorIndex, frame, room)) {
        final r = grip.rect;
        if (x >= r.x - 2 && x <= r.x + r.width + 2 && y >= r.y - 2 && y <= r.y + r.height + 2)
          return {rect: r, feature: WallBaseline(grip.wall, null)};
      }
    } else if (room.parts.length == 1) {
      final face = PlanHandles.pick(frame, room, x, y);
      if (face != null) return {rect: PlanHandles.handle(frame, room, face), feature: RoomEdge(room, face)};
    } else {
      final partHit = PlanHandles.pickPart(frame, room, x, y);
      if (partHit != null) return {rect: partHit.rect, feature: PartEdge(room, partHit.part, partHit.face)};
    }
    return null;
  }

  /** Picks a visible opening tag, giving priority to selected polygon dimension labels when active. */
  public static function pickTag(probe:PlanProbe, showTags:Bool, checkPolygonLabels:Bool):Null<OpeningTag> {
    if (!showTags) return null;
    final plan = probe.plan;
    final frame = probe.frame;
    final x = probe.x;
    final y = probe.y;
    // Selected polygon dimensions paint over tags and take the same priority on click.
    if (frame.level.polygons.length > 0 && checkPolygonLabels) {
      for (label in PlanDimension.polygonLabels(plan, probe.floorIndex, frame,
        normalizePlanSelection(probe.selectedId))) {
        if (label.hit(x, y, frame.view.scale)) return null;
      }
    }
    for (tag in OpeningTag.layout(plan, frame.level, frame.x(0), frame.y(0), frame.view.scale)) {
      if (tag.contains(x, y)) return tag;
    }
    return null;
  }

  public static function resizeCursor(horizontal:Bool):CursorShape
    return horizontal ? CursorShape.HorizontalResize : CursorShape.VerticalResize;

  public static function handleCursor(feature:PlanFeature):CursorShape {
    return switch feature {
      case PolygonCorner(_), ServiceNode(_): CursorShape.Move;
      case Cabinets(w, _, _): resizeCursor(!w.vertical);
      case WallBaseline(w, finish): resizeCursor(w.vertical == (finish == null));
      case RoomEdge(_, face), PartEdge(_, _, face): resizeCursor(face == East || face == West);
      case Aperture(w, _, _): resizeCursor(!w.vertical);
      case StairHandle(stairGrip): resizeCursor(stairGrip.horizontal);
    };
  }

  /** Pure hover hit resolution for Select mode (handle/tag/member/midpoint/pipe/element/room). */
  public static function resolveHover(probe:PlanProbe, options:HoverOptions):HoverHit {
    final plan = probe.plan;
    final frame = probe.frame;
    final routes = probe.routes;
    final selectedId = probe.selectedId;
    final x = probe.x;
    final y = probe.y;
    final level = frame.level;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final editable = options.editable;
    final grip = editable ? StairGrip.pick(plan, frame, selectedId, x, y) : null;
    if (grip != null) return HoverHit(hotHandle: grip.rect, cursor: resizeCursor(grip.horizontal));
    final tag = pickTag(probe, options.showTags, editable);
    if (tag != null) return HoverHit(hotId: tag.id);
    final flight = PlanDrawing.stair(plan, level, wx, wy);
    if (flight != null) return HoverHit(hotId: flight);
    final target = PlanDrawing.element(level, wx, wy, 4 / frame.view.scale);
    final hot:Null<String> = target ?? PlanDrawing.room(level, wx, wy)?.id;
    if (options.dimensionHit) return HoverHit(cursor: CursorShape.Text);
    if (PlanDrawing.column(plan, level, wx, wy) != null || PlanDrawing.beam(plan, level, wx, wy) != null) {
      return HoverHit(hotId: hot != null && plan.warnings(level).get(hot) != null ? hot : null);
    }
    final middle = editable ? pickMidpoint(plan, routes, frame, selectedId, x, y) : null;
    if (middle != null) return HoverHit(hotHandle: middle.rect, cursor: CursorShape.Hand);
    final handle = editable ? pickHandle(probe) : null;
    if (handle != null) return HoverHit(hotHandle: handle.rect, cursor: handleCursor(handle.feature));
    if (pickPipe(routes, frame, target, x, y) != null) return HoverHit(cursor: CursorShape.Hand);
    var cursor:Null<CursorShape> = null;
    if (target != null && editable && cabinetsAt(level, target, wx, wy) == null) {
      for (wall in level.walls) {
        if (wall.id == target && (wall.independent() || wall.neighbor != "")) {
          cursor = resizeCursor(wall.vertical);
          break;
        }
        if (wall.openings.exists(o -> o.id == target)) {
          cursor = resizeCursor(!wall.vertical);
          break;
        }
      }
    }
    return HoverHit(hotId: hot, cursor:);
  }
}
