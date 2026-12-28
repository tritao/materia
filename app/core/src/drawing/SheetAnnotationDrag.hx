package app.core.drawing;

import drawingkit.Sheet;
import drawingkit.Sheet.Viewport;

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

/** Hit-testing and paper-to-model arithmetic for dragging annotations over any `drawingkit.Sheet`. */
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
    return {
      x: within(paperX, marginMm, sheet.width - marginMm),
      y: within(paperY, marginMm, sheet.height - TITLE_BLOCK_MM - marginMm)
    };
  }

  /** The nearest point inside `vp`. */
  public static function clampToViewport(vp:Viewport, paperX:Float, paperY:Float):{x:Float, y:Float} return {
    x: within(paperX, vp.x, vp.x + vp.width),
    y: within(paperY, vp.y, vp.y + vp.height)
  };

  static function within(value:Float, low:Float, high:Float):Float
    return high < low ? (low + high) * 0.5 : Math.max(low, Math.min(high, value));

  /** Rounds to a multiple of `gridMm`. A grid of zero leaves the value as it is. */
  public static function snapMm(value:Float, gridMm:Float):Float
    return gridMm > 1e-6 ? Math.fround(value / gridMm) * gridMm : value;

  /**
   * The `offsetMm` that puts the line of an associative dimension through a paper point, signed as
   * `SheetAnnotations.appendAssocDim` draws it. Null when the view has no scale or both ends coincide.
   */
  public static function computeAssocDimOffset(vp:Viewport, x1Model:Float, y1Model:Float, x2Model:Float,
      y2Model:Float, paperX:Float, paperY:Float):Null<Float> {
    final a = vp.modelToPaper(x1Model, y1Model);
    final b = vp.modelToPaper(x2Model, y2Model);
    if (a == null || b == null) return null;
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (!length.isFinite() || length < 1e-4) return null;
    return ((paperY - a.y) * dx - (paperX - a.x) * dy) / length;
  }
}
