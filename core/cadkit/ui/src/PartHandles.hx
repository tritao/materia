package cadkit.ui;

import app.core.drawing.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.InlineNumericEdit;
import app.core.ui.ViewportParameters.PrecisionDrag;
import cadkit.modeling.Vector;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.edit.DimensionInput;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.UiKey;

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
}

private class ActivePartDrag {
  public final originalValue:Float;
  public final originalFlipped:Bool;
  public var value:Float;
  public var flipped:Bool;
  public var step:Float = 0.0;
  public var input:String = "";
  public var lastPreviewAt:Float = 0.0;

  public function new(public final spec:PartHandleSpec, public final startX:Float, public final startY:Float,
      public final dirX:Float, public final dirY:Float,
      public final unitsPerPixel:Float) {
    originalValue = spec.value;
    originalFlipped = spec.flipped;
    value = spec.value;
    flipped = spec.flipped;
  }
}

/**
 * Interactive 3D viewport drag handles (`ViewportParameters`) for active `.part.hxon` feature drafts:
 * Extrude/Pad/Pocket depth (+ flip), Fillet/Chamfer radius/distance, Revolve/Draft angle,
 * Shell thickness, Pattern spacing/radius, and Hole diameter/depth.
 */
class PartHandles implements ViewportParameters implements PrecisionDrag implements InlineNumericEdit implements std.Disposable {
  static inline final SHAFT_PIXELS:Float = 58.0;
  static inline final HIT_RADIUS_PIXELS:Float = 14.0;
  static inline final FLIP_OFFSET_PIXELS:Float = 24.0;
  static inline final FAST_PREVIEW_INTERVAL_SECONDS:Float = 0.016;
  static inline final EXACT_PREVIEW_INTERVAL_SECONDS:Float = 0.06;
  public static inline final FAST_PREVIEW_BADGE:String = ViewportHandleGizmo.FAST_PREVIEW_BADGE;

  final surface = DrawingSurface();
  final pillRects:Map<String, Rect> = [];
  var drag:Null<ActivePartDrag> = null;
  var inlineSpec:Null<PartHandleSpec> = null;
  var inlineText:String = "";
  var inlineError:String = "";
  var revision:Int = 0;

