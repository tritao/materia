package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import materia.drawing.ui.DrawingOverlayHelpers;
import app.core.ui.SceneSurface;
import materia.arch.PlanDrawing;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.ui.FloorPlanEdit.PlanFeature;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import materia.bim.ui.FloorPlanEdit.PlanPreview;
import materia.bim.ui.PlanCreation.CabinetGhost;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.CursorShape;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import haxeon.ui.theme.ThemeTokens;
import std.Observable;

private typedef PlanHandleHit = {rect:Rect, feature:PlanFeature}

class FloorPlanState implements Observable implements Disposable {
  public var tagDrag:Null<{tag:materia.arch.OpeningTag, base:materia.arch.Plan, frame:PlanFrame, x:Float, y:Float}>;
  public var tagDx:Float = 0;
  public var tagDy:Float = 0;
  public var creation:Null<PlanCreation>;
  public var groupBox:Null<{selection:TransformSelection, frame:PlanFrame, x:Float, y:Float, add:Bool}>;
  public var box:Null<materia.arch.TransformBox>;
  public var boxIds:Array<String> = [];
  public var groupSnap:Null<materia.arch.TransformSnap.TransformOffset>;

  public function clearTransformGesture():Void {
    groupDrag = null;
    groupBox = null;
    groupSnap = null;
    box = null;
    boxIds = [];
  }

  public var groupDrag:Null<FloorGroupDrag>;
  public var draftPointer:Null<{x:Float, y:Float}>;
  public var hover:Null<PlanCreation>;
  /** Kept between paints so that the services are audited only when the cabinets under the pointer change. */
  @:unobservable public var ghost:Null<CabinetGhost>;
  public var placement:Null<PlanOpening>;
  public var placementPlan:Null<materia.arch.Plan>;
  public var placementLevelId = "";
  public var placementTool = "";
  public var placementCount = 1;
  public var placementType = "";
  public var hotId:Null<String>;
  public var hotHandle:Null<Rect>;
  public var cursor:Null<CursorShape>;

  public function currentPlacement(editor:ArchitectureSession):Null<PlanOpening> {
    if (editor.tool != "Door" && editor.tool != "Window") return null;
    return if (placementPlan == editor.plan && placementLevelId == editor.plan.levels[editor.floorIndex].id
      && placementCount == editor.openingCount() && placementTool == editor.tool && editor.draft == editor.accepted
      && placementType == (if (editor.tool == "Door") editor.doorType else editor.windowType)) placement else null;
  }

  public function clearHover():Void {
    draftPointer = null;
    placement = null;
    placementPlan = null;
    placementLevelId = "";
    hotId = null;
    hotHandle = null;
    cursor = null;
  }
  public var drag:Null<FloorPlanEdit>;
  public var dimension:Null<DimensionEdit>;
  public var cutAt:Null<Int>;
  public final pending = PlanPreview();
  public final surface = DrawingSurface();
  @:unobservable public var panButton:Int = -1;
  @:unobservable public var panX:Float = 0;
  @:unobservable public var panY:Float = 0;
  /** Where the left button went down, and where the plan then was: a drag is measured from these. */
  @:unobservable public var pressX:Float = 0;
  @:unobservable public var pressY:Float = 0;
  @:unobservable public var pressLeft:Float = 0;
  @:unobservable public var pressTop:Float = 0;
  /** Whether the pointer has left the press far enough for it to be a drag and not a click. */
  @:unobservable public var dragMoved:Bool = false;
  public function new() {}
  public function dispose():Void {
    pending.cancel();
    surface.dispose();
  }
}

struct FloorPlanView implements Stateful<FloorPlanState> {
  public static final Kind = StyleType("architecture-floor-plan");
  /** Pixels across a wall that leave room to click it on both sides of a pipe, which takes 4 on each side. */
  static inline final WALL_BESIDE_PIPE = 16.0;

