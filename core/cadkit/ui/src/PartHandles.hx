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
 * Shell thickness, Pattern spacing/radius, Hole diameter/depth, Split/Mirror plane offset, Rib thickness/height,
 * and sheet-metal Flange, Jog, Hem and Corner-relief dimensions.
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
    if (active.spec.canFlip && active.spec.minValue >= 0.0 && next < -0.5) {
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
      final plane = hole.placementPlane;
      final mm = doc.document.metresPerUnit * 1000.0;
      final xField = hole.field("x");
      final yField = hole.field("y");
      final xParsed = xField != null ? DimensionInput.parse(xField.text, ParameterKind.Length, unit) : null;
      final yParsed = yField != null ? DimensionInput.parse(yField.text, ParameterKind.Length, unit) : null;
      final hxMm = xParsed != null && xParsed.ok && Math.isFinite(xParsed.canonical) ? xParsed.canonical : 0.0;
      final hyMm = yParsed != null && yParsed.ok && Math.isFinite(yParsed.canonical) ? yParsed.canonical : 0.0;
      final holeOrigin = if (plane != null) {
        final world = plane.toWorld(Vector(hxMm / mm, hyMm / mm, 0.0));
        [
          world.x * doc.document.metresPerUnit,
          world.y * doc.document.metresPerUnit,
          world.z * doc.document.metresPerUnit
        ];
      } else {
        [cx, cy, cz + item.depth * 0.5];
      };
      final xDir = plane != null ? plane.xDirection.normalized() : Vector.X();
      final yDir = plane != null ? plane.yDirection.normalized() : Vector.Y();
      final normal = plane != null ? plane.normal.normalized() : Vector.Z();

      final diam = hole.field("diameter");
      if (diam != null && diam.editable) {
        final parsed = DimensionInput.parse(diam.text, ParameterKind.Length, unit);
        final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 5.0;
        result.push({id: "hole:diameter:" + hole.id,
          label: "Ø",
          origin: holeOrigin,
          axis: [xDir.x, xDir.y, xDir.z],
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
      final depth = hole.visible("depth") ? hole.field("depth") : null;
      if (depth != null && depth.editable) {
        final parsed = DimensionInput.parse(depth.text, ParameterKind.Length, unit);
        final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 5.0;
        result.push({id: "hole:depth:" + hole.id,
          label: "Depth",
          origin: holeOrigin,
          axis: [-normal.x, -normal.y, -normal.z],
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
      if (hole.style == "counterbore") {
        final cbDepth = hole.field("recess_depth");
        final cbDia = hole.field("recess_diameter");
        if (cbDepth != null && cbDepth.editable) {
          final parsedDep = DimensionInput.parse(cbDepth.text, ParameterKind.Length, unit);
          final currentDepMm = parsedDep.ok && Math.isFinite(parsedDep.canonical) ? parsedDep.canonical : 2.0;
          final parsedDia = cbDia != null ? DimensionInput.parse(cbDia.text, ParameterKind.Length, unit) : null;
          final radM = (parsedDia != null && parsedDia.ok && Math.isFinite(parsedDia.canonical)
            ? parsedDia.canonical * 0.5 : 4.5) * 0.001;
          result.push({id: "hole:cbore-depth:" + hole.id,
            label: "CB Depth",
            origin: [
              holeOrigin[0] + xDir.x * radM,
              holeOrigin[1] + xDir.y * radM,
              holeOrigin[2] + xDir.z * radM
            ],
            axis: [-normal.x, -normal.y, -normal.z],
            value: currentDepMm,
            unit: "mm",
            minValue: 0.1,
            maxValue: 5000.0,
            canFlip: false,
            flipped: false,
            apply: (val, _, fast) -> {
              cbDepth.text = formatNum(val) + " mm";
              return fast ? part.previewFeatureFast() : part.previewFeature();
            }
          });
        }
      }
      if (hole.boltCircleEnabled) {
        final bcd = hole.field("bolt_circle_diameter");
        if (bcd != null && bcd.editable) {
          final parsedBcd = DimensionInput.parse(bcd.text, ParameterKind.Length, unit);
          final currentRadMm = parsedBcd.ok && Math.isFinite(parsedBcd.canonical) ? parsedBcd.canonical * 0.5 : 10.0;
          result.push({id: "hole:bolt-circle:" + hole.id,
            label: "BC R",
            origin: holeOrigin,
            axis: [yDir.x, yDir.y, yDir.z],
            value: currentRadMm,
            unit: "mm",
            minValue: 0.5,
            maxValue: 5000.0,
            canFlip: false,
            flipped: false,
            apply: (val, _, fast) -> {
              bcd.text = formatNum(val * 2.0) + " mm";
              return fast ? part.previewFeatureFast() : part.previewFeature();
            }
          });
        }
      }
      return result;
    }

    final split = draft.split;
    if (split != null && split.offsetEditable) {
      final currentOffMm = split.offsetMm(unit);
      final posMm = split.baseOriginMm.add(split.normal.scale(currentOffMm));
      return [{id: "split:offset:" + split.id,
        label: "Offset",
        origin: [posMm.x * 0.001, posMm.y * 0.001, posMm.z * 0.001],
        axis: [split.normal.x, split.normal.y, split.normal.z],
        value: currentOffMm,
        unit: "mm",
        minValue: -10000.0,
        maxValue: 10000.0,
        canFlip: split.keepEditable,
        flipped: split.keep == "negative",
        apply: (val, flip, fast) -> {
          split.setInput(formatNum(val) + " mm", flip ? "negative" : "positive");
          return fast ? part.previewFeatureFast() : part.previewFeature();
        }
      }];
    }

    final thread = draft.thread;
    if (thread != null && thread.lengthEditable) {
      final currentLenMm = thread.lengthMm(unit);
      final tipMm = thread.originMm.add(thread.axis.scale(currentLenMm));
      return [{id: "thread:length:" + thread.id,
        label: "Length",
        origin: [tipMm.x * 0.001, tipMm.y * 0.001, tipMm.z * 0.001],
        axis: [thread.axis.x, thread.axis.y, thread.axis.z],
        value: currentLenMm,
        unit: "mm",
        minValue: 0.5,
        maxValue: 10000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> {
          thread.lengthText = formatNum(val) + " mm";
          return fast ? part.previewFeatureFast() : part.previewFeature();
        }
      }];
    }

    final flange = draft.sheetFlange;
    if (flange != null) {
      final result:Array<PartHandleSpec> = [];
      final currentLenMm = flange.lengthMm(unit);
      final currentAbsDeg = flange.angleDeg();
      final sign = flange.flipped ? -1.0 : 1.0;
      final rad = currentAbsDeg * Math.PI / 180.0;
      final legDir = flange.edgeOutward.scale(Math.cos(rad))
        .add(flange.wallNormal.scale(sign * Math.sin(rad))).normalized();
      final sweepDir = flange.wallNormal.scale(sign * Math.cos(rad))
        .subtract(flange.edgeOutward.scale(Math.sin(rad))).normalized();
      final baseOrigin = [
        flange.edgeMidpointMm.x * 0.001,
        flange.edgeMidpointMm.y * 0.001,
        flange.edgeMidpointMm.z * 0.001
      ];
      if (flange.lengthEditable) {
        result.push({id: "sheetFlange:length:" + flange.id,
          label: "Length",
          origin: baseOrigin,
          axis: [legDir.x, legDir.y, legDir.z],
          value: currentLenMm,
          unit: "mm",
          minValue: 0.5,
          maxValue: 5000.0,
          canFlip: flange.angleEditable,
          flipped: flange.flipped,
          apply: (val, flip, fast) -> {
            flange.setInput(formatNum(val) + " mm", flange.angleText, flip);
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      if (flange.angleEditable) {
        final tipOrigin = [
          baseOrigin[0] + legDir.x * currentLenMm * 0.001,
          baseOrigin[1] + legDir.y * currentLenMm * 0.001,
          baseOrigin[2] + legDir.z * currentLenMm * 0.001
        ];
        result.push({id: "sheetFlange:angle:" + flange.id,
          label: "Angle",
          origin: tipOrigin,
          axis: [sweepDir.x, sweepDir.y, sweepDir.z],
          value: currentAbsDeg,
          unit: "deg",
          minValue: 5.0,
          maxValue: 175.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            flange.setInput(flange.lengthText, formatNum(val) + " deg", flange.flipped);
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      return result;
    }

    final mirror = draft.mirror;
    if (mirror != null) return mirrorHandles(mirror, item, unit);
    final rib = draft.rib;
    if (rib != null) return ribHandles(rib, unit);
    final jog = draft.sheetJog;
    if (jog != null) return jogHandles(jog, unit);
    final hem = draft.sheetHem;
    if (hem != null) return hemHandles(hem, unit);
    final corner = draft.sheetCorner;
    if (corner != null) return cornerHandles(corner, unit);

    return [];
  }

  function preview(fast:Bool):Bool return fast ? part.previewFeatureFast() : part.previewFeature();

  static function metres(mm:Vector):Array<Float> return [mm.x * 0.001, mm.y * 0.001, mm.z * 0.001];

  static function direction(axis:Vector):Array<Float> return [axis.x, axis.y, axis.z];

  /** The plane offset; its flip toggle keeps or drops the original body. A datum plane pins the offset at zero. */
  function mirrorHandles(mirror:PartMirrorDraft, item:SceneItemView, unit:String):Array<PartHandleSpec> {
    if (!mirror.offsetEditable && !mirror.mergeEditable) return [];
    final value = mirror.offsetMm(unit);
    final normal = mirror.normal;
    // Beside the body rather than at the world origin, which may be far from it.
    final body = Vector(item.x, item.y, item.z).scale(1000.0);
    final away = body.subtract(mirror.planeOriginMm(unit)).dot(normal);
    return [{id: "mirror:offset:" + mirror.id,
      label: mirror.merge ? "Mirror" : "Mirror only",
      origin: metres(body.subtract(normal.scale(away))),
      axis: direction(normal),
      value: value,
      unit: "mm",
      minValue: mirror.offsetEditable ? -10000.0 : value,
      maxValue: mirror.offsetEditable ? 10000.0 : value,
      canFlip: mirror.mergeEditable,
      flipped: !mirror.merge,
      apply: (val, flip, fast) -> {
        // Only a moved handle rewrites the text, so that toggling `merge` leaves the offset as it was typed.
        mirror.setInput(Math.abs(val - mirror.offsetMm(unit)) < 1e-6 ? mirror.offsetText : lengthText(val), !flip);
        return preview(fast);
      }
    }];
  }

  function ribHandles(rib:PartRibDraft, unit:String):Array<PartHandleSpec> {
    final result:Array<PartHandleSpec> = [];
    final thickness = rib.thicknessMm(unit);
    final height = rib.openWeb ? rib.depthMm(unit) : 0.0;
    final across = rib.thicknessAxis();
    final side = rib.side == "negative" ? -1.0 : 1.0;
    final reach = rib.side == "both" ? thickness * 0.5 : thickness;
    if (rib.thicknessEditable) {
      result.push({id: "rib:thickness:" + rib.id,
        label: "T",
        origin: metres(rib.frame.originMm.add(rib.depthAxis().scale(height * 0.5)).add(across.scale(side * reach))),
        axis: direction(across.scale(side)),
        value: thickness,
        unit: "mm",
        minValue: 0.1,
        maxValue: 1000.0,
        canFlip: rib.sideEditable,
        flipped: rib.side == "negative",
        apply: (val, flip, fast) -> {
          rib.thicknessText = lengthText(val);
          if (flip != (rib.side == "negative")) rib.flipSide();
          return preview(fast);
        }
      });
    }
    if (rib.depthEditable) {
      result.push({id: "rib:depth:" + rib.id,
        label: "Height",
        origin: metres(rib.frame.originMm.add(rib.depthAxis().scale(height))),
        axis: direction(rib.depthAxis()),
        value: height,
        unit: "mm",
        minValue: 0.1,
        maxValue: 10000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> {
          rib.depthText = lengthText(val);
          return preview(fast);
        }
      });
    }
    return result;
  }

  function jogHandles(jog:SheetJogDraft, unit:String):Array<PartHandleSpec> {
    final result:Array<PartHandleSpec> = [];
    final offset = jog.offsetMm(unit);
    final rise = jog.frame.wallNormal.scale(jog.flipped ? -1.0 : 1.0);
    final step = jog.frame.midpointMm.add(rise.scale(offset));
    if (jog.offsetEditable) {
      result.push({id: "sheetJog:offset:" + jog.id,
        label: "Offset",
        origin: metres(step),
        axis: direction(rise),
        value: offset,
        unit: "mm",
        minValue: Math.fceil(jog.minimumOffsetMm(unit) * 100.0) / 100.0,
        maxValue: 5000.0,
        canFlip: jog.sideEditable,
        flipped: jog.flipped,
        apply: (val, flip, fast) -> {
          jog.offsetText = lengthText(val);
          jog.flipped = flip;
          return preview(fast);
        }
      });
    }
    if (jog.heightEditable) {
      final height = jog.heightMm(unit);
      result.push({id: "sheetJog:height:" + jog.id,
        label: "Height",
        origin: metres(step.add(jog.frame.edgeOutward.scale(height))),
        axis: direction(jog.frame.edgeOutward),
        value: height,
        unit: "mm",
        minValue: 0.5,
        maxValue: 5000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> {
          jog.heightText = lengthText(val);
          return preview(fast);
        }
      });
    }
    return result;
  }

  function hemHandles(hem:SheetHemDraft, unit:String):Array<PartHandleSpec> {
    if (!hem.lengthEditable) return [];
    final length = hem.lengthMm(unit);
    final fold = hem.frame.wallNormal.scale(hem.direction() * (hem.thicknessMm + hem.gapMm(unit)));
    // The return runs back over the wall it is folded from.
    final back = hem.frame.edgeOutward.scale(-1.0);
    return [{id: "sheetHem:length:" + hem.id,
      label: "Hem",
      origin: metres(hem.frame.midpointMm.add(fold).add(back.scale(length))),
      axis: direction(back),
      value: length,
      unit: "mm",
      minValue: 0.5,
      maxValue: 1000.0,
      canFlip: hem.flipEditable,
      flipped: hem.flip,
      apply: (val, flip, fast) -> {
        hem.setInput(lengthText(val), flip);
        return preview(fast);
      }
    }];
  }

  function cornerHandles(corner:SheetCornerReliefDraft, unit:String):Array<PartHandleSpec> {
    if (!corner.radiusEditable) return [];
    final radius = corner.radiusMm(unit);
    final inward = corner.frame.inward;
    return [{id: "sheetCorner:radius:" + corner.id,
      label: corner.reliefKind == "rectangular" ? "Half width" : "R",
      origin: metres(corner.frame.cornerMm.add(inward.scale(radius))),
      axis: direction(inward),
      value: radius,
      unit: "mm",
      minValue: 0.1,
      maxValue: 500.0,
      canFlip: false,
      flipped: false,
      apply: (val, _, fast) -> {
        corner.radiusText = lengthText(val);
        return preview(fast);
      }
    }];
  }

  static function lengthText(value:Float):String return formatNum(value) + " mm";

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
