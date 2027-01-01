package materia.cad.ui;

import app.core.editor.viewport.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.ui.DraftInput;
import app.core.ui.DraftInput.VcbCommand;
import app.core.ui.PerspectiveCamera;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.InlineNumericEdit;
import app.core.ui.ViewportParameters.PrecisionDrag;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.edit.DimensionInput;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.PartMoveCopyDraft.CopyArray;
import materia.cad.ui.PartMoveCopyDraft.VcbKeys;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.UiKey;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

typedef PartHandleSpec = {
  final id:String;
  final label:String;
  final origin:Array<Float>; // World metres [x, y, z]
  final axis:Array<Float>; // Unit world direction [dx, dy, dz]
  final value:Float; // Current numeric value (mm or deg)
  final unit:String; // "mm" or "deg"
  final minValue:Float;
  final maxValue:Float;
  final canFlip:Bool;
  final flipped:Bool;
  final apply:(Float, Bool, Bool) -> Bool;
  /** Set for a handle that can repeat (`*N`) or divide (`/N`) its value; null writes a single copy. */
  ?repeat:(Null<VcbCommand>, Float) -> Result<Bool, String>,
  /** A copy of the finished solid: it shows ghosts and opens its pattern only when it is dropped. */
  ?copies:Bool,
  /**
   * Set for a handle that follows the pointer's ray through the part and can stop flush with other geometry. Returns the
   * new value, or null when the ray says nothing about it and the distance moved on screen should count.
   */
  ?follow:(PartDragRay) -> Null<Float>
}

/** The pointer's ray through the part while a handle is dragged, in part millimetres. */
struct PartDragRay {
  public final origin:Vec3;
  /** Unit direction. */
  public final dir:Vec3;
  /** The ray the drag was started with. */
  public final startOrigin:Vec3;
  public final startDir:Vec3;
  public final startValue:Float;
  public final candidates:ReadonlyArray<SnapFeature>;
  public final toleranceMm:Float;
  public final gridMm:Float;
}

private class ActivePartDrag {
  public final originalValue:Float;
  public final originalFlipped:Bool;
  public var value:Float;
  /** The value under the pointer, which a repeating handle returns to when typed text is deleted. */
  public var dragged:Float;
  public var flipped:Bool;
  public var step:Float = 0.0;
  public var input:String = "";
  public var lastPreviewAt:Float = 0.0;
  /** Whether the open draft currently shows a typed count. */
  public var counted:Bool = false;
  /** The view the drag is measured in, for a handle that follows the pointer's ray. */
  public var view:Null<{camera:PerspectiveCamera, width:Float, height:Float}> = null;

  public function new(public final spec:PartHandleSpec, public final startX:Float, public final startY:Float,
      public final dirX:Float, public final dirY:Float,
      public final unitsPerPixel:Float) {
    originalValue = spec.value;
    originalFlipped = spec.flipped;
    value = spec.value;
    dragged = spec.value;
    flipped = spec.flipped;
  }

  public function command():Null<VcbCommand> return DraftInput.parseVcb(input);

  /** The typed value in the handle's unit, or null when it is a count, incomplete or out of range. */
  public function typedValue():Null<Float> {
    final entry = command();
    if (entry == null) return null;
    final typed:Null<Float> = if (spec.unit != "deg") DraftInput.vcbMillimetres(entry) else switch entry {
      case VcbValue(degrees, null): degrees;
      default: null;
    };
    if (typed == null || typed < spec.minValue || typed > spec.maxValue) return null;
    // A typed copy, pull or offset distance goes the way the drag went.
    return (spec.copies == true || spec.follow != null) && dragged < 0.0 ? -typed : typed;
  }
}

/**
 * Interactive 3D viewport drag handles (`ViewportParameters`) for active `.part.hxon` feature drafts:
 * Extrude/Pad/Pocket depth (+ flip), Fillet/Chamfer radius/distance, Revolve/Draft angle,
 * Push/Pull distance, Face Offset, Shell thickness, Pattern spacing/radius, Hole diameter/depth, Split/Mirror plane offset, Rib thickness/height,
 * and sheet-metal Flange, Jog, Hem and Corner-relief dimensions. A selected solid without an open draft offers copy
 * handles instead, and copy and pattern handles take the VCB counts `*N` and `/N`.
 */
