package simkit.blueprint.ui;

import app.core.drawing.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.InlineNumericEdit;
import app.core.ui.ViewportParameters.PrecisionDrag;
import app.core.ui.ViewportParameters.ViewportDraft;
import cadkit.scene.CadSceneGeometry;
import cadkit.ui.FastPreviewController;
import componentkit.Blueprint.BlueprintPose;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ConstrainedAssemblyDrag.ConstrainedAssemblyDragUpdate;
import simkit.blueprint.ui.BlueprintDragInterference.DragInterferenceKind;
import simkit.blueprint.ui.BlueprintIntegrityOverlay.CouplingArcVisual;
import simkit.blueprint.ui.BlueprintIntegrityOverlay.InferredDofVisual;
import simkit.blueprint.ui.BlueprintIntegrityOverlay.IntegrityIssueKind;
import simkit.blueprint.ui.BlueprintIntegrityOverlay.MateHealthKind;
import simkit.blueprint.ui.BlueprintIntegrityOverlay.MateHealthVisual;
import simkit.blueprint.ui.BlueprintJointGizmo.JointGizmoHandle;
import simkit.blueprint.ui.BlueprintMateTool.PortMarker3D;
import simkit.blueprint.ui.BlueprintMaterialDropper.BlueprintPaintMode;
import simkit.blueprint.ui.BlueprintMoveCopyController.BlueprintCopyMode;
import simkit.blueprint.ui.BlueprintMoveCopyController.MoveCopyRay;
import simkit.blueprint.ui.BlueprintPatternDraft.PatternGhost;
import simkit.blueprint.ui.BlueprintPatternDraft.PatternKindOption;
import spatialkit.LengthUnit;
import spatialkit.SpatialInference3D;
import spatialkit.SpatialInference3D.SnapFeature;
import spatialkit.Vec3;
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

private typedef BoundsMm = {
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
}

