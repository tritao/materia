package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import app.core.ui.SceneSurface;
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
import materia.arch.Plan;
import materia.arch.PlanTransform;
import materia.arch.TransformBox;
import materia.arch.TransformSnap.TransformOffset;
import materia.bim.ui.FloorPlanEdit.PlanPreview;
import materia.bim.ui.FloorPlanGestures.FloorGroupDrag;
import materia.bim.ui.FloorPlanGestures.GroupBoxState;
import materia.bim.ui.FloorPlanGestures.TagDragState;
import materia.bim.ui.PlanCreation.CabinetGhost;
import materia.drawing.ui.DrawingOverlayHelpers;
import std.Observable;

class FloorPlanState implements Observable implements Disposable {
  public var tagDrag:Null<TagDragState>;
  public var tagDx:Float = 0;
  public var tagDy:Float = 0;
  public var creation:Null<PlanCreation>;
  public var groupBox:Null<GroupBoxState>;
  public var box:Null<TransformBox>;
  public var boxIds:Array<String> = [];
  public var groupSnap:Null<TransformOffset>;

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
  public var placementPlan:Null<Plan>;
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

  public function new(final editor:ArchitectureSession, final scene:SceneSurface) {}

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):FloorPlanState return FloorPlanState();

  public function body(context:BuildContext, state:FloorPlanState):ViewRoot {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final node = context.createNode(context.rootId("plan"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = Semantics(AccessibilityRole.Image, "2D floor plan");
    node.cursor = FloorPlanGestures.activeCursor(state, editor.tool);
    node.on(UiEventKind.HoverLeave, _ -> {
      state.clearHover();
      state.hover = null;
    });
    final tokens = context.theme.tokens;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> paint(state, canvas, fonts, tokens, bounds.width, bounds.height));
    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds != null && FloorPlanGestures.onScroll(state, editor, bounds, event)) {
        event.preventDefault();
        event.stopPropagation();
      }
    });
    node.on(UiEventKind.PointerDown, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds != null && FloorPlanGestures.onPointerDown(state, editor, scene, bounds, event)) {
        event.capturePointer();
      }
    });
    node.on(UiEventKind.PointerMove, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (FloorPlanGestures.onPointerMove(state, editor, scene, bounds, event)) {
        context.animations.track(state.pending);
      }
    });
    node.on(UiEventKind.PointerUp, event -> {
      final bounds = RenderNode.latest(node).resolved;
      FloorPlanGestures.onPointerUp(state, editor, scene, bounds, event);
    });
    node.on(UiEventKind.PointerCancel, _ -> FloorPlanGestures.cancelAll(state));
    node.on(UiEventKind.Blur, _ -> FloorPlanGestures.cancelAll(state));
    node.on(UiEventKind.KeyDown, event -> handleKeyDown(state, node, event));
    return node;
  }

  function handleKeyDown(state:FloorPlanState, node:RenderNode, event:UiEvent):Void {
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
        copySelection();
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
      FloorPlanGestures.cancelAll(state);
      editor.setTool("Select");
      event.preventDefault();
      event.stopPropagation();
      event.markHandled();
      return;
    }
    if (event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Alt)) return;
    final entry = state.dimension;
    if (entry != null) {
      final level = editor.plan.levels[editor.floorIndex];
      final room = FloorPlanHitTest.selectedSpace(level, scene.selectedId, editor.localRoom);
      final planSel = FloorPlanHitTest.normalizePlanSelection(scene.selectedId);
      if (!entry.current(editor, room?.id, planSel)) {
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
    } else if (event.key == UiKey.Enter || event.key == UiKey.KpEnter) {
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
  }

  function copySelection():Void {
    final level = editor.plan.levels[editor.floorIndex];
    final ids = editor.tool == "Transform" ? editor.groupEdit.ids.copy() : [];
    if (editor.tool == "Select") {
      final room = FloorPlanHitTest.selectedSpace(level, scene.selectedId, editor.localRoom);
      final id = room?.id ?? ArchitectureGeometry.sourceId(scene.selectedId);
      if (level.spaces.exists(s -> s.id == id && !editor.plan.followsWalls(id))
        || level.polygons.exists(r -> r.id == id) || level.walls.exists(w -> w.id == id && w.independent())) {
        ids.push(id);
      }
    }
    if (ids.length == 0) {
      editor.reportPreviewError("Select rooms or standalone walls to copy");
    } else {
      editor.planClipboard = {level: level.id, ids: ids};
      editor.reportPreviewError("");
    }
  }

  function paint(state:FloorPlanState, canvas:Canvas, fonts:Null<FontCollection>, t:ThemeTokens, width:Float,
      height:Float):Void {
    final surface = state.surface;
    surface.beginPaint();
    if (width <= 0 || height <= 30) return;
    final gesture = state.drag;
    final drag = gesture != null && editor.current(gesture) ? gesture : null;
    final planSel = FloorPlanHitTest.normalizePlanSelection(scene.selectedId);
    final pending = state.dimension;
    final entry = (pending != null
      && pending.current(editor,
      FloorPlanHitTest.selectedSpace(editor.plan.levels[editor.floorIndex], scene.selectedId, editor.localRoom)?.id,
      planSel)) ? pending : null;
    final plan = entry != null ? entry.preview : drag?.preview ?? editor.plan;
    final level = plan.levels[editor.floorIndex];
    final frame = drag?.frame ?? FloorPlanGestures.frameFor(editor, level, width, height);
    final active = if (editor.tool != "Select") null
      else if (drag == null) FloorPlanHitTest.selectedSpace(level, scene.selectedId, editor.localRoom)
      else level.spaces.find(s -> s.id == drag.roomId);
    final hover = state.hover;
    final creation = state.creation ?? (if (hover != null && hover.matchesWall(editor, frame)) hover else null);
    final pointer = state.draftPointer;
    final polygonTarget = if (pointer != null && editor.tool == "Service")
      editor.serviceTool.target(editor, frame, pointer.x, pointer.y) else if (pointer != null
      && editor.tool == "Polygon") materia.arch.PolygonSnap.pick(level, frame.view.worldX(pointer.x),
      frame.view.worldY(pointer.y), frame.view.scale, editor.camera.snap ? 100 : 1,
      {draft: editor.polygonDraft, guides: frame.guides}) else null;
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
      transform: if (box != null) PlanTransform(level, state.boxIds, 0, 0, false, "")
        else if (editor.tool == "Transform") editor.groupEdit.preview(level, editor.plan) else null,
      opening: if (editor.tool == "Select") PlanOpening.selected(level, planSel, drag)
        else if (entry == null) state.currentPlacement(editor) else null,
      hotId: editor.tool == "Select" ? state.hotId : null, hotHandle: editor.tool == "Select" ? state.hotHandle : null,
      compareTerrain: editor.compareTerrain, drainEdit: editor.drainEdit, drainageIssue: editor.drainageIssue,
      platformId: editor.platformId, editingEdges: editor.editingEdges, pickedEdge: editor.pickedEdge,
      wholeRing: editor.wholeRing,
      controls: editor.controlData?.check, controlIndex: editor.controlIndex,
      editingParcel: editor.editingParcel, ringDraft: editor.ringDraft, ringIndex: editor.ringIndex,
      lineDraft: editor.lineDraft, lineIndex: editor.lineIndex, editingExclusion: editor.editingExclusion,
      selectedId: editor.tool == "Terrain" ? "hxon:" + editor.surveyPoint : planSel,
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
      creation: creation, services: FloorPlanHitTest.shownRoutes(plan, editor.servicesVisible, editor.tool),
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