class PartHandles implements ViewportParameters implements PrecisionDrag implements InlineNumericEdit implements std.Disposable {
  static inline final SHAFT_PIXELS:Float = 58.0;
  static inline final HIT_RADIUS_PIXELS:Float = 14.0;
  static inline final FLIP_OFFSET_PIXELS:Float = 24.0;
  static inline final SNAP_PIXELS:Float = 10.0;
  static inline final FAST_PREVIEW_INTERVAL_SECONDS:Float = 0.016;
  static inline final EXACT_PREVIEW_INTERVAL_SECONDS:Float = 0.06;
  public static inline final FAST_PREVIEW_BADGE:String = ViewportHandleGizmo.FAST_PREVIEW_BADGE;

  final surface = DrawingSurface();
  final pillRects:Map<String, Rect> = [];
  final keys = VcbKeys();
  var drag:Null<ActivePartDrag> = null;
  var inlineSpec:Null<PartHandleSpec> = null;
  var inlineText:String = "";
  var inlineError:String = "";
  var revision:Int = 0;

  final geometry:PartSnapGeometry;
  final specs:PartHandleSpecs;

  public function new(final part:HxonPartProject, final scene:CadPartSceneSurface) {
    geometry = PartSnapGeometry(part);
    specs = PartHandleSpecs(part, scene);
  }

