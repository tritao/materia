package materia.drawing.ui;

import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import materia.project.drawing.DrawingCamera.DrawingFrame;
import materia.project.drawing.DrawingSnap.SnapTarget;

/** Viewport bounds, color, and optional exclusions for `DrawingOverlayHelpers.guide`. */
typedef GuideOptions = {
  width:Float,
  height:Float,
  color:Color,
  ?marker:Bool,
  ?labels:Array<Rect>
}

/** Model-space overlays that place a projected drawing frame's grid and snap guides on screen. */
class DrawingOverlayHelpers {
  /** Model-aligned background grid, coarsened until its lines are legibly spaced. */
  public static function grid(canvas:Canvas, frame:DrawingFrame, width:Float, height:Float, interval:Float,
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

  /** Dashed alignment guide through a snap target, broken around `options.labels`. */
  public static function guide(canvas:Canvas, frame:DrawingFrame, mark:SnapTarget, horizontal:Bool,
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
}
