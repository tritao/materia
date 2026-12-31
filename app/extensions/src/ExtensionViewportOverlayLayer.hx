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

/**
 * Declarative 3D viewport overlay primitive submitted by a runtime desktop `.hx` extension.
 *
 * Supported `kind` values:
 * - `"line"`: 3D segment from `(x, y, z)` to `(x2, y2, z2)` with optional midpoint `label`.
 * - `"box"`: axis-aligned wireframe 3D box centered at `(x, y, z)` with dimensions `(x2, y2, z2)` (width, height, depth)
 *   and optional top-center `label`.
 * - `"point"`: 3D marker dot at `(x, y, z)` with radius `thickness` and optional `label`.
 * - `"label"`: screen-space readout pill anchored at 3D world position `(x, y, z)`.
 */
struct EditorOverlayPrimitive {
  public final kind:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final x2:Float = 0.0;
  public final y2:Float = 0.0;
  public final z2:Float = 0.0;
  public final label:String = "";
  public final red:Float = 0.2;
  public final green:Float = 0.72;
  public final blue:Float = 1.0;
  public final alpha:Float = 1.0;
  public final thickness:Float = 2.0;
}

private struct OverlayPaintContext {
  public final canvas:Canvas;
  public final fonts:Null<FontCollection>;
  public final camera:PerspectiveCamera;
  public final width:Float;
  public final height:Float;
}

/**
 * Per-extension declarative 3D `ViewportOverlayLayer` projected through `PerspectiveCamera` onto `Canvas`.
 * Automatically cleared when the owning extension is disabled or disposed.
 */
class ExtensionViewportOverlayLayer implements ViewportOverlayLayer implements Disposable {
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
      final color = Color.rgba(clampUnit(item.red), clampUnit(item.green), clampUnit(item.blue),
        clampUnit(item.alpha));
      final strokeWidth = Math.max(0.5, Math.min(12.0, item.thickness));
      switch item.kind.trim().toLowerCase() {
        case "line":
          paintLine(ctx, item, color, strokeWidth);
        case "box":
          paintBox(ctx, item, color, strokeWidth);
        case "point":
          paintPoint(ctx, item, color, strokeWidth);
        case "label":
          paintWorldLabel(ctx, item.x, item.y, item.z, item.label, color);
        default:
      }
    }
  }

  public function dispose():Void {
    clear();
    surface.dispose();
  }

  function paintLine(ctx:OverlayPaintContext, item:EditorOverlayPrimitive, color:Color, strokeWidth:Float):Void {
    final projected = ctx.camera.projectSegment({
      x0: item.x,
      y0: item.y,
      z0: item.z,
      x1: item.x2,
      y1: item.y2,
      z1: item.z2
    }, ctx.width, ctx.height);
    if (projected == null) return;
    final path = PathBuilder().moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y).build();
    ctx.canvas.strokeTransient(path, color, strokeWidth);
    if (!item.label.trim().isEmpty()) {
      paintWorldLabel(ctx, (item.x + item.x2) * 0.5, (item.y + item.y2) * 0.5, (item.z + item.z2) * 0.5, item.label,
        color);
    }
  }

  function paintBox(ctx:OverlayPaintContext, item:EditorOverlayPrimitive, color:Color, strokeWidth:Float):Void {
    final hx = Math.abs(item.x2) * 0.5;
    final hy = Math.abs(item.y2) * 0.5;
    final hz = Math.abs(item.z2) * 0.5;
    final corners:Array<Array<Float>> = [
      [item.x - hx, item.y - hy, item.z - hz],
      [item.x + hx, item.y - hy, item.z - hz],
      [item.x + hx, item.y + hy, item.z - hz],
      [item.x - hx, item.y + hy, item.z - hz],
      [item.x - hx, item.y - hy, item.z + hz],
      [item.x + hx, item.y - hy, item.z + hz],
      [item.x + hx, item.y + hy, item.z + hz],
      [item.x - hx, item.y + hy, item.z + hz]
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
    if (anyVisible) ctx.canvas.strokeTransient(path.build(), color, strokeWidth);
    if (!item.label.trim().isEmpty()) {
      paintWorldLabel(ctx, item.x, item.y + hy, item.z, item.label, color);
    }
  }

  function paintPoint(ctx:OverlayPaintContext, item:EditorOverlayPrimitive, color:Color, radius:Float):Void {
    final pt = ctx.camera.project(item.x, item.y, item.z, ctx.width, ctx.height);
    if (pt == null) return;
    final r = Math.max(2.5, radius);
    ctx.canvas.fillRoundedRect(Rect(pt.x - r - 1.5, pt.y - r - 1.5, (r + 1.5) * 2.0, (r + 1.5) * 2.0), r + 1.5,
      Color.rgba(0.05, 0.07, 0.1, 0.7));
    ctx.canvas.fillRoundedRect(Rect(pt.x - r, pt.y - r, r * 2.0, r * 2.0), r, color);
    if (!item.label.trim().isEmpty()) {
      paintPill(ctx, pt.x + r + 8.0, pt.y - r - 6.0, item.label, color);
    }
  }

  function paintWorldLabel(ctx:OverlayPaintContext, x:Float, y:Float, z:Float, text:String, borderColor:Color):Void {
    final trimmed = text.trim();
    if (trimmed.isEmpty()) return;
    final pt = ctx.camera.project(x, y, z, ctx.width, ctx.height);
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

  static function clampUnit(value:Float):Float {
    if (!Math.isFinite(value)) return 0.0;
    return Math.max(0.0, Math.min(1.0, value));
  }
}
