package app.drawing;

import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.TextLayout;
import haxeon.ui.TextStyle;
import haxeon.ui.TextStyle.ParagraphStyle;
import haxeon.ui.TextStyle.TextWrap;
import projectkit.drawing.DrawingCamera.DrawingFrame;
import projectkit.drawing.DrawingSnap.SnapTarget;

/** Consecutive opaque rectangles share one transient path and paint. */
class DrawingRects {
  final path = new PathBuilder();
  var pending = false;
  public function new() {}

  public function clear():Void {
    path.clear();
    pending = false;
  }

  public function add(x:Float, y:Float, width:Float, height:Float):Void {
    path.roundRect(x, y, width, height, 0);
    pending = true;
  }

  public function flush(canvas:Canvas, color:Color):Void {
    if (!pending) return;
    canvas.fillTransient(path.build(), color);
    clear();
  }
}

/** Screen-space drafting primitives with text resources retained for the viewport lifetime. */
class DrawingSurface implements Disposable {
  final labels:Array<TextLayout> = [];
  var used:Int = 0;
  public function new() {}
  public final rectangles = new DrawingRects();

  public function beginPaint():Void {
    used = 0;
    rectangles.clear();
  }

  public function label(canvas:Canvas, fonts:Null<FontCollection>, text:String, cx:Float, cy:Float,
      max:Float, color:Color, size:Float = 12):Void {
    if (fonts == null || max < 8) return;
    if (used == labels.length)
      labels.push(TextLayout.create(fonts, text, 4096, new TextStyle(size), new ParagraphStyle(TextWrap.None)));
    final layout = labels[used++];
    if (layout.textStyle.fontSize != size) {
      layout.update(text, 4096, new TextStyle(size),
        new ParagraphStyle(TextWrap.None));
    }
    else if (layout.text != text) layout.setText(text);
    layout.setColor(color);
    var metrics = layout.measure();
    if (metrics.width > max && max >= 24) {
      final count = (text.codePointCount() * (max - 12) / metrics.width).toInt();
      var end = text.startIndex();
      final stop = text.endIndex();
      var remaining = count;
      while (remaining > 0 && end.isBefore(stop)) {
        end = text.indexAfter(end);
        remaining--;
      }
      layout.setText(text.slice(text.startIndex(), end) + "…");
      metrics = layout.measure();
    }
    if (metrics.width <= max) canvas.drawText(layout, cx - metrics.width / 2, cy - metrics.height / 2);
  }

  public function grid(canvas:Canvas, frame:DrawingFrame, width:Float, height:Float, interval:Float,
      color:Color):Void {
    var pitch = interval * frame.scale;
    if (pitch <= 0 || !Math.isFinite(pitch)) return;
    while (pitch < 14) pitch *= 10;
    final path = new PathBuilder();
    var x = frame.originX % pitch;
    while (x <= width) {
      path.moveTo(x, 0).lineTo(x, height);
      x += pitch;
    }
    var y = frame.originY % pitch;
    while (y <= height) {
      path.moveTo(0, y).lineTo(width, y);
      y += pitch;
    }
    canvas.strokeTransient(path.build(), color, 1);
  }

  public function guide(canvas:Canvas, frame:DrawingFrame, mark:SnapTarget, horizontal:Bool,
      width:Float, height:Float, color:Color, marker:Bool = true, ?labels:Array<Rect>):Void {
    final witness = mark.at + mark.guideOffset;
    final x = frame.x(horizontal ? witness : mark.across);
    final y = frame.y(horizontal ? mark.across : witness);
    final length = horizontal ? height : width;
    final path = new PathBuilder();
    // A guide should remain legible across solid walls without striking through room names.
    final gaps = labels?.filter(r -> horizontal
      ? x >= r.x && x <= r.x + r.width : y >= r.y && y <= r.y + r.height);
    var i = 0.0;
    while (i < length) {
      var skip = false;
      if (gaps != null) {
        for (r in gaps) {
          final start = horizontal ? r.y : r.x;
          if (i + 5 >= start && i <= start + (horizontal ? r.height : r.width)) {
            skip = true;
            break;
          }
        }
      }
      if (skip) {
        i += 9;
        continue;
      }
      if (horizontal) path.moveTo(x, i).lineTo(x, i + 5);
      else path.moveTo(i, y).lineTo(i + 5, y);
      i += 9;
    }
    canvas.strokeTransient(path.build(), color, 1.5);
    if (marker) canvas.drawRectBorder(new Rect(x - 5, y - 5, 10, 10), 2, color);
  }

  /** A horizontal dimension in local coordinates. Rotate the canvas for vertical spans. */
  public function dimension(canvas:Canvas, fonts:Null<FontCollection>, span:Float, text:String, ink:Color,
      paper:Color, reverseWitness:Bool = false, chain:Bool = false):Void {
    if (span < (chain ? 1 : 42)) return;
    final path = new PathBuilder();
    path.moveTo(0, 0).lineTo(span, 0);
    for (x in [0.0, span]) {
      path.moveTo(x, reverseWitness ? 6 : -6).lineTo(x, reverseWitness ? -21 : 21);
      path.moveTo(x - 4, 4).lineTo(x + 4, -4);
    }
    canvas.strokeTransient(path.build(), ink, 1);
    if (text == "" || span < 28) return;
    final gap = Math.min(span - (chain ? 4 : 12), 14 + text.codePointCount() * 8);
    canvas.fillRect(new Rect((span - gap) / 2, -9, gap, 18), paper);
    label(canvas, fonts, text, span / 2, 0, gap, ink, span >= 52 ? 13 : span >= 42 ? 11 : 10);
  }

  public function dispose():Void {
    for (layout in labels) layout.dispose();
  }
}