private typedef DimensionCandidate = {
  final param:AssemblyParameterState;
  final value:Float;
  final min:Float;
  final max:Float;
  final dimension:String;
  final isInt:Bool;
  final axisIndex:Int;
  final fallbackAxes:Array<Int>;
  final priority:Int;
  final order:Int;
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
  static inline final DIMENSION_HIT_RADIUS_PX:Float = 14.0;
  static inline final HANDLE_SCREEN_PX:Float = 78.0;
  static inline final MIN_HANDLE_LENGTH_M:Float = 0.045;
  static inline final MAX_HANDLE_LENGTH_M:Float = 0.45;

  final surface = DrawingSurface();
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
      final isCurrent:() -> Bool, final clock:() -> Float = Clock.unixTime) {}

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

  /**
   * Compute up to 3 orthogonal 3D parametric dimension handles (`X`, `Y`, `Z`) on the outer faces
   * of the currently selected blueprint occurrence using its resolved world `BlueprintPose` and
   * compiled (or live Manifold preview) bounds.
   */
  public function dimensionHandles(camera:PerspectiveCamera, width:Float, height:Float):Array<DimensionHandle3D> {
    if (!isCurrent() || blueprint.closed) return [];
    final assembly = blueprint.evaluated();
    if (assembly == null) return [];

    final selectedTarget = BlueprintScene.targetId(blueprint, scene.selectedId);
    if (selectedTarget == null) return [];

    var occ:Null<ResolvedOccurrence> = assembly.occurrence(selectedTarget);
    final targetId = selectedTarget;
    if (occ == null) {
      final variant = assembly.variant(selectedTarget);
      if (variant != null) {
        for (candidate in assembly.resolved) {
          if (candidate.variantId == variant.id) {
            occ = candidate;
            break;
          }
        }
      }
    }
    if (occ == null) return [];

    final params = switch blueprint.inspect(targetId) {
      case Ok(list): list;
      case Err(_): return [];
    };

    final assigned = selectAxisParameters(params);
    if (assigned[0] == null && assigned[1] == null && assigned[2] == null) return [];

    final boundsMm = resolveOccurrenceBoundsMm(occ.id);
    final cx = (boundsMm.minX + boundsMm.maxX) * 0.5;
    final cy = (boundsMm.minY + boundsMm.maxY) * 0.5;
    final cz = (boundsMm.minZ + boundsMm.maxZ) * 0.5;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final unitSystem = blueprint.displayUnitSystem;
    final activeKey:Null<String> = if (dragMode is DimensionSlide(drag)) drag.handleKey else null;

    final out:Array<DimensionHandle3D> = [];
    for (axisIndex in 0...3) {
      final chosen = assigned[axisIndex];
      if (chosen == null) continue;

      final localAnchorX = axisIndex == 0 ? boundsMm.maxX : cx;
      final localAnchorY = axisIndex == 1 ? boundsMm.maxY : cy;
      final localAnchorZ = axisIndex == 2 ? boundsMm.maxZ : cz;
      final worldAnchorMm = occ.pose.transformPoint(localAnchorX, localAnchorY, localAnchorZ);
      final anchorWorldM = [worldAnchorMm.x * scale, worldAnchorMm.y * scale, worldAnchorMm.z * scale];

      final localAxisX = axisIndex == 0 ? 1.0 : 0.0;
      final localAxisY = axisIndex == 1 ? 1.0 : 0.0;
      final localAxisZ = axisIndex == 2 ? 1.0 : 0.0;
      final worldVec = occ.pose.transformVector(localAxisX, localAxisY, localAxisZ);
      final axisWorld = normalize3(worldVec.x, worldVec.y, worldVec.z);
      if (axisWorld == null) continue;

      final arrowLenM = handleLengthM(camera, anchorWorldM, height);
      final tipWorldM = [
        anchorWorldM[0] + axisWorld[0] * arrowLenM,
        anchorWorldM[1] + axisWorld[1] * arrowLenM,
        anchorWorldM[2] + axisWorld[2] * arrowLenM
      ];

      final range = chosen.max - chosen.min;
      final step = if (chosen.isInt) 1.0 else if (range >= 50.0) 1.0 else if (range >= 10.0) 0.5 else Math.max(0.1,
        range / 100.0);
      final handleKey = dimensionKey(occ.id, chosen.param.spec.name);
      final dimForFormat = chosen.dimension != "" ? chosen.dimension : "length";
      final formatted = BlueprintQuantityInput.formatQuantity(chosen.value, dimForFormat, unitSystem, "mm", true);

      out.push({
        key: handleKey,
        targetId: targetId,
        occurrenceId: occ.id,
        paramName: chosen.param.spec.name,
        axisIndex: axisIndex,
        axisWorld: axisWorld,
        anchorWorldM: anchorWorldM,
        tipWorldM: tipWorldM,
        value: chosen.value,
        min: chosen.min,
        max: chosen.max,
        step: step,
        dimension: chosen.dimension,
        isInt: chosen.isInt,
        formattedValue: formatted,
        isHovered: hoveredDimensionKey == handleKey,
        isActive: activeKey == handleKey
      });
    }
    return out;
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
    final hit = hitDimensionHandle(camera, width, height, x, y);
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
    surface.beginPaint();
    if (blueprint.inContextEdit.active) {
      paintInContextEdit(canvas, fonts, camera, width, height);
      return;
    }
    paintIntegrityOverlay(canvas, fonts, camera, width, height);
    paintJointGizmos(canvas, fonts, camera, width, height);
    final pattern = patternDraft();
    if (pattern != null) {
      paintPatternGhosts(pattern, canvas, fonts, camera, width, height);
      final cue = copy != null && copy.draft == pattern ? copy.controller.inference : null;
      if (cue != null) ViewportInferenceOverlay.paint(canvas, surface, fonts, camera, width, height, cue);
    }
    else if (blueprint.mateTool.active) paintPortMarkers(canvas, fonts, camera, width, height);
    else paintDimensionHandles(canvas, fonts, camera, width, height);
    if (blueprint.fastPreviewActive)
      ViewportHandleGizmo.paintFastPreviewHud(canvas, surface, fonts, width, height, activeDragReadout());
    paintJointClashHud(canvas, fonts, width, height);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    // A drag would move the source out from under its previewed copies.
    if (!isCurrent() || blueprint.closed || patternDraft() != null) return false;
    if (blueprint.inContextEdit.active) {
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

    final dimHandle = hitDimensionHandle(camera, width, height, x, y);
    if (dimHandle != null) {
      final startCoordMm = projectPointerToAxisMm(camera, width, height, dimHandle.anchorWorldM, dimHandle.axisWorld, x,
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

    final pickedOcc = pickOccurrenceAtRay(origin, dir);
    if (pickedOcc != null
      && startConstrainedSlide(pickedOcc.occurrenceId, pickedOcc.hitWorldM, camera, width, height, x, y)) {
      return true;
    }
    // A grounded or unjointed component cannot be dragged, but once selected it can still be copied.
    final fixed = pickOccurrenceAtRay(origin, dir, true);
    if (fixed == null || fixed.occurrenceId != BlueprintScene.targetId(blueprint, scene.selectedId)) return false;
    dragMode = CopyPress;
    return true;
  }

  /** Double-click: edit the part of the component under the ray in context. */
  function editUnder(rayOrigin:Array<Float>, rayDir:Array<Float>):Bool {
    // The first click selected the component the scene shows there; bounding boxes alone could name one behind it.
    final selected = BlueprintScene.targetId(blueprint, scene.selectedId);
    final chosen = selected == null ? null : blueprint.occurrence(selected);
    final id = chosen != null && intersectOccurrenceRay(chosen, rayOrigin, rayDir) != null ? chosen.id
      : pickOccurrenceAtRay(rayOrigin, rayDir, true)?.occurrenceId;
    return id != null && blueprint.inContextEdit.enter(id, scene).isOk();
  }

  /**
   * Keys of the part edited in context: `Esc` keeps the edit and returns to the assembly, `Shift+Esc` drops it, and
   * `Ctrl+Z` / `Ctrl+Shift+Z` step through its own history. False leaves the key to the viewport.
   */
  public function inContextKey(key:UiKey, modifiers:UiModifier):Bool {
    final edit = blueprint.inContextEdit;
    if (!edit.active || !isCurrent()) return false;
    final shift = modifiers.contains(UiModifier.Shift);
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
      final hit = pickOccurrenceAtRay([origin.x, origin.y, origin.z], [direction.x, direction.y, direction.z], true);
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
    final corners = boundsCornersM(source);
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
        for (other in assembly.resolved) if (other.id != source.id) for (feature in snapFeatures(other)) feature
      ],
      lengthUnit: assembly.lengthUnit
    }, joint != null || BlueprintCopyMode.active(scene)?.rotate == true, axis), source.id, at);
    copy = started;
    dragMode = CopySlide(started);
    copyRevision++;
    return true;
  }

  /** Corner `i` takes the maximum along local X, Y and Z for bits 1, 2 and 4. */
  function boundsCornersM(occurrence:ResolvedOccurrence):Array<Vec3> {
    final bounds = resolveOccurrenceBoundsMm(occurrence.id);
    return [for (i in 0...8) {
      final p = occurrence.pose.transformPoint(i & 1 != 0 ? bounds.maxX : bounds.minX,
        i & 2 != 0 ? bounds.maxY : bounds.minY, i & 4 != 0 ? bounds.maxZ : bounds.minZ);
      Vec3(p.x, p.y, p.z).scale(CadSceneGeometry.METRES_PER_MILLIMETRE);
    }];
  }

  /** Corners, edges and edge midpoints of a component's bounding box, read once per gesture. */
  function snapFeatures(occurrence:ResolvedOccurrence):Array<SnapFeature> {
    final corners = boundsCornersM(occurrence);
    final out:Array<SnapFeature> = [for (corner in corners) Vertex(corner)];
    for (i in 0...8) {
      for (bit in [1, 2, 4]) {
        if (i & bit != 0) continue;
        final a = corners[i];
        final b = corners[i | bit];
        out.push(EdgeSegment(a, b));
        out.push(EdgeMidpoint(a.lerp(b, 0.5), a, b));
      }
    }
    return out;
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
      active.draft = switch BlueprintPatternDraft.begin(scene, blueprint, active.sourceId) {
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
    final hit = intersectOccurrenceRay(occ, origin, dir);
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
    if (BlueprintCopyMode.disable(scene) || BlueprintPaintMode.disable(scene)) return true;
    if (blueprint.mateTool.active) {
      blueprint.mateTool.cancel();
      return true;
    }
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
    surface.dispose();
  }

  /** The edited part's bounds and axes in its place, with the inference of a face being pulled. */
  function paintInContextEdit(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final edit = blueprint.inContextEdit;
    final id = edit.occurrenceId;
    if (id == null) return;
    final bounds = resolveOccurrenceBoundsMm(id);
    final size = Vec3(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY, bounds.maxZ - bounds.minZ).length();
    final frame = PathBuilder();
    addBoxEdges(frame, BlueprintPose.fromTransform3(edit.worldPose), bounds, camera, width, height);
    canvas.strokeTransient(frame.build(), Color.rgba(0.24, 0.78, 0.98, 0.45), 1.2);
    final from = edit.worldMetres(Vec3.zero());
    for (axis in 0...3) {
      final to = edit.worldMetres(SpatialInference3D.worldAxis(axis).scale(size * 0.3));
      final seg = camera.projectSegment({
        x0: from.x,
        y0: from.y,
        z0: from.z,
        x1: to.x,
        y1: to.y,
        z1: to.z
      }, width, height);
      if (seg == null) continue;
      canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
        axisColor(axis, false), 2.0);
    }
    if (!edit.isPulling()) return;
    final cue = edit.pullInference();
    if (cue != null) ViewportInferenceOverlay.paintDrag(canvas, surface, fonts, camera, width, height, cue);
    ViewportHandleGizmo.paintFastPreviewHud(canvas, surface, fonts, width, height, edit.pullText());
  }

  /** Each instance's bounding box as wire edges, joined to the source's own frame and bounds. */
  function paintPatternGhosts(draft:BlueprintPatternDraft, canvas:Canvas, fonts:Null<FontCollection>,
      camera:PerspectiveCamera, width:Float, height:Float):Void {
    final ghosts = draft.ghosts();
    if (ghosts.length == 0) return;
    final bounds = resolveOccurrenceBoundsMm(draft.sourceId);
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final color = Color.rgba(0.24, 0.78, 0.98, 0.90);
    final path = PathBuilder();
    for (ghost in ghosts) addBoxEdges(path, ghost.pose, bounds, camera, width, height);
    canvas.strokeTransient(path.build(), color, 1.8);
    final last = ghosts[ghosts.length - 1].pose;
    final at = camera.project(last.ox * scale, last.oy * scale, last.oz * scale, width, height);
    if (at == null) return;
    ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
      cx: at.x,
      cy: at.y + 20.0,
      viewportWidth: width,
      viewportHeight: height,
      text: draft.message == "" && draft.cue != "" && copy != null ? copy.controller.headline() : draft.summary(),
      bgColor: Color.rgba(0.12, 0.15, 0.20, 0.86),
      borderColor: color
    });
  }

  /** Append the twelve projected edges of `bounds` (mm) placed at `pose`. */
  static function addBoxEdges(path:PathBuilder, pose:BlueprintPose, bounds:BoundsMm, camera:PerspectiveCamera,
      width:Float, height:Float):Void {
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    // Corner `i` takes the maximum along X, Y and Z for bits 1, 2 and 4.
    final corners = [
      for (i in 0...8) pose.transformPoint(i & 1 != 0 ? bounds.maxX : bounds.minX,
        i & 2 != 0 ? bounds.maxY : bounds.minY, i & 4 != 0 ? bounds.maxZ : bounds.minZ)
    ];
    for (i in 0...8) {
      for (bit in [1, 2, 4]) {
        if (i & bit != 0) continue;
        final a = corners[i];
        final b = corners[i | bit];
        final seg = camera.projectSegment({
          x0: a.x * scale,
          y0: a.y * scale,
          z0: a.z * scale,
          x1: b.x * scale,
          y1: b.y * scale,
          z1: b.z * scale
        }, width, height);
        if (seg != null) path.moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y);
      }
    }
  }

  function updateDimensionDrag(drag:ActiveDimensionDrag, dx:Float, dy:Float):Void {
    var deltaMm:Null<Float> = null;
    if (drag.startCoordMm != null) {
      final nextCoord = projectPointerToAxisMm(drag.camera, drag.width, drag.height, drag.anchorWorldM, drag.axisWorld,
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

  function hitDimensionHandle(camera:PerspectiveCamera, width:Float, height:Float, x:Float,
      y:Float):Null<DimensionHandle3D> {
    final handles = dimensionHandles(camera, width, height);
    var best:Null<DimensionHandle3D> = null;
    var bestDist = DIMENSION_HIT_RADIUS_PX;
    for (handle in handles) {
      final p0 = camera.project(handle.anchorWorldM[0], handle.anchorWorldM[1], handle.anchorWorldM[2], width, height);
      final p1 = camera.project(handle.tipWorldM[0], handle.tipWorldM[1], handle.tipWorldM[2], width, height);
      if (p0 == null || p1 == null) continue;
      final segDist = pointToSegmentDistance(x, y, p0, p1);
      final tipDx = x - p1.x;
      final tipDy = y - p1.y;
      final tipDist = Math.sqrt(tipDx * tipDx + tipDy * tipDy) * 0.85;
      final score = Math.min(segDist, tipDist);
      if (score <= bestDist) {
        bestDist = score;
        best = handle;
      }
    }
    return best;
  }

  function paintDimensionHandles(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final handles = dimensionHandles(camera, width, height);
    if (handles.length == 0) return;

    final pillBg = Color.rgba(0.08, 0.11, 0.17, 0.88);
    final haloColor = Color.rgba(1.0, 1.0, 1.0, 0.35);

    for (handle in handles) {
      final p0 = camera.project(handle.anchorWorldM[0], handle.anchorWorldM[1], handle.anchorWorldM[2], width, height);
      final p1 = camera.project(handle.tipWorldM[0], handle.tipWorldM[1], handle.tipWorldM[2], width, height);
      if (p0 == null || p1 == null) continue;

      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (len < 6.0) continue;

      final ux = dx / len;
      final uy = dy / len;
      final emphasized = handle.isActive || handle.isHovered;
      final color = axisColor(handle.axisIndex, emphasized);

      ViewportHandleGizmo.paintArrow(canvas, p0.x, p0.y, p1.x, p1.y, {
        color: color,
        emphasized: emphasized,
        haloColor: haloColor,
        whiteRingDot: true
      });

      final labelText = '${handle.paramName}: ${handle.formattedValue}';
      final pillW = Math.max(82.0, Math.min(210.0, 18.0 + labelText.codePointCount() * 6.8));
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: p1.x + ux * (pillW * 0.5 + 10.0),
        cy: p1.y + uy * 16.0,
        viewportWidth: width,
        viewportHeight: height,
        text: labelText,
        bgColor: pillBg,
        borderColor: emphasized ? color : null,
        minWidth: 82.0,
        maxWidth: 210.0
      });
    }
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

  function resolveOccurrenceBoundsMm(occId:String):BoundsMm {
    final preview = blueprint.previewMesh(occId);
    if (preview != null) {
      final b = preview.bounds;
      final lo = b.get_min();
      final hi = b.get_max();
      return {
        minX: lo.get_x(),
        minY: lo.get_y(),
        minZ: lo.get_z(),
        maxX: hi.get_x(),
        maxY: hi.get_y(),
        maxZ: hi.get_z()
      };
    }
    final compiled = blueprint.compiled(occId);
    if (compiled != null) {
      final b = compiled.part.shape.bounds();
      final lo = b.get_min();
      final hi = b.get_max();
      return {
        minX: lo.get_x(),
        minY: lo.get_y(),
        minZ: lo.get_z(),
        maxX: hi.get_x(),
        maxY: hi.get_y(),
        maxZ: hi.get_z()
      };
    }
    return {minX: -50.0, minY: -50.0, minZ: 0.0, maxX: 50.0, maxY: 50.0, maxZ: 100.0};
  }

  static function selectAxisParameters(params:Array<AssemblyParameterState>):Array<Null<DimensionCandidate>> {
    final candidates:Array<DimensionCandidate> = [];
    for (i in 0...params.length) {
      final param = params[i];
      if (!param.control.enabled || param.formula) continue;
      if (param.control.hints.choices.length > 0) continue;
      if (param.spec.type == "Bool" || param.value.match(Boolean(_))) continue;

      final currentNum:Null<Float> = switch param.value {
        case Number(n, _): n;
        default: null;
      };
      final min = param.control.hints.minimum;
      final max = param.control.hints.maximum;
      if (currentNum == null || min == null || max == null || !Math.isFinite(currentNum) || !Math.isFinite(min)
        || !Math.isFinite(max) || max <= min) {
        continue;
      }

      final dim = BlueprintQuantityInput.dimensionOfParam(param) ?? "";
      if (dim != "" && dim != "length") continue;

      final classified = classifyDimensionAxis(param.spec.name);
      if (classified == null) continue;
      final isInt = param.spec.type == "Int" || param.spec.type == "Null<Int>";
      candidates.push({
        param: param,
        value: currentNum,
        min: min,
        max: max,
        dimension: dim,
        isInt: isInt,
        axisIndex: classified.axisIndex,
        fallbackAxes: classified.fallbackAxes,
        priority: classified.priority,
        order: i
      });
    }

    final slots:Array<Null<DimensionCandidate>> = [null, null, null];
    // Pass 1: assign direct axis matches (priority 0 & 1), preferring higher priority then declaration order.
    for (cand in candidates) {
      if (cand.axisIndex < 0 || cand.axisIndex > 2) continue;
      final existing = slots[cand.axisIndex];
      if (existing == null || cand.priority < existing.priority
        || (cand.priority == existing.priority && cand.order < existing.order)) {
        slots[cand.axisIndex] = cand;
      }
    }
    // Pass 2: assign fallback dimension parameters (stroke / travel / radius / diameter) into remaining free slots.
    for (cand in candidates) {
      if (cand.axisIndex >= 0) continue;
      for (axis in cand.fallbackAxes) {
        if (slots[axis] == null) {
          slots[axis] = cand;
          break;
        }
      }
    }
    return slots;
  }

  static function classifyDimensionAxis(paramName:String):Null<{
    axisIndex:Int,
    fallbackAxes:Array<Int>,
    priority:Int
  }> {
    var name = paramName.trim().toLowerCase();
    if (name == "") return null;
    if (name != "_mm" && name.endsWith("_mm")) name = name.removeSuffix("_mm");
    else if (name != "mm" && name.endsWith("mm")) name = name.removeSuffix("mm");

    // Exact / strong suffix axis matches (priority 0).
    if (name == "width" || name == "length" || name == "span" || name == "x" || name == "len" || name == "w"
      || name == "size_x" || name == "sizex" || name == "travel_x" || name == "travelx"
      || name.endsWith("_width") || name.endsWith("_length") || name.endsWith("_span") || name.endsWith("_len")
      || name.endsWith("_w") || name.endsWith("_x")) {
      return {axisIndex: 0, fallbackAxes: [], priority: 0};
    }
    if (name == "depth" || name == "y" || name == "d" || name == "size_y" || name == "sizey"
      || name == "travel_y" || name == "travely"
      || name.endsWith("_depth") || name.endsWith("_d") || name.endsWith("_y")) {
      return {axisIndex: 1, fallbackAxes: [], priority: 0};
    }
    if (name == "height" || name == "thickness" || name == "z" || name == "h" || name == "t"
      || name == "size_z" || name == "sizez" || name == "travel_z" || name == "travelz"
      || name.endsWith("_height") || name.endsWith("_thickness") || name.endsWith("_h") || name.endsWith("_t")
      || name.endsWith("_z")) {
      return {axisIndex: 2, fallbackAxes: [], priority: 0};
    }

    // Substring axis matches (priority 1).
    if (name.contains("width") || name.contains("length")) {
      return {axisIndex: 0, fallbackAxes: [], priority: 1};
    }
    if (name.contains("depth")) {
      return {axisIndex: 1, fallbackAxes: [], priority: 1};
    }
    if (name.contains("height") || name.contains("thickness")) {
      return {axisIndex: 2, fallbackAxes: [], priority: 1};
    }

    // Fallback bounded linear/radial dimension parameters (priority 2).
    if (name == "stroke" || name == "travel" || name == "reach" || name == "extension"
      || name.contains("stroke") || name.contains("travel")) {
      return {axisIndex: -1, fallbackAxes: [0, 2, 1], priority: 2};
    }
    if (name == "radius" || name == "diameter" || name == "bore" || name == "od"
      || name.contains("radius") || name.contains("diameter")) {
      return {axisIndex: -1, fallbackAxes: [0, 1, 2], priority: 2};
    }
    return null;
  }

  static function handleLengthM(camera:PerspectiveCamera, anchorWorldM:Array<Float>, height:Float):Float {
    final eye = camera.eyePosition();
    final back = camera.viewDirection();
    final depth = (eye[0] - anchorWorldM[0]) * back[0] + (eye[1] - anchorWorldM[1]) * back[1]
      + (eye[2] - anchorWorldM[2]) * back[2];
    final effectiveDepth = camera.orthographic ? camera.distance : Math.max(0.05, depth);
    final pxSize = camera.pixelSizeAt(effectiveDepth, Math.max(1.0, height));
    final scaled = pxSize * HANDLE_SCREEN_PX;
    if (!Math.isFinite(scaled) || scaled <= 0.0) return Math.max(MIN_HANDLE_LENGTH_M, camera.distance * 0.08);
    return Math.max(MIN_HANDLE_LENGTH_M, Math.min(MAX_HANDLE_LENGTH_M, scaled));
  }

  static function projectPointerToAxisMm(camera:PerspectiveCamera, width:Float, height:Float,
      anchorWorldM:Array<Float>, axisWorld:Array<Float>, x:Float, y:Float):Null<Float> {
    final ray = camera.screenRay(x, y, width, height);
    final ox = ray.originX - anchorWorldM[0];
    final oy = ray.originY - anchorWorldM[1];
    final oz = ray.originZ - anchorWorldM[2];
    final slope = ray.directionX * axisWorld[0] + ray.directionY * axisWorld[1] + ray.directionZ * axisWorld[2];
    final denom = 1.0 - slope * slope;
    if (denom < 1e-4) return null;
    final oa = ox * axisWorld[0] + oy * axisWorld[1] + oz * axisWorld[2];
    final od = ox * ray.directionX + oy * ray.directionY + oz * ray.directionZ;
    final alongM = (oa - slope * od) / denom;
    final rayT = alongM * slope - od;
    if (rayT < 0.0 || !Math.isFinite(alongM)) return null;
    return alongM * 1000.0;
  }

  static function pointToSegmentDistance(x:Float, y:Float, a:PerspectiveScreenPoint,
      b:PerspectiveScreenPoint):Float
    return ViewportHandleGizmo.pointToSegmentDistance(x, y, a.x, a.y, b.x, b.y);

  static function axisColor(axisIndex:Int, emphasized:Bool):Color {
    return switch axisIndex {
      case 0: emphasized ? Color.rgba(1.0, 0.36, 0.32, 1.0) : Color.rgba(0.90, 0.22, 0.24, 0.96);
      case 1: emphasized ? Color.rgba(0.22, 0.88, 0.48, 1.0) : Color.rgba(0.10, 0.70, 0.36, 0.96);
      default: emphasized ? Color.rgba(0.36, 0.68, 1.0, 1.0) : Color.rgba(0.16, 0.50, 0.95, 0.96);
    };
  }

  static function dimensionKey(occId:String, paramName:String):String return occId + ":" + paramName;

  static function normalize3(x:Float, y:Float, z:Float):Null<Array<Float>> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final len = Math.sqrt(x * x + y * y + z * z);
    if (len <= 1e-12) return null;
    return [x / len, y / len, z / len];
  }

  function paintPortMarkers(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final arrowLen = Math.max(0.025, camera.distance * 0.04);
    for (marker in blueprint.mateTool.portMarkers()) {
      paintOnePortMarker(canvas, fonts, camera, width, height, marker, arrowLen);
    }
  }

  function paintOnePortMarker(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, marker:PortMarker3D, arrowLen:Float):Void {
    final at = camera.project(marker.origin[0], marker.origin[1], marker.origin[2], width, height);
    if (at == null) return;
    final color = switch marker.role {
      case Source: Color.rgba(0.05, 0.72, 0.88, 1.0);
      case CompatibleTarget: Color.rgba(0.14, 0.78, 0.36, 1.0);
      case Incompatible: Color.rgba(0.55, 0.58, 0.64, 0.45);
      case Available: Color.rgba(0.18, 0.52, 0.95, 0.95);
    };
    final tip = camera.project(marker.origin[0] + marker.axisZ[0] * arrowLen,
      marker.origin[1] + marker.axisZ[1] * arrowLen, marker.origin[2] + marker.axisZ[2] * arrowLen, width, height);
    if (tip != null) {
      final line = PathBuilder().moveTo(at.x, at.y).lineTo(tip.x, tip.y).build();
      canvas.strokeTransient(line, color, marker.role == Source ? 3.0 : 2.0);
    }
    final radius = marker.role == Source ? 6.0 : 4.5;
    canvas.fillRoundedRect(Rect(at.x - radius, at.y - radius, radius * 2.0, radius * 2.0), radius, color);
    if (marker.role != Incompatible) {
      surface.label(canvas, fonts, marker.ref, {
        cx: at.x + 8.0,
        cy: at.y - 10.0,
        max: 180.0,
        color: Color.rgba(0.95, 0.97, 1.0, 1.0),
        size: 11.0
      });
    }
  }

  function paintJointGizmos(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (handle in blueprint.jointGizmo.gizmoHandles()) {
      paintOneJointHandle(canvas, fonts, camera, width, height, handle);
    }
  }

  function paintOneJointHandle(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, handle:JointGizmoHandle):Void {
    final isClashing = blueprint.integrityOverlay.stateForOccurrence(handle.toOccurrence)?.kind
      == IntegrityIssueKind.Clash;
    final color = if (isClashing) {
      Color.rgba(0.96, 0.22, 0.20, 1.0);
    } else if (handle.isActive) {
      handle.isInferred ? Color.rgba(0.14, 0.92, 0.90, 1.0) : Color.rgba(1.0, 0.58, 0.08, 1.0);
    } else if (handle.isInferred) {
      Color.rgba(0.08, 0.80, 0.78, 0.94);
    } else {
      Color.rgba(0.94, 0.48, 0.10, 0.9);
    };
    if (handle.kind == "prismatic") {
      final seg = camera.projectSegment({
        x0: handle.trackStart[0],
        y0: handle.trackStart[1],
        z0: handle.trackStart[2],
        x1: handle.trackEnd[0],
        y1: handle.trackEnd[1],
        z1: handle.trackEnd[2]
      }, width, height);
      if (seg != null) {
        final track = PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build();
        canvas.strokeTransient(track, color, handle.isActive ? 4.0 : 2.5);
      }
      final grip = camera.project(handle.handlePosition[0], handle.handlePosition[1], handle.handlePosition[2],
        width, height);
      if (grip != null) {
        canvas.fillRoundedRect(Rect(grip.x - 5.0, grip.y - 5.0, 10.0, 10.0), 5.0, color);
        if (handle.isActive) {
          final text = '${handle.label}: ${handle.previewValue.roundTo(1)} ${handle.unit}';
          surface.label(canvas, fonts, text, {
            cx: grip.x + 10.0,
            cy: grip.y - 12.0,
            max: 190.0,
            color: Color.rgba(1.0, 1.0, 1.0, 1.0),
            size: 12.0
          });
        }
      }
      return;
    }

    final ring = PathBuilder();
    var started = false;
    final r = handle.ringRadiusM;
    for (i in 0...37) {
      final angle = i * Math.PI / 18.0;
      final ca = Math.cos(angle) * r;
      final sa = Math.sin(angle) * r;
      final px = handle.pivot[0] + handle.tangentU[0] * ca + handle.tangentV[0] * sa;
      final py = handle.pivot[1] + handle.tangentU[1] * ca + handle.tangentV[1] * sa;
      final pz = handle.pivot[2] + handle.tangentU[2] * ca + handle.tangentV[2] * sa;
      final pt = camera.project(px, py, pz, width, height);
      if (pt == null) {
        started = false;
        continue;
      }
      if (!started) {
        ring.moveTo(pt.x, pt.y);
        started = true;
      } else {
        ring.lineTo(pt.x, pt.y);
      }
    }
    if (started) canvas.strokeTransient(ring.build(), color, handle.isActive ? 4.0 : 2.5);
    final pivotPt = camera.project(handle.pivot[0], handle.pivot[1], handle.pivot[2], width, height);
    if (pivotPt != null && handle.isActive) {
      final text = '${handle.label}: ${handle.previewValue.roundTo(1)} ${handle.unit}';
      surface.label(canvas, fonts, text, {
        cx: pivotPt.x + 10.0,
        cy: pivotPt.y - 12.0,
        max: 190.0,
        color: Color.rgba(1.0, 1.0, 1.0, 1.0),
        size: 12.0
      });
    }
  }

  function paintIntegrityOverlay(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final overlay = blueprint.integrityOverlay;
    if (!overlay.enabled) return;

    if (overlay.active) {
      final clashColor = Color.rgba(0.95, 0.20, 0.18, 0.95);
      for (clash in overlay.clashPairs) {
        final seg = camera.projectSegment({
          x0: clash.pointA[0],
          y0: clash.pointA[1],
          z0: clash.pointA[2],
          x1: clash.pointB[0],
          y1: clash.pointB[1],
          z1: clash.pointB[2]
        }, width, height);
        if (seg == null) continue;
        canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
          clashColor, 2.5);
        canvas.fillRect(Rect(seg[0].x - 3.0, seg[0].y - 3.0, 6.0, 6.0), clashColor);
        canvas.fillRect(Rect(seg[1].x - 3.0, seg[1].y - 3.0, 6.0, 6.0), clashColor);
      }

      final gapColor = Color.rgba(0.98, 0.66, 0.16, 0.95);
      for (link in overlay.floatingMateLinks) {
        final seg = camera.projectSegment({
          x0: link.fromPoint[0],
          y0: link.fromPoint[1],
          z0: link.fromPoint[2],
          x1: link.toPoint[0],
          y1: link.toPoint[1],
          z1: link.toPoint[2]
        }, width, height);
        if (seg == null) continue;
        canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
          gapColor, 2.5);
        canvas.fillRect(Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), gapColor);
        canvas.fillRect(Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), gapColor);
        final midX = (seg[0].x + seg[1].x) * 0.5;
        final midY = (seg[0].y + seg[1].y) * 0.5;
        final gapText = '${link.gapMm.roundTo(1)} mm gap';
        surface.label(canvas, fonts, gapText, {
          cx: midX + 6.0,
          cy: midY - 10.0,
          max: 120.0,
          color: gapColor,
          size: 11.0
        });
      }

      for (pair in overlay.dragInterferencePairs) {
        final isCollision = pair.kind == DragInterferenceKind.Collision;
        final pairColor = isCollision ? clashColor : gapColor;
        final seg = camera.projectSegment({
          x0: pair.pointA[0],
          y0: pair.pointA[1],
          z0: pair.pointA[2],
          x1: pair.pointB[0],
          y1: pair.pointB[1],
          z1: pair.pointB[2]
        }, width, height);
        if (seg == null) continue;
        canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
          pairColor, isCollision ? 3.2 : 2.4);
        canvas.fillRect(Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), pairColor);
        canvas.fillRect(Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), pairColor);
        final midX = (seg[0].x + seg[1].x) * 0.5;
        final midY = (seg[0].y + seg[1].y) * 0.5;
        final label = isCollision ? 'Collision (${(-pair.distanceMm).roundTo(1)} mm)'
          : 'Clearance (${pair.distanceMm.roundTo(1)} mm)';
        surface.label(canvas, fonts, label, {
          cx: midX + 6.0,
          cy: midY - 10.0,
          max: 150.0,
          color: pairColor,
          size: 11.0
        });
      }
    }

    if (!overlay.hasConstraintOverlays()) return;

    for (dof in overlay.inferredDofVisuals) {
      paintInferredDofVisual(canvas, fonts, camera, width, height, dof);
    }
    for (arc in overlay.couplingArcs) {
      paintCouplingArcVisual(canvas, fonts, camera, width, height, arc);
    }
    for (item in overlay.impliedMateVisuals) {
      paintMateHealthVisual(canvas, fonts, camera, width, height, item);
    }
    for (item in overlay.conflictingMateVisuals) {
      paintMateHealthVisual(canvas, fonts, camera, width, height, item);
    }
    for (item in overlay.previewMateVisuals) {
      paintMateHealthVisual(canvas, fonts, camera, width, height, item);
    }
  }

  function paintInferredDofVisual(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, dof:InferredDofVisual):Void {
    final teal = Color.rgba(dof.colorRgb[0], dof.colorRgb[1], dof.colorRgb[2], 0.95);
    final arrowHalfM = Math.max(0.035, Math.min(0.12, camera.distance * 0.055));
    final tipPos = [
      dof.pivotM[0] + dof.axis[0] * arrowHalfM,
      dof.pivotM[1] + dof.axis[1] * arrowHalfM,
      dof.pivotM[2] + dof.axis[2] * arrowHalfM
    ];
    final tipNeg = [
      dof.pivotM[0] - dof.axis[0] * arrowHalfM,
      dof.pivotM[1] - dof.axis[1] * arrowHalfM,
      dof.pivotM[2] - dof.axis[2] * arrowHalfM
    ];
    final pCenter = camera.project(dof.pivotM[0], dof.pivotM[1], dof.pivotM[2], width, height);
    final pPos = camera.project(tipPos[0], tipPos[1], tipPos[2], width, height);
    final pNeg = camera.project(tipNeg[0], tipNeg[1], tipNeg[2], width, height);
    if (pCenter != null && pPos != null) {
      ViewportHandleGizmo.paintArrow(canvas, pCenter.x, pCenter.y, pPos.x, pPos.y, {
        color: teal,
        emphasized: false,
        whiteRingDot: false
      });
    }
    if (dof.kind == "prismatic" && pCenter != null && pNeg != null) {
      ViewportHandleGizmo.paintArrow(canvas, pCenter.x, pCenter.y, pNeg.x, pNeg.y, {
        color: teal,
        emphasized: false,
        whiteRingDot: false
      });
    }
    if (pPos != null) {
      final tag = dof.kind == "prismatic" ? 'DOF: ${dof.childOccurrence} Slide' : 'DOF: ${dof.childOccurrence} Spin';
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: pPos.x + 28.0,
        cy: pPos.y - 12.0,
        viewportWidth: width,
        viewportHeight: height,
        text: tag,
        bgColor: Color.rgba(0.05, 0.16, 0.18, 0.88),
        borderColor: teal,
        minWidth: 74.0,
        maxWidth: 180.0
      });
    }
  }

  function paintCouplingArcVisual(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, arc:CouplingArcVisual):Void {
    final purple = Color.rgba(arc.colorRgb[0], arc.colorRgb[1], arc.colorRgb[2], 0.95);
    final path = PathBuilder();
    var started = false;
    final steps = 16;
    for (i in 0...(steps + 1)) {
      final t = i / steps;
      final mt = 1.0 - t;
      final wx = mt * mt * arc.driverPointM[0] + 2.0 * mt * t * arc.arcApexM[0] + t * t * arc.drivenPointM[0];
      final wy = mt * mt * arc.driverPointM[1] + 2.0 * mt * t * arc.arcApexM[1] + t * t * arc.drivenPointM[1];
      final wz = mt * mt * arc.driverPointM[2] + 2.0 * mt * t * arc.arcApexM[2] + t * t * arc.drivenPointM[2];
      final pt = camera.project(wx, wy, wz, width, height);
      if (pt == null) {
        started = false;
        continue;
      }
      if (!started) {
        path.moveTo(pt.x, pt.y);
        started = true;
      } else {
        path.lineTo(pt.x, pt.y);
      }
    }
    if (started) canvas.strokeTransient(path.build(), purple, 2.5);
    final p0 = camera.project(arc.driverPointM[0], arc.driverPointM[1], arc.driverPointM[2], width, height);
    final p1 = camera.project(arc.drivenPointM[0], arc.drivenPointM[1], arc.drivenPointM[2], width, height);
    final apexPt = camera.project(arc.arcApexM[0], arc.arcApexM[1], arc.arcApexM[2], width, height);
    if (p0 != null) canvas.fillRoundedRect(Rect(p0.x - 3.5, p0.y - 3.5, 7.0, 7.0), 3.5, purple);
    if (p1 != null) canvas.fillRoundedRect(Rect(p1.x - 3.5, p1.y - 3.5, 7.0, 7.0), 3.5, purple);
    if (apexPt != null) {
      final ratioText = BlueprintQuantityInput.formatNumber(arc.ratio, 2);
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: apexPt.x,
        cy: apexPt.y - 12.0,
        viewportWidth: width,
        viewportHeight: height,
        text: '${arc.label} (${ratioText}x)',
        bgColor: Color.rgba(0.14, 0.08, 0.22, 0.90),
        borderColor: purple,
        minWidth: 74.0,
        maxWidth: 190.0
      });
    }
  }

  function paintMateHealthVisual(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, item:MateHealthVisual):Void {
    final color = Color.rgba(item.colorRgb[0], item.colorRgb[1], item.colorRgb[2], 0.96);
    final seg = camera.projectSegment({
      x0: item.fromPointM[0],
      y0: item.fromPointM[1],
      z0: item.fromPointM[2],
      x1: item.toPointM[0],
      y1: item.toPointM[1],
      z1: item.toPointM[2]
    }, width, height);
    if (seg != null) {
      canvas.strokeTransient(PathBuilder().moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y).build(),
        color, item.health == MateHealthKind.Conflicting ? 3.2 : 2.4);
      canvas.fillRoundedRect(Rect(seg[0].x - 3.5, seg[0].y - 3.5, 7.0, 7.0), 3.5, color);
      canvas.fillRoundedRect(Rect(seg[1].x - 3.5, seg[1].y - 3.5, 7.0, 7.0), 3.5, color);
    }
    final midPt = camera.project(item.midpointM[0], item.midpointM[1], item.midpointM[2], width, height);
    if (midPt != null) {
      final bg = item.health == MateHealthKind.Conflicting
        ? Color.rgba(0.26, 0.06, 0.06, 0.94)
        : Color.rgba(0.22, 0.15, 0.04, 0.92);
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: midPt.x,
        cy: midPt.y - 14.0,
        viewportWidth: width,
        viewportHeight: height,
        text: item.label,
        bgColor: bg,
        borderColor: color,
        minWidth: 80.0,
        maxWidth: 200.0
      });
    }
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
        final normal = normalize3(viewDir[0], viewDir[1], viewDir[2]) ?? [0.0, 0.0, 1.0];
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

  function pickOccurrenceAtRay(rayOrigin:Array<Float>, rayDir:Array<Float>, withGrounded:Bool = false):Null<{
    occurrenceId:String,
    hitWorldM:Array<Float>,
    distance:Float
  }> {
    final assembly = blueprint.evaluated();
    if (assembly == null) return null;
    var best:Null<{occurrenceId:String, hitWorldM:Array<Float>, distance:Float}> = null;
    for (occ in assembly.resolved) {
      if (occ.grounded == true && !withGrounded) continue;
      final hit = intersectOccurrenceRay(occ, rayOrigin, rayDir);
      if (hit == null) continue;
      if (best == null || hit.distance < best.distance) {
        best = {
          occurrenceId: occ.id,
          hitWorldM: hit.hitWorldM,
          distance: hit.distance
        };
      }
    }
    return best;
  }

  function intersectOccurrenceRay(occ:ResolvedOccurrence, rayOrigin:Array<Float>, rayDir:Array<Float>):Null<{
    hitWorldM:Array<Float>,
    distance:Float
  }> {
    final assembly = blueprint.evaluated();
    if (assembly == null) return null;
    final scale = LengthUnit.metresPerUnit(assembly.lengthUnit);
    final inv = occ.pose.toTransform3().inverse();

    // Transform world ray (metres -> assembly units -> local part space).
    final oLocal = inv.transformPoint(rayOrigin[0] / scale, rayOrigin[1] / scale, rayOrigin[2] / scale);
    final dLocal = inv.transformVector(rayDir[0], rayDir[1], rayDir[2]);

    final b = resolveOccurrenceBoundsMm(occ.id);
    var tMin = 0.0;
    var tMax = Math.POSITIVE_INFINITY;

    final origins = [oLocal.x, oLocal.y, oLocal.z];
    final dirs = [dLocal.x, dLocal.y, dLocal.z];
    final mins = [b.minX, b.minY, b.minZ];
    final maxs = [b.maxX, b.maxY, b.maxZ];

    for (axis in 0...3) {
      final d = dirs[axis];
      final o = origins[axis];
      if (Math.abs(d) <= 1e-9) {
        if (o < mins[axis] || o > maxs[axis]) return null;
      } else {
        var t0 = (mins[axis] - o) / d;
        var t1 = (maxs[axis] - o) / d;
        if (t0 > t1) {
          final tmp = t0;
          t0 = t1;
          t1 = tmp;
        }
        if (t0 > tMin) tMin = t0;
        if (t1 < tMax) tMax = t1;
        if (tMin > tMax) return null;
      }
    }

    final hitUnits = tMin > 0.0 ? tMin : tMax;
    if (hitUnits < 0.0 || !Math.isFinite(hitUnits)) return null;
    final hitDistM = hitUnits * scale;
    return {
      hitWorldM: [
        rayOrigin[0] + rayDir[0] * hitDistM,
        rayOrigin[1] + rayDir[1] * hitDistM,
        rayOrigin[2] + rayDir[2] * hitDistM
      ],
      distance: hitDistM
    };
  }

  function paintJointClashHud(canvas:Canvas, fonts:Null<FontCollection>, width:Float, height:Float):Void {
    final status = jointClashHudStatus();
    if (status == null) return;
    final bg = status.clashing ? Color.rgba(0.24, 0.05, 0.06, 0.94) : Color.rgba(0.05, 0.19, 0.11, 0.92);
    final accent = status.clashing ? Color.rgba(0.96, 0.24, 0.22, 1.0) : Color.rgba(0.18, 0.84, 0.44, 1.0);
    final textColor = status.clashing ? Color.rgba(1.0, 0.92, 0.92, 1.0) : Color.rgba(0.92, 1.0, 0.95, 1.0);

    final pillW = Math.min(Math.max(88.0, width - 32.0), Math.max(92.0, 34.0 + status.text.codePointCount() * 7.2));
    final pillH = 28.0;
    final x = Math.max(16.0, Math.min(width - pillW - 16.0, (width - pillW) * 0.5));
    final y = Math.min(16.0, Math.max(8.0, height - pillH - 8.0));
    final rect = Rect(x, y, pillW, pillH);

    canvas.fillRoundedRect(rect, 6.0, bg);
    canvas.drawRectBorder(rect, 1.5, accent);
    canvas.fillRoundedRect(Rect(x + 10.0, y + 10.0, 8.0, 8.0), 4.0, accent);
    surface.label(canvas, fonts, status.text, {
      cx: x + pillW * 0.5 + 7.0,
      cy: y + 14.0,
      max: pillW - 26.0,
      color: textColor,
      size: 11.5
    });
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