  public function new(final editor:ArchitectureSession, final scene:SceneSurface) {}

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):FloorPlanState return FloorPlanState();

  function planSelection():String {
    final id = scene.selectedId;
    return (id.endsWith(":derived:frame") || id.endsWith(":derived:trim")
      || id.endsWith(":derived:casing")
      || id.endsWith(":derived:threshold")) ? "hxon:" + ArchitectureGeometry.sourceId(id) : id;
  }

  function selected(level:Storey):Null<Space> {
    if (scene.selectedId.contains(":derived:finish-") || scene.selectedId.contains(":derived:ceiling-")
      || scene.selectedId.contains(":derived:skirting-")) {
      return level.spaces.find(s -> s.id == ArchitectureGeometry.sourceId(scene.selectedId));
    }
    for (panel in level.slabs) {
      if ("hxon:" + panel.id == scene.selectedId) return panel.space;
    }
    if (scene.selectedId == "scene") {
      for (s in level.spaces) {
        if (s.id == editor.localRoom) return s;
      }
    }
    return null;
  }

  /** The service routes that the plan shows: those of the 3D view, while they matter to the active tool. */
  function shownRoutes(plan:materia.arch.Plan):Null<materia.arch.ServiceLayout.ServiceRoutes>
    return (editor.servicesVisible && (editor.tool == "Select" || editor.tool == "Service" || editor.tool == "Cabinets"
      || editor.tool == "Remove")) ? ServiceToolState.routesOf(plan) : null;

  /** The segment whose `+` is under the pointer. */
  function pickMidpoint(frame:PlanFrame, x:Float, y:Float):Null<{
    rect:Rect,
    segment:materia.arch.ServiceLayout.ServiceSegment
  }> {
    final routes = shownRoutes(editor.plan);
    if (routes == null) return null;
    return PlanHandles.midpoints(editor.plan, routes, frame,
      scene.selectedId).find(grip -> Math.abs(grip.rect.x + 7 - x) <= 8 && Math.abs(grip.rect.y + 7 - y) <= 8);
  }

  /** The wall whose cabinets are under the pointer. `target` is the element that the plan has there. */
  static function cabinetsAt(level:Storey, target:Null<String>, wx:Float, wy:Float):Null<materia.bim.core.Wall>
    return target == null ? null
      : level.walls.find(w -> w.id == target && (PlanDrawing.cabinets(w)?.contains(wx, wy) ?? false));

  /**
   * The route segment under the pointer. Floors, decks and cabinets give way to it, openings do not. Pipes often run
   * along the middle of a wall, so a wall gives way only where it is drawn wide enough to be clicked beside the pipe.
   */
  function pickPipe(frame:PlanFrame, target:Null<String>, x:Float,
      y:Float):Null<materia.arch.ServiceLayout.ServiceSegment> {
    final routes = shownRoutes(editor.plan);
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

  /**
   * The ID of what the Remove tool takes at the pointer, or null where there is nothing. Stairs, columns and beams come
   * first, then what Select would pick there: service points, pipes, cabinets and the other elements of the plan.
   */
  function removalTarget(frame:PlanFrame, x:Float, y:Float):Null<String> {
    final level = frame.level;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final member = PlanDrawing.stair(editor.plan, level, wx, wy) ?? PlanDrawing.column(editor.plan, level, wx, wy)
      ?? PlanDrawing.beam(editor.plan, level, wx, wy);
    if (member != null) return member;
    final routes = shownRoutes(editor.plan);
    final node = routes == null ? null : PlanHandles.pickNode(routes, frame, x, y);
    if (node != null && editor.plan.binding.document.byId(node.id)?.kind == "servicePoint") return node.id;
    final target = PlanDrawing.element(level, wx, wy, 5 / frame.view.scale);
    final pipe = pickPipe(frame, target, x, y);
    if (pipe != null) return pipe.id;
    final cabinets = cabinetsAt(level, target, wx, wy)?.cabinetRun;
    if (cabinets != null) return cabinets.id;
    final room = frame.hit(level, x, y);
    if (room != null && (target == null || level.slabs.exists(panel -> panel.id == target))) return room.id;
    return target;
  }

  function removeAt(frame:PlanFrame, x:Float, y:Float):Void {
    final id = removalTarget(frame, x, y);
    if (id == null) editor.reportPreviewError("Select a room or opening");
    else _ = editor.deleteById(id);
  }

  /** Handles of the selection come before the service points, which can be anywhere on the storey. */
  function pickHandle(frame:PlanFrame, room:Null<Space>, x:Float, y:Float):Null<PlanHandleHit> {
    final own = pickSelectionHandle(frame, room, x, y);
    if (own != null) return own;
    final routes = shownRoutes(editor.plan);
    final node = routes == null ? null : PlanHandles.pickNode(routes, frame, x, y);
    // A circuit or pipe derives points of its own, which have nothing to edit.
    if (node == null || editor.plan.binding.document.byId(node.id)?.kind != "servicePoint") return null;
    return {rect: Rect(frame.x(node.x) - 6, frame.y(node.y) - 6, 12, 12), feature: ServiceNode(node)};
  }

  function pickSelectionHandle(frame:PlanFrame, room:Null<Space>, x:Float, y:Float):Null<PlanHandleHit> {
    for (p in PlanHandles.polygonCorners(frame.level, planSelection())) {
      final sx = frame.x(p.x);
      final sy = frame.y(p.y);
      if (Math.abs(x - sx) <= 9 && Math.abs(y - sy) <= 9)
        return {rect: Rect(sx - 7, sy - 7, 14, 14), feature: PolygonCorner(p)};
    }
    for (wall in frame.level.walls) {
      if (wall.independent() && scene.selectedId == "hxon:" + wall.id) {
        for (finish in [false, true]) {
          final sx = frame.x(finish ? wall.endX() : wall.x);
          final sy = frame.y(finish ? wall.endY() : wall.y);
          if (Math.abs(x - sx) <= 9 && Math.abs(y - sy) <= 9)
            return {rect: Rect(sx - 7, sy - 7, 14, 14), feature: WallBaseline(wall, finish)};
        }
      }
      for (cut in wall.openings) {
        if (planSelection() == "hxon:" + cut.id) {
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
    final host = PlanHandles.cabinetHost(frame.level, scene.selectedId);
    final run = host?.cabinetRun;
    if (host != null && run != null) {
      for (grip in PlanHandles.cabinetGrips(frame, host)) {
        final r = grip.rect;
        if (x >= r.x - 2 && x <= r.x + r.width + 2 && y >= r.y - 2 && y <= r.y + r.height + 2)
          return {rect: r, feature: Cabinets(host, run, grip.resize)};
      }
    }
    if (room == null) return null;
    if (editor.plan.followsWalls(room.id)) {
      for (grip in PlanHandles.wallGrips(editor.plan, editor.floorIndex, frame, room)) {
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

  /** Puts the Cabinets tool's run at the pointer and selects its wall. The tool stays for the next one. */
  function placeCabinets(frame:PlanFrame, x:Float, y:Float):Void {
    final wall = CabinetGhost.spot(editor, frame, x, y)?.wall;
    if (editor.create(PlanCreation.click(editor, frame, x, y)) && wall != null) {
      editor.localRoom = "";
      _ = scene.select("hxon:" + wall.id);
    }
  }

  /** Adds a corner to the open route. The second click of a double-click lands on the last corner and finishes it. */
  function routeService(frame:PlanFrame, x:Float, y:Float):Void {
    if (y >= frame.height) return;
    final service = editor.serviceTool;
    final points = service.draft(editor);
    final last = points.length == 0 ? null : points[points.length - 1];
    if (last != null && Math.abs(frame.x(last.x) - x) <= 5 && Math.abs(frame.y(last.y) - y) <= 5) {
      if (points.length > 1) service.finish(editor);
      return;
    }
    final pick = service.target(editor, frame, x, y);
    if (last != null && last.x == pick.x && last.y == pick.y) {
      if (points.length > 1) service.finish(editor);
      return;
    }
    service.add(editor, pick.x, pick.y);
    editor.reportPreviewError("");
  }

  static function resizeCursor(horizontal:Bool):CursorShape
    return horizontal ? CursorShape.HorizontalResize : CursorShape.VerticalResize;

  function pickTag(frame:PlanFrame, x:Float, y:Float):Null<materia.arch.OpeningTag> {
    if (!editor.showTags) return null;
    // Selected polygon dimensions paint over tags and take the same priority on click.
    if (frame.level.polygons.length > 0 && editor.tool == "Select" && editor.draft == editor.accepted) {
      for (label in PlanDimension.polygonLabels(editor.plan, editor.floorIndex, frame, planSelection())) {
        if (label.hit(x, y, frame.view.scale)) return null;
      }
    }
    for (tag in materia.arch.OpeningTag.layout(editor.plan, frame.level, frame.x(0), frame.y(0), frame.view.scale)) {
      if (tag.contains(x, y)) return tag;
    }
    return null;
  }

  function hoverSelection(state:FloorPlanState, frame:PlanFrame, x:Float, y:Float):Void {
    final level = frame.level;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final grip = editor.draft == editor.accepted ? StairGrip.pick(editor.plan, frame, scene.selectedId, x, y) : null;
    if (grip != null) {
      state.clearHover();
      state.hotHandle = grip.rect;
      state.cursor = resizeCursor(grip.horizontal);
      return;
    }
    final tag = pickTag(frame, x, y);
    if (tag != null) {
      state.clearHover();
      state.hotId = tag.id;
      return;
    }
    final flight = PlanDrawing.stair(editor.plan, level, wx, wy);
    if (flight != null) {
      state.clearHover();
      state.hotId = flight;
      return;
    }
    final target = PlanDrawing.element(level, wx, wy, 4 / frame.view.scale);
    final hot:Null<String> = target ?? PlanDrawing.room(level, wx, wy)?.id;
    if (DimensionEdit.pick(editor, frame, selected(level)?.id, x, y, planSelection()) != null) {
      state.clearHover();
      state.cursor = CursorShape.Text;
      return;
    }
    if (PlanDrawing.column(editor.plan, level, wx, wy) != null
      || PlanDrawing.beam(editor.plan, level, wx, wy) != null) {
      state.clearHover();
      if (hot != null && editor.plan.warnings(level).get(hot) != null) state.hotId = hot;
      return;
    }
    final editable = editor.draft == editor.accepted;
    final middle = editable ? pickMidpoint(frame, x, y) : null;
    if (middle != null) {
      state.clearHover();
      state.hotHandle = middle.rect;
      state.cursor = CursorShape.Hand;
      return;
    }
    final handle = editable ? pickHandle(frame, selected(level), x, y) : null;
    state.hotHandle = handle?.rect;
    if (handle != null) {
      state.hotId = null;
      state.cursor = switch handle.feature {
        case PolygonCorner(_), ServiceNode(_): CursorShape.Move;
        case Cabinets(w, _, _): resizeCursor(!w.vertical);
        case WallBaseline(w, finish): resizeCursor(w.vertical == (finish == null));
        case RoomEdge(_, face), PartEdge(_, _, face): resizeCursor(face == East || face == West);
        case Aperture(w, _, _): resizeCursor(!w.vertical);
        case StairHandle(stairGrip): resizeCursor(stairGrip.horizontal);
      };
      return;
    }
    if (pickPipe(frame, target, x, y) != null) {
      state.hotId = null;
      state.cursor = CursorShape.Hand;
      return;
    }
    state.hotId = hot;
    if (target != null && editable && cabinetsAt(level, target, wx, wy) == null) {
      for (wall in level.walls) {
        if (wall.id == target && (wall.independent() || wall.neighbor != "")) {
          state.cursor = resizeCursor(wall.vertical);
          return;
        }
        if (wall.openings.exists(o -> o.id == target)) {
          state.cursor = resizeCursor(!wall.vertical);
          return;
        }
      }
    }
    state.cursor = null;
  }

  public function body(context:BuildContext, state:FloorPlanState):ViewRoot {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final node = context.createNode(context.rootId("plan"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = Semantics(AccessibilityRole.Image, "2D floor plan");
    final gesture = state.drag;
    node.cursor = if (gesture == null)(if (editor.tool == "Select") state.cursor else null)
      else switch gesture.feature {
        case PolygonCorner(_), ServiceNode(_): CursorShape.Move;
        default: resizeCursor(gesture.horizontal);
      };
    node.on(UiEventKind.HoverLeave, _ -> {
      state.clearHover();
      state.hover = null;
    });
    final tokens = context.theme.tokens;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> paint(state, canvas, fonts, tokens, bounds.width, bounds.height));
    final camera = editor.camera;
    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null || state.tagDrag != null || state.drag != null || state.creation != null
        || state.groupBox != null || state.groupDrag != null || state.panButton >= 0) {
        return;
      }
      final p = bounds.viewportToLayout(event.x, event.y);
      state.hover = null;
      state.clearHover();
      camera.zoomAt(p.x - bounds.x - bounds.width / 2, p.y - bounds.y - (bounds.height - 30) / 2,
        Math.pow(2, -event.deltaY * 0.002));
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.PointerDown, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null || state.tagDrag != null || state.drag != null || state.creation != null
        || state.groupBox != null || state.groupDrag != null || state.panButton >= 0) {
        return;
      }
      final placement = state.currentPlacement(editor);
      final wallPreview = state.hover;
      state.hover = null;
      state.clearHover();
      state.dimension = null;
      if (event.button == 2) {
        state.panButton = event.button;
        state.panX = event.x;
        state.panY = event.y;
        event.capturePointer();
        return;
      }
      if (event.button != 0) return;
      state.pressX = event.x;
      state.pressY = event.y;
      state.pressLeft = bounds.x;
      state.pressTop = bounds.y;
      state.dragMoved = false;
      final p = bounds.viewportToLayout(event.x, event.y);
      final x = p.x - bounds.x, y = p.y - bounds.y;
      final level = editor.plan.levels[editor.floorIndex];
      final frame = PlanFrame(level, bounds.width, bounds.height - 30, {
        camera: camera,
        basis: editor.basis,
        reference: editor.referenceFloor(),
        columns: editor.plan.building.columns,
        site: editor.tool == "Terrain" || editor.tool == "Place" ? editor.plan.building.terrain : null,
        placing: editor.tool == "Place",
        guides: editor.guides.onFloor(level.id)
      });
      if (editor.tool == "Guides") {
        if (y < frame.height) editor.reportPreviewError(editor.guides.click(frame, x, y, camera.snap));
        return;
      }
      if (editor.tool == "Walls") {
        editor.wallTools.point(editor, frame, x, y, true);
        return;
      }
      if (editor.tool == "Transform" || (editor.tool == "Select" && event.modifiers.contains(UiModifier.Control))) {
        final wx = frame.view.worldX(x), wy = frame.view.worldY(y);
        final id = editor.tool == "Transform" && editor.groupEdit.array
          ? materia.arch.PlanTransform.arrayHit(editor.plan, level, wx, wy, 4 / frame.view.scale)
          : materia.arch.PlanTransform.hit(level, wx, wy, 4 / frame.view.scale);
        final box = id == null || (event.modifiers.contains(UiModifier.Shift)
          && (editor.tool != "Transform" || !editor.groupEdit.ids.contains(id)));
        if (!box && id != null && editor.plan.followsWalls(id)) {
          editor.reportPreviewError("Pick an explicit room or a standalone wall");
          return;
        }
        if (editor.tool == "Select") {
          final prior = selected(level);
          final old = ArchitectureGeometry.sourceId(scene.selectedId);
          editor.setTool("Transform");
          if (prior != null && prior.id != id && !editor.plan.followsWalls(prior.id)) editor.groupEdit.toggle(prior.id);
          else if (old != id
            && (level.polygons.exists(r -> r.id == old) || level.walls.exists(w -> w.id == old && w.independent()))) {
            editor.groupEdit.toggle(old);
          }
        }
        final group = editor.groupEdit;
        if (box || id == null) {
          state.groupBox = {
            selection: group,
            frame: frame,
            x: x,
            y: y,
            add: event.modifiers.contains(UiModifier.Control)
          };
          editor.reportPreviewError("");
          event.capturePointer();
          return;
        }
        if (group.array && !group.ids.contains(id) && (materia.arch.PlanTransform.feature(editor.plan, level, id)
          || group.ids.exists(old -> materia.arch.PlanTransform.feature(editor.plan, level, old)))) {
          group.ids = [];
        }
        final remove = group.ids.contains(id);
        if (!remove) group.toggle(id);
        editor.reportPreviewError("");
        group.resetDistance();
        state.groupDrag = FloorGroupDrag(materia.arch.DraftVector(),
          materia.arch.TransformSnap(level, group.ids, group.copy, group.mirror, group.turns, group.alignment,
          group.array ? editor.plan : null),
          group,
          id,
          {x: event.x, y: event.y, scale: frame.view.scale, remove: remove});
        event.capturePointer();
        return;
      }
      if (editor.tool == "Place") {
        final step = camera.snap ? 100 : 1;
        editor.create(materia.arch.Survey.place(editor.plan, Math.round(frame.view.worldX(x) / step) * step,
          Math.round(frame.view.worldY(y) / step) * step));
        return;
      }
      if (editor.tool == "Bearing") {
        final hit = materia.arch.BearingPlan.pick(level, frame.view.worldX(x), frame.view.worldY(y),
          9 / frame.view.scale);
        if (editor.floorIndex != 0) editor.reportPreviewError("Select the lowest storey");
        else if (hit == null) editor.reportPreviewError("Click a wall between junctions");
        else editor.create(materia.arch.Authoring.setBearing(editor.plan, hit, editor.bearingMode));
        return;
      }
      if (editor.tool == "Polygon") {
        final points = editor.polygonDraft;
        final pick = materia.arch.PolygonSnap.pick(level, frame.view.worldX(x), frame.view.worldY(y),
          frame.view.scale, camera.snap ? 100 : 1, {draft: points, guides: frame.guides});
        final u = pick.x, v = pick.y;
        if (pick.close)
          editor.closePolygon();
        else if (points.exists(q -> q.x == u && q.y == v)) {
          editor.reportPreviewError("Choose another corner");
        }
        else {
          editor.polygonDraft = points.concat([{x: u, y: v}]);
          editor.reportPreviewError("");
        }
        return;
      }
      if (editor.tool == "Terrain") {
        final site = editor.plan.building.terrain;
        if (site == null) return;
        final controls = editor.controlData?.check;
        if (controls != null) {
          var best = 144.0;
          var hit = -1;
          for (i in 0...controls.samples.length) {
            final sample = controls.samples[i], dx = frame.x(sample.x) - x, dy = frame.y(sample.y) - y;
            if (dx * dx + dy * dy < best) {
              best = dx * dx + dy * dy;
              hit = i;
            }
          }
          if (hit >= 0) editor.controlIndex = hit;
          return;
        }
        if (editor.editingEdges) {
          final shape = editor.activeOutline();
          if (shape == null) return;
          var best = 144.0, pick = -1;
          for (i in 0...shape.edges.length) {
            final e = shape.edges[i];
            final u = frame.x(e.a.x), v = frame.y(e.a.y);
            final dx = frame.x(e.b.x) - u, dy = frame.y(e.b.y) - v;
            final t = Math.max(0, Math.min(1, ((x - u) * dx + (y - v) * dy) / (dx * dx + dy * dy)));
            final a = x - u - t * dx, b = y - v - t * dy;
            if (a * a + b * b < best) {
              pick = i;
              best = a * a + b * b;
            }
          }
          editor.pickedEdge = pick;
          editor.wholeRing = false;
          editor.reportPreviewError(pick < 0 ? "Click a platform or exclusion edge" : "");
          return;
        }
        if (editor.ringIndex >= 0) {
          final pts = editor.ringDraft;
          final step = camera.snap ? 100 : 1;
          final u = Math.round(frame.view.worldX(x) / step) * step, v = Math.round(frame.view.worldY(y) / step) * step;
          if (pts.length >= 3 && Math.abs(frame.x(pts[0].x) - x) <= 7 && Math.abs(frame.y(pts[0].y) - y) <= 7)
            editor.saveSurveyPath();
          else if (pts.exists(vertex -> vertex.x == u && vertex.y == v)) {
            editor.reportPreviewError("Choose a different corner");
          }
          else {
            editor.ringDraft = pts.concat([materia.terrain.Terrain.Vertex(u, v, 0)]);
            editor.reportPreviewError("");
          }
          return;
        }
        final drain = editor.drainEdit;
        if (drain == null && editor.lineIndex == -2) {
          final issues = editor.plan.building.drainageIssues;
          for (i in 0...issues.length) {
            final issue = issues[i];
            final dx = frame.x(issue.x) + 14 - x, dy = frame.y(issue.y) - 14 - y;
            if (dx * dx + dy * dy <= 100) {
              editor.locateDrainage(i);
              return;
            }
          }
        }
        var best = 121.0, hit = -1;
        if (editor.lineIndex == -2) editor.platformId = "";
        editor.surveyPoint = "";
        for (i in 0...site.vertices.length) {
          final vertex = site.vertices[i], dx = frame.x(vertex.x) - x, dy = frame.y(vertex.y) - y;
          if (dx * dx + dy * dy < best) {
            best = dx * dx + dy * dy;
            hit = i;
            if (drain == null) editor.surveyPoint = site.points[i].id;
          }
        }
        if (drain != null) {
          if (hit < 0) editor.reportPreviewError("Pick an existing survey point");
          else editor.previewDrainage(drain.pick(site.points[hit].id));
          return;
        }
        if (editor.lineIndex != -2) {
          if (hit < 0) editor.reportPreviewError("Pick a survey point. Cancel to add new measurements.");
          else if ((editor.editingExclusion || editor.lineIndex == -1) && editor.lineDraft.length >= 3
            && hit == editor.lineDraft[0]) {
            editor.saveSurveyPath();
          }
          else if (editor.lineDraft.contains(hit)) {
            editor.reportPreviewError("This point is already on the path");
          }
          else {
            editor.lineDraft = editor.lineDraft.concat([hit]);
            editor.reportPreviewError("");
          }
          return;
        }
        if (editor.surveyPoint == "") {
          final step = camera.snap ? 100 : 1;
          final u = Math.round(frame.view.worldX(x) / step) * step, v = Math.round(frame.view.worldY(y) / step) * step;
          if (editor.create(materia.arch.Survey.add(editor.plan, u, v))) {
            final next = editor.plan.building.terrain;
            if (next != null) editor.surveyPoint = next.points[next.points.length - 1].id;
          }
        }
        return;
      }
      if (placement != null) {
        final offset = placement.pickOffset(editor, frame, x, y);
        if (offset != null) {
          state.dimension = offset;
          return;
        }
      }
      if (editor.tool == "Select" || editor.tool == "Section") {
        final marker = SectionMarkers.pick(editor.plan, frame, bounds.width, bounds.height - 30, x, y);
        if (marker != null) {
          editor.setTool("Section");
          editor.section.open(marker);
          return;
        }
      }
      if (editor.showElevationMarkers && (editor.tool == "Select" || editor.tool == "Elevation")) {
        for (marker in FloorPlanRenderer.elevationMarkersFor(editor.plan, frame)) {
          final dx = frame.x(marker.x) - x, dy = frame.y(marker.y) - y;
          if (dx * dx + dy * dy <= 169.0) {
            editor.setTool("Elevation");
            editor.elevation.open(marker.view);
            return;
          }
        }
      }
      if (editor.tool == "Section") {
        editor.section.show(editor.section.coordinate(frame.view.worldX(x), frame.view.worldY(y), camera.snap));
        return;
      }
      if (editor.tool == "Roof") {
        final roof = editor.plan.building.roofs.find(r -> r.spec.level == level.id);
        if (roof != null) {
          final u = frame.view.worldX(x), v = frame.view.worldY(y);
          if (editor.roofPlacement != "") {
            final grid = camera.snap ? 100 : 1;
            final cx = Math.round(u / grid) * grid, cy = Math.round(v / grid) * grid;
            final candidate = switch editor.roofPlacement {
              case "Dormer": materia.arch.RoofEdit.addDormer(editor.plan, roof.spec.id, cx, cy);
              case "Skylight": materia.arch.RoofEdit.addSkylight(editor.plan, roof.spec.id, cx, cy);
              default: materia.arch.RoofEdit.addPenetration(editor.plan, roof.spec.id, cx, cy,
                editor.roofPlacement.toLowerCase());
            };
            if (editor.create(candidate)) {
              editor.roofPlacement = "";
              for (r in editor.plan.building.roofs) {
                if (r.spec.id == roof.spec.id) {
                  for (s in r.openings) {
                    if (s.x == cx && s.y == cy) _ = scene.select("hxon:" + s.id);
                  }
                }
              }
            }
            return;
          }
          for (s in roof.openings) {
            if (s.contains(u, v)) {
              _ = scene.select("hxon:" + s.id);
              return;
            }
          }
          final end = RoofHandles.pick(frame, roof, x, y);
          if (end != null && editor.create(materia.arch.RoofEdit.toggleEnd(editor.plan, roof.spec.id, end)))
            _ = scene.select("hxon:" + roof.spec.id);
        }
        return;
      }
      if (editor.tool != "Select") {
        if (editor.draft != editor.accepted) {
          editor.create(Err("Resolve the draft"));
        } else if (editor.tool == "Beam") {
          editor.pickSupport(PlanDrawing.column(editor.plan, level, frame.view.worldX(x), frame.view.worldY(y)));
        } else if (editor.tool == "Room" || editor.tool == "Extend" || editor.tool == "Stair"
          || editor.tool == "Partition" || editor.tool == "Wall") {
          final stroke = wallPreview != null && wallPreview.matchesWall(editor, frame)
            ? wallPreview : PlanCreation(editor, frame, x, y);
          if (stroke.tool == "Wall") stroke.move(x, y, event.modifiers.contains(UiModifier.Shift));
          state.creation = stroke;
          event.capturePointer();
        } else if (editor.tool == "Balcony" || editor.tool == "Terrace") {
          if (editor.create(PlanCreation.click(editor, frame, x, y))) {
            final deck =
              editor.plan.levels[editor.floorIndex].decks.find(d -> !level.decks.exists(old -> old.id == d.id));
            editor.setTool("Select");
            if (deck != null) _ = scene.select("hxon:" + deck.id);
          }
        } else if (editor.tool == "Cabinets") {
          placeCabinets(frame, x, y);
        } else if (editor.tool == "Service") {
          routeService(frame, x, y);
        } else if (editor.tool == "Remove") {
          removeAt(frame, x, y);
        } else if (editor.create(PlanCreation.click(editor, frame, x, y)) && editor.tool == "Promote") {
          editor.roomName = "";
          editor.setTool("Select");
        }
        return;
      }
      final wx = frame.view.worldX(x), wy = frame.view.worldY(y);
      final room = selected(level);
      final grip = editor.draft == editor.accepted ? StairGrip.pick(editor.plan, frame, scene.selectedId, x, y) : null;
      if (grip != null) {
        state.drag = FloorPlanEdit.stair(editor.plan, frame, grip, x, y, camera.snap ? 100 : 1);
        event.capturePointer();
        return;
      }
      final tag = pickTag(frame, x, y);
      if (tag != null) {
        editor.localRoom = "";
        _ = scene.select("hxon:" + tag.id);
        if (editor.draft == editor.accepted) {
          state.tagDrag = {tag: tag, base: editor.plan, frame: frame, x: x, y: y};
          state.tagDx = 0;
          state.tagDy = 0;
          event.capturePointer();
        }
        return;
      }
      final entry = DimensionEdit.pick(editor, frame, room?.id, x, y, planSelection());
      if (entry != null) {
        state.dimension = entry;
        return;
      }
      var member = PlanDrawing.stair(editor.plan, level, wx, wy);
      if (member == null) member = PlanDrawing.column(editor.plan, level, wx, wy);
      if (member == null) member = PlanDrawing.beam(editor.plan, level, wx, wy);
      if (member != null) {
        editor.localRoom = "";
        _ = scene.select("hxon:" + member);
        return;
      }
      final editable = editor.draft == editor.accepted;
      final middle = editable ? pickMidpoint(frame, x, y) : null;
      if (middle != null) {
        final s = middle.segment;
        editor.create(materia.arch.ServiceEdit.insertWaypoint(editor.plan, s.id, s.index - 1,
          Math.round((s.a.x + s.b.x) / 2), Math.round((s.a.y + s.b.y) / 2)).map(bent -> bent.plan));
        return;
      }
      final handle = editable ? pickHandle(frame, room, x, y) : null;
      final step = camera.snap ? 100 : 1;
      if (handle != null) {
        switch handle.feature {
          case PolygonCorner(corner): state.drag = FloorPlanEdit.corner(editor.plan, frame, corner, x, y, step);
          case StairHandle(stair): state.drag = FloorPlanEdit.stair(editor.plan, frame, stair, x, y, step);
          case WallBaseline(wall, finish):
            state.drag = FloorPlanEdit.baseline(editor.plan, wall, frame, finish, {x: x, y: y, step: step}, room?.id);
          case RoomEdge(owner, face):
            if (event.modifiers.contains(UiModifier.Control)) {
              editor.create(materia.arch.Alignment.toggle(editor.plan, owner.id, face, frame.reference));
              return;
            }
            state.drag = FloorPlanEdit.edge(editor.plan, owner, frame, face, {x: x, y: y, step: step},
              event.modifiers.contains(UiModifier.Shift));
          case PartEdge(owner, part, face):
            state.drag = FloorPlanEdit.partEdge(editor.plan, owner, part, frame, face, {x: x, y: y, step: step});
          case Aperture(wall, cut, finish):
            state.drag = FloorPlanEdit.aperture(editor.plan, wall, cut, frame, finish, {x: x, y: y, step: step});
          case Cabinets(wall, run, resize):
            state.drag = FloorPlanEdit.cabinets(editor.plan, wall, run, frame, resize, {x: x, y: y, step: step});
          case ServiceNode(point):
            editor.localRoom = "";
            _ = scene.select(ServiceRouteGeometry.pointId(point));
            state.drag = FloorPlanEdit.serviceNode(editor.plan, frame, point, {x: x, y: y, step: step});
        }
        event.capturePointer();
      } else {
        final hit = frame.hit(level, x, y);
        final target = PlanDrawing.element(level, wx, wy, 4 / frame.view.scale);
        final pipe = pickPipe(frame, target, x, y);
        if (pipe != null) {
          editor.localRoom = "";
          _ = scene.select(ServiceRouteGeometry.segmentId(pipe));
          return;
        }
        final cabinets = cabinetsAt(level, target, wx, wy)?.cabinetRun;
        if (cabinets != null) {
          _ = ArchitectureSourceLinks.selectElementForBlock(editor, editor.session, cabinets.id);
          return;
        }
        if (target != null && editable) {
          for (wall in level.walls) {
            for (cut in wall.openings) {
              if (cut.id == target) {
                _ = scene.select("hxon:" + cut.id);
                editor.localRoom = "";
                state.drag = FloorPlanEdit.opening(editor.plan, wall, cut, frame, false, {x: x, y: y, step: step});
                event.capturePointer();
                return;
              }
            }
          }
        }
        editor.localRoom = target == null && hit != null ? hit.id : "";
        _ = scene.select(target == null ? "scene" : "hxon:" + target);
        if (target != null && editor.draft == editor.accepted) {
          final wall = level.walls.find(w -> w.id == target && (w.independent() || w.neighbor != ""));
          if (wall != null && wall.independent()) {
            state.drag = FloorPlanEdit.baseline(editor.plan, wall, frame, null,
              {x: x, y: y, step: camera.snap ? 100 : 1});
            event.capturePointer();
            return;
          }
          if (wall != null) {
            final ownerId = wall.owner;
            final owner = level.spaces.find(s -> s.id == ownerId);
            if (owner != null && owner.parts.length == 1) {
              state.drag = FloorPlanEdit.edge(editor.plan, owner, frame, wall.vertical ? East : North,
                {x: x, y: y, step: camera.snap ? 100 : 1});
              event.capturePointer();
            }
          }
        }
        if (target == null && hit == null) {
          state.panButton = 0;
          state.panX = event.x;
          state.panY = event.y;
          event.capturePointer();
        }
      }
    });
    function update(event:UiEvent):Void {
      final box = state.groupBox;
      if (box != null) {
        final bounds = RenderNode.latest(node).resolved;
        if (bounds == null || box.selection != editor.groupEdit) {
          state.clearTransformGesture();
          return;
        }
        final p = bounds.viewportToLayout(event.x, event.y);
        final x = p.x - bounds.x;
        final y = p.y - bounds.y;
        if (Math.abs(x - box.x) < 3 && Math.abs(y - box.y) < 3) {
          state.box = null;
          return;
        }
        final view = box.frame.view;
        final window = materia.arch.TransformBox(view.worldX(box.x), view.worldY(box.y), view.worldX(x),
          view.worldY(y));
        final selectionLevel = box.frame.level;
        final hits = window.select(editor.plan, selectionLevel);
        final ids = box.selection.ids;
        final add = box.add
          && !(box.selection.array
          && ids.exists(id -> materia.arch.PlanTransform.feature(editor.plan, selectionLevel, id)));
        state.boxIds = add ? ids.concat(hits.filter(id -> !ids.contains(id))) : hits;
        state.box = window;
        return;
      }
      final group = state.groupDrag;
      if (group != null) {
        if (group.selection != editor.groupEdit) {
          state.clearTransformGesture();
          return;
        }
        final dx = event.x - group.x;
        final dy = group.y - event.y;
        if (!group.moved && dx * dx + dy * dy < 9) return;
        group.moved = true;
        final v = group.vector;
        final axis = group.targets.openingAxis;
        v.update(axis == "Y" ? 0 : dx / group.scale, axis == "X" ? 0 : dy / group.scale,
          axis != "" || event.modifiers.contains(UiModifier.Shift));
        final pick = group.targets.pick(v.x, v.y, group.scale, camera.snap && !event.modifiers.contains(UiModifier.Alt),
          v.axis, editor.guides.onFloor(editor.plan.levels[editor.floorIndex].id));
        group.selection.drag(v, pick);
        state.groupSnap = pick;
        return;
      }
      if (state.panButton >= 0) {
        camera.pan(event.x - state.panX, event.y - state.panY);
        state.panX = event.x;
        state.panY = event.y;
        return;
      }
      final edit = state.drag;
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final moving = state.tagDrag;
      if (moving != null) {
        final pos = bounds.viewportToLayout(event.x, event.y);
        state.tagDx = pos.x - bounds.x - moving.x;
        state.tagDy = pos.y - bounds.y - moving.y;
        return;
      }
      if (editor.tool == "Section") {
        final pos = bounds.viewportToLayout(event.x, event.y);
        final frame = PlanFrame(editor.plan.levels[editor.floorIndex], bounds.width, bounds.height - 30, {
          camera: camera,
          basis: editor.basis,
          reference: editor.referenceFloor(),
          columns: editor.plan.building.columns,
          site: editor.tool == "Terrain" ? editor.plan.building.terrain : null
        });
        state.cutAt = editor.section.coordinate(frame.view.worldX(pos.x - bounds.x),
          frame.view.worldY(pos.y - bounds.y), camera.snap);
        return;
      }
      final creation = state.creation;
      if (creation != null) {
        final pos = bounds.viewportToLayout(event.x, event.y);
        creation.move(pos.x - bounds.x, pos.y - bounds.y, event.modifiers.contains(UiModifier.Shift));
        return;
      }
      if (edit == null) {
        if (editor.tool == "Walls") {
          final pos = bounds.viewportToLayout(event.x, event.y);
          final frame = PlanFrame(editor.plan.levels[editor.floorIndex], bounds.width, bounds.height - 30, {
            camera: camera,
            basis: editor.basis,
            reference: editor.referenceFloor(),
            columns: editor.plan.building.columns
          });
          editor.wallTools.point(editor, frame, pos.x - bounds.x, pos.y - bounds.y, false);
          return;
        }
        if (editor.tool == "Guides" || editor.tool == "Polygon" || (editor.tool == "Wall" && editor.wallStart == null)
          || editor.tool == "Room" || editor.tool == "Column" || editor.tool == "Cabinets"
          || editor.tool == "Service") {
          final point = bounds.viewportToLayout(event.x, event.y);
          state.draftPointer = point.y - bounds.y < bounds.height - 30 ? {
            x: point.x - bounds.x,
            y: point.y - bounds.y
          } : null;
          return;
        }
        if ((editor.tool == "Door" || editor.tool == "Window") && editor.draft == editor.accepted) {
          final point = bounds.viewportToLayout(event.x, event.y);
          final frame = PlanFrame(editor.plan.levels[editor.floorIndex], bounds.width, bounds.height - 30, {
            camera: camera,
            basis: editor.basis,
            reference: editor.referenceFloor(),
            columns: editor.plan.building.columns,
            guides: editor.guides.onFloor(editor.plan.levels[editor.floorIndex].id)
          });
          final entry = state.dimension;
          if (entry != null && entry.current(editor, null)) return;
          final last = state.currentPlacement(editor);
          if (last != null && last.nearLabels(frame, point.x - bounds.x, point.y - bounds.y)) return;
          state.placementPlan = editor.plan;
          state.placementLevelId = frame.level.id;
          state.placementCount = editor.openingCount();
          state.placementTool = editor.tool;
          state.placementType = editor.tool == "Door" ? editor.doorType : editor.windowType;
          state.placement = switch editor.openingSpec() {
            case Ok(spec): PlanOpening.placement(frame, frame.view.worldX(point.x - bounds.x),
              frame.view.worldY(point.y - bounds.y), editor.tool == "Door", camera.snap, spec, state.placementCount);
            case Err(_): null;
          };
          return;
        }
        if (editor.tool == "Select" && state.dimension == null) {
          final point = bounds.viewportToLayout(event.x, event.y);
          final frame = PlanFrame(editor.plan.levels[editor.floorIndex], bounds.width, bounds.height - 30, {
            camera: camera,
            basis: editor.basis,
            reference: editor.referenceFloor(),
            columns: editor.plan.building.columns,
            site: editor.tool == "Terrain" ? editor.plan.building.terrain : null
          });
          if (point.y - bounds.y < bounds.height - 30) {
            hoverSelection(state, frame, point.x - bounds.x,
              point.y - bounds.y);
          }
          else {
            state.clearHover();
          }
        } else {
          state.clearHover();
        }
        if (editor.tool == "Wall" && editor.wallStart != null) {
          final point = bounds.viewportToLayout(event.x, event.y);
          final frame = PlanFrame(editor.plan.levels[editor.floorIndex], bounds.width, bounds.height - 30, {
            camera: camera,
            basis: editor.basis,
            reference: editor.referenceFloor(),
            columns: editor.plan.building.columns,
            guides: editor.guides.onFloor(editor.plan.levels[editor.floorIndex].id)
          });
          final hover = state.hover;
          final stroke = hover != null && hover.matchesWall(editor, frame)
            ? hover : PlanCreation(editor, frame, point.x - bounds.x, point.y - bounds.y);
          stroke.move(point.x - bounds.x, point.y - bounds.y, event.modifiers.contains(UiModifier.Shift));
          state.hover = stroke;
        }
        return;
      }
      // Selecting on the press can change the toolbar above the plan and so move the plan under a still pointer. A
      // click therefore edits nothing, and a drag is measured from where the plan was when the button went down.
      if (!state.dragMoved) {
        final dx = event.x - state.pressX;
        final dy = event.y - state.pressY;
        if (dx * dx + dy * dy < 9) return;
        state.dragMoved = true;
      }
      final p = bounds.viewportToLayout(event.x, event.y);
      if (state.pending.queue(edit, p.x - state.pressLeft, p.y - state.pressTop))
        context.animations.track(state.pending);
    }
    node.on(UiEventKind.PointerMove, update);
    node.on(UiEventKind.PointerUp, event -> {
      final box = state.groupBox;
      if (event.button == 0 && box != null) {
        update(event);
        if (state.box != null && box.selection == editor.groupEdit) {
          box.selection.ids = state.boxIds;
          box.selection.alignment = "";
        }
        state.clearTransformGesture();
        return;
      }
      final group = state.groupDrag;
      if (event.button == 0 && group != null) {
        update(event);
        if (group.remove && !group.moved && group.selection == editor.groupEdit) group.selection.toggle(group.id);
        state.clearTransformGesture();
        return;
      }
      if (event.button == state.panButton) {
        update(event);
        state.panButton = -1;
        return;
      }
      final edit = state.drag;
      if (event.button != 0) return;
      final moving = state.tagDrag;
      if (moving != null) {
        update(event);
        state.tagDrag = null;
        if (moving.base == editor.plan && moving.frame.level.id == editor.plan.levels[editor.floorIndex].id
          && editor.tool == "Select" && editor.showTags && Math.abs(state.tagDx) + Math.abs(state.tagDy) > 4) {
          final t = moving.tag, scale = moving.frame.view.scale;
          editor.create(materia.arch.OpeningMarks.move(editor.plan, t.id,
            Math.round((t.x + state.tagDx - t.anchorX) / scale), Math.round((t.anchorY - t.y - state.tagDy) / scale)));
        }
        return;
      }
      final creation = state.creation;
      if (creation != null) {
        update(event);
        state.creation = null;
        editor.finishCreation(creation);
        return;
      }
      if (edit == null) return;
      update(event);
      state.pending.flush();
      state.drag = null;
      editor.finishPlanEdit(edit);
    });
    function cancel(_:UiEvent):Void {
      state.clearTransformGesture();
      state.tagDrag = null;
      state.pending.cancel();
      state.clearHover();
      state.dimension = null;
      state.hover = null;
      state.creation = null;
      state.panButton = -1;
      state.drag = null;
    }
    node.on(UiEventKind.PointerCancel, cancel);
    node.on(UiEventKind.Blur, cancel);
    node.on(UiEventKind.KeyDown, event -> {
      final edit = state.drag;
      final command = event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super);
      if (!command && !event.modifiers.contains(UiModifier.Alt)) {
        final wall = state.creation ?? state.hover;
        var handled = false;
        if (editor.tool == "Wall" && wall != null && wall.tool == "Wall" && wall.base == editor.plan) {
          if ((event.key == UiKey.Enter || event.key == UiKey.KpEnter) && wall.input != "") {
            if (wall.wallDistance() > 0 && (wall.x != wall.startX || wall.y != wall.startY)) {
              state.creation = null;
              state.hover = null;
              editor.finishCreation(wall);
            }
            handled = true;
          } else {
            handled = wall.typeDistance(event.key);
          }
        } else if (editor.tool == "Transform" && state.groupBox == null) {
          handled = editor.groupEdit.typeDistance(event.key);
        }
        if (handled) {
          event.preventDefault();
          event.stopPropagation();
          return;
        }
      }
      if (!command && event.key == UiKey.R && editor.tool == "Transform" && !editor.groupEdit.array
        && state.groupBox == null && state.groupDrag == null) {
        final group = editor.groupEdit;
        group.turns = (group.turns + (event.modifiers.contains(UiModifier.Shift) ? 3 : 1)) % 4;
        editor.reportPreviewError("");
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (command && (event.key == UiKey.C || event.key == UiKey.V)
        && (editor.tool == "Select" || editor.tool == "Transform") && state.dimension == null && edit == null
        && state.groupBox == null && state.groupDrag == null && state.panButton < 0) {
        if (event.key == UiKey.V) {
          final bounds = RenderNode.latest(node).resolved;
          if (bounds != null) TransformSelection.paste(editor, bounds.width, bounds.height - 30);
        } else {
          final level = editor.plan.levels[editor.floorIndex];
          final ids = editor.tool == "Transform" ? editor.groupEdit.ids.copy() : [];
          if (editor.tool == "Select") {
            final id = selected(level)?.id ?? ArchitectureGeometry.sourceId(scene.selectedId);
            if (level.spaces.exists(s -> s.id == id && !editor.plan.followsWalls(id))
              || level.polygons.exists(r -> r.id == id) || level.walls.exists(w -> w.id == id && w.independent())) {
              ids.push(id);
            }
          }
          if (ids.length == 0) {
            editor.reportPreviewError("Select rooms or standalone walls to copy");
          }
          else {
            editor.planClipboard = {level: level.id, ids: ids};
            editor.reportPreviewError("");
          }
        }
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (editor.tool == "Transform"
        && (event.key == UiKey.Enter || event.key == UiKey.KpEnter || event.key == UiKey.Escape)) {
        final boxing = state.groupBox != null;
        state.clearTransformGesture();
        if (event.key == UiKey.Escape) editor.setTool("Select");
        else if (!boxing) editor.groupEdit.apply(editor);
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      if (editor.tool == "Polygon"
        && (event.key == UiKey.Enter || event.key == UiKey.KpEnter || event.key == UiKey.Backspace)) {
        if (event.key == UiKey.Backspace) editor.polygonDraft = editor.polygonDraft.slice(0, -1);
        else editor.closePolygon();
        event.preventDefault();
        return;
      }
      if (editor.tool == "Service" && !command) {
        final service = editor.serviceTool;
        final open = service.draft(editor).length > 0;
        final handled = switch event.key {
          case UiKey.Enter, UiKey.KpEnter:
            service.finish(editor);
            true;
          case UiKey.Backspace:
            service.back(editor);
            true;
          case UiKey.Escape if (open):
            service.clear();
            editor.reportPreviewError("");
            true;
          default: false;
        };
        if (handled) {
          event.preventDefault();
          event.stopPropagation();
          event.markHandled();
          return;
        }
      }
      final drain = editor.drainEdit;
      if (drain != null && (event.key == UiKey.Escape || event.key == UiKey.Enter || event.key == UiKey.KpEnter
        || event.key == UiKey.Backspace)) {
        if (event.key == UiKey.Escape) editor.beginSurveyPath(-2);
        else if (event.key == UiKey.Backspace) {
          if (drain.index >= 0 && drain.ids.length > 0) editor.previewDrainage(drain.back());
        } else {
          editor.applyDrainage();
        }
        event.preventDefault();
        return;
      }
      if (editor.controlData != null && event.key == UiKey.Escape) {
        editor.showControls(null);
        event.preventDefault();
        return;
      }
      if (editor.editingEdges && event.key == UiKey.Escape) {
        editor.beginSurveyPath(-2);
        event.preventDefault();
        return;
      }
      if ((editor.lineIndex != -2 || editor.ringIndex >= 0)
        && (event.key == UiKey.Escape || event.key == UiKey.Enter || event.key == UiKey.KpEnter)) {
        if (event.key == UiKey.Escape) editor.beginSurveyPath(-2);
        else editor.saveSurveyPath();
        event.preventDefault();
        return;
      }
      if (event.key == UiKey.Escape && state.dimension == null && (state.tagDrag != null || editor.tool != "Select")) {
        cancel(event);
        editor.setTool("Select");
        event.preventDefault();
        event.stopPropagation();
        event.markHandled();
        return;
      }
      if (event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Alt)) return;
      final entry = state.dimension;
      if (entry != null) {
        if (!entry.current(editor, selected(editor.plan.levels[editor.floorIndex])?.id, planSelection())) {
          state.dimension = null;
          return;
        }
        if (event.key == UiKey.Escape) state.dimension = null;
        else if (event.key == UiKey.Enter || event.key == UiKey.KpEnter) {
          if (entry.problem == "") {
            state.dimension = null;
            if (entry.preview != editor.plan) editor.create(Ok(entry.preview));
          }
        } else if (!entry.type(event.key)) return;
        event.preventDefault();
        event.stopPropagation();
        event.markHandled();
        return;
      }
      if (edit == null) {
        // Num Lock and Caps Lock are modifiers too, and do not matter here.
        final held = event.modifiers.remove(UiModifier.NumLock | UiModifier.CapsLock);
        if (editor.tool != "Select" || (event.key != UiKey.Delete && event.key != UiKey.Backspace) || !held.isEmpty()
          || state.tagDrag != null || state.groupBox != null || state.panButton >= 0) {
          return;
        }
        // An empty selection is left for the panel around the plan.
        if (scene.selectedId == "scene" && editor.localRoom == "") return;
        editor.deleteSelected();
        event.preventDefault();
        event.stopPropagation();
        event.markHandled();
        return;
      }
      if (event.key == UiKey.Escape) {
        state.pending.cancel();
        state.drag = null;
      }
      else if (event.key == UiKey.Enter || event.key == UiKey.KpEnter) {
        state.pending.flush();
        if (edit.problem == "") {
          state.drag = null;
          editor.finishPlanEdit(edit);
        }
      } else {
        state.pending.flush();
        if (!edit.typeDistance(event.key)) return;
      }
      event.preventDefault();
      event.stopPropagation();
      event.markHandled();
    });
    return node;
  }

  function paint(state:FloorPlanState, canvas:Canvas, fonts:Null<FontCollection>, t:ThemeTokens,
      width:Float, height:Float):Void {
    final surface = state.surface;
    surface.beginPaint();
    if (width <= 0 || height <= 30) return;
    final gesture = state.drag;
    final drag = gesture != null && editor.current(gesture) ? gesture : null;
    final pending = state.dimension;
    final entry = (pending != null
      && pending.current(editor, selected(editor.plan.levels[editor.floorIndex])?.id, planSelection()))
      ? pending : null;
    final plan = entry != null ? entry.preview : drag?.preview ?? editor.plan;
    final level = plan.levels[editor.floorIndex];
    final frame = drag?.frame ?? PlanFrame(level, width, height - 30, {
      camera: editor.camera,
      basis: editor.basis,
      reference: editor.referenceFloor(),
      columns: editor.plan.building.columns,
      site: editor.tool == "Terrain" || editor.tool == "Place" ? editor.plan.building.terrain : null,
      placing: editor.tool == "Place",
      guides: editor.guides.onFloor(level.id)
    });
    final active = if (editor.tool != "Select") null else if (drag == null) selected(level)
      else level.spaces.find(s -> s.id == drag.roomId);
    final hover = state.hover;
    final creation = state.creation ?? (if (hover != null && hover.matchesWall(editor, frame)) hover else null);
    final pointer = state.draftPointer;
    final polygonTarget = if (pointer != null && editor.tool == "Service")
      editor.serviceTool.target(editor, frame, pointer.x, pointer.y) else if (pointer != null
      && editor.tool == "Polygon") materia.arch.PolygonSnap.pick(level, frame.view.worldX(pointer.x),
      frame.view.worldY(pointer.y),
      frame.view.scale, editor.camera.snap ? 100 : 1, {draft: editor.polygonDraft, guides: frame.guides}) else null;
    state.ghost = pointer != null && editor.tool == "Cabinets"
      ? CabinetGhost.at(editor, frame, pointer.x, pointer.y, state.ghost) : null;
    final objectTarget = (pointer != null && editor.camera.snap && creation == null
      && (editor.tool == "Room" || editor.tool == "Column" || (editor.tool == "Wall" && editor.wallStart == null)))
      ? materia.arch.ObjectSnap.pick(level, frame.view.worldX(pointer.x), frame.view.worldY(pointer.y),
      frame.view.scale) : null;
    final movingTag = state.tagDrag;
    final box = editor.tool == "Transform" && state.groupBox?.selection == editor.groupEdit ? state.box : null;
    final renderer = FloorPlanRenderer(surface, canvas, fonts, t, {
      plan: plan, level: level, frame: frame, active: active, drag: drag, entry: entry,
      wallTools: editor.wallTools,
      serviceTool: editor.serviceTool,
      guideTarget: (editor.tool == "Guides"
        && pointer != null) ? editor.guides.target(frame, pointer.x, pointer.y, editor.camera.snap) : null,
      removingGuide: editor.guides.mode == "Remove",
      selectionBox: box,
      transformSnap: editor.groupEdit.typedPreview()
        ?? (if (state.groupDrag?.selection == editor.groupEdit) state.groupSnap else null),
      transform: if (box != null) materia.arch.PlanTransform(level, state.boxIds, 0, 0, false,
        "") else if (editor.tool == "Transform") editor.groupEdit.preview(level, editor.plan) else null,
      opening: if (editor.tool == "Select") PlanOpening.selected(level, planSelection(),
        drag) else if (entry == null) state.currentPlacement(editor) else null,
      hotId: editor.tool == "Select" ? state.hotId : null, hotHandle: editor.tool == "Select" ? state.hotHandle : null,
      compareTerrain: editor.compareTerrain, drainEdit: editor.drainEdit, drainageIssue: editor.drainageIssue,
      platformId: editor.platformId, editingEdges: editor.editingEdges, pickedEdge: editor.pickedEdge,
      wholeRing: editor.wholeRing,
      controls: editor.controlData?.check, controlIndex: editor.controlIndex,
      editingParcel: editor.editingParcel, ringDraft: editor.ringDraft, ringIndex: editor.ringIndex,
      lineDraft: editor.lineDraft, lineIndex: editor.lineIndex, editingExclusion: editor.editingExclusion,
      selectedId: editor.tool == "Terrain" ? "hxon:" + editor.surveyPoint : planSelection(),
      editable: editor.draft == editor.accepted, clearMode: editor.clearFaces,
      showConstraints: editor.showConstraints, showTags: editor.showTags,
      showNorthArrow: editor.showNorthArrow, showScaleBar: editor.showScaleBar,
      showElevationMarkers: editor.showElevationMarkers, showPinnedDimensions: editor.showPinnedDimensions,
      showPlanNotes: editor.showPlanNotes,
      movingTag: movingTag?.tag?.id ?? "", tagDx: state.tagDx, tagDy: state.tagDy,
      grid: editor.camera.grid, stairInset: editor.stairInset, floorIndex: editor.floorIndex, tool: editor.tool,
      roofPlacement: editor.roofPlacement, polygonDraft: editor.polygonDraft, polygonTarget: polygonTarget,
      objectTarget: objectTarget,
      wallStart: editor.wallStart, beamStart: editor.beamStart,
      creation: creation, services: shownRoutes(plan),
      serviceDraft: editor.tool == "Service" ? editor.serviceTool.draft(editor) : [],
      cabinetGhost: state.ghost, message: state.creation == null ? editor.message : ""
    });
    renderer.paint(width, height);
    if ((editor.tool == "Select" || editor.tool == "Section") && drag == null) {
      SectionMarkers.paint(plan, frame, width, height - 30, {
        surface: surface,
        canvas: canvas,
        fonts: fonts,
        theme: t
      });
    }
    if (editor.tool == "Section") {
      final cut = editor.section;
      final at = state.cutAt ?? cut.offset;
      final mark = materia.project.drawing.DrawingSnap.SnapTarget(at, cut.alongX ? frame.west : frame.south, Alignment);
      canvas.save();
      canvas.clip(Rect(0, 0, width, height - 30));
      DrawingOverlayHelpers.guide(canvas, frame.view, mark, !cut.alongX, {
        width: width,
        height: height - 30,
        color: t.accent
      });
      canvas.restore();
      canvas.fillRect(Rect(0, height - 30, width, 30), t.surfaceSunken);
      surface.label(canvas, fonts, cut.error == "" ? cut.plane(at) + "   ·   Click to cut" : cut.error, {
        cx: width / 2,
        cy: height - 14,
        max: width - 8,
        color: cut.error == "" ? t.accent : t.danger
      });
    }
  }
}

private typedef GroupDragPointer = {
  final x:Float;
  final y:Float;
  final scale:Float;
  final remove:Bool;
}

private class FloorGroupDrag {
  public var moved:Bool = false;
  public final x:Float;
  public final y:Float;
  public final scale:Float;
  public final remove:Bool;

  public function new(public final vector:materia.arch.DraftVector, public final targets:materia.arch.TransformSnap,
      public final selection:TransformSelection, public final id:String, pointer:GroupDragPointer) {
    x = pointer.x;
    y = pointer.y;
    scale = pointer.scale;
    remove = pointer.remove;
  }
}
