package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.InlineNumericEdit;
import app.core.ui.ViewportParameters.PrecisionDrag;
import app.core.ui.ViewportParameters.ViewportDraft;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.ui.FastPreviewController;
import materia.cad.ui.ModelessFaceSketchController;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.project.authoring.ConstrainedAssemblyDrag.ConstrainedAssemblyDragUpdate;
import materia.sim.blueprint.ui.BlueprintJointGizmo.JointGizmoHandle;
import materia.sim.blueprint.ui.BlueprintMaterialDropper.BlueprintPaintMode;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.BlueprintCopyMode;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.MoveCopyRay;
import materia.sim.blueprint.ui.BlueprintPatternDraft.PatternGhost;
import materia.sim.blueprint.ui.BlueprintPatternDraft.PatternKindOption;
import materia.spatial.LengthUnit;
import materia.spatial.SpatialInference3D;
import materia.spatial.Vec3;
import std.expression.Value;
import std.time.Clock;

/** 3D visual and interaction descriptor for one parametric dimension drag handle (world metres). */
typedef DimensionHandle3D = {
  final key:String;
  final targetId:String;
  final occurrenceId:String;
  final paramName:String;
  final axisIndex:Int;
  final axisWorld:Array<Float>;
  final anchorWorldM:Array<Float>;
  final tipWorldM:Array<Float>;
  final value:Float;
  final min:Float;
  final max:Float;
  final step:Float;
  final dimension:String;
  final isInt:Bool;
  final formattedValue:String;
  final isHovered:Bool;
  final isActive:Bool;
}

private typedef ActiveDimensionDragSpec = {
  final camera:PerspectiveCamera;
  final width:Float;
  final height:Float;
  final startX:Float;
  final startY:Float;
  final handle:DimensionHandle3D;
  final startCoordMm:Null<Float>;
  final screenAxisX:Float;
  final screenAxisY:Float;
  final screenAxisLenSq:Float;
  final screenSpanMm:Float;
}

private class ActiveDimensionDrag {
  public final camera:PerspectiveCamera;
  public final width:Float;
  public final height:Float;
  public final startX:Float;
  public final startY:Float;
  public final startCoordMm:Null<Float>;
  public final screenAxisX:Float;
  public final screenAxisY:Float;
  public final screenAxisLenSq:Float;
  public final screenSpanMm:Float;
  public final handleKey:String;
  public final targetId:String;
  public final occurrenceId:String;
  public final paramName:String;
  public final axisIndex:Int;
  public final anchorWorldM:Array<Float>;
  public final axisWorld:Array<Float>;
  public final initialValue:Float;
  public var currentValue:Float;
  public final min:Float;
  public final max:Float;
  public final step:Float;
  public final dimension:String;
  public final isInt:Bool;

  public function new(spec:ActiveDimensionDragSpec) {
    final handle = spec.handle;
    this.camera = spec.camera;
    this.width = spec.width;
    this.height = spec.height;
    this.startX = spec.startX;
    this.startY = spec.startY;
    this.startCoordMm = spec.startCoordMm;
    this.screenAxisX = spec.screenAxisX;
    this.screenAxisY = spec.screenAxisY;
    this.screenAxisLenSq = spec.screenAxisLenSq;
    this.screenSpanMm = spec.screenSpanMm;
    this.handleKey = handle.key;
    this.targetId = handle.targetId;
    this.occurrenceId = handle.occurrenceId;
    this.paramName = handle.paramName;
    this.axisIndex = handle.axisIndex;
    this.anchorWorldM = handle.anchorWorldM.copy();
    this.axisWorld = handle.axisWorld.copy();
    this.initialValue = handle.value;
    this.currentValue = handle.value;
    this.min = handle.min;
    this.max = handle.max;
    this.step = handle.step;
    this.dimension = handle.dimension;
    this.isInt = handle.isInt;
  }
}

private typedef ActiveConstrainedDrag = {
  final occurrenceId:String;
  final camera:PerspectiveCamera;
  final width:Float;
  final height:Float;
  final startX:Float;
  final startY:Float;
  final grabWorldM:Array<Float>;
  final planeNormal:Array<Float>;
  final metresPerUnit:Float;
}

/** Where a pointer gesture started, kept so that Ctrl can turn it into a copy at any point. */
private typedef PointerPress = {
  final camera:PerspectiveCamera;
  final width:Float;
  final height:Float;
  final x:Float;
  final y:Float;
  /** The joint handle that was pressed, whose axis a copy turns about. */
  final joint:Null<JointGizmoHandle>;
}

/** A Move-Copy gesture and the pattern draft it drives, which outlives the pointer drag so that a count can follow. */
private class ActiveCopy {
  public var draft:Null<BlueprintPatternDraft> = null;
  /** `draft.revision` after this gesture last wrote it; any other value means that the quick bar changed it. */
  public var written:Int = -1;
  public var accepted:Bool = true;

  public function new(public final controller:BlueprintMoveCopyController, public final sourceId:String,
      public final press:PointerPress) {}
}

