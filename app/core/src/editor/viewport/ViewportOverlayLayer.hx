package app.core.editor.viewport;

import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import materia.spatial.Vec3;

/** Visibility test for scene-occluded overlays: true when `world` is not hidden by scene geometry. */
typedef ViewportOcclusionPredicate = (Vec3, Float, Float, Float, Float) -> Bool;

/**
 * A pluggable 2D HUD / 3D-projected overlay layer drawn over `EditorPerspectiveViewport`.
 * Layers supply a lightweight `key()` for retained paint invalidation without editing viewport internals.
 */
interface ViewportOverlayLayer {
  public function key():String;
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void;

  /**
   * When true, this layer is painted in the viewport's occluded scene-overlay pass (gated by the
   * master overlay toggle and active during both editing and simulation) instead of the
   * editing-only HUD pass.
   */
  public function drawsOccluded():Bool return false;

  /**
   * Paints this layer during the scene-overlay pass with an optional occlusion predicate.
   * `isVisible` is null when occlusion testing is disabled (show-through).
   */
  public function paintOccluded(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, _isVisible:Null<ViewportOcclusionPredicate>):Void {
    paint(canvas, fonts, camera, width, height);
  }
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

  /** Paint all non-occluded (editing-only HUD) overlay layers in registration order. */
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    for (layer in layers) {
      if (!layer.drawsOccluded()) layer.paint(canvas, fonts, camera, width, height);
    }
  }

  /** True when at least one registered layer participates in the occluded scene-overlay pass. */
  public function hasOccluded():Bool {
    for (layer in layers) {
      if (layer.drawsOccluded()) return true;
    }
    return false;
  }

  /**
   * Paint all occluded scene-overlay layers in registration order.
   * `isVisible` is null when occlusion testing is disabled (show-through).
   */
  public function paintOccluded(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, isVisible:Null<ViewportOcclusionPredicate>):Void {
    for (layer in layers) {
      if (layer.drawsOccluded()) layer.paintOccluded(canvas, fonts, camera, width, height, isVisible);
    }
  }
}
