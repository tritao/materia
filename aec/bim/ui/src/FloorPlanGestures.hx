package materia.bim.ui;

import app.core.ui.SceneSurface;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.RenderNode.CursorShape;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiModifier;
import materia.arch.DraftVector;
import materia.arch.OpeningTag;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.arch.PlanGuide;
import materia.arch.PlanTransform;
import materia.arch.TransformBox;
import materia.arch.TransformSnap;
import materia.bim.core.Storey;
import materia.bim.ui.FloorPlanEdit.DragPointer;
import materia.bim.ui.FloorPlanEdit.PlanFeature;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import materia.bim.ui.FloorPlanHitTest.HoverHit;
import materia.bim.ui.FloorPlanHitTest.PlanProbe;
import materia.bim.ui.FloorPlanView.FloorPlanState;
import materia.bim.ui.PlanCreation.CabinetGhost;

typedef TagDragState = {
  tag:OpeningTag,
  base:Plan,
  frame:PlanFrame,
  x:Float,
  y:Float
}

typedef GroupBoxState = {
  selection:TransformSelection,
  frame:PlanFrame,
  x:Float,
  y:Float,
  add:Bool
}

typedef GroupDragPointer = {
  final x:Float;
  final y:Float;
  final scale:Float;
  final remove:Bool;
}

typedef GroupDragKeys = {
  final snap:Bool;
  final shift:Bool;
  final alt:Bool;
}

/** A primary-button press on the plan, in layout coordinates. */
private struct PlanPress {
  public final state:FloorPlanState;
  public final editor:ArchitectureSession;
  public final scene:SceneSurface;
  public final level:Storey;
  public final frame:PlanFrame;
  public final x:Float;
  public final y:Float;
  public final event:UiEvent;
}

class FloorGroupDrag {
  public var moved:Bool = false;
  public final x:Float;
  public final y:Float;
  public final scale:Float;
  public final remove:Bool;

  public function new(public final vector:DraftVector, public final targets:TransformSnap,
      public final selection:TransformSelection, public final id:String, pointer:GroupDragPointer) {
    x = pointer.x;
    y = pointer.y;
    scale = pointer.scale;
    remove = pointer.remove;
  }
}

/** Pointer gesture state transitions and tool dispatch for `FloorPlanView`. */
class FloorPlanGestures {
  public static function isGestureActive(state:FloorPlanState):Bool {
    return state.tagDrag != null || state.drag != null || state.creation != null || state.groupBox != null
      || state.groupDrag != null || state.panButton >= 0;
  }

  public static function activeCursor(state:FloorPlanState, tool:String):Null<CursorShape> {
    final gesture = state.drag;
    if (gesture == null) return tool == "Select" ? state.cursor : null;
    return switch gesture.feature {
      case PolygonCorner(_), ServiceNode(_): CursorShape.Move;
      default: FloorPlanHitTest.resizeCursor(gesture.horizontal);
    };
  }