private enum BlueprintDragMode {
  None;
  PortClick;
  JointSlide(camera:PerspectiveCamera, width:Float, height:Float, startX:Float, startY:Float);
  DimensionSlide(drag:ActiveDimensionDrag);
  ConstrainedSlide(drag:ActiveConstrainedDrag);
  /** A press on a component that cannot move by itself, which only Ctrl gives a meaning. */
  CopyPress;
  CopySlide(copy:ActiveCopy);
  /** A face of the part edited in context being pushed or pulled. */
  PartPull(press:PointerPress);
}

/** Where and when the last press on a component was, to recognise a double-click. */
private typedef ComponentPress = {
  final x:Float;
  final y:Float;
  final time:Float;
}

/**
 * Live 3D viewport overlay & pointer adapter bridging `BlueprintMateTool`,
 * `BlueprintJointGizmo` (explicit + inferred DOFs), live 60fps constrained assembly drag,
 * `BlueprintIntegrityOverlay` (clashes, inferred DOFs, coupling arcs, implied/conflicting mates),
 * 3D parametric dimension drag handles, Move-Copy (`Ctrl`-drag), and in-context part editing (double-click)
 * into `EditorPerspectiveViewport`.
 */
class BlueprintViewportHandles implements ViewportParameters implements ViewportDraft implements PrecisionDrag implements InlineNumericEdit implements std.Disposable {
  public static inline final FAST_PREVIEW_BADGE:String = ViewportHandleGizmo.FAST_PREVIEW_BADGE;
  static inline final COPY_SNAP_RADIUS_PX:Float = 10.0;

  final solids:BlueprintOccurrenceSolids;
  final dimensions:BlueprintDimensionHandles;
  final painter:BlueprintHandlePainter;
  final tools:ActiveViewportTool;
  var dragMode:BlueprintDragMode = None;
  var hoveredDimensionKey:Null<String> = null;
  var dimensionDragRevision:Int = 0;
  var lastConstrainedUpdate:Null<ConstrainedAssemblyDragUpdate> = null;
  var press:Null<PointerPress> = null;
  var copy:Null<ActiveCopy> = null;
  var copyRevision:Int = 0;
  var lastPress:Null<ComponentPress> = null;
  /** Snap step of the current drag in metres; 0 leaves it free. */
  var snapStep:Float = 0.0;

  /** `clock` gives the time in seconds that double-clicks are measured with. */
  public function new(final blueprint:BlueprintAssemblySession, final scene:SceneSurface,
      final isCurrent:() -> Bool, final clock:() -> Float = Clock.unixTime) {
    solids = BlueprintOccurrenceSolids(blueprint);
    dimensions = BlueprintDimensionHandles(blueprint, scene, solids);
    painter = BlueprintHandlePainter(blueprint, solids);
    tools = blueprint.bindViewportTools(scene);
  }

  public function key():String {
    return scene.selectedId + ":" + blueprint.revision + ":" + blueprint.jointPreviewRevision + ":"
      + blueprint.constrainedDragRevision + ":"
      + (blueprint.liveJointClashCheck ? "1" : "0") + ":" + blueprint.parameterPreviewRevision + ":"
      + (blueprint.fastPreviewActive ? "1" : "0") + ":" + blueprint.integrityRevision + ":"
      + blueprint.authoringToolRevision + ":" + BlueprintQuantityInput.systemLabel(blueprint.displayUnitSystem) + ":"
      + blueprint.inContextEdit.revision + ":" + blueprint.mateTool.revision + ":" + blueprint.jointGizmo.revision + ":"
      + blueprint.integrityOverlay.revision + ":" + patternKey() + ":" + (hoveredDimensionKey
      ?? "") + ":" + dimensionDragRevision + ":" + copyRevision;
  }

  function patternDraft():Null<BlueprintPatternDraft>
    return !isCurrent() || blueprint.closed ? null : BlueprintPatternDraft.active(scene, blueprint);

  function patternKey():String {
    final draft = patternDraft();
    return draft == null ? "" : draft.sourceId + "/" + draft.revision;
  }

  /** Poses of the instances an open `BlueprintPatternDraft` would add; empty when no pattern is being created. */
  public function patternGhosts():Array<PatternGhost> return patternDraft()?.ghosts() ?? [];

  /** Whether a 3D parametric dimension handle drag is currently active. */
  public function isDraggingDimension():Bool {
    return dragMode.match(DimensionSlide(_));
  }

  /** Whether a live 60fps constrained assembly drag is currently active. */
  public function isDraggingConstrained():Bool {
    return dragMode.match(ConstrainedSlide(_));
  }

  /** Occurrence ID currently being moved via live constrained drag, or null when idle. */
  public function activeConstrainedDragOccurrence():Null<String> {
    return switch dragMode {
      case ConstrainedSlide(drag): drag.occurrenceId;
      default: null;
    };
  }

  /** Latest solver update from an active live constrained drag, or null. */
  public function lastConstrainedDragUpdate():Null<ConstrainedAssemblyDragUpdate> {
    return lastConstrainedUpdate;
  }

