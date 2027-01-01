package materia.machine.pressbrake.ui;

import app.core.editor.viewport.DrawingSurface;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetPlanValidation;
import materia.sheet.SheetPlanValidator;
import std.Observable;

/** Keeps the shaped labels of one layout drawing. */
class SheetDrawingState implements Observable implements Disposable {
  public final surface = DrawingSurface();

  public function new() {}

  public function dispose():Void surface.dispose();
}

/** The sheet to scale, with numbered blanks, saw cuts and kept remnants. The origin is at the lower left. */
internal struct SheetDrawing implements Stateful<SheetDrawingState> {
  public static final Kind = StyleType("sheet-cutting-layout");

  public function new(final plan:SheetCutPlan, final widthMm:Float, final heightMm:Float,
      final validation:Null<SheetPlanValidation>) {}

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):SheetDrawingState return SheetDrawingState();

  public function body(context:BuildContext, state:SheetDrawingState):ViewRoot {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(220)};
    final node = context.createNode(context.rootId("layout"), LayoutVisualKind.Custom, style);
    final free = plan.freePlacements;
    final blanks = free == null ? plan.placements.length : free.length;
    node.semantics = Semantics(AccessibilityRole.Image, 'Cutting layout, $blanks blanks');
    final t = context.theme.tokens;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> {
      final surface = state.surface;
      surface.beginPaint();
      if (bounds.width < 40 || widthMm <= 0 || heightMm <= 0) return;
      final scale = Math.min((bounds.width - 12) / widthMm, (bounds.height - 12) / heightMm);
      final left = (bounds.width - widthMm * scale) / 2, bottom = (bounds.height + heightMm * scale) / 2;
      function area(x:Float, y:Float, width:Float, height:Float):Rect
        return Rect(left + x * scale, bottom - (y + height) * scale, width * scale, height * scale);
      final sheet = area(0, 0, widthMm, heightMm);
      canvas.save();
      canvas.clip(Rect(0, 0, bounds.width, bounds.height));
      canvas.fillRect(sheet, t.surfaceSunken);
      final checked = validation;
      if (checked != null) {
        for (region in checked.regions) {
          if (region.retained) {
            final kept = area(region.xMm, region.yMm, region.widthMm, region.heightMm);
            canvas.drawRectBorder(kept, 1.5, t.success);
            surface.label(canvas, fonts, region.id, {
              cx: kept.x + kept.width / 2,
              cy: kept.y + kept.height / 2,
              max: kept.width - 6,
              color: t.success,
              size: 11
            });
          }
        }
        for (cut in checked.cutLines) {
          final vertical = cut.axis == "vertical";
          final kerf = area(cut.x1Mm, cut.y1Mm, vertical ? cut.kerfMm : cut.x2Mm - cut.x1Mm,
            vertical ? cut.y2Mm - cut.y1Mm : cut.kerfMm);
          // A saw kerf is thinner than a pixel at this scale.
          canvas.fillRect(Rect(kerf.x, kerf.y, Math.max(1, kerf.width), Math.max(1, kerf.height)), t.danger);
        }
      }
      final shapes = free ?? [];
      for (i in 0...shapes.length) {
        final loops = shapes[i].loops;
        for (loop in loops) {
          if (loop.length > 2) {
            final path = PathBuilder();
            path.moveTo(left + loop[0].x * scale, bottom - loop[0].y * scale);
            for (j in 1...loop.length) path.lineTo(left + loop[j].x * scale, bottom - loop[j].y * scale);
            canvas.strokeTransient(path.close().build(), t.accent, 1.5);
          }
        }
        if (loops.length > 0 && loops[0].length > 0) {
          var minX = loops[0][0].x, maxX = minX, minY = loops[0][0].y, maxY = minY;
          for (point in loops[0]) {
            minX = Math.min(minX, point.x);
            maxX = Math.max(maxX, point.x);
            minY = Math.min(minY, point.y);
            maxY = Math.max(maxY, point.y);
          }
          surface.label(canvas, fonts, '${i + 1}', {
            cx: left + (minX + maxX) / 2 * scale,
            cy: bottom - (minY + maxY) / 2 * scale,
            max: (maxX - minX) * scale,
            color: t.textPrimary
          });
        }
      }
      if (free == null) {
        final unit = SheetPlanValidator.millimetres(1, plan.lengthUnit);
        for (i in 0...plan.placements.length) {
          final item = plan.placements[i];
          final blank = area(item.x * unit, item.y * unit, item.width * unit, item.height * unit);
          canvas.fillRect(blank, t.surfaceRaised);
          canvas.drawRectBorder(blank, 1.5, t.accent);
          surface.label(canvas, fonts, '${i + 1}', {
            cx: blank.x + blank.width / 2,
            cy: blank.y + blank.height / 2,
            max: blank.width,
            color: t.textPrimary
          });
        }
      }
      canvas.drawRectBorder(sheet, 1.5, t.borderStrong);
      canvas.restore();
    });
    return node;
  }
}
