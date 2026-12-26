package app;

import app.ViewportParameters.PrecisionDrag;
import app.drawing.DrawingSurface;
import cadkit.modeling.Vector;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.edit.DimensionInput;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.UiKey;

private typedef PartHandleSpec = {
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
  public final spec:PartHandleSpec;
  public final startX:Float;
  public final startY:Float;
  public final dirX:Float;
  public final dirY:Float;
  public final unitsPerPixel:Float;
  public final originalValue:Float;
  public final originalFlipped:Bool;
  public var value:Float;
  public var flipped:Bool;
  public var step:Float = 0.0;
  public var input:String = "";
  public var lastPreviewAt:Float = 0.0;

  public function new(spec:PartHandleSpec, startX:Float, startY:Float, dirX:Float, dirY:Float,
      unitsPerPixel:Float) {
    this.spec = spec;
    this.startX = startX;
    this.startY = startY;
    this.dirX = dirX;
    this.dirY = dirY;
    this.unitsPerPixel = unitsPerPixel;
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
class PartHandles implements ViewportParameters implements PrecisionDrag implements std.Disposable {
  static inline var SHAFT_PIXELS:Float = 58.0;
  static inline var HIT_RADIUS_PIXELS:Float = 14.0;
  static inline var FLIP_OFFSET_PIXELS:Float = 24.0;
  static inline var FAST_PREVIEW_INTERVAL_SECONDS:Float = 0.016;
  static inline var EXACT_PREVIEW_INTERVAL_SECONDS:Float = 0.06;
  public static inline final FAST_PREVIEW_BADGE:String = "Fast Preview (Manifold)";

  final part:HxonPartProject;
  final scene:EditorScene;
  final surface = new DrawingSurface();
  var drag:Null<ActivePartDrag> = null;
  var revision:Int = 0;

  public function new(part:HxonPartProject, scene:EditorScene) {
    this.part = part;
    this.scene = scene;
  }

  public function key():String {
    final draft = part.featureDraft;
    return part.revision + ":" + (draft == null ? "none" : draft.input.id + ":" + draft.input.kind) + ":"
      + (part.fastPreviewActive ? "fast" : "exact") + ":"
      + (drag == null ? "idle" : drag.spec.id + ":" + drag.value + ":" + drag.flipped + ":" + drag.input) + ":"
      + revision;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final handles = activeHandles();
    if (handles.length == 0) return;
    surface.beginPaint();
    for (spec in handles) {
      final projected = projectHandle(spec, camera, width, height);
      if (projected == null) continue;
      final activeDrag = drag;
      final isActive = activeDrag != null && activeDrag.spec.id == spec.id;
      final accent = isActive ? Color.rgba(1.0, 0.62, 0.12, 1.0) : Color.rgba(0.24, 0.56, 0.98, 0.96);

      // Anchor dot.
      final dot = new PathBuilder();
      dot.roundRect(projected.ox - 3.5, projected.oy - 3.5, 7.0, 7.0, 3.5);
      canvas.fillTransient(dot.build(), accent);

      // Shaft line.
      final shaft = new PathBuilder();
      shaft.moveTo(projected.ox, projected.oy).lineTo(projected.tx, projected.ty);
      canvas.strokeTransient(shaft.build(), accent, isActive ? 3.0 : 2.2);

      // Arrowhead triangle at tip.
      final dx = projected.dx, dy = projected.dy;
      final px = -dy, py = dx;
      final headLen = 12.0, headHalf = 5.5;
      final arrow = new PathBuilder();
      arrow.moveTo(projected.tx + dx * 4.0, projected.ty + dy * 4.0);
      arrow.lineTo(projected.tx - dx * headLen + px * headHalf, projected.ty - dy * headLen + py * headHalf);
      arrow.lineTo(projected.tx - dx * headLen - px * headHalf, projected.ty - dy * headLen - py * headHalf);
      arrow.close();
      canvas.fillTransient(arrow.build(), accent);

      // Optional flip button behind origin for reversible extrusions.
      if (spec.canFlip) {
        final fx = projected.ox - dx * FLIP_OFFSET_PIXELS;
        final fy = projected.oy - dy * FLIP_OFFSET_PIXELS;
        final flipBg = new PathBuilder();
        flipBg.roundRect(fx - 9.0, fy - 9.0, 18.0, 18.0, 9.0);
        canvas.fillTransient(flipBg.build(), Color.rgba(0.14, 0.17, 0.22, 0.84));
        surface.label(canvas, fonts, "⇄", fx, fy, 16.0, Color.rgba(0.95, 0.97, 1.0, 0.95), 11.0);
      }

      // Live readout pill beside the tip.
      final shown = activeDrag != null && isActive && activeDrag.input != ""
        ? activeDrag.input + " " + spec.unit
        : spec.label + " " + formatNum(activeDrag != null && isActive ? activeDrag.value : spec.value) + " "
        + spec.unit;
      final pillW = Math.max(54.0, shown.codePointCount() * 7.0 + 14.0);
      final pillH = 20.0;
      final lx = projected.tx + dx * 12.0 + px * 14.0;
      final ly = projected.ty + dy * 12.0 + py * 14.0;
      final pill = new PathBuilder();
      pill.roundRect(lx - pillW * 0.5, ly - pillH * 0.5, pillW, pillH, 5.0);
      canvas.fillTransient(pill.build(),
        isActive ? Color.rgba(0.18, 0.14, 0.08, 0.92) : Color.rgba(0.12, 0.15, 0.20, 0.86));
      surface.label(canvas, fonts, shown, lx, ly, pillW - 6.0, Color.rgba(0.96, 0.98, 1.0, 0.98), 11.0);
    }
    if (part.fastPreviewActive) paintFastPreviewHud(canvas, fonts, width, height);
  }

  function paintFastPreviewHud(canvas:Canvas, fonts:Null<FontCollection>, width:Float, height:Float):Void {
    final activeDrag = drag;
    final readout = activeDrag == null ? null
      : activeDrag.spec.label + ": " + formatNum(activeDrag.value) + " " + activeDrag.spec.unit;
    final bg = Color.rgba(0.06, 0.11, 0.18, 0.92);
    final accent = Color.rgba(0.14, 0.82, 0.94, 1.0);
    final white = Color.rgba(0.96, 0.98, 1.0, 1.0);
    final subText = Color.rgba(0.76, 0.92, 0.98, 1.0);
    final badgeW = Math.min(Math.max(196.0, width - 32.0),
      readout == null ? 204.0 : Math.max(220.0, 32.0 + readout.codePointCount() * 7.2));
    final badgeH = readout == null ? 28.0 : 48.0;
    final x = 16.0;
    final y = Math.min(16.0, Math.max(8.0, height - badgeH - 8.0));
    canvas.fillRoundedRect(new Rect(x, y, badgeW, badgeH), 6.0, bg);
    canvas.drawRectBorder(new Rect(x, y, badgeW, badgeH), 1.5, accent);
    canvas.fillRoundedRect(new Rect(x + 10.0, y + 10.0, 8.0, 8.0), 4.0, accent);
    surface.label(canvas, fonts, FAST_PREVIEW_BADGE, x + badgeW * 0.5 + 6.0, y + 14.0, badgeW - 28.0, white, 11.5);
    if (readout != null)
      surface.label(canvas, fonts, readout, x + badgeW * 0.5, y + 34.0, badgeW - 16.0, subText, 12.0);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    if (drag != null) return false;
    final handles = activeHandles();
    for (spec in handles) {
      final projected = projectHandle(spec, camera, width, height);
      if (projected == null) continue;
      // Check flip button click first.
      if (spec.canFlip) {
        final fx = projected.ox - projected.dx * FLIP_OFFSET_PIXELS;
        final fy = projected.oy - projected.dy * FLIP_OFFSET_PIXELS;
        final fdx = x - fx, fdy = y - fy;
        if (fdx * fdx + fdy * fdy <= 12.0 * 12.0) {
          if (spec.apply(spec.value, !spec.flipped, false)) revision++;
          return false;
        }
      }
      // Hit-test arrowhead tip (or along outer half of shaft).
      final tdx = x - projected.tx, tdy = y - projected.ty;
      final hitTip = tdx * tdx + tdy * tdy <= HIT_RADIUS_PIXELS * HIT_RADIUS_PIXELS;
      if (!hitTip && !hitShaft(x, y, projected.ox, projected.oy, projected.tx, projected.ty)) continue;
      final unitsPerPixel = spec.unit == "deg"
        ? 1.5
        : computeMmPerPixel(spec, camera, width, height);
      drag = new ActivePartDrag(spec, x, y, projected.dx, projected.dy, unitsPerPixel);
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
    else next = Math.round(next * 10.0) / 10.0;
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
    if (commit) _ = active.spec.apply(active.value, active.flipped, false);
    else _ = active.spec.apply(active.originalValue, active.originalFlipped, false);
    revision++;
  }

  public function snapTo(stepMetres:Float, geometry:Bool = false):Void {
    final active = drag;
    if (active == null) return;
    final _ = geometry;
    active.step = stepMetres <= 0.0 ? 0.0 : active.spec.unit == "deg" ? 5.0 : Math.max(0.5, stepMetres * 1000.0);
  }

  public function typeValue(key:UiKey):Bool {
    final active = drag;
    if (active == null) return false;
    final code = key.rawValue;
    if (key == UiKey.Backspace) {
      if (active.input != "")
        active.input = active.input.slice(active.input.startIndex(), active.input.indexBefore(active.input.endIndex()));
      revision++;
      return true;
    }
    var ch:Null<String> = null;
    if (code >= 48 && code <= 57) ch = String.fromCharCode(code);
    else if (code >= UiKey.Kp0.rawValue && code <= UiKey.Kp0.rawValue + 9)
      ch = String.fromCharCode(48 + code - UiKey.Kp0.rawValue);
    else if (key == UiKey.Period || key == UiKey.KpDecimal) ch = ".";
    else if (key == UiKey.Minus || key == UiKey.KpSubtract) ch = "-";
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

  public function dispose():Void {
    drag = null;
    surface.dispose();
  }

  /** Build the 3D handle specs for whichever `PartFeatureDraft` is currently open on `part`. */
  internal function activeHandles():Array<PartHandleSpec> {
    final draft = part.featureDraft;
    if (draft == null || part.editingSketch || part.pickingReference || part.pickingEdges) return [];
    final item = scene.object(part.objectId);
    final doc = part.current.partDocument;
    if (item == null || doc == null) return [];
    final cx = item.x, cy = item.y, cz = item.z;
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
        final currentVal = parsed.ok && Math.isFinite(parsed.canonical)
          ? (isAngle ? parsed.shown : parsed.canonical) : (isAngle ? 90.0 : 2.0);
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
      final v = new Vector(existing.x.value, existing.y.value, existing.z.value);
      if (v.length() > 1e-6) return v.normalized();
    }
    final sketch = part.activeSketch;
    if (sketch != null) return sketch.sketch.plane.normal.normalized();
    return Vector.Z();
  }

  function edgeAnchor(item:EditorScene.EditorSceneObject):Null<Array<Float>> {
    final segments = scene.partEdgeSegments;
    if (segments == null || segments.length == 0) return null;
    final seg = segments[0];
    if (seg.length < 6) return null;
    return [item.x + (seg[0] + seg[3]) * 0.5, item.y + (seg[1] + seg[4]) * 0.5, item.z + (seg[2] + seg[5]) * 0.5];
  }

  static function projectHandle(spec:PartHandleSpec, camera:PerspectiveCamera, width:Float, height:Float):Null<{
    ox:Float, oy:Float, tx:Float, ty:Float, dx:Float, dy:Float
  }> {
    final p0 = camera.project(spec.origin[0], spec.origin[1], spec.origin[2], width, height);
    final step = Math.max(0.005, camera.distance * 0.05);
    final p1 = camera.project(spec.origin[0] + spec.axis[0] * step,
      spec.origin[1] + spec.axis[1] * step,
      spec.origin[2] + spec.axis[2] * step, width, height);
    if (p0 == null || p1 == null) return null;
    final vx = p1.x - p0.x, vy = p1.y - p0.y;
    final len = Math.sqrt(vx * vx + vy * vy);
    if (len < 1e-4) return null;
    final dx = vx / len, dy = vy / len;
    return {
      ox: p0.x,
      oy: p0.y,
      tx: p0.x + dx * SHAFT_PIXELS,
      ty: p0.y + dy * SHAFT_PIXELS,
      dx: dx,
      dy: dy
    };
  }

  static function computeMmPerPixel(spec:PartHandleSpec, camera:PerspectiveCamera, width:Float,
      height:Float):Float {
    final p0 = camera.project(spec.origin[0], spec.origin[1], spec.origin[2], width, height);
    final probeMetres = 0.01; // 10 mm
    final p1 = camera.project(spec.origin[0] + spec.axis[0] * probeMetres,
      spec.origin[1] + spec.axis[1] * probeMetres,
      spec.origin[2] + spec.axis[2] * probeMetres, width, height);
    if (p0 != null && p1 != null) {
      final px = Math.sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
      if (px > 0.25) return (probeMetres * 1000.0) / px;
    }
    return Math.max(0.05, camera.pixelSizeAt(camera.distance, height) * 1000.0);
  }

  static function hitShaft(px:Float, py:Float, ox:Float, oy:Float, tx:Float, ty:Float):Bool {
    final vx = tx - ox, vy = ty - oy;
    final len2 = vx * vx + vy * vy;
    if (len2 < 1.0) return false;
    final t = ((px - ox) * vx + (py - oy) * vy) / len2;
    if (t < 0.25 || t > 1.05) return false;
    final dx = px - (ox + t * vx), dy = py - (oy + t * vy);
    return dx * dx + dy * dy <= 9.0 * 9.0;
  }

  static function formatNum(v:Float):String {
    final r = Math.round(v * 100.0) / 100.0;
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