  /** Live HUD badge text when Manifold fast preview is active, or null otherwise. */
  public function fastPreviewBadgeText():Null<String> {
    return blueprint.fastPreviewActive ? FAST_PREVIEW_BADGE : null;
  }

  /**
   * Live HUD status pill descriptor while dragging a kinematic joint gizmo, or when a previewed
   * kinematic joint triggers a live clash (`"Clash detected (N pairs, X.X mm³)"` vs `"Clear"`).
   */
  public function jointClashHudStatus():Null<{text:String, clashing:Bool}> {
    if (!isCurrent() || blueprint.closed) return null;
    if (blueprint.constrainedDragActive) {
      final colCount = blueprint.integrityOverlay.dragCollisionCount;
      final clrCount = blueprint.integrityOverlay.dragClearanceCount;
      if (colCount > 0) {
        final word = colCount == 1 ? "pair" : "pairs";
        return {text: 'Collision ($colCount $word)', clashing: true};
      }
      if (clrCount > 0) {
        final word = clrCount == 1 ? "pair" : "pairs";
        return {text: 'Clearance warning ($clrCount $word)', clashing: true};
      }
      return {text: "Clear", clashing: false};
    }
    if (!blueprint.liveJointClashCheck) return null;
    final draggingJoint = blueprint.jointGizmo.isDragging();
    final hasClashes = blueprint.integrityOverlay.clashPairs.length > 0;
    final dirtyJoint = blueprint.hasDirtyJointPreview();
    if (!draggingJoint && !(dirtyJoint && hasClashes)) return null;
    if (hasClashes) {
      final count = blueprint.integrityOverlay.clashPairs.length;
      final pairWord = count == 1 ? "pair" : "pairs";
      final volText = formatOneDecimal(blueprint.integrityOverlay.maxOverlapVolumeMm3());
      return {
        text: 'Clash detected ($count $pairWord, $volText mm³)',
        clashing: true
      };
    }
    return {
      text: "Clear",
      clashing: false
    };
  }

  /** Live formatted value + delta readout during an active 3D dimension drag (e.g. `width: 320 mm (+40 mm)`). */
  public function activeDragReadout():Null<String> {
    if (dragMode is DimensionSlide(drag)) {
      return formatDragReadout(drag);
    }
    return null;
  }

  /** Up to 3 parametric dimension handles (`X`, `Y`, `Z`) on the outer faces of the selected occurrence. */
  public function dimensionHandles(camera:PerspectiveCamera, _width:Float, height:Float):Array<DimensionHandle3D> {
    if (!isCurrent() || blueprint.closed) return [];
    final activeKey:Null<String> = if (dragMode is DimensionSlide(drag)) drag.handleKey else null;
    return dimensions.handles(camera, height, hoveredDimensionKey, activeKey);
  }

  /** Update hovered 3D dimension handle for viewport highlight feedback; returns the hovered handle or null. */
  public function hoverAt(camera:PerspectiveCamera, width:Float, height:Float, x:Float,
      y:Float):Null<DimensionHandle3D> {
    if (patternDraft() != null || blueprint.inContextEdit.active || painting()) {
      clearHover();
      return null;
    }
    if (!isCurrent() || blueprint.closed || blueprint.mateTool.active) {
      if (blueprint.mateTool.active && !blueprint.closed) {
        final ray = camera.screenRay(x, y, width, height);
        final pickRadius = Math.max(0.03, camera.distance * 0.045);
        final picked = blueprint.mateTool.pickPort([ray.originX, ray.originY, ray.originZ],
          [ray.directionX, ray.directionY, ray.directionZ], pickRadius);
        blueprint.mateTool.setHoveredRef(picked?.ref);
      }
      clearHover();
      return null;
    }
    final hit = BlueprintDimensionHandles.hit(dimensionHandles(camera, width, height), camera, width, height, x, y);
    final nextKey = hit?.key;
    if (nextKey != hoveredDimensionKey) {
      hoveredDimensionKey = nextKey;
      dimensionDragRevision++;
    }
    return hit;
  }

