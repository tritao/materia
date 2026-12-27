package app.core.drawing;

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
  final path = PathBuilder();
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

/** Placement, width limit, color, and font size for `DrawingSurface.label`. */
typedef LabelSpec = {
  cx:Float,
  cy:Float,
  max:Float,
  color:Color,
  ?size:Float
}

/** Viewport bounds, color, and optional exclusions for `DrawingSurface.guide`. */
typedef GuideOptions = {
  width:Float,
  height:Float,
  color:Color,
  ?marker:Bool,
  ?labels:Array<Rect>
}

/** Ink, background fill, and witness options for `DrawingSurface.dimension`. */
typedef DimensionStyle = {
  ink:Color,
  paper:Color,
  ?reverseWitness:Bool,
  ?chain:Bool
}

/** Screen-space drafting primitives with text resources retained for the viewport lifetime. */
class DrawingSurface implements Disposable {
  final labels:Array<TextLayout> = [];
  var used:Int = 0;
  public function new() {}
  public final rectangles = DrawingRects();

  public function beginPaint():Void {
    used = 0;
    rectangles.clear();
  }

  public function label(canvas:Canvas, fonts:Null<FontCollection>, text:String, spec:LabelSpec):Void {
    final size = spec.size ?? 12.0;
    final max = spec.max;
    if (fonts == null || max < 8) return;
    if (used == labels.length)
      labels.push(TextLayout.create(fonts, text, 4096, TextStyle(size), ParagraphStyle(TextWrap.None)));
    final layout = labels[used++];
    if (layout.textStyle.fontSize != size) {
      layout.update(text, 4096, TextStyle(size),
        ParagraphStyle(TextWrap.None));
    }
    else if (layout.text != text) layout.setText(text);
    layout.setColor(spec.color);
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
    if (metrics.width <= max) canvas.drawText(layout, spec.cx - metrics.width / 2, spec.cy - metrics.height / 2);
  }

  public function grid(canvas:Canvas, frame:DrawingFrame, width:Float, height:Float, interval:Float,
      color:Color):Void {
    var pitch = interval * frame.scale;
    if (pitch <= 0 || !Math.isFinite(pitch)) return;
    while (pitch < 14) pitch *= 10;
    final path = PathBuilder();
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
      options:GuideOptions):Void {
    final witness = mark.at + mark.guideOffset;
    final x = frame.x(horizontal ? witness : mark.across);
    final y = frame.y(horizontal ? mark.across : witness);
    final length = horizontal ? options.height : options.width;
    final path = PathBuilder();
    // A guide should remain legible across solid walls without striking through room names.
    final gaps = options.labels?.filter(r -> horizontal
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
    canvas.strokeTransient(path.build(), options.color, 1.5);
    if (options.marker ?? true) canvas.drawRectBorder(Rect(x - 5, y - 5, 10, 10), 2, options.color);
  }

  /** A horizontal dimension in local coordinates. Rotate the canvas for vertical spans. */
  public function dimension(canvas:Canvas, fonts:Null<FontCollection>, span:Float, text:String,
      style:DimensionStyle):Void {
    final reverseWitness = style.reverseWitness ?? false;
    final chain = style.chain ?? false;
    if (span < (chain ? 1 : 42)) return;
    final path = PathBuilder();
    path.moveTo(0, 0).lineTo(span, 0);
    for (x in [0.0, span]) {
      path.moveTo(x, reverseWitness ? 6 : -6).lineTo(x, reverseWitness ? -21 : 21);
      path.moveTo(x - 4, 4).lineTo(x + 4, -4);
    }
    canvas.strokeTransient(path.build(), style.ink, 1);
    if (text == "" || span < 28) return;
    final gap = Math.min(span - (chain ? 4 : 12), 14 + text.codePointCount() * 8);
    canvas.fillRect(Rect((span - gap) / 2, -9, gap, 18), style.paper);
    label(canvas, fonts, text, {
      cx: span / 2,
      cy: 0,
      max: gap,
      color: style.ink,
      size: if (span >= 52) 13 else if (span >= 42) 11 else 10
    });
  }

  public function dispose():Void {
    for (layout in labels) layout.dispose();
  }
}
