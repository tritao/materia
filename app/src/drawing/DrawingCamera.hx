package app.drawing;

import std.Observable;

/** Immutable world-to-canvas transform. Model Y increases upwards. */
class DrawingFrame {
  public final scale:Float;
  public final originX:Float;
  public final originY:Float;

  public function new(scale:Float, originX:Float, originY:Float) {
    this.scale = scale;
    this.originX = originX;
    this.originY = originY;
  }

  public function x(value:Float):Float return originX + value * scale;
  public function y(value:Float):Float return originY - value * scale;
  public function worldX(px:Float):Float return (px - originX) / scale;
  public function worldY(py:Float):Float return (originY - py) / scale;
}

/** Camera state is independent of drawing units, the document and its undo history. */
class DrawingCamera implements Observable {
  var target:Null<{x:Float, y:Float}>;
  var zoom:Float = 1;
  var dx:Float = 0;
  var dy:Float = 0;
  public var grid:Bool = true;
  public var snap:Bool = true;

  public function new() {}

  public function locate(x:Float, y:Float):Void {
    fit();
    target = {x: x, y: y};
    zoom = 2;
  }

  public function fit():Void {
    target = null;
    dx = dy = 0;
    zoom = 1;
  }

  public static function fitScale(spanX:Float, spanY:Float, width:Float, height:Float, margin:Float):Float
    return Math.min(Math.max(1, width - 2 * margin) / Math.max(1, spanX),
      Math.max(1, height - 2 * margin) / Math.max(1, spanY));

  public function frame(left:Float, bottom:Float, right:Float, top:Float, width:Float, height:Float,
      margin:Float):DrawingFrame {
    final scale = zoom * fitScale(right - left, top - bottom, width, height, margin);
    final x = target?.x ?? (left + right) / 2, y = target?.y ?? (bottom + top) / 2;
    return new DrawingFrame(scale, width / 2 + dx - x * scale, height / 2 + dy + y * scale);
  }

  public function pan(x:Float, y:Float):Void {
    dx += x;
    dy += y;
  }

  /** Anchor is given in pixels relative to the centre of the viewport. */
  public function zoomAt(x:Float, y:Float, factor:Float):Void {
    if (!Math.isFinite(factor) || factor <= 0) return;
    final next = Math.max(0.25, Math.min(32, zoom * factor));
    dx = x + (dx - x) * next / zoom;
    dy = y + (dy - y) * next / zoom;
    zoom = next;
  }

  public static function quantize(value:Float, step:Float):Float
    return step > 0 ? Math.fround(value / step) * step : value;
}