  /** Clear any active dimension handle hover highlight. */
  public function clearHover():Void {
    if (hoveredDimensionKey == null) return;
    hoveredDimensionKey = null;
    dimensionDragRevision++;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    if (!isCurrent() || blueprint.closed) return;
    painter.begin();
    if (blueprint.inContextEdit.active) {
      painter.paintInContextEdit(canvas, fonts, camera, width, height);
      return;
    }
    painter.paintIntegrityOverlay(canvas, fonts, camera, width, height);
    painter.paintJointGizmos(canvas, fonts, camera, width, height);
    final pattern = patternDraft();
    if (pattern != null) {
      final gesture = copy?.controller;
      final text = pattern.message == "" && pattern.cue != "" && gesture != null ? gesture.headline()
        : pattern.summary();
      painter.paintPatternGhosts(pattern, text, canvas, fonts, camera, width, height);
      final cue = copy?.draft == pattern ? gesture?.inference : null;
      if (cue != null) painter.paintInference(cue, canvas, fonts, camera, width, height);
    } else if (blueprint.mateTool.active) {
      painter.paintPortMarkers(canvas, fonts, camera, width, height);
    } else {
      painter.paintDimensionHandles(dimensionHandles(camera, width, height), canvas, fonts, camera, width, height);
    }
    if (blueprint.fastPreviewActive) painter.paintFastPreviewHud(canvas, fonts, width, height, activeDragReadout());
    final status = jointClashHudStatus();
    if (status != null) painter.paintJointClashHud(status, canvas, fonts, width, height);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    // A drag would move the source out from under its previewed copies.
    if (!isCurrent() || blueprint.closed || patternDraft() != null) return false;
    if (blueprint.inContextEdit.active) {
      // A face sketch takes its presses through `BlueprintViewportInputHandler`; what it leaves orbits the view.
      if (blueprint.inContextEdit.sketch != null) return false;
      final at:PointerPress = {camera: camera, width: width, height: height, x: x, y: y, joint: null};
      if (!blueprint.inContextEdit.beginPull(pointerRay(at, 0.0, 0.0))) return false;
      dragMode = PartPull(at);
      return true;
    }
    final prior = lastPress;
    lastPress = null;
    final ray = camera.screenRay(x, y, width, height);
    final origin = [ray.originX, ray.originY, ray.originZ];
    final dir = [ray.directionX, ray.directionY, ray.directionZ];
    final pickRadius = Math.max(0.03, camera.distance * 0.045);

    if (blueprint.mateTool.active) {
      _ = blueprint.mateTool.clickRay(origin, dir, pickRadius);
      dragMode = PortClick;
      return true;
    }

    if (BlueprintCopyMode.active(scene) != null) {
      press = {camera: camera, width: width, height: height, x: x, y: y, joint: null};
      return beginCopy();
    }

    final handle = blueprint.jointGizmo.beginDragAtRay(origin, dir, Math.max(0.04, pickRadius));
    press = {camera: camera, width: width, height: height, x: x, y: y, joint: handle};
    if (handle != null) {
      dragMode = JointSlide(camera, width, height, x, y);
      return true;
    }

    final dimHandle = BlueprintDimensionHandles.hit(dimensionHandles(camera, width, height), camera, width, height, x,
      y);
    if (dimHandle != null) {
      final startCoordMm = BlueprintDimensionHandles.projectPointerToAxisMm(camera, width, height,
        dimHandle.anchorWorldM, dimHandle.axisWorld, x,
        y);
      final p0 = camera.project(dimHandle.anchorWorldM[0], dimHandle.anchorWorldM[1], dimHandle.anchorWorldM[2], width,
        height);
      final p1 = camera.project(dimHandle.tipWorldM[0], dimHandle.tipWorldM[1], dimHandle.tipWorldM[2], width, height);
      final sx = (p0 != null && p1 != null) ? (p1.x - p0.x) : 0.0;
      final sy = (p0 != null && p1 != null) ? (p1.y - p0.y) : 0.0;
      final lenSq = sx * sx + sy * sy;
      final tipDx = dimHandle.tipWorldM[0] - dimHandle.anchorWorldM[0];
      final tipDy = dimHandle.tipWorldM[1] - dimHandle.anchorWorldM[1];
      final tipDz = dimHandle.tipWorldM[2] - dimHandle.anchorWorldM[2];
      final spanMm = Math.sqrt(tipDx * tipDx + tipDy * tipDy + tipDz * tipDz) * 1000.0;

      final drag = ActiveDimensionDrag({
        camera: camera,
        width: width,
        height: height,
        startX: x,
        startY: y,
        handle: dimHandle,
        startCoordMm: startCoordMm,
        screenAxisX: sx,
        screenAxisY: sy,
        screenAxisLenSq: lenSq,
        screenSpanMm: spanMm
      });
      dragMode = DimensionSlide(drag);
      hoveredDimensionKey = dimHandle.key;
      dimensionDragRevision++;
      return true;
    }

    final now = clock();
    if (prior != null && now - prior.time <= ViewportInputHandlers.DOUBLE_CLICK_SECONDS
      && Math.abs(x - prior.x) <= ViewportInputHandlers.DOUBLE_CLICK_PIXELS
      && Math.abs(y - prior.y) <= ViewportInputHandlers.DOUBLE_CLICK_PIXELS && editUnder(origin, dir)) {
      dragMode = PortClick;
      return true;
    }
    lastPress = {x: x, y: y, time: now};

    final pickedOcc = solids.pick(origin, dir);
    if (pickedOcc != null
      && startConstrainedSlide(pickedOcc.occurrenceId, pickedOcc.hitWorldM, camera, width, height, x, y)) {
      return true;
    }
    // A grounded or unjointed component cannot be dragged, but once selected it can still be copied.
    final fixed = solids.pick(origin, dir, true);
    if (fixed == null || fixed.occurrenceId != BlueprintScene.targetId(blueprint, scene.selectedId)) return false;
    dragMode = CopyPress;
    return true;
  }