  public function new(final part:HxonPartProject, final scene:CadPartSceneSurface) {}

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
    final handles = activeHandles();
    if (handles.length == 0) return;
    surface.beginPaint();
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
        activeDrag.input + " " + spec.unit;
      } else {
        spec.label + " " + formatNum(activeDrag != null && isActive ? activeDrag.value : spec.value) + " "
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
        : activeDrag.spec.label + ": " + formatNum(activeDrag.value) + " " + activeDrag.spec.unit;
      ViewportHandleGizmo.paintFastPreviewHud(canvas, surface, fonts, width, height, readout);
    }
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    if (drag != null) return false;
    final handles = activeHandles();
    // 1. Click directly on a handle's readout pill to enter click-to-type inline dimension editing.
    for (spec in handles) {
      final rect = pillRects.get(spec.id);
      if (rect != null && x >= rect.x && x <= rect.x + rect.width && y >= rect.y && y <= rect.y + rect.height) {
        inlineSpec = spec;
        inlineText = formatNum(spec.value);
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
      drag = ActivePartDrag(spec, x, y, projected.dx, projected.dy, unitsPerPixel);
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
    if (active.spec.canFlip && next < -0.5) {
      flipped = !active.originalFlipped;
      next = Math.abs(next);
    }
    next = Math.max(active.spec.minValue, Math.min(active.spec.maxValue, next));
    if (Math.abs(next - active.value) < 1e-4 && flipped == active.flipped) return;
    active.value = next;
    active.flipped = flipped;
    final now = haxeon.platform.app.PlatformClock.now();
    final interval = part.fastPreviewActive ? FAST_PREVIEW_INTERVAL_SECONDS : EXACT_PREVIEW_INTERVAL_SECONDS;
    if (now - active.lastPreviewAt >= interval) {
      active.lastPreviewAt = now;
      _ = active.spec.apply(active.value, active.flipped, true);
    }
    revision++;
  }

  public function finish(commit:Bool):Void {
    final active = drag;
    drag = null;
    if (active == null) return;
    if (commit) {
      if (part.previewScheduler != null && part.fastPreviewActive) {
        if (part.lengthDraft != null) {
          part.previewLengthAsync(formatNum(active.value) + " mm", active.flipped);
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
    active.step = if (stepMetres <= 0.0) 0.0 else if (active.spec.unit == "deg") 5.0 else Math.max(0.5,
      stepMetres * 1000.0);
  }

  public function typeValue(key:UiKey):Bool {
    final active = drag;
    if (active == null) return false;
    if (key == UiKey.Backspace) {
      if (active.input != "")
        active.input = active.input.slice(active.input.startIndex(), active.input.indexBefore(active.input.endIndex()));
      revision++;
      return true;
    }
    final ch = ViewportHandleGizmo.parseNumericKey(key);
    if (ch == null) return false;
    active.input += ch;
    switch Float.parse(active.input) {
      case Ok(parsed) if (Math.isFinite(parsed) && parsed >= active.spec.minValue && parsed <= active.spec.maxValue):
        active.value = parsed;
        _ = active.spec.apply(active.value, active.flipped, false);
      default:
    }
    revision++;
    return true;
  }

  public function canAccept():Bool {
    final active = drag;
    if (active == null) return true;
    if (active.input == "") return true;
    return switch Float.parse(active.input) {
      case Ok(parsed): Math.isFinite(parsed) && parsed >= active.spec.minValue && parsed <= active.spec.maxValue;
      case Err(_): false;
    };
  }

  public function isEditingInline():Bool return inlineSpec != null;

  /** Open inline numeric editing for a handle by id (or the first active handle when omitted). */
  public function beginInlineEdit(?handleId:String):Bool {
    final handles = activeHandles();
    final target = if (handleId == null)(if (handles.length > 0) handles[0] else null)
      else handles.find(h -> h.id == handleId);
    if (target == null) return false;
    inlineSpec = target;
    inlineText = formatNum(target.value);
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
    final ch = switch key {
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
      inlineError = 'Enter ${formatNum(spec.minValue)}..${formatNum(spec.maxValue)} ${spec.unit}';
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

  public function dispose():Void {
    drag = null;
    inlineSpec = null;
    pillRects.clear();
    surface.dispose();
  }

  /** Build the 3D handle specs for whichever `PartFeatureDraft` is currently open on `part`. */
  public function activeHandles():Array<PartHandleSpec> {
    final draft = part.featureDraft;
    if (draft == null || part.editingSketch || part.pickingReference || part.pickingEdges) return [];
    final item = scene.sceneObject(part.objectId);
    final doc = part.current.partDocument;
    if (item == null || doc == null) return [];
    final cx = item.x;
    final cy = item.y;
    final cz = item.z;
    final unit = doc.part.length_unit;

    final length = draft.length;
    if (length != null) {
      final parsed = DimensionInput.parse(length.text, ParameterKind.Length, unit);
      final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 1.0;
      if (length.kind == "extrude" || length.kind == "pad" || length.kind == "pocket") {
        final dir = extrudeAxis(doc, length);
        final sign = (length.kind == "pocket" ? -1.0 : 1.0) * (length.reversed ? -1.0 : 1.0);
        final origin = [cx, cy, cz + item.depth * 0.5 * sign];
        return [{
          id: "length:" + length.id,
          label: length.label,
          origin: origin,
          axis: [dir.x * sign, dir.y * sign, dir.z * sign],
          value: currentMm,
          unit: "mm",
          minValue: 0.1,
          maxValue: 10000.0,
          canFlip: length.canReverse,
          flipped: length.reversed,
          apply: (val, flip, fast) -> part.previewLength(formatNum(val) + " mm", flip, fast)
        }];
      }
      // Fillet / Chamfer radius/distance handle anchored on picked edge midpoint or top corner.
      final anchor = edgeAnchor(item) ?? [cx + item.width * 0.5, cy + item.height * 0.5, cz + item.depth * 0.5];
      return [{
        id: "blend:" + length.id,
        label: length.kind == "fillet" ? "R" : "C",
        origin: anchor,
        axis: [0.57735, 0.57735, 0.57735],
        value: currentMm,
        unit: "mm",
        minValue: 0.05,
        maxValue: 500.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> part.previewLength(formatNum(val) + " mm", false, fast)
      }];
    }

    final solid = draft.solid;
    if (solid != null) {
      final primary = solid.dimensions.find(d -> d.editable
        && (d.key == "angle" || d.key == "thickness" || d.key == "spacing" || d.key == "radius"));
      if (primary != null) {
        final isAngle = primary.type == ParameterKind.Angle;
        final parsed = DimensionInput.parse(primary.text, isAngle ? ParameterKind.Angle : ParameterKind.Length, unit);
        final currentVal = if (parsed.ok && Math.isFinite(parsed.canonical))
          (if (isAngle) parsed.shown else parsed.canonical) else if (isAngle) 90.0 else 2.0;
        final axis = primary.key == "spacing" || primary.key == "radius" ? [1.0, 0.0, 0.0] : [0.0, 0.0, 1.0];
        return [{id: "solid:" + solid.id + ":" + primary.key,
          label: primary.label,
          origin: [cx, cy, cz + item.depth * 0.5],
          axis: axis,
          value: currentVal,
          unit: isAngle ? "deg" : "mm",
          minValue: isAngle ? 1.0 : 0.1,
          maxValue: isAngle ? 360.0 : 10000.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            primary.text = formatNum(val) + (isAngle ? " deg" : " mm");
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        }];
      }
    }

    final hole = draft.hole;
    if (hole != null) {
      final result:Array<PartHandleSpec> = [];
      final diam = hole.fields.find(f -> f.key == "diameter" && f.editable);
      if (diam != null) {
        final parsed = DimensionInput.parse(diam.text, ParameterKind.Length, unit);
        final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 5.0;
        result.push({id: "hole:diameter:" + hole.id,
          label: "Ø",
          origin: [cx, cy, cz + item.depth * 0.5],
          axis: [1.0, 0.0, 0.0],
          value: currentMm,
          unit: "mm",
          minValue: 0.2,
          maxValue: 1000.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            diam.text = formatNum(val) + " mm";
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      final depth = hole.visible("depth") ? hole.fields.find(f -> f.key == "depth" && f.editable) : null;
      if (depth != null) {
        final parsed = DimensionInput.parse(depth.text, ParameterKind.Length, unit);
        final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 5.0;
        result.push({id: "hole:depth:" + hole.id,
          label: "Depth",
          origin: [cx, cy, cz + item.depth * 0.5],
          axis: [0.0, 0.0, -1.0],
          value: currentMm,
          unit: "mm",
          minValue: 0.2,
          maxValue: 10000.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            depth.text = formatNum(val) + " mm";
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      return result;
    }

    return [];
  }

  function extrudeAxis(doc:cadkit.parametric.DocumentHxon, length:PartLengthDraft):Vector {
    final existing = doc.featureByBlockId(length.id) as? ExtrudeFeature;
    if (existing != null) {
      final v = Vector(existing.x.value, existing.y.value, existing.z.value);
      if (v.length() > 1e-6) return v.normalized();
    }
    final sketch = part.activeSketch;
    if (sketch != null) return sketch.sketch.plane.normal.normalized();
    return Vector.Z();
  }

  function edgeAnchor(item:SceneItemView):Null<Array<Float>> {
    final segments = scene.partEdgeSegments;
    if (segments == null || segments.length == 0) return null;
    final seg = segments[0];
    if (seg.length < 6) return null;
    return [item.x + (seg[0] + seg[3]) * 0.5, item.y + (seg[1] + seg[4]) * 0.5, item.z + (seg[2] + seg[5]) * 0.5];
  }

  static function projectHandle(spec:PartHandleSpec, camera:PerspectiveCamera, width:Float,
      height:Float):Null<ViewportHandleGizmo.ProjectedHandleArrow>
    return ViewportHandleGizmo.projectScreenArrow(spec.origin, spec.axis, SHAFT_PIXELS, camera, width, height);

  static function computeMmPerPixel(spec:PartHandleSpec, camera:PerspectiveCamera, width:Float,
      height:Float):Float
    return ViewportHandleGizmo.computeMmPerPixel(spec.origin, spec.axis, camera, width, height);

  static function hitShaft(px:Float, py:Float, ox:Float, oy:Float, tx:Float, ty:Float):Bool
    return ViewportHandleGizmo.hitShaft(px, py, ox, oy, tx, ty);

  static function formatNum(v:Float):String {
    final r = v.roundTo(2);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