  public static function cancelAll(state:FloorPlanState):Void {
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

  public static function applyHover(state:FloorPlanState, hit:HoverHit):Void {
    state.clearHover();
    state.hotId = hit.hotId;
    state.hotHandle = hit.hotHandle;
    state.cursor = hit.cursor;
  }

  public static function frameFor(editor:ArchitectureSession, level:Storey, width:Float, height:Float):PlanFrame {
    return PlanFrame(level, width, height - 30, {
      camera: editor.camera,
      basis: editor.basis,
      reference: editor.referenceFloor(),
      columns: editor.plan.building.columns,
      site: editor.tool == "Terrain" || editor.tool == "Place" ? editor.plan.building.terrain : null,
      placing: editor.tool == "Place",
      guides: editor.guides.onFloor(level.id)
    });
  }

  /** Creates the appropriate `FloorPlanEdit` drag session for a picked plan handle feature. */
  public static function beginFeatureDrag(plan:Plan, frame:PlanFrame, feature:PlanFeature, pointer:DragPointer,
      ?roomId:String, shift:Bool = false):FloorPlanEdit {
    final x = pointer.x;
    final y = pointer.y;
    final step = pointer.step ?? 1;
    return switch feature {
      case PolygonCorner(corner): FloorPlanEdit.corner(plan, frame, corner, x, y, step);
      case StairHandle(stair): FloorPlanEdit.stair(plan, frame, stair, x, y, step);
      case WallBaseline(wall, finish):
        FloorPlanEdit.baseline(plan, wall, frame, finish, pointer, roomId);
      case RoomEdge(owner, face): FloorPlanEdit.edge(plan, owner, frame, face, pointer, shift);
      case PartEdge(owner, part, face):
        FloorPlanEdit.partEdge(plan, owner, part, frame, face, pointer);
      case Aperture(wall, cut, finish):
        FloorPlanEdit.aperture(plan, wall, cut, frame, finish, pointer);
      case Cabinets(wall, run, resize):
        FloorPlanEdit.cabinets(plan, wall, run, frame, resize, pointer);
      case ServiceNode(point): FloorPlanEdit.serviceNode(plan, frame, point, pointer);
    };
  }

  /** Updates a transform marquee box drag in local plan coordinates. Returns true if a box gesture was active. */
  public static function stepGroupBox(state:FloorPlanState, plan:Plan, activeSelection:TransformSelection, x:Float,
      y:Float):Bool {
    final box = state.groupBox;
    if (box == null) return false;
    if (box.selection != activeSelection) {
      state.clearTransformGesture();
      return true;
    }
    if (Math.abs(x - box.x) < 3 && Math.abs(y - box.y) < 3) {
      state.box = null;
      return true;
    }
    final view = box.frame.view;
    final window = TransformBox(view.worldX(box.x), view.worldY(box.y), view.worldX(x), view.worldY(y));
    final selectionLevel = box.frame.level;
    final hits = window.select(plan, selectionLevel);
    final ids = box.selection.ids;
    final add = box.add && !(box.selection.array && ids.exists(id -> PlanTransform.feature(plan, selectionLevel, id)));
    state.boxIds = add ? ids.concat(hits.filter(id -> !ids.contains(id))) : hits;
    state.box = window;
    return true;
  }

  /** Finalises a transform marquee box drag and clears transient box state. */
  public static function finishGroupBox(state:FloorPlanState, activeSelection:TransformSelection):Void {
    final box = state.groupBox;
    if (box != null && state.box != null && box.selection == activeSelection) {
      box.selection.ids = state.boxIds;
      box.selection.alignment = "";
    }
    state.clearTransformGesture();
  }

  /** Updates a transform group drag in viewport coordinates. Returns true if a group drag was active. */
  public static function stepGroupDrag(state:FloorPlanState, activeSelection:TransformSelection,
      guides:Array<PlanGuide>, vx:Float, vy:Float, keys:GroupDragKeys):Bool {
    final group = state.groupDrag;
    if (group == null) return false;
    if (group.selection != activeSelection) {
      state.clearTransformGesture();
      return true;
    }
    final dx = vx - group.x;
    final dy = group.y - vy;
    if (!group.moved && dx * dx + dy * dy < 9) return true;
    group.moved = true;
    final v = group.vector;
    final axis = group.targets.openingAxis;
    v.update(axis == "Y" ? 0 : dx / group.scale, axis == "X" ? 0 : dy / group.scale, axis != "" || keys.shift);
    final pick = group.targets.pick(v.x, v.y, group.scale, keys.snap && !keys.alt, v.axis, guides);
    group.selection.drag(v, pick);
    state.groupSnap = pick;
    return true;
  }

  /** Finalises a transform group drag, toggling off click-only re-selections, and clears transient drag state. */
  public static function finishGroupDrag(state:FloorPlanState, activeSelection:TransformSelection):Void {
    final group = state.groupDrag;
    if (group != null && group.remove && !group.moved && group.selection == activeSelection) {
      group.selection.toggle(group.id);
    }
    state.clearTransformGesture();
  }

  /**
   * Advances an active `FloorPlanEdit` drag once the pointer crosses the 3px click threshold.
   * Returns true if `state.pending` needs animation tracking.
   */
  public static function stepPlanDrag(state:FloorPlanState, vx:Float, vy:Float, layoutX:Float, layoutY:Float):Bool {
    final edit = state.drag;
    if (edit == null) return false;
    // Selecting on the press can change the toolbar above the plan and so move the plan under a still pointer. A
    // click therefore edits nothing, and a drag is measured from where the plan was when the button went down.
    if (!state.dragMoved) {
      final dx = vx - state.pressX;
      final dy = vy - state.pressY;
      if (dx * dx + dy * dy < 9) return false;
      state.dragMoved = true;
    }
    return state.pending.queue(edit, layoutX - state.pressLeft, layoutY - state.pressTop);
  }

  public static function onScroll(state:FloorPlanState, editor:ArchitectureSession, bounds:ResolvedLayoutItem,
      event:UiEvent):Bool {
    if (isGestureActive(state)) return false;
    final p = bounds.viewportToLayout(event.x, event.y);
    state.hover = null;
    state.clearHover();
    editor.camera.zoomAt(p.x - bounds.x - bounds.width / 2, p.y - bounds.y - (bounds.height - 30) / 2,
      Math.pow(2, -event.deltaY * 0.002));
    return true;
  }

  /** Handles pointer-down on the floor plan. Returns true when the pointer should be captured. */
  public static function onPointerDown(state:FloorPlanState, editor:ArchitectureSession, scene:SceneSurface,
      bounds:ResolvedLayoutItem, event:UiEvent):Bool {
    if (isGestureActive(state)) return false;
    final placement = state.currentPlacement(editor);
    final wallPreview = state.hover;
    state.hover = null;
    state.clearHover();
    state.dimension = null;
    if (event.button == 2) {
      state.panButton = event.button;
      state.panX = event.x;
      state.panY = event.y;
      return true;
    }
    if (event.button != 0) return false;
    state.pressX = event.x;
    state.pressY = event.y;
    state.pressLeft = bounds.x;
    state.pressTop = bounds.y;
    state.dragMoved = false;
    final p = bounds.viewportToLayout(event.x, event.y);
    final x = p.x - bounds.x;
    final y = p.y - bounds.y;
    final level = editor.plan.levels[editor.floorIndex];
    final frame = frameFor(editor, level, bounds.width, bounds.height);
    if (editor.tool == "Guides") {
      if (y < frame.height) editor.reportPreviewError(editor.guides.click(frame, x, y, editor.camera.snap));
      return false;
    }
    if (editor.tool == "Walls") {
      editor.wallTools.point(editor, frame, x, y, true);
      return false;
    }
    if (editor.tool == "Transform" || (editor.tool == "Select" && event.modifiers.contains(UiModifier.Control))) {
      return pressTransform(PlanPress(state:, editor:, scene:, level:, frame:, x:, y:, event:));
    }
    if (editor.tool == "Place") {
      final step = editor.camera.snap ? 100 : 1;
      editor.create(materia.arch.Survey.place(editor.plan, Math.round(frame.view.worldX(x) / step) * step,
        Math.round(frame.view.worldY(y) / step) * step));
      return false;
    }
    if (editor.tool == "Bearing") {
      final hit = materia.arch.BearingPlan.pick(level, frame.view.worldX(x), frame.view.worldY(y),
        9 / frame.view.scale);
      if (editor.floorIndex != 0) editor.reportPreviewError("Select the lowest storey");
      else if (hit == null) editor.reportPreviewError("Click a wall between junctions");
      else editor.create(materia.arch.Authoring.setBearing(editor.plan, hit, editor.bearingMode));
      return false;
    }
    if (editor.tool == "Polygon") {
      pressPolygon(editor, level, frame, x, y);
      return false;
    }
    if (editor.tool == "Terrain") {
      pressTerrain(editor, frame, x, y);
      return false;
    }
    if (placement != null) {
      final offset = placement.pickOffset(editor, frame, x, y);
      if (offset != null) {
        state.dimension = offset;
        return false;
      }
    }
    if (editor.tool == "Select" || editor.tool == "Section") {
      final marker = SectionMarkers.pick(editor.plan, frame, bounds.width, bounds.height - 30, x, y);
      if (marker != null) {
        editor.setTool("Section");
        editor.section.open(marker);
        return false;
      }
    }
    if (editor.showElevationMarkers && (editor.tool == "Select" || editor.tool == "Elevation")) {
      for (marker in FloorPlanRenderer.elevationMarkersFor(editor.plan, frame)) {
        final dx = frame.x(marker.x) - x;
        final dy = frame.y(marker.y) - y;
        if (dx * dx + dy * dy <= 169.0) {
          editor.setTool("Elevation");
          editor.elevation.open(marker.view);
          return false;
        }
      }
    }
    if (editor.tool == "Section") {
      editor.section.show(editor.section.coordinate(frame.view.worldX(x), frame.view.worldY(y), editor.camera.snap));
      return false;
    }
    if (editor.tool == "Roof") {
      pressRoof(editor, scene, level, frame, x, y);
      return false;
    }
    if (editor.tool != "Select") {
      return pressCreationTool(PlanPress(state:, editor:, scene:, level:, frame:, x:, y:, event:), wallPreview);
    }
    return pressSelect(PlanPress(state:, editor:, scene:, level:, frame:, x:, y:, event:));
  }

  /** Handles pointer-move on the floor plan. Returns true when `state.pending` should be tracked for animation. */
  public static function onPointerMove(state:FloorPlanState, editor:ArchitectureSession, scene:SceneSurface,
      bounds:Null<ResolvedLayoutItem>, event:UiEvent):Bool {
    if (state.groupBox != null) {
      if (bounds == null) {
        state.clearTransformGesture();
        return false;
      }
      final p = bounds.viewportToLayout(event.x, event.y);
      _ = stepGroupBox(state, editor.plan, editor.groupEdit, p.x - bounds.x, p.y - bounds.y);
      return false;
    }
    if (state.groupDrag != null) {
      final guides = editor.guides.onFloor(editor.plan.levels[editor.floorIndex].id);
      _ = stepGroupDrag(state, editor.groupEdit, guides, event.x, event.y, {
        snap: editor.camera.snap,
        shift: event.modifiers.contains(UiModifier.Shift),
        alt: event.modifiers.contains(UiModifier.Alt)
      });
      return false;
    }
    if (state.panButton >= 0) {
      editor.camera.pan(event.x - state.panX, event.y - state.panY);
      state.panX = event.x;
      state.panY = event.y;
      return false;
    }
    if (bounds == null) return false;
    final moving = state.tagDrag;
    if (moving != null) {
      final pos = bounds.viewportToLayout(event.x, event.y);
      state.tagDx = pos.x - bounds.x - moving.x;
      state.tagDy = pos.y - bounds.y - moving.y;
      return false;
    }
    if (editor.tool == "Section") {
      final pos = bounds.viewportToLayout(event.x, event.y);
      final frame = frameFor(editor, editor.plan.levels[editor.floorIndex], bounds.width, bounds.height);
      state.cutAt = editor.section.coordinate(frame.view.worldX(pos.x - bounds.x),
        frame.view.worldY(pos.y - bounds.y), editor.camera.snap);
      return false;
    }
    final creation = state.creation;
    if (creation != null) {
      final pos = bounds.viewportToLayout(event.x, event.y);
      creation.move(pos.x - bounds.x, pos.y - bounds.y, event.modifiers.contains(UiModifier.Shift));
      return false;
    }
    if (state.drag == null) {
      updateHover(state, editor, scene, bounds, event);
      return false;
    }
    final p = bounds.viewportToLayout(event.x, event.y);
    return stepPlanDrag(state, event.x, event.y, p.x, p.y);
  }

  /** Handles pointer-up on the floor plan, flushing and committing any active gesture. */
  public static function onPointerUp(state:FloorPlanState, editor:ArchitectureSession, scene:SceneSurface,
      bounds:Null<ResolvedLayoutItem>, event:UiEvent):Void {
    if (event.button == 0 && state.groupBox != null) {
      _ = onPointerMove(state, editor, scene, bounds, event);
      finishGroupBox(state, editor.groupEdit);
      return;
    }
    if (event.button == 0 && state.groupDrag != null) {
      _ = onPointerMove(state, editor, scene, bounds, event);
      finishGroupDrag(state, editor.groupEdit);
      return;
    }
    if (event.button == state.panButton) {
      _ = onPointerMove(state, editor, scene, bounds, event);
      state.panButton = -1;
      return;
    }
    final edit = state.drag;
    if (event.button != 0) return;
    final moving = state.tagDrag;
    if (moving != null) {
      _ = onPointerMove(state, editor, scene, bounds, event);
      state.tagDrag = null;
      if (moving.base == editor.plan && moving.frame.level.id == editor.plan.levels[editor.floorIndex].id
        && editor.tool == "Select" && editor.showTags && Math.abs(state.tagDx) + Math.abs(state.tagDy) > 4) {
        final t = moving.tag;
        final scale = moving.frame.view.scale;
        editor.create(materia.arch.OpeningMarks.move(editor.plan, t.id,
          Math.round((t.x + state.tagDx - t.anchorX) / scale), Math.round((t.anchorY - t.y - state.tagDy) / scale)));
      }
      return;
    }
    final creation = state.creation;
    if (creation != null) {
      _ = onPointerMove(state, editor, scene, bounds, event);
      state.creation = null;
      editor.finishCreation(creation);
      return;
    }
    if (edit == null) return;
    _ = onPointerMove(state, editor, scene, bounds, event);
    state.pending.flush();
    state.drag = null;
    editor.finishPlanEdit(edit);
  }

  static function pressTransform(press:PlanPress):Bool {
    final state = press.state;
    final editor = press.editor;
    final scene = press.scene;
    final level = press.level;
    final frame = press.frame;
    final x = press.x;
    final y = press.y;
    final event = press.event;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final id = editor.tool == "Transform" && editor.groupEdit.array
      ? PlanTransform.arrayHit(editor.plan, level, wx, wy, 4 / frame.view.scale)
      : PlanTransform.hit(level, wx, wy, 4 / frame.view.scale);
    final box = id == null || (event.modifiers.contains(UiModifier.Shift)
      && (editor.tool != "Transform" || !editor.groupEdit.ids.contains(id)));
    if (!box && id != null && editor.plan.followsWalls(id)) {
      editor.reportPreviewError("Pick an explicit room or a standalone wall");
      return false;
    }
    if (editor.tool == "Select") {
      final prior = FloorPlanHitTest.selectedSpace(level, scene.selectedId, editor.localRoom);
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
      return true;
    }
    if (group.array && !group.ids.contains(id) && (PlanTransform.feature(editor.plan, level, id)
      || group.ids.exists(old -> PlanTransform.feature(editor.plan, level, old)))) {
      group.ids = [];
    }
    final remove = group.ids.contains(id);
    if (!remove) group.toggle(id);
    editor.reportPreviewError("");
    group.resetDistance();
    state.groupDrag = FloorGroupDrag(DraftVector(),
      TransformSnap(level, group.ids, group.copy, group.mirror, group.turns, group.alignment,
      group.array ? editor.plan : null),
      group, id, {x: event.x, y: event.y, scale: frame.view.scale, remove: remove});
    return true;
  }

  static function pressPolygon(editor:ArchitectureSession, level:Storey, frame:PlanFrame, x:Float, y:Float):Void {
    final points = editor.polygonDraft;
    final pick = materia.arch.PolygonSnap.pick(level, frame.view.worldX(x), frame.view.worldY(y), frame.view.scale,
      editor.camera.snap ? 100 : 1, {draft: points, guides: frame.guides});
    final u = pick.x;
    final v = pick.y;
    if (pick.close) {
      editor.closePolygon();
    } else if (points.exists(q -> q.x == u && q.y == v)) {
      editor.reportPreviewError("Choose another corner");
    } else {
      editor.polygonDraft = points.concat([{x: u, y: v}]);
      editor.reportPreviewError("");
    }
  }

  static function pressTerrain(editor:ArchitectureSession, frame:PlanFrame, x:Float, y:Float):Void {
    final site = editor.plan.building.terrain;
    if (site == null) return;
    final controls = editor.controlData?.check;
    if (controls != null) {
      var best = 144.0;
      var hit = -1;
      for (i in 0...controls.samples.length) {
        final sample = controls.samples[i];
        final dx = frame.x(sample.x) - x;
        final dy = frame.y(sample.y) - y;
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
      var best = 144.0;
      var pick = -1;
      for (i in 0...shape.edges.length) {
        final e = shape.edges[i];
        final u = frame.x(e.a.x);
        final v = frame.y(e.a.y);
        final dx = frame.x(e.b.x) - u;
        final dy = frame.y(e.b.y) - v;
        final t = Math.max(0, Math.min(1, ((x - u) * dx + (y - v) * dy) / (dx * dx + dy * dy)));
        final a = x - u - t * dx;
        final b = y - v - t * dy;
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
      final step = editor.camera.snap ? 100 : 1;
      final u = Math.round(frame.view.worldX(x) / step) * step;
      final v = Math.round(frame.view.worldY(y) / step) * step;
      if (pts.length >= 3 && Math.abs(frame.x(pts[0].x) - x) <= 7 && Math.abs(frame.y(pts[0].y) - y) <= 7) {
        editor.saveSurveyPath();
      } else if (pts.exists(vertex -> vertex.x == u && vertex.y == v)) {
        editor.reportPreviewError("Choose a different corner");
      } else {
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
        final dx = frame.x(issue.x) + 14 - x;
        final dy = frame.y(issue.y) - 14 - y;
        if (dx * dx + dy * dy <= 100) {
          editor.locateDrainage(i);
          return;
        }
      }
    }
    var best = 121.0;
    var hit = -1;
    if (editor.lineIndex == -2) editor.platformId = "";
    editor.surveyPoint = "";
    for (i in 0...site.vertices.length) {
      final vertex = site.vertices[i];
      final dx = frame.x(vertex.x) - x;
      final dy = frame.y(vertex.y) - y;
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
      if (hit < 0) {
        editor.reportPreviewError("Pick a survey point. Cancel to add new measurements.");
      } else if ((editor.editingExclusion || editor.lineIndex == -1) && editor.lineDraft.length >= 3
        && hit == editor.lineDraft[0]) {
        editor.saveSurveyPath();
      } else if (editor.lineDraft.contains(hit)) {
        editor.reportPreviewError("This point is already on the path");
      } else {
        editor.lineDraft = editor.lineDraft.concat([hit]);
        editor.reportPreviewError("");
      }
      return;
    }
    if (editor.surveyPoint == "") {
      final step = editor.camera.snap ? 100 : 1;
      final u = Math.round(frame.view.worldX(x) / step) * step;
      final v = Math.round(frame.view.worldY(y) / step) * step;
      if (editor.create(materia.arch.Survey.add(editor.plan, u, v))) {
        final next = editor.plan.building.terrain;
        if (next != null) editor.surveyPoint = next.points[next.points.length - 1].id;
      }
    }
  }

  static function pressRoof(editor:ArchitectureSession, scene:SceneSurface, level:Storey, frame:PlanFrame, x:Float,
      y:Float):Void {
    final roof = editor.plan.building.roofs.find(r -> r.spec.level == level.id);
    if (roof == null) return;
    final u = frame.view.worldX(x);
    final v = frame.view.worldY(y);
    if (editor.roofPlacement != "") {
      final grid = editor.camera.snap ? 100 : 1;
      final cx = Math.round(u / grid) * grid;
      final cy = Math.round(v / grid) * grid;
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
    if (end != null && editor.create(materia.arch.RoofEdit.toggleEnd(editor.plan, roof.spec.id, end))) {
      _ = scene.select("hxon:" + roof.spec.id);
    }
  }

  static function pressCreationTool(press:PlanPress, wallPreview:Null<PlanCreation>):Bool {
    final state = press.state;
    final editor = press.editor;
    final scene = press.scene;
    final level = press.level;
    final frame = press.frame;
    final x = press.x;
    final y = press.y;
    final event = press.event;
    if (editor.draft != editor.accepted) {
      editor.create(Err("Resolve the draft"));
      return false;
    }
    if (editor.tool == "Beam") {
      editor.pickSupport(PlanDrawing.column(editor.plan, level, frame.view.worldX(x), frame.view.worldY(y)));
      return false;
    }
    if (editor.tool == "Room" || editor.tool == "Extend" || editor.tool == "Stair"
      || editor.tool == "Partition" || editor.tool == "Wall") {
      final stroke = wallPreview != null && wallPreview.matchesWall(editor, frame)
        ? wallPreview : PlanCreation(editor, frame, x, y);
      if (stroke.tool == "Wall") stroke.move(x, y, event.modifiers.contains(UiModifier.Shift));
      state.creation = stroke;
      return true;
    }
    if (editor.tool == "Balcony" || editor.tool == "Terrace") {
      if (editor.create(PlanCreation.click(editor, frame, x, y))) {
        final deck = editor.plan.levels[editor.floorIndex].decks.find(d -> !level.decks.exists(old -> old.id == d.id));
        editor.setTool("Select");
        if (deck != null) _ = scene.select("hxon:" + deck.id);
      }
      return false;
    }
    if (editor.tool == "Cabinets") {
      placeCabinets(editor, scene, frame, x, y);
      return false;
    }
    if (editor.tool == "Service") {
      routeService(editor, frame, x, y);
      return false;
    }
    if (editor.tool == "Remove") {
      removeAt(editor, frame, x, y);
      return false;
    }
    if (editor.create(PlanCreation.click(editor, frame, x, y)) && editor.tool == "Promote") {
      editor.roomName = "";
      editor.setTool("Select");
    }
    return false;
  }

  static function pressSelect(press:PlanPress):Bool {
    final state = press.state;
    final editor = press.editor;
    final scene = press.scene;
    final level = press.level;
    final frame = press.frame;
    final x = press.x;
    final y = press.y;
    final event = press.event;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final room = FloorPlanHitTest.selectedSpace(level, scene.selectedId, editor.localRoom);
    final editable = editor.draft == editor.accepted;
    final step = editor.camera.snap ? 100 : 1;
    final grip = editable ? StairGrip.pick(editor.plan, frame, scene.selectedId, x, y) : null;
    if (grip != null) {
      state.drag = FloorPlanEdit.stair(editor.plan, frame, grip, x, y, step);
      return true;
    }
    final tag = FloorPlanHitTest.pickTag(PlanProbe(editor.plan, editor.floorIndex, frame, scene.selectedId, x, y),
      editor.showTags, editable);
    if (tag != null) {
      editor.localRoom = "";
      _ = scene.select("hxon:" + tag.id);
      if (editable) {
        state.tagDrag = {tag: tag, base: editor.plan, frame: frame, x: x, y: y};
        state.tagDx = 0;
        state.tagDy = 0;
        return true;
      }
      return false;
    }
    final planSel = FloorPlanHitTest.normalizePlanSelection(scene.selectedId);
    final entry = DimensionEdit.pick(editor, frame, room?.id, x, y, planSel);
    if (entry != null) {
      state.dimension = entry;
      return false;
    }
    final member = FloorPlanHitTest.pickStructuralMember(editor.plan, level, wx, wy);
    if (member != null) {
      editor.localRoom = "";
      _ = scene.select("hxon:" + member);
      return false;
    }
    final routes = FloorPlanHitTest.shownRoutes(editor.plan, editor.servicesVisible, editor.tool);
    final middle = editable ? FloorPlanHitTest.pickMidpoint(editor.plan, routes, frame, scene.selectedId, x, y) : null;
    if (middle != null) {
      final s = middle.segment;
      editor.create(materia.arch.ServiceEdit.insertWaypoint(editor.plan, s.id, s.index - 1,
        Math.round((s.a.x + s.b.x) / 2), Math.round((s.a.y + s.b.y) / 2)).map(bent -> bent.plan));
      return false;
    }
    final handle = editable ? FloorPlanHitTest.pickHandle(PlanProbe(editor.plan, editor.floorIndex, frame,
      scene.selectedId, x, y, routes, room)) : null;
    if (handle != null) {
      switch handle.feature {
        case RoomEdge(owner, face) if (event.modifiers.contains(UiModifier.Control)):
          editor.create(materia.arch.Alignment.toggle(editor.plan, owner.id, face, frame.reference));
          return false;
        case ServiceNode(point):
          editor.localRoom = "";
          _ = scene.select(ServiceRouteGeometry.pointId(point));
        default:
      }
      state.drag = beginFeatureDrag(editor.plan, frame, handle.feature, {x: x, y: y, step: step}, room?.id,
        event.modifiers.contains(UiModifier.Shift));
      return true;
    }
    return pressSelectElement(press, routes, editable, step);
  }

  static function pressSelectElement(press:PlanPress, routes:Null<materia.arch.ServiceLayout.ServiceRoutes>,
      editable:Bool, step:Int):Bool {
    final state = press.state;
    final editor = press.editor;
    final scene = press.scene;
    final level = press.level;
    final frame = press.frame;
    final x = press.x;
    final y = press.y;
    final event = press.event;
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final hit = frame.hit(level, x, y);
    final target = PlanDrawing.element(level, wx, wy, 4 / frame.view.scale);
    final pipe = FloorPlanHitTest.pickPipe(routes, frame, target, x, y);
    if (pipe != null) {
      editor.localRoom = "";
      _ = scene.select(ServiceRouteGeometry.segmentId(pipe));
      return false;
    }
    final cabinets = FloorPlanHitTest.cabinetsAt(level, target, wx, wy)?.cabinetRun;
    if (cabinets != null) {
      _ = ArchitectureSourceLinks.selectElementForBlock(editor, editor.session, cabinets.id);
      return false;
    }
    if (target != null && editable) {
      for (wall in level.walls) {
        for (cut in wall.openings) {
          if (cut.id == target) {
            _ = scene.select("hxon:" + cut.id);
            editor.localRoom = "";
            state.drag = FloorPlanEdit.opening(editor.plan, wall, cut, frame, false, {x: x, y: y, step: step});
            return true;
          }
        }
      }
    }
    editor.localRoom = target == null && hit != null ? hit.id : "";
    _ = scene.select(target == null ? "scene" : "hxon:" + target);
    if (target != null && editable) {
      final wall = level.walls.find(w -> w.id == target && (w.independent() || w.neighbor != ""));
      if (wall != null && wall.independent()) {
        state.drag = FloorPlanEdit.baseline(editor.plan, wall, frame, null, {x: x, y: y, step: step});
        return true;
      }
      if (wall != null) {
        final ownerId = wall.owner;
        final owner = level.spaces.find(s -> s.id == ownerId);
        if (owner != null && owner.parts.length == 1) {
          state.drag = FloorPlanEdit.edge(editor.plan, owner, frame, wall.vertical ? East : North,
            {x: x, y: y, step: step});
          return true;
        }
      }
    }
    if (target == null && hit == null) {
      state.panButton = 0;
      state.panX = event.x;
      state.panY = event.y;
      return true;
    }
    return false;
  }

  static function updateHover(state:FloorPlanState, editor:ArchitectureSession, scene:SceneSurface,
      bounds:ResolvedLayoutItem, event:UiEvent):Void {
    final point = bounds.viewportToLayout(event.x, event.y);
    final x = point.x - bounds.x;
    final y = point.y - bounds.y;
    final level = editor.plan.levels[editor.floorIndex];
    if (editor.tool == "Walls") {
      editor.wallTools.point(editor, frameFor(editor, level, bounds.width, bounds.height), x, y, false);
      return;
    }
    if (editor.tool == "Guides" || editor.tool == "Polygon" || (editor.tool == "Wall" && editor.wallStart == null)
      || editor.tool == "Room" || editor.tool == "Column" || editor.tool == "Cabinets" || editor.tool == "Service") {
      state.draftPointer = y < bounds.height - 30 ? {x: x, y: y} : null;
      return;
    }
    if ((editor.tool == "Door" || editor.tool == "Window") && editor.draft == editor.accepted) {
      final frame = frameFor(editor, level, bounds.width, bounds.height);
      final entry = state.dimension;
      if (entry != null && entry.current(editor, null)) return;
      final last = state.currentPlacement(editor);
      if (last != null && last.nearLabels(frame, x, y)) return;
      state.placementPlan = editor.plan;
      state.placementLevelId = frame.level.id;
      state.placementCount = editor.openingCount();
      state.placementTool = editor.tool;
      state.placementType = editor.tool == "Door" ? editor.doorType : editor.windowType;
      state.placement = switch editor.openingSpec() {
        case Ok(spec): PlanOpening.placement(frame, frame.view.worldX(x), frame.view.worldY(y),
          editor.tool == "Door", editor.camera.snap, spec, state.placementCount);
        case Err(_): null;
      };
      return;
    }
    if (editor.tool == "Select" && state.dimension == null) {
      if (y < bounds.height - 30) {
        final frame = frameFor(editor, level, bounds.width, bounds.height);
        final room = FloorPlanHitTest.selectedSpace(level, scene.selectedId, editor.localRoom);
        final planSel = FloorPlanHitTest.normalizePlanSelection(scene.selectedId);
        final routes = FloorPlanHitTest.shownRoutes(editor.plan, editor.servicesVisible, editor.tool);
        final probe = PlanProbe(editor.plan, editor.floorIndex, frame, scene.selectedId, x, y, routes, room);
        final hit = FloorPlanHitTest.resolveHover(probe, {
          editable: editor.draft == editor.accepted,
          showTags: editor.showTags,
          dimensionHit: DimensionEdit.pick(editor, frame, room?.id, x, y, planSel) != null
        });
        applyHover(state, hit);
      } else {
        state.clearHover();
      }
    } else {
      state.clearHover();
    }
    if (editor.tool == "Wall" && editor.wallStart != null) {
      final frame = frameFor(editor, level, bounds.width, bounds.height);
      final hover = state.hover;
      final stroke = hover != null && hover.matchesWall(editor, frame) ? hover : PlanCreation(editor, frame, x, y);
      stroke.move(x, y, event.modifiers.contains(UiModifier.Shift));
      state.hover = stroke;
    }
  }

  /** Puts the Cabinets tool's run at the pointer and selects its wall. The tool stays for the next one. */
  static function placeCabinets(editor:ArchitectureSession, scene:SceneSurface, frame:PlanFrame, x:Float,
      y:Float):Void {
    final wall = CabinetGhost.spot(editor, frame, x, y)?.wall;
    if (editor.create(PlanCreation.click(editor, frame, x, y)) && wall != null) {
      editor.localRoom = "";
      _ = scene.select("hxon:" + wall.id);
    }
  }

  /** Adds a corner to the open route. The second click of a double-click lands on the last corner and finishes it. */
  static function routeService(editor:ArchitectureSession, frame:PlanFrame, x:Float, y:Float):Void {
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

  static function removeAt(editor:ArchitectureSession, frame:PlanFrame, x:Float, y:Float):Void {
    final routes = FloorPlanHitTest.shownRoutes(editor.plan, editor.servicesVisible, editor.tool);
    final id = FloorPlanHitTest.removalTarget(editor.plan, routes, frame, x, y);
    if (id == null) editor.reportPreviewError("Select a room or opening");
    else _ = editor.deleteById(id);
  }
}
