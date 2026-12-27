package app.core.editor.viewport;

import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;

/**
 * A pluggable 2D HUD / 3D-projected overlay layer drawn over `EditorPerspectiveViewport`.
 * Layers supply a lightweight `key()` for retained paint invalidation without editing viewport internals.
 */
interface ViewportOverlayLayer {
  public function key():String;
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void;
}

/** Ordered stack of pluggable `ViewportOverlayLayer`s composed onto `EditorPerspectiveViewport`. */
class ViewportOverlayStack {
  final layers:Array<ViewportOverlayLayer> = [];
  public private(set) var revision:Int = 0;

  public function new() {}

  public function add(layer:ViewportOverlayLayer):Void {
    if (layers.contains(layer)) return;
    layers.push(layer);
    revision++;
  }

  public function remove(layer:ViewportOverlayLayer):Bool {
    final removed = layers.remove(layer);
    if (removed) revision++;
    return removed;
  }

  public function clear():Void {
    if (layers.length == 0) return;
    layers.truncate(0);
    revision++;
  }

  public function count():Int return layers.length;

  /** Aggregated retained-paint invalidation key across all registered overlay layers. */
  public function key():String {
    if (layers.length == 0) return "0";
    var out = '${revision}';
    for (layer in layers) out += "|" + layer.key();
    return out;
  }

  /** Paint all registered overlay layers in registration order. */
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (layer in layers) layer.paint(canvas, fonts, camera, width, height);
  }
}
