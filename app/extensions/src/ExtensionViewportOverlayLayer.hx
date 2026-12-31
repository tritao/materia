package app.extensions;

import app.core.editor.viewport.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import std.Disposable;
import std.collections.ReadonlyArray;

/** RGB+alpha color for declarative 3D viewport overlays. */
struct EditorOverlayColor {
  /** Red channel in `[0.0, 1.0]`. */
  public final red:Float;

  /** Green channel in `[0.0, 1.0]`. */
  public final green:Float;

  /** Blue channel in `[0.0, 1.0]`. */
  public final blue:Float;

  /** Opacity channel in `[0.0, 1.0]` (defaults to `1.0`). */
  public final alpha:Float = 1.0;
}

/** 3D world-space point or dimension vector for declarative viewport overlays. */
struct EditorOverlayVec3 {
  /** World-space X coordinate or width. */
  public final x:Float;

  /** World-space Y coordinate or height. */
  public final y:Float;

  /** World-space Z coordinate or depth. */
  public final z:Float;
}

/** Declarative 3D viewport overlay primitive submitted by a runtime desktop `.hx` extension. */
@:wire(tag = "kind")
enum EditorOverlayPrimitive {
  /** 3D segment from `start` to `end` with optional midpoint `label`. */
  @:name("line")
  Line(start:EditorOverlayVec3, end:EditorOverlayVec3, label:Null<String>, color:Null<EditorOverlayColor>,
    thickness:Null<Float>);

  /** Axis-aligned 3D wireframe box centered at `center` with `size` (`width`, `height`, `depth`) and optional top `label`. */
  @:name("box")
  Box(center:EditorOverlayVec3, size:EditorOverlayVec3, label:Null<String>, color:Null<EditorOverlayColor>,
    thickness:Null<Float>);

  /** 3D marker dot at `position` with optional `radius` and `label`. */
  @:name("point")
  Point(position:EditorOverlayVec3, radius:Null<Float>, label:Null<String>, color:Null<EditorOverlayColor>);

  /** Screen-space readout pill anchored at 3D world `position`. */
  @:name("label")
  Label(position:EditorOverlayVec3, text:String, color:Null<EditorOverlayColor>);
}

private struct OverlayPaintContext {
  public final canvas:Canvas;
  public final fonts:Null<FontCollection>;
  public final camera:PerspectiveCamera;
  public final width:Float;
  public final height:Float;
}

private struct OverlayStyle {
  public final color:Color;
  public final strokeWidth:Float;
  public final label:Null<String>;
}

/**
 * Per-extension declarative 3D `ViewportOverlayLayer` projected through `PerspectiveCamera` onto `Canvas`.
 * Automatically cleared when the owning extension is disabled or disposed.
 */
class ExtensionViewportOverlayLayer implements ViewportOverlayLayer implements Disposable {
  static inline final DEFAULT_RED = 0.2;
  static inline final DEFAULT_GREEN = 0.72;
  static inline final DEFAULT_BLUE = 1.0;
  static inline final DEFAULT_ALPHA = 1.0;
  static inline final DEFAULT_THICKNESS = 2.0;
  static inline final DEFAULT_POINT_RADIUS = 4.0;

  final surface = DrawingSurface();
  var primitives:Array<EditorOverlayPrimitive> = [];
  var revision:Int = 0;

  public function new(final extensionId:String) {}

  /** Replaces the active overlay primitives for this extension and bumps the paint invalidation revision. */
  public function setPrimitives(items:ReadonlyArray<EditorOverlayPrimitive>):Void {
    primitives = [for (item in items) item];
    revision++;
  }

  /** Removes all active overlay primitives for this extension. */
  public function clear():Void {
    if (primitives.length == 0) return;
    primitives = [];
    revision++;
  }

  /** Number of currently active 3D overlay primitives. */
  public function count():Int return primitives.length;

  /** Snapshot of the currently active overlay primitives. */
  public function snapshot():Array<EditorOverlayPrimitive> return primitives.copy();