  /** Double-click: edit the part of the component under the ray in context. */
  function editUnder(rayOrigin:Array<Float>, rayDir:Array<Float>):Bool {
    // The first click selected the component the scene shows there; bounding boxes alone could name one behind it.
    final selected = BlueprintScene.targetId(blueprint, scene.selectedId);
    final chosen = selected == null ? null : blueprint.occurrence(selected);
    final id = chosen != null && solids.intersect(chosen, rayOrigin, rayDir) != null ? chosen.id
      : solids.pick(rayOrigin, rayDir, true)?.occurrenceId;
    return id != null && blueprint.inContextEdit.enter(id, scene).isOk();
  }

  /** The face sketch drawn on the part edited in context, or null without one. */
  @:borrowed public function inContextSketch():Null<BlueprintInContextSketch>
    return isCurrent() && !blueprint.closed ? blueprint.inContextEdit.sketch : null;

  /**
   * Keys of the part edited in context: `L`, `R`, `C`, `A` and `O` draw on a face, where `Esc` steps back out of the
   * drawing first. Then `Esc` keeps the edit and returns to the assembly, `Shift+Esc` drops it, and
   * `Ctrl+Z` / `Ctrl+Shift+Z` step through its own history. False leaves the key to the viewport.
   */
  public function inContextKey(key:UiKey, modifiers:UiModifier):Bool {
    final edit = blueprint.inContextEdit;
    if (!edit.active || !isCurrent()) return false;
    final shift = modifiers.contains(UiModifier.Shift);
    final sketch = edit.sketch;
    if (sketch != null && !(shift && key == UiKey.Escape) && sketch.key(key, modifiers)) return true;
    final chord = modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Alt)
      || modifiers.contains(UiModifier.Super);
    final tool = chord ? null : ModelessFaceSketchController.tools().find(t -> t.key == key);
    if (sketch == null && tool != null) {
      // A refusal is shown in the edit's banner.
      _ = edit.beginSketch(tool.name);
      return true;
    }
    if (key == UiKey.Escape) {
      _ = edit.exit(!shift);
      return true;
    }
    if (key != UiKey.Z || !(modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Super)))
      return false;
    _ = shift ? edit.redoInContext() : edit.undoInContext();
    return true;
  }

  /** Whether a press paints the component under it. */
  public function painting():Bool return isCurrent() && !blueprint.closed && BlueprintPaintMode.active(scene) != null;

  /** Paint the component shown as scene object `objectId`, or with `sample` take up its material. */
  public function paintObject(objectId:Null<String>, sample:Bool):Bool
    return painting()
      && BlueprintPaintMode.active(scene)?.click(blueprint, BlueprintScene.targetId(blueprint, objectId),
      sample) == true;

  static function pointerRay(at:PointerPress, dx:Float, dy:Float):MoveCopyRay {
    final ray = at.camera.screenRay(at.x + dx, at.y + dy, at.width, at.height);
    final pixel = at.camera.pixelSizeAt(at.camera.distance, Math.max(1.0, at.height));
    return MoveCopyRay(Vec3(ray.originX, ray.originY, ray.originZ),
      Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized(), pixel * COPY_SNAP_RADIUS_PX);
  }

  /** Replace whatever the current press started with a copy of the component under it. */
  function beginCopy():Bool {
    final at = press;
    press = null;
    if (at == null) return false;
    final ray = at.camera.screenRay(at.x, at.y, at.width, at.height);
    final origin = Vec3(ray.originX, ray.originY, ray.originZ);
    final direction = Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized();
    final joint = at.joint;
    var axis:Null<Int> = null;
    var grab:Null<Vec3> = null;
    var center:Null<Vec3> = null;
    var id:Null<String> = null;
    if (joint != null) {
      // A pattern turns about a world axis, so only a joint along one can be copied around.
      final along = Vec3(joint.axis[0], joint.axis[1], joint.axis[2]);
      for (i in 0...3) {
        if (Math.abs(along.dot(SpatialInference3D.worldAxis(i))) > 0.9999) axis = i;
      }
      if (axis == null || joint.kind == "prismatic") return false;
      final pivot = Vec3(joint.pivot[0], joint.pivot[1], joint.pivot[2]);
      center = pivot;
      grab = SpatialInference3D.rayPlane(origin, direction, pivot, SpatialInference3D.worldAxis(axis));
      id = joint.toOccurrence;
    } else if (dragMode is ConstrainedSlide(slide)) {
      // The component has already moved from under the press, so use what the press grabbed.
      id = slide.occurrenceId;
      grab = Vec3(slide.grabWorldM[0], slide.grabWorldM[1], slide.grabWorldM[2]);
    } else {
      final hit = solids.pick([origin.x, origin.y, origin.z], [direction.x, direction.y, direction.z], true);
      if (hit != null) {
        id = hit.occurrenceId;
        grab = Vec3(hit.hitWorldM[0], hit.hitWorldM[1], hit.hitWorldM[2]);
      }
    }
    if (grab == null) return false;
    if (BlueprintPatternDraft.occurrenceSource(blueprint, id).isErr()) return false;
    // Everything below is measured with the original back where it started.
    finish(false);
    final assembly = blueprint.evaluated();
    final source = id == null ? null : assembly?.occurrence(id);
    if (assembly == null || source == null) return false;
    final corners = solids.cornersM(source);
    var low = corners[0];
    var high = corners[0];
    for (p in corners) {
      low = Vec3(Math.min(low.x, p.x), Math.min(low.y, p.y), Math.min(low.z, p.z));
      high = Vec3(Math.max(high.x, p.x), Math.max(high.y, p.y), Math.max(high.z, p.z));
    }
    final about = BlueprintPatternDraft.defaultCenter(blueprint, source);
    final started = ActiveCopy(BlueprintMoveCopyController({
      grab: grab,
      low: low,
      high: high,
      center: center ?? Vec3(about[0], about[1], about[2]).scale(CadSceneGeometry.METRES_PER_MILLIMETRE),
      snaps: [
        for (other in assembly.resolved) if (other.id != source.id) for (feature in solids.snapFeatures(other)) feature
      ],
      lengthUnit: assembly.lengthUnit
    }, joint != null || BlueprintCopyMode.active(scene)?.rotate == true, axis), source.id, at);
    copy = started;
    dragMode = CopySlide(started);
    copyRevision++;
    return true;
  }

  function updateCopy(active:ActiveCopy, dx:Float, dy:Float):Void {
    active.controller.drag(pointerRay(active.press, dx, dy));
    showCopy(active);
  }

  /** Mirror the gesture into its pattern draft, which exists only while there is a copy to show. */
  function showCopy(active:ActiveCopy):Void {
    copyRevision++;
    if (!active.controller.ready()) {
      if (active.controller.text != "") {
        // A zero may be the start of `0.5`: keep showing the last copy, but do not accept this one.
        active.accepted = false;
        return;
      }
      if (active.draft != null) _ = BlueprintPatternDraft.cancel(scene);
      active.draft = null;
      return;
    }
    if (active.draft == null) {
      active.draft = switch BlueprintPatternDraft.begin(scene, blueprint, active.sourceId,
        BlueprintCopyMode.active(scene)) {
          case Ok(opened): opened;
          case Err(_): null;
        };
    }
    final draft = active.draft;
    if (draft == null) return;
    active.accepted = active.controller.applyTo(draft);
    active.written = draft.revision;
  }

  /** The copy whose pointer drag is over but whose pattern is still open for typing. */
  function openCopy():Null<ActiveCopy> {
    final active = copy;
    final draft = active?.draft;
    if (active == null || draft == null || dragMode.match(CopySlide(_))) return null;
    if (patternDraft() != draft || draft.kind == PatternKindOption.Mirror) return null;
    return active;
  }

  /** Write the copy as one `pattern` block. A refused edit stays open and shows why. */
  function commitCopy(active:ActiveCopy):Bool {
    if (!active.accepted || !active.controller.complete()) return false;
    copyRevision++;
    if (BlueprintPatternDraft.confirm(scene, blueprint).isErr()) return false;
    copy = null;
    return true;
  }

  /** Adopt the snap step. Ctrl (`geometry`) turns the current drag into a copy, which stays one when it is released. */
  public function snapTo(stepMetres:Float, geometry:Bool = false):Void {
    snapStep = stepMetres;
    if (geometry && !dragMode.match(CopySlide(_) | DimensionSlide(_) | PartPull(_))) _ = beginCopy();
    if (dragMode is CopySlide(active)) active.controller.snapTo(stepMetres);
  }

  public function typeValue(key:UiKey):Bool {
    if (dragMode is CopySlide(active)) {
      if (!active.controller.type(key)) return false;
      showCopy(active);
      return true;
    }
    return false;
  }

  public function canAccept():Bool {
    if (dragMode is CopySlide(active)) return active.accepted && active.controller.complete();
    return true;
  }

  public function isEditingInline():Bool return openCopy() != null;

  public function typeInlineKey(key:UiKey):Bool {
    final active = openCopy();
    final draft = active?.draft;
    // `R` starts a new drag, which there is no pointer for any more; the quick bar changes the kind instead.
    if (active == null || draft == null || key == UiKey.R) return false;
    if (draft.revision != active.written) _ = active.controller.adopt(draft);
    if (!active.controller.type(key)) return false;
    showCopy(active);
    return true;
  }

  /** Enter: take a typed distance as the spacing to repeat, or write a counted or untyped copy. */
  public function commitInline():Bool {
    final active = openCopy();
    final draft = active?.draft;
    if (active == null || draft == null) return false;
    // Values edited in the quick bar are the ones to write.
    if (draft.revision != active.written) return BlueprintPatternDraft.confirm(scene, blueprint).isOk();
    if (active.controller.text == "" || active.controller.isCount()) return commitCopy(active);
    if (!active.accepted || !active.controller.complete()) return false;
    active.controller.settle();
    showCopy(active);
    return true;
  }

  public function cancelInline():Void {
    if (openCopy() == null) return;
    copy = null;
    copyRevision++;
    _ = BlueprintPatternDraft.cancel(scene);
  }

  /**
   * Programmatically start a live 60fps constrained drag on `#occurrenceId` at screen coordinates `(x, y)`.
   * Useful for direct viewport interactions and headless drag tests.
   */
  public function beginConstrainedDragOn(occurrenceId:String, camera:PerspectiveCamera, width:Float, height:Float,
      x:Float, y:Float):Bool {
    if (!isCurrent() || blueprint.closed) return false;
    final assembly = blueprint.evaluated();
    if (assembly == null) return false;
    final occ = assembly.occurrence(occurrenceId);
    if (occ == null) return false;
    final ray = camera.screenRay(x, y, width, height);
    final origin = [ray.originX, ray.originY, ray.originZ];
    final dir = [ray.directionX, ray.directionY, ray.directionZ];
    final hit = solids.intersect(occ, origin, dir);
    final scale = LengthUnit.metresPerUnit(assembly.lengthUnit);
    final grabM = hit != null
      ? hit.hitWorldM
      : [occ.pose.ox * scale, occ.pose.oy * scale, occ.pose.oz * scale];
    return startConstrainedSlide(occurrenceId, grabM, camera, width, height, x, y);
  }

  public function move(dx:Float, dy:Float):Void {
    if (Math.max(Math.abs(dx), Math.abs(dy)) > ViewportInputHandlers.DOUBLE_CLICK_PIXELS) lastPress = null;
    switch dragMode {
      case PartPull(at):
        blueprint.inContextEdit.updatePull(pointerRay(at, dx, dy), snapStep);
      case JointSlide(camera, width, height, startX, startY):
        final ray = camera.screenRay(startX + dx, startY + dy, width, height);
        _ = blueprint.jointGizmo.updateDrag([ray.originX, ray.originY, ray.originZ],
          [ray.directionX, ray.directionY, ray.directionZ]);
      case DimensionSlide(drag):
        updateDimensionDrag(drag, dx, dy);
      case ConstrainedSlide(drag):
        updateConstrainedSlide(drag, dx, dy);
      case CopySlide(active):
        updateCopy(active, dx, dy);
      case None | PortClick | CopyPress:
    }
  }

  public function finish(commit:Bool):Void {
    press = null;
    switch dragMode {
      case PartPull(_):
        dragMode = None;
        _ = blueprint.inContextEdit.finishPull(commit);
        return;
      case JointSlide(_, _, _, _, _):
        if (commit) blueprint.jointGizmo.endDrag();
        else _ = blueprint.jointGizmo.cancelDrag();
      case DimensionSlide(drag):
        dragMode = None;
        dimensionDragRevision++;
        if (commit && Math.abs(drag.currentValue - drag.initialValue) > 1e-6) {
          _ = blueprint.commitParameterPreview('Resize ${drag.paramName}');
        } else {
          blueprint.cancelParameterPreview();
        }
        return;
      case ConstrainedSlide(_):
        dragMode = None;
        lastConstrainedUpdate = null;
        if (commit) _ = blueprint.commitConstrainedDrag();
        else blueprint.cancelConstrainedDrag();
        return;
      case CopySlide(active):
        dragMode = None;
        copyRevision++;
        if (!commit || active.draft == null) {
          copy = null;
          if (active.draft != null) _ = BlueprintPatternDraft.cancel(scene);
        } else if (active.controller.isCount()) {
          _ = commitCopy(active);
        } else {
          // Without a count the copy stays open, so that `*N` or `/N` can still be typed.
          active.controller.settle();
          showCopy(active);
        }
        return;
      case None | PortClick | CopyPress:
    }
    dragMode = None;
  }

  public function preparePreview():Bool return false;
  public function previewKey():String return "";
  public function applyPreview(view:nativekit.scene.SceneView):Void _ = view;
  public function previewBounds():Null<Array<Float>> return null;

  public function cancelDraft():Bool {
    // Esc and Shift+Esc end an in-context edit differently, so `inContextKey` decides once the modifiers are known.
    if (blueprint.inContextEdit.active) return false;
    if (patternDraft() != null) {
      copy = null;
      if (dragMode.match(CopySlide(_))) dragMode = None;
      return BlueprintPatternDraft.cancel(scene);
    }
    if (tools.cancelActive()) return true;
    if (blueprint.jointGizmo.isDragging()) {
      _ = blueprint.jointGizmo.cancelDrag();
      dragMode = None;
      return true;
    }
    if (dragMode.match(ConstrainedSlide(_)) || blueprint.constrainedDragActive) {
      dragMode = None;
      lastConstrainedUpdate = null;
      blueprint.cancelConstrainedDrag();
      return true;
    }
    if (dragMode.match(DimensionSlide(_)) || blueprint.fastPreviewActive) {
      dragMode = None;
      blueprint.cancelParameterPreview();
      dimensionDragRevision++;
      return true;
    }
    return false;
  }

  public function dispose():Void {
    finish(false);
    painter.dispose();
  }

  function updateDimensionDrag(drag:ActiveDimensionDrag, dx:Float, dy:Float):Void {
    var deltaMm:Null<Float> = null;
    if (drag.startCoordMm != null) {
      final nextCoord = BlueprintDimensionHandles.projectPointerToAxisMm(drag.camera, drag.width, drag.height,
        drag.anchorWorldM, drag.axisWorld,
        drag.startX + dx, drag.startY + dy);
      if (nextCoord != null) deltaMm = nextCoord - drag.startCoordMm;
    }
    if (deltaMm == null && drag.screenAxisLenSq > 4.0 && drag.screenSpanMm > 1e-3) {
      final alongFrac = (dx * drag.screenAxisX + dy * drag.screenAxisY) / drag.screenAxisLenSq;
      deltaMm = alongFrac * drag.screenSpanMm;
    }
    if (deltaMm == null || !Math.isFinite(deltaMm)) return;

    final raw = drag.initialValue + deltaMm;
    final snapped = drag.isInt ? Math.round(raw) * 1.0 : (Math.round(raw / drag.step) * drag.step);
    var clamped = Math.max(drag.min, Math.min(drag.max, snapped));
    if (Math.abs(clamped - Math.round(clamped)) < 1e-6) clamped = Math.round(clamped) * 1.0;
    else clamped = clamped.roundTo(3);

    if (Math.abs(clamped - drag.currentValue) <= 1e-6) return;
    drag.currentValue = clamped;
    _ = blueprint.previewParameter(drag.targetId, drag.paramName, Value.Number(clamped, drag.dimension),
      FastPreviewController.MOVING_CIRCULAR_SEGMENTS);
    dimensionDragRevision++;
  }

  function formatDragReadout(drag:ActiveDimensionDrag):String {
    final unitSystem = blueprint.displayUnitSystem;
    final dimForFormat = drag.dimension != "" ? drag.dimension : "length";
    final valText = BlueprintQuantityInput.formatQuantity(drag.currentValue, dimForFormat, unitSystem, "mm", true);
    final delta = drag.currentValue - drag.initialValue;
    final sign = delta >= 0.0 ? "+" : "-";
    final absDeltaText = BlueprintQuantityInput.formatQuantity(Math.abs(delta), dimForFormat, unitSystem, "mm", true);
    return '${drag.paramName}: $valText ($sign$absDeltaText)';
  }

  function startConstrainedSlide(occurrenceId:String, grabWorldM:Array<Float>, camera:PerspectiveCamera,
      width:Float, height:Float, x:Float, y:Float):Bool {
    final assembly = blueprint.evaluated();
    if (assembly == null) return false;
    final metresPerUnit = LengthUnit.metresPerUnit(assembly.lengthUnit);
    final grabX = grabWorldM[0] / metresPerUnit;
    final grabY = grabWorldM[1] / metresPerUnit;
    final grabZ = grabWorldM[2] / metresPerUnit;
    return switch blueprint.beginConstrainedDrag(occurrenceId, grabX, grabY, grabZ) {
      case Ok(_):
        final viewDir = camera.viewDirection();
        final normal = BlueprintDimensionHandles.normalize3(viewDir[0], viewDir[1], viewDir[2]) ?? [0.0, 0.0, 1.0];
        lastConstrainedUpdate = null;
        dragMode = ConstrainedSlide({
          occurrenceId: occurrenceId,
          camera: camera,
          width: width,
          height: height,
          startX: x,
          startY: y,
          grabWorldM: grabWorldM.copy(),
          planeNormal: normal,
          metresPerUnit: metresPerUnit
        });
        true;
      case Err(_):
        false;
    };
  }

  function updateConstrainedSlide(drag:ActiveConstrainedDrag, dx:Float, dy:Float):Void {
    final ray = drag.camera.screenRay(drag.startX + dx, drag.startY + dy, drag.width, drag.height);
    final denom = ray.directionX * drag.planeNormal[0] + ray.directionY * drag.planeNormal[1]
      + ray.directionZ * drag.planeNormal[2];
    if (Math.abs(denom) <= 1e-6) return;
    final ox = drag.grabWorldM[0] - ray.originX;
    final oy = drag.grabWorldM[1] - ray.originY;
    final oz = drag.grabWorldM[2] - ray.originZ;
    final t = (ox * drag.planeNormal[0] + oy * drag.planeNormal[1] + oz * drag.planeNormal[2]) / denom;
    if (t < 0.0 || !Math.isFinite(t)) return;

    final wx = ray.originX + ray.directionX * t;
    final wy = ray.originY + ray.directionY * t;
    final wz = ray.originZ + ray.directionZ * t;
    final targetX = wx / drag.metresPerUnit;
    final targetY = wy / drag.metresPerUnit;
    final targetZ = wz / drag.metresPerUnit;
    if (blueprint.updateConstrainedDrag(targetX, targetY, targetZ) is Ok(update)) {
      lastConstrainedUpdate = update;
    }
  }

  static function formatOneDecimal(value:Float):String {
    if (!Math.isFinite(value) || value <= 0.0) return "0.0";
    final scaled = Math.ffloor(value * 10.0 + 0.5);
    final whole = Math.ffloor(scaled / 10.0);
    final frac = Math.round(scaled - whole * 10.0);
    final wholeText = BlueprintQuantityInput.formatNumber(whole, 0);
    return '$wholeText.$frac';
  }
}
