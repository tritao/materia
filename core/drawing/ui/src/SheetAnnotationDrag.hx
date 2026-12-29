package materia.drawing.ui;

import materia.drawing.Sheet;
import materia.drawing.Sheet.Viewport;

/** Sheet annotations that can be selected and dragged. */
enum SheetAnnotationKind {
  AssocDim;
  DetailCallout;
  SectionCut;
  Balloon;
}

/** A point to grab an annotation by, in sheet paper millimetres. One annotation can have several. */
struct SheetAnnotationHandle {
  public final kind:SheetAnnotationKind;
  public final id:String;
  /** The viewport whose model space the annotation is stored in. */
  public final viewId:String;
  public final paperX:Float;
  public final paperY:Float;
}

/** Hit-testing and paper-to-model arithmetic for dragging annotations over any `materia.drawing.Sheet`. */
class SheetAnnotationDrag {
  /** Height of the title block and the border below it, as `Sheet` draws them. */
  static inline final TITLE_BLOCK_MM = 29.0;

  /** The handle nearest to a paper point within `toleranceMm`. The one drawn last wins a tie. */
  public static function hitTest(handles:Array<SheetAnnotationHandle>, paperX:Float, paperY:Float,
      toleranceMm:Float = 6.0):Null<SheetAnnotationHandle> {
    var best:Null<SheetAnnotationHandle> = null;
    var nearest = toleranceMm * toleranceMm;
    for (h in handles) {
      final dx = h.paperX - paperX;
      final dy = h.paperY - paperY;
      final distance = dx * dx + dy * dy;
      if (distance <= nearest) {
        nearest = distance;
        best = h;
      }
    }
    return best;
  }

  /** The last item that `matches`: in a list kept in drawing order, the topmost one. */
  public static function topmost<T>(items:Array<T>, matches:(T) -> Bool):Null<T> {
    for (i in 0...items.length) {
      final item = items[items.length - 1 - i];
      if (matches(item)) return item;
    }
    return null;
  }

  /** Whether a paper point is within the square root of `radiusSq` of `(cx, cy)`. */
  public static function withinRadiusSq(paperX:Float, paperY:Float, cx:Float, cy:Float, radiusSq:Float):Bool {
    final dx = paperX - cx;
    final dy = paperY - cy;
    return dx * dx + dy * dy <= radiusSq;
  }

  /** Whether a paper point is no farther than `halfWidth` and `halfHeight` from `(cx, cy)`. */
  public static function withinBox(paperX:Float, paperY:Float, cx:Float, cy:Float, halfWidth:Float,
      halfHeight:Float):Bool
    return Math.abs(paperX - cx) <= halfWidth && Math.abs(paperY - cy) <= halfHeight;

  /** Whether a paper point is inside a rectangle, edges included. */
  public static function withinRect(paperX:Float, paperY:Float, left:Float, top:Float, right:Float,
      bottom:Float):Bool
    return paperX >= left && paperX <= right && paperY >= top && paperY <= bottom;

  /**
   * Where to grab a linear dimension from `(x1, y1)` to `(x2, y2)`: its label, 2 mm above the middle of
   * the line `offsetMm` away. Null when both ends coincide.
   */
  public static function linearDimMidpoint(x1:Float, y1:Float, x2:Float, y2:Float,
      offsetMm:Float):Null<{
        x:Float,
        y:Float
      }> {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final length = dimLength(dx, dy);
    if (length == null) return null;
    return {
      x: (x1 + x2) * 0.5 - dy / length * offsetMm,
      y: (y1 + y2) * 0.5 + dx / length * offsetMm - 2.0
    };
  }

  /**
   * How much a paper displacement changes the `offsetMm` of a dimension from `(x1, y1)` to `(x2, y2)`:
   * its component along the dimension's normal. Null when both ends coincide.
   */
  public static function normalOffset(x1:Float, y1:Float, x2:Float, y2:Float, dxPaper:Float,
      dyPaper:Float):Null<Float> {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final length = dimLength(dx, dy);
    return length == null ? null : (dyPaper * dx - dxPaper * dy) / length;
  }

  static function dimLength(dx:Float, dy:Float):Null<Float> {
    final length = Math.sqrt(dx * dx + dy * dy);
    return !length.isFinite() || length < 1e-4 ? null : length;
  }

  /** A paper distance (Y down) in the model millimetres of `vp` (Y up), or null for a view without a scale. */
  public static function paperDeltaToModelDelta(vp:Viewport, dxPaper:Float,
      dyPaper:Float):Null<{dx:Float, dy:Float}> {
    final scale = vp.transform?.scaleFactor ?? 0.0;
    if (!scale.isFinite() || scale <= 1e-9 || !dxPaper.isFinite() || !dyPaper.isFinite()) return null;
    return {dx: dxPaper / scale, dy: -dyPaper / scale};
  }

  /** The nearest point that is `marginMm` inside the paper's edges and clear of the title block. */
  public static function clampToSheet(sheet:Sheet, paperX:Float, paperY:Float,
      marginMm:Float = 6.0):{x:Float, y:Float} {
    return clampToRect(paperX, paperY, marginMm, marginMm, sheet.width - marginMm,
      sheet.height - TITLE_BLOCK_MM - marginMm);
  }

  /** The nearest point inside `vp`. */
  public static function clampToViewport(vp:Viewport, paperX:Float, paperY:Float):{x:Float,
    y:Float} return clampToRect(paperX, paperY, vp.x, vp.y, vp.x + vp.width, vp.y + vp.height);

  /** The nearest point inside a rectangle. An axis with no room gives its middle. */
  public static function clampToRect(paperX:Float, paperY:Float, left:Float, top:Float, right:Float,
      bottom:Float):{
        x:Float,
        y:Float
      } return {
        x: within(paperX, left, right),
        y: within(paperY, top, bottom)
      };

  static function within(value:Float, low:Float, high:Float):Float
    return high < low ? (low + high) * 0.5 : Math.max(low, Math.min(high, value));

  /** Rounds to a multiple of `gridMm`. A grid of `minGridMm` or finer leaves the value as it is. */
  public static function snapMm(value:Float, gridMm:Float, minGridMm:Float = 1e-6):Float
    return gridMm > minGridMm ? Math.fround(value / gridMm) * gridMm : value;

  /**
   * The `offsetMm` that puts the line of an associative dimension through a paper point, signed as
   * `SheetAnnotations.appendAssocDim` draws it. Null when the view has no scale or both ends coincide.
   */
  public static function computeAssocDimOffset(vp:Viewport, x1Model:Float, y1Model:Float, x2Model:Float,
      y2Model:Float, paperX:Float, paperY:Float):Null<Float> {
    final a = vp.modelToPaper(x1Model, y1Model);
    final b = vp.modelToPaper(x2Model, y2Model);
    if (a == null || b == null) return null;
    return normalOffset(a.x, a.y, b.x, b.y, paperX - a.x, paperY - a.y);
  }
}