  public function key():String {
    final draft = part.featureDraft;
    final inlineKey = inlineSpec == null ? "no-inline" : inlineSpec.id + ":" + inlineText + ":" + inlineError;
    return part.revision + ":" + (draft == null ? "none" : draft.input.id + ":" + draft.input.kind) + ":"
      + (part.fastPreviewActive ? "fast" : "exact") + ":" + inlineKey + ":"
      + (drag == null ? "idle" : drag.spec.id + ":" + drag.value + ":" + drag.flipped + ":" + drag.input) + ":"
      + revision;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    pillRects.clear();
    final handles = shownHandles();
    if (handles.length == 0) return;
    surface.beginPaint();
    paintCopyGhosts(canvas, camera, width, height);
    paintDirectCues(canvas, fonts, camera, width, height);
    for (spec in handles) {
      final projected = projectHandle(spec, camera, width, height);
      if (projected == null) continue;
      final activeDrag = drag;
      final isActive = activeDrag != null && activeDrag.spec.id == spec.id;
      final isInline = inlineSpec != null && inlineSpec.id == spec.id;
      final accent = (isActive || isInline) ? Color.rgba(1.0, 0.62, 0.12, 1.0) : Color.rgba(0.24, 0.56, 0.98, 0.96);
      final dx = projected.dx;
      final dy = projected.dy;
      final px = -dy;
      final py = dx;

      ViewportHandleGizmo.paintArrow(canvas, projected.ox, projected.oy, projected.tx, projected.ty, {
        color: accent,
        emphasized: isActive || isInline,
        haloColor: Color.rgba(1.0, 1.0, 1.0, 0.30),
        whiteRingDot: false
      });

      // Optional flip button behind origin for reversible extrusions.
      if (spec.canFlip) {
        final fx = projected.ox - dx * FLIP_OFFSET_PIXELS;
        final fy = projected.oy - dy * FLIP_OFFSET_PIXELS;
        final flipBg = PathBuilder();
        flipBg.roundRect(fx - 9.0, fy - 9.0, 18.0, 18.0, 9.0);
        canvas.fillTransient(flipBg.build(), Color.rgba(0.14, 0.17, 0.22, 0.84));
        surface.label(canvas, fonts, "⇄", {
          cx: fx,
          cy: fy,
          max: 16.0,
          color: Color.rgba(0.95, 0.97, 1.0, 0.95),
          size: 11.0
        });
      }

      // Live readout pill beside the tip (clickable for direct inline dimension entry).
      final shown = if (isInline) {
        spec.label + ": " + inlineText + "| " + spec.unit;
      } else if (activeDrag != null && isActive && activeDrag.input != "") {
        final command = activeDrag.command();
        if (spec.repeat != null && CopyArray.isCount(command)) {
          PartMoveCopyDraft.readout(command, activeDrag.value, spec.unit);
        } else {
          activeDrag.input + (command != null && command.match(VcbValue(_, null)) ? " " + spec.unit : "");
        }
      } else if (spec.copies == true && !isActive) {
        spec.label;
      } else {
        spec.label + " " + PartHandleSpecs.formatNum(activeDrag != null && isActive
          ? activeDrag.value : spec.value) + " "
          + spec.unit;
      };
      final lx = projected.tx + dx * 12.0 + px * 14.0;
      final ly = projected.ty + dy * 12.0 + py * 14.0;
      final pillW = Math.max(58.0, shown.codePointCount() * 6.8 + 14.0);
      final pillH = 22.0;
      final pillX = Math.max(8.0, Math.min(width - pillW - 8.0, lx - pillW * 0.5));
      final pillY = Math.max(8.0, Math.min(height - pillH - 8.0, ly - pillH * 0.5));
      pillRects.set(spec.id, Rect(pillX, pillY, pillW, pillH));
      ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
        cx: lx,
        cy: ly,
        viewportWidth: width,
        viewportHeight: height,
        text: shown,
        bgColor: (isActive || isInline) ? Color.rgba(0.18, 0.14, 0.08, 0.94) : Color.rgba(0.12, 0.15, 0.20, 0.86),
        borderColor: (isActive || isInline) ? accent : null
      });
      if (isInline && inlineError != "") {
        ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
          cx: lx,
          cy: ly + 24.0,
          viewportWidth: width,
          viewportHeight: height,
          text: inlineError,
          bgColor: Color.rgba(0.45, 0.08, 0.08, 0.94),
          borderColor: Color.rgba(0.95, 0.30, 0.30, 1.0)
        });
      }
    }
    if (part.fastPreviewActive) {
      final activeDrag = drag;
      final readout = activeDrag == null ? null
        : activeDrag.spec.label + ": " + PartHandleSpecs.formatNum(activeDrag.value) + " " + activeDrag.spec.unit;
      ViewportHandleGizmo.paintFastPreviewHud(canvas, surface, fonts, width, height, readout);
    }
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    if (drag != null) return false;
    final handles = shownHandles();
    // 1. Click directly on a handle's readout pill to enter click-to-type inline dimension editing.
    for (spec in handles) {
      if (spec.copies == true) continue;
      final rect = pillRects.get(spec.id);
      if (rect != null && x >= rect.x && x <= rect.x + rect.width && y >= rect.y && y <= rect.y + rect.height) {
        inlineSpec = spec;
        inlineText = PartHandleSpecs.formatNum(spec.value);
        inlineError = "";
        revision++;
        return false;
      }
    }
    if (inlineSpec != null) cancelInline();
    for (spec in handles) {
      final projected = projectHandle(spec, camera, width, height);
      if (projected == null) continue;
      // Check flip button click first.
      if (spec.canFlip) {
        final fx = projected.ox - projected.dx * FLIP_OFFSET_PIXELS;
        final fy = projected.oy - projected.dy * FLIP_OFFSET_PIXELS;
        final fdx = x - fx;
        final fdy = y - fy;
        if (fdx * fdx + fdy * fdy <= 12.0 * 12.0) {
          if (spec.apply(spec.value, !spec.flipped, false)) revision++;
          return false;
        }
      }
      // Hit-test arrowhead tip (or along outer half of shaft).
      final tdx = x - projected.tx;
      final tdy = y - projected.ty;
      final hitTip = tdx * tdx + tdy * tdy <= HIT_RADIUS_PIXELS * HIT_RADIUS_PIXELS;
      if (!hitTip && !hitShaft(x, y, projected.ox, projected.oy, projected.tx, projected.ty)) continue;
      final unitsPerPixel = spec.unit == "deg"
        ? 1.5
        : computeMmPerPixel(spec, camera, width, height);
      final started = ActivePartDrag(spec, x, y, projected.dx, projected.dy, unitsPerPixel);
      started.view = {camera: camera, width: width, height: height};
      drag = started;
      revision++;
      return true;
    }
    return false;
  }

  public function move(dx:Float, dy:Float):Void {
    final active = drag;
    if (active == null) return;
    if (active.input != "") return;
    final along = dx * active.dirX + dy * active.dirY;
    var next = active.originalValue + along * active.unitsPerPixel;
    if (active.step > 0.0) next = Math.round(next / active.step) * active.step;
    else next = next.roundTo(1);
    var flipped = active.originalFlipped;
    if (active.spec.canFlip && active.spec.minValue >= 0.0 && next < -0.5) {
      flipped = !active.originalFlipped;
      next = Math.abs(next);
    }
    final followed = follow(active, dx, dy);
    if (followed != null) next = followed;
    next = Math.max(active.spec.minValue, Math.min(active.spec.maxValue, next));
    if (Math.abs(next - active.value) < 1e-4 && flipped == active.flipped) return;
    active.value = next;
    active.dragged = next;
    active.flipped = flipped;
    final now = haxeon.platform.app.PlatformClock.now();
    if (active.spec.copies == true) {
      revision++;
      return;
    }
    final interval = part.fastPreviewActive ? FAST_PREVIEW_INTERVAL_SECONDS : EXACT_PREVIEW_INTERVAL_SECONDS;
    if (now - active.lastPreviewAt >= interval) {
      active.lastPreviewAt = now;
      _ = active.spec.apply(active.value, active.flipped, true);
    }
    revision++;
  }

  static function rayMm(camera:PerspectiveCamera, x:Float, y:Float, width:Float,
      height:Float):{origin:Vec3, dir:Vec3} {
    final ray = camera.screenRay(x, y, width, height);
    return {
      origin: Vec3(ray.originX, ray.originY, ray.originZ).scale(1000.0),
      dir: Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized()
    };
  }

  /** The value under the pointer for a handle that follows its ray, or null for one that moves by screen distance. */
  function follow(active:ActivePartDrag, dx:Float, dy:Float):Null<Float> {
    final toValue = active.spec.follow;
    final view = active.view;
    if (toValue == null || view == null) return null;
    final camera = view.camera;
    final x = active.startX + dx;
    final y = active.startY + dy;
    final start = rayMm(camera, active.startX, active.startY, view.width, view.height);
    final now = rayMm(camera, x, y, view.width, view.height);
    final candidates = geometry.index()?.featuresNear(geometry.pick(camera, x, y, view.width, view.height)) ?? [];
    for (target in PartTapeMeasureTool.targetsOf(scene)) candidates.push(target);
    final at = active.spec.origin;
    final depth = Math.max(1.0, Vec3(at[0], at[1], at[2]).scale(1000.0).sub(now.origin).dot(now.dir));
    return toValue(PartDragRay(origin: now.origin,
      dir: now.dir,
      startOrigin: start.origin,
      startDir: start.dir,
      startValue: active.originalValue,
      candidates:,
      toleranceMm: SNAP_PIXELS * camera.pixelSizeAt(depth, view.height),
      gridMm: active.step > 0.0 ? active.step : 0.1));
  }

  public function finish(commit:Bool):Void {
    final active = drag;
    drag = null;
    if (active == null) return;
    final repeat = active.spec.repeat;
    if (repeat != null && (active.spec.copies == true || CopyArray.isCount(active.command()))) {
      if (commit && Math.abs(active.value) > 1e-6) {
        if (repeat(active.command(), active.value) is Err(reason)) part.report(reason);
      } else if (active.spec.copies != true) {
        _ = active.spec.apply(active.originalValue, active.originalFlipped, false);
      }
      revision++;
      return;
    }
    if (commit) {
      if (part.previewScheduler != null && part.fastPreviewActive
        && !(active.spec.follow != null && Math.abs(active.value) < PartHandleSpecs.AT_REST_MM)) {
        if (part.lengthDraft != null) {
          part.previewLengthAsync(PartHandleSpecs.formatNum(active.value) + " mm", active.flipped);
        }
        else {
          _ = active.spec.apply(active.value, active.flipped, true);
          part.previewFeatureAsync();
        }
      } else {
        _ = active.spec.apply(active.value, active.flipped, false);
      }
    } else {
      _ = active.spec.apply(active.originalValue, active.originalFlipped, false);
    }
    revision++;
  }

  public function snapTo(stepMetres:Float, geometry:Bool = false):Void {
    final active = drag;
    if (active == null) return;
    final _ = geometry;
    keys.snapped(stepMetres);
    active.step = if (stepMetres <= 0.0) 0.0 else if (active.spec.unit == "deg") 5.0 else Math.max(0.5,
      stepMetres * 1000.0);
  }

  public function typeValue(key:UiKey):Bool {
    final active = drag;
    if (active == null) return false;
    final next = keys.type(active.input, key);
    if (next == null) return key == UiKey.Backspace;
    active.input = next;
    final typed = active.typedValue();
    final repeat = active.spec.repeat;
    if (typed != null) active.value = typed;
    else if (repeat != null) active.value = active.dragged;
    if (active.spec.copies != true) {
      if (repeat != null && CopyArray.isCount(active.command())) {
        if (repeat(active.command(), active.value) is Err(reason)) part.report(reason);
        active.counted = true;
      } else if (typed != null || active.counted || (repeat != null && next == "")) {
        _ = active.spec.apply(active.value, active.flipped, false);
        active.counted = false;
      }
    }
    revision++;
    return true;
  }

  public function canAccept():Bool {
    final active = drag;
    if (active == null) return true;
    if (active.input == "") return true;
    return active.typedValue() != null || (active.spec.repeat != null && CopyArray.isCount(active.command()));
  }

  public function isEditingInline():Bool return inlineSpec != null;

  /** Open inline numeric editing for a handle by id (or the first active handle when omitted). */
  public function beginInlineEdit(?handleId:String):Bool {
    final handles = activeHandles();
    final target = if (handleId == null)(if (handles.length > 0) handles[0] else null)
      else handles.find(h -> h.id == handleId);
    if (target == null) return false;
    inlineSpec = target;
    inlineText = PartHandleSpecs.formatNum(target.value);
    inlineError = "";
    revision++;
    return true;
  }

  public function inlineEditText():String return inlineText;

  public function typeInlineKey(key:UiKey):Bool {
    if (inlineSpec == null) return false;
    if (key == UiKey.Backspace) {
      if (inlineText != "")
        inlineText = inlineText.slice(inlineText.startIndex(), inlineText.indexBefore(inlineText.endIndex()));
      inlineError = "";
      revision++;
      return true;
    }
    final ch:Null<String> = if (keys.typesStar(key)) "*" else switch key {
      case UiKey.KpAdd: "+";
      case UiKey.KpMultiply: "*";
      case UiKey.Slash | UiKey.KpDivide: "/";
      default:
        if (key.rawValue == 43) "+" else if (key.rawValue == 42) "*" else ViewportHandleGizmo.parseNumericKey(key);
    };
    if (ch == null) return false;
    inlineText += ch;
    inlineError = "";
    revision++;
    return true;
  }

  public function commitInline():Bool {
    final spec = inlineSpec;
    if (spec == null) return false;
    final trimmed = inlineText.trim();
    final repeat = spec.repeat;
    if (repeat != null && (trimmed.startsWith("*") || trimmed.startsWith("/"))) {
      final command = DraftInput.parseVcb(trimmed);
      final done:Result<Bool, String> = if (command == null) Err("Enter a count from 2, as *N or /N")
        else repeat(command, spec.value);
      if (done is Err(reason)) {
        inlineError = reason;
        revision++;
        return false;
      }
      cancelInline();
      return true;
    }
    final parsedVal:Null<Float> = switch Float.parse(trimmed) {
      case Ok(v) if (Math.isFinite(v)): v;
      default:
        final kind = spec.unit == "deg" ? ParameterKind.Angle : ParameterKind.Length;
        final unit = spec.unit == "deg" ? "deg" : (part.current.partDocument?.part?.length_unit ?? "mm");
        final res = DimensionInput.parse(trimmed, kind, unit);
        if (res.ok && Math.isFinite(res.canonical)) {
          spec.unit == "deg" ? res.canonical * 180.0 / Math.PI : res.canonical;
        } else {
          null;
        }
    };
    if (parsedVal == null || parsedVal < spec.minValue || parsedVal > spec.maxValue) {
      inlineError =
        'Enter ${PartHandleSpecs.formatNum(spec.minValue)}..${PartHandleSpecs.formatNum(spec.maxValue)} ${spec.unit}';
      revision++;
      return false;
    }
    final ok = spec.apply(parsedVal, spec.flipped, false);
    if (!ok) {
      inlineError = "Invalid dimension";
      revision++;
      return false;
    }
    inlineSpec = null;
    inlineText = "";
    inlineError = "";
    revision++;
    return true;
  }

  public function cancelInline():Void {
    if (inlineSpec == null) return;
    inlineSpec = null;
    inlineText = "";
    inlineError = "";
    revision++;
  }

  /** Trigger the flip toggle (`⇄`) on a reversible handle by id (or the first reversible handle). */
  public function flipHandle(?handleId:String):Bool {
    final handles = activeHandles();
    final target = if (handleId == null) handles.find(h -> h.canFlip)
      else handles.find(h -> h.id == handleId && h.canFlip);
    if (target == null) return false;
    if (target.apply(target.value, !target.flipped, false)) {
      revision++;
      return true;
    }
    return false;
  }

  public function dispose():Void {
    drag = null;
    inlineSpec = null;
    pillRects.clear();
    surface.dispose();
  }

  /** Build the 3D handle specs for whichever `PartFeatureDraft` is currently open on `part`. */
  public function activeHandles():Array<PartHandleSpec> return specs.activeHandles();

  /** One arrow per world axis on a solid selected as a whole. Dropping one opens a linear pattern of it. */
  public function copyHandles():Array<PartHandleSpec> return specs.copyHandles();

  /** The offset outline and, during a drag, what the pull or offset has snapped to. */
  function paintDirectCues(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final outline = part.faceOffsetDraft?.contourWorld() ?? [];
    if (outline.length > 1) {
      final path = PathBuilder();
      for (i in 0...outline.length) {
        final a = outline[i].scale(0.001);
        final b = outline[(i + 1) % outline.length].scale(0.001);
        final segment = camera.projectSegment({
          x0: a.x,
          y0: a.y,
          z0: a.z,
          x1: b.x,
          y1: b.y,
          z1: b.z
        }, width, height);
        if (segment != null) path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
      }
      canvas.strokeTransient(path.build(), ViewportInferenceOverlay.color(SpatialInference3D.COLOR_CYAN), 1.8);
    }
    if (drag == null) return;
    final pulled = part.pushPullDraft?.inference;
    final cue = pulled == null ? part.faceOffsetDraft?.inference : ViewportInferenceOverlay.fromDrag(pulled);
    if (cue == null || cue.kind == InferenceKind.Free || cue.kind == InferenceKind.OnFace) return;
    ViewportInferenceOverlay.paint(canvas, surface, fonts, camera, width, height,
      InferenceResult(cue.point.scale(0.001), cue.kind, cue.guideStart?.scale(0.001), cue.guideEnd?.scale(0.001),
      cue.label, cue.colorHex));
  }

  /** The open draft's handles, or the copy handles of a selected solid when no draft is open. */
  function shownHandles():Array<PartHandleSpec> return part.featureDraft == null ? copyHandles() : activeHandles();

  /** Boxes where the kernel will place the copies being dragged; nothing is compiled until the drop. */
  function paintCopyGhosts(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float):Void {
    final active = drag;
    final item = scene.sceneObject(part.objectId);
    if (active == null || active.spec.copies != true || item == null || Math.abs(active.value) < 1e-6) return;
    final copies = CopyArray.of(active.command(), active.value);
    final axis = active.spec.axis;
    final path = PathBuilder();
    for (offsetMm in PartMoveCopyDraft.linearOffsets(copies.count, copies.step)) {
      final corners = [
        for (i in 0...8) [
          item.x + (i & 1 != 0 ? 0.5 : -0.5) * item.width + axis[0] * offsetMm * 0.001,
          item.y + (i & 2 != 0 ? 0.5 : -0.5) * item.height + axis[1] * offsetMm * 0.001,
          item.z + (i & 4 != 0 ? 0.5 : -0.5) * item.depth + axis[2] * offsetMm * 0.001
        ]
      ];
      for (i in 0...8) {
        for (bit in [1, 2, 4]) {
          if (i & bit != 0) continue;
          final a = corners[i];
          final b = corners[i | bit];
          final seg = camera.projectSegment({
            x0: a[0],
            y0: a[1],
            z0: a[2],
            x1: b[0],
            y1: b[1],
            z1: b[2]
          }, width, height);
          if (seg != null) path.moveTo(seg[0].x, seg[0].y).lineTo(seg[1].x, seg[1].y);
        }
      }
    }
    canvas.strokeTransient(path.build(), Color.rgba(0.24, 0.78, 0.98, 0.90), 1.8);
  }

  static function projectHandle(spec:PartHandleSpec, camera:PerspectiveCamera, width:Float,
      height:Float):Null<ViewportHandleGizmo.ProjectedHandleArrow>
    return ViewportHandleGizmo.projectScreenArrow(spec.origin, spec.axis, SHAFT_PIXELS, camera, width, height);

  static function computeMmPerPixel(spec:PartHandleSpec, camera:PerspectiveCamera, width:Float,
      height:Float):Float
    return ViewportHandleGizmo.computeMmPerPixel(spec.origin, spec.axis, camera, width, height);

  static function hitShaft(px:Float, py:Float, ox:Float, oy:Float, tx:Float, ty:Float):Bool
    return ViewportHandleGizmo.hitShaft(px, py, ox, oy, tx, ty);

}