  public function key():String return 'ext-overlay:$extensionId:$revision';

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    if (primitives.length == 0) return;
    surface.beginPaint();
    final ctx = OverlayPaintContext(canvas, fonts, camera, width, height);
    for (item in primitives) {
      switch item {
        case Line(start, end, label, color, thickness):
          paintLine(ctx, start, end, OverlayStyle(resolveColor(color), resolveStrokeWidth(thickness), label));
        case Box(center, size, label, color, thickness):
          paintBox(ctx, center, size, OverlayStyle(resolveColor(color), resolveStrokeWidth(thickness), label));
        case Point(position, radius, label, color):
          paintPoint(ctx, position, resolvePointRadius(radius), OverlayStyle(resolveColor(color), DEFAULT_THICKNESS,
            label));
        case Label(position, text, color):
          paintWorldLabel(ctx, position, text, resolveColor(color));
      }
    }
  }

  public function dispose():Void {
    clear();
    surface.dispose();
  }

  function paintLine(ctx:OverlayPaintContext, start:EditorOverlayVec3, end:EditorOverlayVec3,
      style:OverlayStyle):Void {
    final projected = ctx.camera.projectSegment({
      x0: start.x,
      y0: start.y,
      z0: start.z,
      x1: end.x,
      y1: end.y,
      z1: end.z
    }, ctx.width, ctx.height);
    if (projected == null) return;
    final path = PathBuilder().moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y).build();
    ctx.canvas.strokeTransient(path, style.color, style.strokeWidth);
    final label = style.label;
    if (label != null && !label.trim().isEmpty()) {
      paintWorldLabel(ctx,
        EditorOverlayVec3((start.x + end.x) * 0.5, (start.y + end.y) * 0.5, (start.z + end.z) * 0.5), label,
        style.color);
    }
  }

  function paintBox(ctx:OverlayPaintContext, center:EditorOverlayVec3, size:EditorOverlayVec3,
      style:OverlayStyle):Void {
    final hx = Math.abs(size.x) * 0.5;
    final hy = Math.abs(size.y) * 0.5;
    final hz = Math.abs(size.z) * 0.5;
    final corners:Array<Array<Float>> = [
      [center.x - hx, center.y - hy, center.z - hz],
      [center.x + hx, center.y - hy, center.z - hz],
      [center.x + hx, center.y + hy, center.z - hz],
      [center.x - hx, center.y + hy, center.z - hz],
      [center.x - hx, center.y - hy, center.z + hz],
      [center.x + hx, center.y - hy, center.z + hz],
      [center.x + hx, center.y + hy, center.z + hz],
      [center.x - hx, center.y + hy, center.z + hz]
    ];
    final edges:Array<Array<Int>> = [
      [0, 1],
      [1, 2],
      [2, 3],
      [3, 0],
      [4, 5],
      [5, 6],
      [6, 7],
      [7, 4],
      [0, 4],
      [1, 5],
      [2, 6],
      [3, 7]
    ];
    final path = PathBuilder();
    var anyVisible = false;
    for (edge in edges) {
      final a = corners[edge[0]];
      final b = corners[edge[1]];
      final projected = ctx.camera.projectSegment({
        x0: a[0],
        y0: a[1],
        z0: a[2],
        x1: b[0],
        y1: b[1],
        z1: b[2]
      }, ctx.width, ctx.height);
      if (projected == null) continue;
      path.moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y);
      anyVisible = true;
    }
    if (anyVisible) ctx.canvas.strokeTransient(path.build(), style.color, style.strokeWidth);
    final label = style.label;
    if (label != null && !label.trim().isEmpty()) {
      paintWorldLabel(ctx, EditorOverlayVec3(center.x, center.y + hy, center.z), label, style.color);
    }
  }

  function paintPoint(ctx:OverlayPaintContext, position:EditorOverlayVec3, radius:Float, style:OverlayStyle):Void {
    final pt = ctx.camera.project(position.x, position.y, position.z, ctx.width, ctx.height);
    if (pt == null) return;
    final r = Math.max(2.5, radius);
    ctx.canvas.fillRoundedRect(Rect(pt.x - r - 1.5, pt.y - r - 1.5, (r + 1.5) * 2.0, (r + 1.5) * 2.0), r + 1.5,
      Color.rgba(0.05, 0.07, 0.1, 0.7));
    ctx.canvas.fillRoundedRect(Rect(pt.x - r, pt.y - r, r * 2.0, r * 2.0), r, style.color);
    final label = style.label;
    if (label != null && !label.trim().isEmpty()) {
      paintPill(ctx, pt.x + r + 8.0, pt.y - r - 6.0, label, style.color);
    }
  }

  function paintWorldLabel(ctx:OverlayPaintContext, position:EditorOverlayVec3, text:String,
      borderColor:Color):Void {
    final trimmed = text.trim();
    if (trimmed.isEmpty()) return;
    final pt = ctx.camera.project(position.x, position.y, position.z, ctx.width, ctx.height);
    if (pt == null) return;
    paintPill(ctx, pt.x, pt.y - 12.0, trimmed, borderColor);
  }

  function paintPill(ctx:OverlayPaintContext, cx:Float, cy:Float, text:String, borderColor:Color):Void {
    ViewportHandleGizmo.paintReadoutPill(ctx.canvas, surface, ctx.fonts, {
      cx: cx,
      cy: cy,
      viewportWidth: ctx.width,
      viewportHeight: ctx.height,
      text: text,
      bgColor: Color.rgba(0.06, 0.08, 0.12, 0.9),
      borderColor: borderColor,
      minWidth: 44.0
    });
  }

  static function resolveColor(color:Null<EditorOverlayColor>):Color {
    if (color == null) return Color.rgba(DEFAULT_RED, DEFAULT_GREEN, DEFAULT_BLUE, DEFAULT_ALPHA);
    return Color.rgba(clampUnit(color.red), clampUnit(color.green), clampUnit(color.blue), clampUnit(color.alpha));
  }

  static function resolveStrokeWidth(thickness:Null<Float>):Float {
    final raw = thickness ?? DEFAULT_THICKNESS;
    if (!Math.isFinite(raw)) return DEFAULT_THICKNESS;
    return Math.max(0.5, Math.min(12.0, raw));
  }

  static function resolvePointRadius(radius:Null<Float>):Float {
    final raw = radius ?? DEFAULT_POINT_RADIUS;
    if (!Math.isFinite(raw)) return DEFAULT_POINT_RADIUS;
    return Math.max(2.5, Math.min(12.0, raw));
  }

  static function clampUnit(value:Float):Float {
    if (!Math.isFinite(value)) return 0.0;
    return Math.max(0.0, Math.min(1.0, value));
  }
}
